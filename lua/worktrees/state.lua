-- Tree bookmarks, pane assignments and optional Done receipts live on disk.
-- Return destinations belong to the initiating client and stay in memory.
local Text = require("worktrees.text")
local M = {}
local limit = 128 * 1024
local function directory()
  local base = os.getenv("XDG_STATE_HOME")
  if not base or base == "" then
    local home = os.getenv("HOME")
    if not home or home == "" then
      return
    end
    base = home .. "/.local/state"
  end
  if base:sub(1, 1) ~= "/" then
    return
  end
  return base .. "/rex/worktrees.rex"
end

local function paths(opts)
  local dir = directory()
  if not dir or opts.remember == false or opts.demo then
    return
  end
  -- Separate the phone's narrow tree from the desktop one. Never make a
  -- filename from a server label or an arbitrary client identifier.
  local profile = "terminal"
  if opts.client then
    local info = rex.call("client.inspect", { client_id = opts.client })
    local c = info and info.client
    if c and c.client_id == opts.client and c.info and c.info.kind == "app" then
      local platform = c.info.platform
      if platform == "macos" or platform == "ios" or platform == "linux" or platform == "windows" then
        profile = platform
      end
    end
  end
  return dir, dir .. "/tree-" .. profile .. ".json"
end

local function load(path)
  if not path then
    return
  end
  local handle = io.open(path, "rb")
  if not handle then
    return
  end
  local bytes = handle:read(limit + 1)
  handle:close()
  if not bytes or #bytes > limit then
    return
  end
  return rex.json.decode(bytes)
end

local function save(dir, path, data)
  local bytes = assert(rex.json.encode(data))
  if #bytes > limit then
    return
  end
  local made = rex.exec({ "/bin/mkdir", "-p", "-m", "700", dir }, { timeout = 1 })
  if not made or not made.ok then
    return
  end
  local tmp = rex.exec({ "/usr/bin/mktemp", dir .. "/.view.XXXXXXXX" }, { timeout = 1 })
  if not tmp or not tmp.ok then
    return
  end
  local name = tmp.stdout:gsub("\n$", "")
  if name:sub(1, #dir + 7) ~= dir .. "/.view." or not name:sub(#dir + 8):match("^%w+$") then
    return
  end
  local handle = io.open(name, "wb")
  if handle then
    local ok = handle:write(bytes)
    if handle:close() and ok and os.rename(name, path) then
      return true
    end
  end
  os.remove(name)
end

-- Different clients can update different panes without losing each other's changes.
local function pane_file(kind, block)
  local id = type(block) == "string" and block:match("^block:([%x%-]+)$")
  local dir = directory()
  if id and #id == 36 and dir then
    return dir, dir .. "/" .. kind .. "-" .. id .. ".json"
  end
end

-- A foreground agent can work outside the directory it started in. Never
-- transfer its assignment to a shell, another agent or a restarted server.
function M.assignment(instance, block, fg)
  if not instance or not fg or not fg.pid or not fg.name then
    return
  end
  local _, path = pane_file("assignment", block)
  local ok, saved = pcall(load, path)
  if
    ok
    and type(saved) == "table"
    and saved.instance == instance
    and saved.pid == fg.pid
    and saved.program == fg.name
    and type(saved.repo) == "string"
    and type(saved.path) == "string"
    and saved.path:sub(1, 1) == "/"
    and Text.clean(saved.path) == saved.path
  then
    return { path = saved.path, repo = saved.repo, pid = saved.pid, program = saved.program }
  end
end

function M.assign(instance, block, fg, tree)
  local dir, path = pane_file("assignment", block)
  assert(dir and instance and fg and fg.pid and fg.pid > 0 and fg.name, "Cannot identify the foreground program.")
  if not tree then
    if M.assignment(instance, block, fg) then
      assert(os.remove(path), "Could not remove the pane assignment.")
    end
    return
  end
  local ok, saved = pcall(save, dir, path, {
    instance = instance,
    pid = fg.pid,
    program = fg.name,
    path = tree.path,
    repo = tree.parent.id,
  })
  assert(ok and saved, "Could not save the pane assignment.")
end

-- Rex reports when a task changed, not whether a client read it. Track the
-- exact set of server timestamps. Clearing a child report is not a new Done.
function M.pending(block, records)
  local stamps, by_stamp = {}, {}
  for _, record in ipairs(records) do
    local stamp = record.updated_at
    if
      record.state == "done"
      and type(stamp) == "string"
      and #stamp <= 48
      and stamp:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d[%d:.+Z%-]+$")
      and not by_stamp[stamp]
    then
      by_stamp[stamp] = record
      stamps[#stamps + 1] = stamp
    end
  end
  if #stamps == 0 then
    return
  end
  local _, path = pane_file("done", block)
  local ok, saved = pcall(load, path)
  local reviewed = {}
  if ok and type(saved) == "table" and type(saved.timestamps) == "string" then
    for stamp in saved.timestamps:gmatch("%S+") do
      reviewed[stamp] = true
    end
  end
  for _, stamp in ipairs(stamps) do
    if not reviewed[stamp] then
      table.sort(stamps)
      return table.concat(stamps, " "), by_stamp[stamp]
    end
  end
end

function M.review(p)
  local dir, path = pane_file("done", p.block_id)
  if dir and p.completion then
    local ok, saved = pcall(save, dir, path, { timestamps = p.completion })
    if ok and saved then
      return true
    end
  end
  local message = "Could not save the review. This result may appear again."
  rex.log("warn", message)
  return nil, message
end

function M.start(opts, nav)
  local dir, path = paths(opts)
  if not dir then
    return
  end
  local ok, bookmark = pcall(load, path)
  if ok and bookmark then
    nav:restore(bookmark)
  end
  return function(final)
    local saved, success = pcall(save, dir, path, final:bookmark())
    if not saved or not success then
      rex.log("warn", "Worktrees could not save the tree view.")
    end
  end
end
return M
