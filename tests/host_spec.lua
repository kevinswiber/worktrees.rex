-- Standalone Lua only. No live Rex server or Git operation.
assert(rex == nil, "Run with a standalone Lua interpreter")
package.path = "./lua/?.lua;./lua/?/init.lua;" .. package.path
local Model = require("worktrees.model")
local Git = require("worktrees.git")
local Host = require("worktrees.host")
local actions = {}
local probes = 0
package.loaded["clutch.core.process"] = {
  find_rex_cli = function()
    probes = probes + 1
    return "/Rex Server.app/rex"
  end,
}
local Worker = require("worktrees.worker")
-- Exercise the actual worker dispatch without a child process.
function Worker.call(task, request)
  assert(request.bin == "/Rex Server.app/rex")
  local value, err = Worker.run(task, request)
  assert(value, err)
  return value
end
local pane = "com.superlogical.terminal"
local opts = { session_id = "start", origin = "mine", client = "app1", viewer = "viewer" }
local app = { client_id = "app1", info = { kind = "app" }, connection_state = "connected" }
local function block(id, server, host)
  return { block_id = id, creator_name = pane, host_id = server or "local", host = host }
end
local viewer = block("viewer")
viewer.owner = "app1"
local current = {
  window_id = "first",
  focused_block_id = "viewer",
  layers = {
    {
      blocks = {
        block("mine"),
        viewer,
        block("elsewhere", "foreign"),
        block("ssh", "local", "host:remote"),
        block("private"),
      },
    },
  },
}
local other =
  { window_id = "second", focused_block_id = "agent", label = "Review", layers = { { blocks = { block("agent") } } } }
local views = {
  start = { active_window_id = "first", windows = { current } },
  rest = {
    active_window_id = "second",
    windows = { other },
  },
}
local dirs = { mine = "/project/a", private = "/different", agent = "/linked/sub" }
local seen, called, focus, perform, queued = {}, {}, {}, {}, {}
local fail_perform, missing
local function call(name, args)
  called[#called + 1] = name
  if name == "server.status" then
    return {
      instance_id = "stable",
      host_id = "local",
      listeners = { { primary = true, transport = "unix", endpoint = "unix:///tmp/sample" } },
    }
  elseif name == "session.attach_all" then
    assert(args.event_scope == "session")
    return { sessions = { { session_id = "start", label = "A" }, { session_id = "rest", label = "B" } } }
  elseif name == "session.view" then
    if missing == args.session_id then
      return nil, "inaccessible"
    end
    return views[args.session_id]
  elseif name == pane .. ".process" then
    assert(dirs[args.block_id], "queried a remote block or the viewer")
    return { foreground = { name = "bash", cwd = dirs[args.block_id] } }
  elseif name == pane .. ".program_status" then
    if args.block_id == "agent" then
      return { records = { { state = "blocked", msg = "Question" }, { state = "working" } } }
    end
    return {}
  elseif name == "client.inspect" then
    assert(args.client_id == "app1")
    return { client = app, actions = { { kind = "client", name = "session.select" } } }
  elseif name == "client.perform" then
    assert(args.client_id == "app1" and args.block_id == "viewer" and args.session_id == "start")
    assert(args.action == "session.select" and args.args.session_id == "rest" and args.args.window_id == "second")
    perform[#perform + 1] = args
    if fail_perform then
      return nil, "Remote Control is disabled"
    end
    return { performed_by = "app1" }
  elseif name == "session.focus_block" then
    focus[#focus + 1] = args
    return {}
  end
  error("Unexpected call to " .. name)
end
local during_pick
local runtime = {
  call = call,
  action = function(def)
    actions[def.name] = def.run
  end,
  client = {
    queue = function(label, args)
      assert(label == "session.select")
      queued[#queued + 1] = args
    end,
  },
  ui = {
    pick = function(picker)
      if during_pick then
        during_pick()
      end
      assert(picker.items[1].title == "project  /  main")
      assert(picker.items[2].detail == "B · Needs input")
      return picker.items[2].id
    end,
  },
}
_G.rex = runtime
function Git.root(dir)
  seen[dir] = true
  if dir == "/project/a" then
    return "/project"
  end
  if dir == "/linked/sub" then
    return "/linked"
  end
end
function Git.list(path)
  assert(path == "/project" or path == "/linked")
  return Git.parse(
    "worktree /project\0HEAD aaaa\0branch refs/heads/main\0\0worktree /linked\0HEAD bbbb\0branch refs/heads/feat/b\0\0"
  )
end
function Git.verify()
  return true
end
require("worktrees").setup({ discover = false, root = "/mock" })
local action = actions.worktrees_jump
assert(#called == 0 and action and not actions.worktrees_done)
local remote_ok = pcall(action, { server = "remote", block_id = "mine", session_id = "start" })
assert(not remote_ok and #called == 0 and probes == 0)
local nav = Host.scan(opts)
assert(seen["/different"] and nav.waiting == 1 and #nav.repos == 1)
-- A nonblocking question keeps Codex's OSC 7501 report at "working".
-- Only read the title of the Codex process responsible for that report.
do
  local proc = { name = "codex", pid = 123, cwd = dirs.agent }
  local owner = { name = "codex", pid = 123 }
  local working = { state = "working", effective_app = "codex", owner = owner }
  local status = { records = { working } }
  local title = { owner = owner }
  local reads = 0
  runtime.call = function(method, args)
    if args.block_id == "agent" then
      if method == pane .. ".process" then
        return { foreground = proc }
      elseif method == pane .. ".program_status" then
        return status
      elseif method == pane .. ".title" then
        reads = reads + 1
        return title
      end
    end
    return call(method, args)
  end
  local function scan()
    return Host.scan(opts)
  end
  for _, text in ipairs({
    "[ ! ] Action Required | private",
    "[ . ] Action Required",
    "● [ . ] Action Required | repo",
  }) do
    title.title = text
    local live = scan()
    assert(live.waiting == 1 and live.running == 1)
    local p = assert(live:waiting_after("mine"))
    assert(p.block_id == "agent" and p.state == "working" and not p.detail and not p.owner)
    assert(Model.status(p) == "Working · Needs input")
  end
  local selected_codex = scan():waiting_after("mine")
  for _, text in ipairs({ "", "Ask", "work [ ! ] Action Required", "[ ! ] Action Required later", "[ ! ]" }) do
    title.title = text
    assert(scan().waiting == 0)
  end
  local moved, reason = Host.visit(opts, selected_codex, "next")
  assert(not moved and reason:find("no longer waiting", 1, true) and #focus == 0)
  title.title = "[ ! ] Action Required | repo"
  for _, stale in ipairs({ {}, { pid = 122, name = "codex" }, { pid = 123, name = "fish" } }) do
    title.owner = stale
    assert(scan().waiting == 0)
  end
  title.owner = owner
  local valid = title
  title = nil
  assert(scan().waiting == 0)
  title = valid
  reads = 0
  working.owner = nil
  assert(scan().waiting == 0)
  working.owner = owner
  proc.pid = 124
  assert(scan().waiting == 0)
  proc.pid = 123
  working.effective_app = "other"
  assert(scan().waiting == 0)
  working.effective_app = "codex"
  working.state = "done"
  assert(scan().waiting == 0)
  working.state = "working"
  status.records[2] = { state = "blocked", kind = "question" }
  local explicit = scan()
  assert(explicit.waiting == 1 and explicit:waiting_after("mine").detail == "question")
  status.records[2] = nil
  opts.picker = true
  assert(scan().waiting == 0)
  opts.picker = nil
  assert(reads == 0)
  runtime.call = call
end
print("PASS  Codex title ownership, both blink phases, stale question and explicit status precedence")
-- Rex names Claude Code by its file, a version number. An unnamed tab is
-- called by what its program was started as, then by the title it set.
do
  local proc = { name = "2.1.353", argv0 = "claude", pid = 77, cwd = dirs.agent }
  local owner = { name = "2.1.353", pid = 77 }
  local title = { title = "Fix the parser", owner = owner }
  local reads = 0
  runtime.call = function(method, args)
    if args.block_id == "agent" then
      if method == pane .. ".process" then
        return { foreground = proc }
      elseif method == pane .. ".title" then
        reads = reads + 1
        return title
      end
    end
    return call(method, args)
  end
  local function agent()
    return assert(Host.scan(opts):waiting_after("mine"))
  end
  -- A tab the user named keeps its name, and nothing reads the title.
  local named = agent()
  assert(named.name == "claude" and named.window == "Review" and not named.title and reads == 0)
  other.label = "Window 9ac51d00"
  local p = agent()
  assert(p.name == "claude" and p.window == "Fix the parser" and p.title == "Fix the parser" and reads == 1)
  -- The picker reads it too. It is a name, not an activity check.
  opts.picker = true
  assert(Host.scan(opts).index["pane:agent"].window == "Fix the parser")
  opts.picker = nil
  -- An animated mark in front would change with every refresh.
  for text, shown in pairs({
    ["⠴ Create perf worktree | hubble.rex"] = "Create perf worktree | hubble.rex",
    ["✳ Review"] = "Review",
    ["● [ ! ] Action Required | repo"] = "Action Required | repo",
    ["[ . ] Action Required"] = "Action Required",
    -- Text.clean replaces a control character. The escape cannot run.
    ["  padded \27[31m "] = "padded \239\191\189[31m",
    ["é first"] = "é first",
    ["工作树"] = "工作树",
  }) do
    title.title = text
    local live = agent()
    assert(live.window == shown and live.title == shown, text .. " -> " .. tostring(live.window))
  end
  -- Nothing usable: the program's name stands in.
  for _, text in ipairs({ "", "   ", "⠴ ", 7 }) do
    title.title = text
    local live = agent()
    assert(live.window == "claude" and not live.title, tostring(text))
  end
  title.title = "Fix the parser"
  for _, stale in ipairs({ false, {}, { pid = 78, name = "2.1.353" }, { pid = 77, name = "fish" } }) do
    title.owner = stale or nil
    local live = agent()
    assert(live.window == "claude" and not live.title)
  end
  title.owner = owner
  local whole = title
  title = nil
  assert(agent().window == "claude")
  title = whole
  -- A shell's title is its directory. Never ask for it.
  reads = 0
  for argv0, name in pairs({ ["-zsh"] = "zsh", ["/opt/homebrew/bin/fish"] = "fish", bash = "bash" }) do
    proc.name, proc.argv0, owner.name = name, argv0, name
    local live = agent()
    assert(live.name == name and live.window == name and not live.title, argv0)
  end
  assert(reads == 0)
  -- A script outranks the interpreter. Without a PID nothing owns a title.
  proc.name, proc.argv0, proc.script, owner.name = "node", "node", "/opt/tools/serve.js", "node"
  assert(agent().name == "serve.js" and agent().window == "Fix the parser")
  proc.pid = nil
  assert(agent().window == "serve.js" and reads == 2)
  other.label = "Review"
  runtime.call = call
end
print("PASS  program names from argv0, own titles for unnamed tabs, animated marks, stale owners and shells")
-- A new task can finish in the same block between a scan and any action.
do
  local working = { state = "done" }
  local status = { records = { working } }
  local function scan()
    return Host.scan(opts)
  end
  runtime.call = function(method, args)
    if method == pane .. ".program_status" and args.block_id == "agent" then
      return status
    end
    return call(method, args)
  end
  opts.completions = true
  assert(scan().completed == 0) -- No server timestamp.
  working.updated_at = "2026-12-18T03:04:05Z"
  local done = scan()
  assert(done.completed == 1 and not done:waiting_after("mine"))
  local finished = assert(done:completed_after("mine"))
  assert(finished.completion == working.updated_at and not done:completed_after("agent"))
  status.records[2] = { state = "done", updated_at = "2026-12-18T03:04:06Z" }
  assert(scan().completed == 1)
  local dismissed, changed = Host.review(opts, finished)
  assert(not dismissed and changed:find("Completion changed", 1, true))
  local opened, stale = Host.open(opts, finished)
  assert(not opened and stale:find("Completion changed", 1, true))
  local visited, retry = Host.visit(opts, finished, "done")
  assert(not visited and retry:find("Completion changed", 1, true) and #focus == 0 and #perform == 0)
  working.state = "working"
  assert(scan().completed == 0)
  working.state = "error"
  assert(scan().waiting == 1 and scan().completed == 0)
  working.state = "done"
  opts.completions = nil
  assert(scan().completed == 0)
  runtime.call = call
end
print("PASS  Opt-in Done, per-pane counts, status priority and stale dismissal, open and jump")
-- Rex keeps its own unread mark. Dismissing asks the app to drop it, and a
-- pane the user runs an action from counts as read here.
do
  local State = require("worktrees.state")
  local original, saved, broken = State.review, {}, false
  State.review = function(p)
    if broken then
      return nil, "Could not save the review."
    end
    saved[#saved + 1] = p.block_id .. " " .. p.completion
    return true
  end
  local stamp = "2026-12-18T03:04:05Z"
  local records = { { state = "done", updated_at = stamp } }
  local told, answer = {}, { performed_by = "app1" }
  runtime.call = function(method, args)
    if method == pane .. ".program_status" and args.block_id == "agent" then
      return { records = records }
    elseif method == "client.perform" then
      told[#told + 1] = args
      return answer
    end
    return call(method, args)
  end
  opts.completions = true
  local finished = assert(Host.scan(opts):completed_after("mine"))
  -- A terminal client or a script has no mark to drop.
  local ok, why, read = Host.review(opts, finished)
  assert(ok and not why and read == false and #told == 0 and saved[1] == "agent " .. stamp)
  opts.app = true
  ok, why, read = Host.review(opts, finished)
  assert(ok and not why and read == true and #told == 1 and #saved == 2)
  local sent = told[1]
  assert(sent.client_id == "app1" and sent.session_id == "rest" and sent.block_id == "agent")
  assert(sent.action == "client.tab.unread" and sent.timeout_ms == 1800)
  assert(sent.args.block_id == "agent" and sent.args.window_id == "second" and sent.args.unread == false)
  -- Another client's answer, a refusal and an older app leave the review standing.
  answer = { performed_by = "app2" }
  ok, why, read = Host.review(opts, finished)
  assert(ok and not why and read == false and #told == 2)
  answer = nil
  ok, why, read = Host.review(opts, finished)
  assert(ok and not why and read == false and #told == 3 and #saved == 4)
  -- A review that was not saved leaves Rex alone.
  broken = true
  ok, why, read = Host.review(opts, finished)
  assert(not ok and why:find("Could not save", 1, true) and read == nil and #told == 3)
  broken = false
  opts.app = nil

  -- A visit from the pane itself. Nothing is pending in a pane without Done.
  saved = {}
  assert(Host.seen("rest", "agent") == true and saved[1] == "agent " .. stamp)
  assert(Host.seen("start", "mine") == false and #saved == 1)
  records[1].state = "working"
  assert(Host.seen("rest", "agent") == false and #saved == 1)
  records[1].state = "done"
  assert(#told == 3)
  opts.completions = nil
  State.review = original
  runtime.call = call
end
print("PASS  Dismissal marks the pane read in the app that asked, and a visit from the pane reviews it")
-- The app may be showing a different tab from the server's active window.
-- Selecting a tab can restore its last split, so select before focusing.
do
  local shown, requested, focused = "first", 0, 0
  local refuse, moved, drift, replace_agent = false, false, false, false
  local State = require("worktrees.state")
  local original, assigned = State.assignment, nil
  State.assignment = function(_, id)
    if id == "task" then
      return assigned
    end
  end
  local browser =
    { session_id = "start", window_id = "first", origin = "mine", client = "app1", viewer = "viewer", app = true }
  local tab = {
    window_id = "background",
    focused_block_id = "editor",
    layers = { { blocks = { block("editor"), block("task") } } },
  }
  dirs.editor, dirs.task = "/linked/sub", "/linked/sub"
  views.start.windows[2] = tab
  runtime.call = function(method, args)
    if method == "client.perform" then
      requested = requested + 1
      assert(args.client_id == "app1" and args.action == "session.select" and args.block_id == "viewer")
      assert(args.args.session_id == "start" and args.args.window_id == "background")
      if refuse then
        return nil, "Remote Control is disabled"
      end
      shown, tab.focused_block_id = "background", "editor"
      if replace_agent then
        assigned = nil
      end
      if moved then
        table.remove(tab.layers[1].blocks)
      end
      return { performed_by = "app1" }
    elseif method == "session.focus_block" then
      focused = focused + 1
      assert(args.block_id == "task" and args.session_id == "start")
      views.start.active_window_id = "background"
      if not drift then
        tab.focused_block_id = "task"
      end
      return {}
    end
    return call(method, args)
  end
  local function choose()
    local target = assert(Host.scan(browser).index["pane:task"])
    return Host.open(browser, target)
  end
  local result = assert(choose())
  assert(
    result.block_id == "task" and shown == "background" and tab.focused_block_id == "task",
    "server moved, app still showing the previous tab"
  )
  assert(requested == 1 and focused == 1)
  shown, views.start.active_window_id = "first", "first"
  refuse = true
  local failed, reason = choose()
  assert(not failed and reason:find("Remote Control", 1, true))
  assert(shown == "first" and views.start.active_window_id == "first" and focused == 1)
  refuse, drift = false, true
  assert(not choose(), "do not close on an unconfirmed focus")
  views.start.active_window_id, drift = "first", false
  assigned = { path = "/linked", repo = "repo:/project", pid = 101, program = "agent" }
  local old = Host.scan(browser).index["pane:task"]
  assigned = { path = "/linked", repo = "repo:/project", pid = 102, program = "agent" }
  assert(not Host.open(browser, old) and requested == 3, "the same block now runs a different agent")
  replace_agent = true
  assert(not choose() and focused == 2, "the agent exited while the app was answering")
  State.assignment = original
  moved = true
  assert(not choose() and focused == 2, "a moved pane is never a new destination")
  views.start.windows[2] = nil
  dirs.editor, dirs.task = nil, nil
  runtime.call = call
end
print("PASS  Same-session tab selection, remembered split, refusal, focus readback and moved target")
opts.discover = false
seen = {}
nav = Host.scan(opts)
assert(not seen["/different"] and seen["/linked/sub"])
local selected = nav.index["tree:/linked"]
assert(selected.target.block_id == "agent" and Model.tree(selected.target) == selected)
local result = assert(Host.open(opts, selected))
assert(result.session_id == "rest" and #perform == 1 and #focus == 1 and focus[1].block_id == "agent")
fail_perform = true
local ok, why = Host.open(opts, selected)
assert(not ok and why:find("Remote Control", 1, true) and #perform == 2 and #focus == 1)
-- An owner or a label never substitutes for the app which initiated the action.
app.client_id = "someone-else"
assert(not pcall(Host.open, opts, selected))
app.client_id = "app1"
viewer.owner = "someone-else"
assert(not pcall(Host.open, opts, selected))
viewer.owner = "app1"
opts.window_id = "moved"
assert(not pcall(Host.open, opts, selected))
opts.window_id = "first"
opts.instance = "old"
assert(not pcall(Host.open, opts, selected))
opts.instance = "stable"
current.focused_block_id = "mine"
assert(not pcall(Host.open, opts, selected))
current.focused_block_id = "viewer"
assert(#perform == 2 and #focus == 1)
dirs.agent = "/project/a"
ok, why = Host.open(opts, selected)
assert(not ok and why:find("moved", 1, true))
dirs.agent = "/linked/sub"
other.window_id = "different"
ok, why = Host.open(opts, selected)
assert(not ok and why:find("moved", 1, true))
other.window_id = "second"
missing = "rest"
local incomplete = Host.scan(opts)
assert(incomplete.incomplete)
ok, why = Host.open(opts, incomplete.index["tree:/linked"], true)
assert(not ok and why:find("Incomplete", 1, true))
assert(#perform == 2 and #focus == 1)
missing = nil
-- The native picker queues the app switch on the caller, no client.perform.
current.focused_block_id = "mine"
table.remove(current.layers[1].blocks, 2)
local moved = action({ session_id = "start", block_id = "mine", client_id = "app1" }, {})
assert(moved.block_id == "agent" and #queued == 1 and queued[1].session_id == "rest" and #perform == 2 and probes == 1)
-- Another client changed the active split while the picker was open.
during_pick = function()
  current.focused_block_id = "private"
end
local focused = #focus
assert(not pcall(action, { session_id = "start", block_id = "mine", client_id = "app1" }, {}))
assert(#focus == focused and #queued == 1)
during_pick = nil
current.focused_block_id = "mine"
local function shortcut(name, client, sid, bid)
  return actions["worktrees_" .. name]({ session_id = sid, block_id = bid, client_id = client, origin = "key" }, {})
end
local there = shortcut("next", "app1", "start", "mine")
assert(there.moved and there.block_id == "agent" and #perform == 2 and #queued == 2)
local consumed = shortcut("return", "app2", "rest", "agent")
assert(not consumed.moved and #queued == 2)
assert(not shortcut("next", "app1", "rest", "agent").moved)
local back = shortcut("return", "app1", "rest", "agent")
assert(back.moved and back.block_id == "mine" and #queued == 3)
assert(not shortcut("return", "app1", "rest", "agent").moved)
assert(shortcut("next", "app1", "start", "mine").moved)
assert(not shortcut("return", "app1", "start", "mine").moved)
assert(not shortcut("return", "app1", "rest", "agent").moved)
assert(shortcut("next", "app1", "start", "mine").moved)
local before = #focus
current.window_id = "renamed"
assert(not pcall(shortcut, "return", "app1", "rest", "agent"))
assert(#focus == before and #perform == 2)
print("PASS  Host isolation, filtered discovery, stale panes, client-specific next, return and picker routing")

-- Simulate a closing palette. Drawing is allowed but selecting a destination
-- still requires focus. The delayed check must respect newer user decisions.
current.focused_block_id = "mine"
current.layers[2] = { kind = "floating", layer_id = "float", blocks = { viewer } }
views.start.revision = 11
opts.window_id = current.window_id
opts.dest = { layer_id = "float", revision = 10 }
Host.check_viewer(opts)
assert(not pcall(Host.check_source, opts))
opts.dest.expires = os.time() + 2
Host.recover_browser(opts) -- another tab is active
views.start.active_window_id = current.window_id
opts.dest.expires = os.time() - 1
Host.recover_browser(opts) -- expired
opts.dest.expires = os.time() + 2
views.start.revision = 13
Host.recover_browser(opts) -- visited another pane and then came back
views.start.revision = 11
viewer.owner = "app2"
assert(not pcall(Host.check_viewer, opts))
assert(not pcall(Host.recover_browser, opts))
viewer.owner = "app1"
opts.instance = "another server"
assert(not pcall(Host.recover_browser, opts))
opts.instance = "stable"
assert(#focus == before)
Host.recover_browser(opts)
assert(#focus == before + 1 and focus[#focus].block_id == "viewer")
print("PASS  Browser can draw before focus, with stale, expired and foreign focus checks refused")

-- A person who runs an action from a pane is looking at it. Count that pane
-- as read first, and never let a failed receipt stop the action.
do
  local original, visits = Host.seen, {}
  Host.seen = function(sid, bid)
    visits[#visits + 1] = sid .. " " .. bid
    error("The receipt could not be saved")
  end
  local function run(origin, server)
    local ctx = { session_id = "start", block_id = "mine", client_id = "app9", origin = origin, server = server }
    return pcall(actions.worktrees_return, ctx, {})
  end
  local function nowhere(origin)
    local ran, stayed = run(origin)
    return ran and stayed.moved == false and stayed.reason == "No return point for this pane"
  end
  -- Completions are off in the setup above.
  assert(nowhere("key") and #visits == 0)
  require("worktrees").setup({ discover = false, root = "/mock", completions = true })
  assert(nowhere("key") and #visits == 1 and visits[1] == "start mine")
  assert(nowhere("palette") and #visits == 2)
  -- A script or the CLI can name a pane nobody is looking at.
  assert(nowhere("api") and nowhere("cli") and nowhere(nil) and #visits == 2)
  assert(not run("key", "remote") and #visits == 2)
  Host.seen = original
end
print("PASS  A key or palette action reviews the pane it was run from. Scripts and remote servers do not")
