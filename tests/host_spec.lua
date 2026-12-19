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
_G.rex = {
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
