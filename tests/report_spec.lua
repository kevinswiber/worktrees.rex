-- Standalone Lua only. Identity rules, the conversation tag and link rows.
assert(rex == nil, "Run with a standalone Lua interpreter")
package.path = "./lua/?.lua;./lua/?/init.lua;" .. package.path
local App = require("worktrees.app")
local Host = require("worktrees.host")
local Model = require("worktrees.model")
local Report = require("worktrees.report")
local State = require("worktrees.state")
local Text = require("worktrees.text")
local View = require("worktrees.view")
local function eq(a, b)
  assert(a == b, tostring(a) .. " ~= " .. tostring(b))
end

-- The tag is the same on every Lua and holds no part of the ID.
local id = "019a0000-1111-7222-8333-444455556666"
local other = "11111111-2222-4333-8444-555555555555"
local tag = State.fingerprint(id)
eq(tag, "05701700aefa03")
eq(State.fingerprint(other), "2f2b0a10f56801")
assert(State.fingerprint(id:sub(1, -2) .. "7") ~= tag)
assert(State.fingerprint(id:sub(1, 8) .. id:sub(10)) ~= tag)

-- Processes nearest first, as "name:pid". The command itself is PID 9.
local function caller(spec)
  local chain = {}
  for name, pid in spec:gmatch("(%S+):(%d+)") do
    chain[#chain + 1] = { pid = tonumber(pid), name = name }
  end
  return { chain = chain, own = { [9] = true } }
end
local function pane(block, pid, name)
  return { block_id = block, fg = { pid = pid, name = name } }
end
local function refused(panes, spec, why)
  local found, reason = Report.ancestor(panes, caller(spec))
  eq(found, nil)
  eq(reason, why)
end

-- Two agents started the same way. Rex names Claude Code by its version.
local agents = { pane("a", 20, "2.1.353"), pane("b", 21, "2.1.353"), pane("shell", 40, "fish") }
local found, depth = Report.ancestor(agents, caller("zsh:10 claude:20 fish:30 login:31"))
eq(found.block_id, "a")
eq(found.method, "ancestry")
eq(depth, 2)
eq(Report.ancestor(agents, caller("zsh:11 sh:12 claude:21 fish:32")).block_id, "b")
-- A launcher script in front of the agent is the pane's program.
eq(Report.ancestor({ pane("w", 50, "bash") }, caller("zsh:10 codex:45 sh:50 fish:60")).block_id, "w")
-- Shells can repeat on the way up. Any other program can report too.
eq(Report.ancestor({ pane("s", 70, "bash") }, caller("sh:10 sh:65 sh:70")).block_id, "s")
eq(Report.ancestor({ pane("m", 70, "make") }, caller("sh:10 make:70 fish:71")).block_id, "m")
-- A headless or nested agent never speaks for the one that started it.
refused(agents, "zsh:10 claude:15 zsh:16 claude:20 fish:30", "nested")
refused(agents, "sh:10 codex:15 zsh:16 claude:20 fish:30", "nested")
refused({ pane("w", 50, "bash") }, "sh:10 codex:44 sh:45 codex:46 sh:50", "nested")
refused({ pane("n", 70, "node") }, "sh:10 node:65 sh:66 node:70", "nested")
-- At a prompt the command itself is the foreground program.
refused({ pane("p", 9, "rex"), pane("a", 20, "claude") }, "fish:30", "direct")
-- Two panes on the way up, as in a server started inside a pane.
refused({ pane("x", 20, "claude"), pane("y", 30, "fish") }, "zsh:10 claude:20 fish:30", "ambiguous")
-- A shared daemon is under no pane. That is not a refusal, only no answer.
refused(agents, "sh:10 codex:11", nil)

-- A daemon passes on the variables of whoever started it. The nearest
-- agent process says which one is this conversation's.
local function env(values)
  return function(name)
    return values[name]
  end
end
local both = env({ CODEX_THREAD_ID = id, CLAUDE_CODE_SESSION_ID = other })
local conv, name = Report.conversation({}, caller("sh:1 codex:2").chain, both)
eq(conv, tag)
eq(name, "codex")
conv, name = Report.conversation({}, caller("zsh:1 claude:2 codex:3").chain, both)
eq(conv, State.fingerprint(other))
eq(name, "claude")
-- Two candidates and no agent in sight: no guess.
conv, name = Report.conversation({}, caller("sh:1 node:2").chain, both)
eq(conv, nil)
eq(name, nil)
conv, name = Report.conversation({}, {}, env({ CODEX_THREAD_ID = id }))
eq(conv, tag)
eq(name, "codex")
-- Any other tool names its own conversation.
conv, name = Report.conversation({ id = "ticket-1234", agent = "aider" }, caller("zsh:1 claude:2").chain, both)
eq(conv, "04a5d01051c2c5")
eq(name, "aider")
conv, name = Report.conversation({}, {}, env({ WORKTREES_AGENT_ID = "ticket-1234", WORKTREES_AGENT = "aider" }))
eq(conv, "04a5d01051c2c5")
eq(name, "aider")
for _, bad in ipairs({ "short", "has a space in it", string.rep("x", 129), "tab\tinside-it", "escape\27[31m" }) do
  local ok, err = pcall(Report.conversation, { id = bad }, {}, env({}))
  assert(not ok and err.code == Report.exit.invalid, bad)
end
for _, bad in ipairs({ "two words", "-flag", string.rep("a", 33), "x\27[31m" }) do
  local ok, err = pcall(Report.conversation, { agent = bad }, {}, env({}))
  assert(not ok and err.code == Report.exit.invalid, bad)
end

-- Outside every pane, a conversation needs a resume record or a pairing.
-- Each pane's record names one conversation here, or none.
local kept = { resumes = Host.resumes, pairing = State.pairing, report = State.report }
local named, pairing, saved = {}, nil, nil
Host.resumes = function(_, block, _, asked)
  if named[block] ~= nil then
    return named[block] == asked
  end
end
State.pairing = function()
  return pairing
end
State.report = function()
  return saved
end
local function identified(complete)
  local list = { pane("a", 20, "codex"), pane("b", 21, "codex") }
  local hit, why = Report.identify({ instance_id = "i" }, { conv = tag }, list, complete)
  return hit and (hit.block_id .. " " .. hit.method) or why
end
named = { a = tag }
eq(identified(true), "a resume")
-- A session Rex could not read may hold a second match.
eq(identified(false), "incomplete")
named = { a = tag, b = tag }
eq(identified(true), "ambiguous")
named = {}
eq(identified(true), "unpaired")
eq(identified(false), "incomplete")
eq(Report.identify({ instance_id = "i" }, {}, {}, true), nil)
-- A pairing names its pane. It holds while the program says nothing or
-- names the same conversation, and ends when it names another.
pairing, saved = { state = "paired", instance = "i", block = "b" }, { method = "paired", conv = tag }
eq(identified(true), "b paired")
eq(identified(false), "b paired")
named = { b = tag }
eq(identified(true), "b paired")
named = { b = State.fingerprint(other) }
eq(identified(true), "unpaired")
named = { a = tag, b = State.fingerprint(other) }
eq(identified(true), "a resume")
Host.resumes, State.pairing, State.report = kept.resumes, kept.pairing, kept.report

-- The demo agent reports a second checkout. Its pane stays under the first.
local function frame(app, w, h)
  local output = {}
  for _, row in ipairs(View.frame(app, w, h)) do
    local plain = row:string(true)
    eq(Text.width(plain), w)
    output[#output + 1] = plain
  end
  return table.concat(output, "\n")
end
local app = App.new({ demo = true })
local nav = app.nav
local related = nav.index["tree:~/worktrees/clutch.rex/chore/ci-matrix"]
local home = nav.index["tree:~/worktrees/session-names.rex/feat/remote-projects"]
local link = Model.links(related)[1]
local agent = link.target
eq(agent, home.target)
eq(Model.tree(agent), home)
eq(#Model.links(home), 0)
-- No pane, tab, count or default destination comes from a link.
eq(related.panes, 0)
eq(related.running, 0)
eq(related.target, nil)
eq(#related.children, 0)
eq(home.panes, 1)
eq(home.running, 1)
local running, panes = 0, 0
for _, repo in ipairs(nav.repos) do
  running, panes = running + repo.running, panes + repo.panes
end
eq(running, nav.running)
eq(panes, 10)
local stops, block = 0, "outside"
repeat
  local p = nav:waiting_after(block)
  if p and p.block_id ~= "outside" then
    stops, block = stops + 1, p.block_id
  end
until stops >= nav.waiting
eq(stops, 2)
assert(nav.index[link.id] == link and link.kind == "link" and not link.id:find("%z"))

-- Folded, the checkout says an agent works here. Unfolded, it shows the link.
assert(Model.expandable(related) and not nav.open[related.id])
nav:reveal(related)
assert(frame(app, 110, 24):find("↗ 1 agent", 1, true))
assert(frame(app, 110, 24):find("ALSO HERE", 1, true))
nav:fold("right")
nav:select(nav.cursor + 1)
eq(nav:selected(), link)
for _, width in ipairs({ 30, 46, 88, 110 }) do
  local screen = frame(app, width, 20)
  assert(screen:find("↗ codex · session", 1, true), width)
  if width >= 88 then
    assert(screen:find("LINKED AGENT", 1, true))
    assert(screen:find("↗ codex works from session-names.rex", 1, true))
    assert(screen:find("● Working", 1, true))
  elseif width >= 46 then
    assert(screen:find("↗ codex works from session-names.rex", 1, true))
  end
end
app.details = true
assert(frame(app, 46, 20):find("LINKED AGENT", 1, true))
app.details = false
-- Search finds the link by the agent or by where it works from.
nav:search("remote-projects")
local hits = 0
for _, row in ipairs(nav.rows) do
  hits = hits + (row == link and 1 or 0)
end
eq(hits, 1)
nav:search("")
nav:reveal(link)
-- Left folds back to the checkout. The link itself never unfolds.
nav:fold("left")
eq(nav:selected(), related)
nav:fold("right")
eq(nav:selected(), link)
nav:fold("right")
eq(nav:selected(), link)

-- Enter follows the link. t keeps its meaning for the checkout shown.
app:handle("enter")
assert(app.message:find("feat/remote-projects  /  Agent  /  Codex", 1, true), app.message)
eq(nav.current, agent)
nav:reveal(link)
app:handle("text", "t")
assert(app.message:find("chore/ci-matrix  /  fish", 1, true), app.message)
eq(Model.tree(nav.current), related)
eq(related.panes, 1)
eq(#Model.links(related), 1)

-- The pane's own row marks the report and counts its other checkouts.
nav:reveal(agent.parent)
local screen = frame(app, 110, 24)
assert(screen:find("↗ Agent +1", 1, true), screen)
assert(screen:find("↗ Reported by codex 4m ago · Terminal ~/src/", 1, true), screen)
assert(screen:find("Also in clutch.rex / chore/ci-matrix", 1, true), screen)
print("PASS  Process-tree identity, conversation tags, and links that add no pane, count or stop")
