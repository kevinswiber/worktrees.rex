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
assert(#called == 0 and action)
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
  local moved, reason = Host.visit(opts, selected_codex, true)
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
