-- Only disclosure and selection live on disk. Return destinations are held
-- by the configuration action and die with the initiating connection.
local M = {}
local limit = 128 * 1024
local function paths(opts)
  if opts.remember == false or opts.demo then
    return
  end
  local base = os.getenv("XDG_STATE_HOME")
  if not base or base == "" then
    base = assert(os.getenv("HOME")) .. "/.local/state"
  end
  if base:sub(1, 1) ~= "/" then
    return
  end
  local dir = base .. "/rex/worktrees.rex"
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

local function save(dir, path, nav)
  local bytes = assert(rex.json.encode(nav:bookmark()))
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
    local saved, success = pcall(save, dir, path, final)
    if not saved or not success then
      rex.log("warn", "Worktrees could not save the tree view.")
    end
  end
end
return M
