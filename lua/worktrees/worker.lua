-- Keep session.attach_all off the app's event stream. The worker receives
-- options via stdin, and only the caller can ask the app to select a session.
local Host = require("worktrees.host")
local Text = require("worktrees.text")
local M = {}

function M.run(task, opts)
  if task == "scan" then
    return Host.snapshot(opts)
  end
  if task == "refocus" then
    rex.sleep(0.25)
    return Host.recover_browser(opts)
  end
  opts.palette = true
  if task == "open" then
    return Host.open(opts, opts.selected, false)
  end
  if task == "next" or task == "done" then
    opts.completions = task == "done"
    local nav = Host.scan(opts)
    local target, reason
    if task == "done" then
      target = nav:completed_after(opts.origin)
      reason = nav.completed > 0 and "Already at the only new completion" or "No new completions"
    else
      target = nav:waiting_after(opts.origin)
      reason = nav.waiting > 0 and "Already at the only waiting pane" or "No other panes need attention"
    end
    if not target then
      if nav.incomplete then
        return nil, "Some sessions could not be read. Try again."
      end
      return { moved = false, reason = reason }
    end
    return Host.visit(opts, target, task)
  end
  if task == "return" then
    return Host.visit(opts, opts.dest, task)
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
    agents = opts.agents,
    completions = opts.completions,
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

-- Dismissing the palette or selecting the tab can restore the original
-- pane after the action returns. Schedule one guarded check, never a loop.
function M.after_open(opts, target, revision, created)
  local cmd, options = request("refocus", {
    bin = opts.bin,
    socket = opts.socket,
    root = opts.root,
    instance = opts.instance,
    session_id = opts.session_id,
    window_id = opts.window_id,
    client = opts.client,
    origin = opts.origin,
    viewer = target.block_id,
    dest = { layer_id = target.layer_id, revision = revision, created = created, expires = os.time() + 1 },
  })
  options.detach, options.timeout = true, nil
  options.stdout, options.stderr = false, false
  local job, why = rex.exec.start(cmd, options)
  if not job then
    rex.log("warn", "Could not check Worktrees focus: " .. tostring(why))
  end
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
