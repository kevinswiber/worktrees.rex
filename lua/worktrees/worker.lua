-- Keep session.attach_all off the app's event stream. The worker receives
-- options via stdin, and only the caller can ask the app to select a session.
local Host = require("worktrees.host")
local Text = require("worktrees.text")
local M = {}

function M.run(task, opts)
  if task == "scan" then
    return Host.snapshot(opts)
  end
  opts.palette = true
  if task == "open" then
    return Host.open(opts, opts.selected, false)
  end
  if task == "next" then
    local nav = Host.scan(opts)
    local target = nav:waiting_after(opts.origin)
    if not target then
      if nav.incomplete then
        return nil, "Some sessions could not be read. Try again."
      end
      return {
        moved = false,
        reason = nav.waiting > 0 and "Already at the only waiting pane" or "No other panes need attention",
      }
    end
    return Host.visit(opts, target, true)
  end
  if task == "return" then
    return Host.visit(opts, opts.dest, false)
  end
  return nil, "Unknown worktrees request"
end

local function request(task, opts)
  local o = {
    instance = opts.instance,
    session_id = opts.session_id,
    origin = opts.origin,
    viewer = opts.viewer,
    window_id = opts.window_id,
    client = opts.client,
    discover = opts.discover,
    picker = opts.picker,
    repos = opts.repos,
    dirs = opts.dirs,
    selected = opts.selected,
    dest = opts.dest,
  }
  if task == "open" then
    o.split, o.windows = opts.split, opts.windows
  end
  local cmd = {
    opts.bin,
    "--autostart=false",
    "-S",
    opts.socket,
    "do",
    "-s",
    opts.session_id,
    "-b",
    opts.viewer or opts.origin,
    opts.root .. "/bin/worker.lua",
    "--args",
    "-",
  }
  local input = assert(rex.json.encode({ task = task, opts = o }))
  return cmd,
    { stdin = input, text = false, timeout = 9, env = { REX_CLIENT = false, REX_SESSION = false, REX_BLOCK = false } }
end

local function decode(r, reason)
  if not r or not r.ok then
    local why = reason or (r and r.stderr)
    return nil, Text.clean(why and why ~= "" and why or "Rex stopped responding. Check your tabs before retrying.")
  end
  local answer = rex.json.decode(r.stdout)
  if type(answer) ~= "table" then
    return nil, "No response from Rex. Check your tabs before retrying."
  end
  return answer.result, answer.error
end

function M.call(task, opts)
  local r, why = decode(rex.exec(request(task, opts)))
  if not r then
    error(Text.clean(why or "Worktrees request failed"), 0)
  end
  return r
end

function M.poll(opts)
  local job, why = rex.exec.start(request("scan", opts))
  if not job then
    return nil, why
  end
  return function(cancel)
    if job:running() then
      if cancel then
        job:kill()
      end
      return
    end
    return decode(job:wait())
  end
end
return M
