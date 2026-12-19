local Text = require("worktrees.text")
local M = {}

-- Work on the checkout named by cwd even if the launcher ran inside a Git hook.
local env = {
  GIT_DIR = false,
  GIT_WORK_TREE = false,
  GIT_INDEX_FILE = false,
  GIT_COMMON_DIR = false,
  GIT_OBJECT_DIRECTORY = false,
  GIT_ALTERNATE_OBJECT_DIRECTORIES = false,
  GIT_NAMESPACE = false,
  GIT_OPTIONAL_LOCKS = "0",
  GIT_TERMINAL_PROMPT = "0",
  GIT_NO_LAZY_FETCH = "1",
  LC_ALL = "C",
}
local function command(args)
  local null = package.config:sub(1, 1) == "\\" and "NUL" or "/dev/null"
  local argv = {
    "git",
    "--no-pager",
    "-c",
    "core.hooksPath=" .. null,
    "-c",
    "core.fsmonitor=false",
    "-c",
    "protocol.ext.allow=never",
    "-c",
    "core.autocrlf=false",
  }
  for _, a in ipairs(args) do
    argv[#argv + 1] = a
  end
  return argv
end

local function read(dir, args, stdin)
  local r, err = rex.exec(command(args), { cwd = dir, env = env, text = false, timeout = 3, stdin = stdin })
  if not r then
    return nil, err
  end
  if not r.ok then
    return nil, r.timed_out and "Git timed out" or (r.stderr or "Git failed"):gsub("%s+$", ""), r.code
  end
  return r.stdout
end

-- hash-object without -w only computes an ID. Bound the Rex idempotency key
-- even when the absolute checkout path is several hundred bytes long.
function M.creation_key(tree, previous)
  local input = tree.parent.id .. "\0" .. tree.path
  if previous then
    input = input .. "\0" .. previous.session .. "\0" .. previous.window
  end
  local out, err = read(tree.path, { "hash-object", "--stdin" }, input)
  local hash = out and out:match("^(%x+)%s*$")
  if not hash then
    error(err or "Unable to identify checkout.", 0)
  end
  return "worktrees.v1." .. hash
end

local function expand(path)
  if path:sub(1, 2) == "~/" then
    return assert(os.getenv("HOME")) .. path:sub(2)
  end
  return path
end

function M.root(dir)
  dir = expand(dir)
  if dir:sub(1, 1) ~= "/" then
    return nil, "Expected an absolute directory"
  end
  local out, err = read(dir, { "rev-parse", "--show-toplevel" })
  if not out then
    return nil, err
  end
  local top = out:match("^(/.+)\n$")
  if not top or Text.clean(top) ~= top then
    return nil, "Unsupported checkout path"
  end
  return top
end

-- Worktree paths can contain spaces and even newlines. Only NUL delimits fields.
function M.parse(data)
  if type(data) ~= "string" or data:sub(-2) ~= "\0\0" then
    return nil, "Incomplete Git worktree list"
  end
  local repo, entry
  for field in data:gmatch("([^%z]*)%z") do
    if field == "" then
      if not entry then
        return nil, "Unexpected Git record"
      end
      if not entry.bare then
        if not entry.head or not entry.head:match("^%x+$") or not (entry.branch or entry.detached) then
          return nil, "Missing branch or commit"
        end
        entry.name = entry.branch or ("detached · " .. entry.head:sub(1, 8))
        entry.main = entry.path == repo.path
        if Text.clean(entry.path) ~= entry.path or Text.clean(entry.name) ~= entry.name then
          entry.unavailable = "Unsupported checkout name"
        end
        if entry.prunable then
          entry.unavailable = "Checkout missing"
        end
        repo.children[#repo.children + 1] = entry
      end
      entry = nil
    else
      local key, value = field:match("^(%S+) ?(.*)$")
      if key == "worktree" then
        if entry or value:sub(1, 1) ~= "/" then
          return nil, "Invalid Git worktree path"
        end
        if not repo then
          repo = { kind = "repo", name = Text.basename(value), path = value, id = "repo:" .. value, children = {} }
        end
        entry = { kind = "tree", path = value, id = "tree:" .. value, children = {} }
      elseif not entry then
        return nil, "Missing Git worktree path"
      elseif key == "HEAD" then
        entry.head = value
      elseif key == "branch" then
        entry.branch = value:match("^refs/heads/(.+)$")
      elseif key == "bare" or key == "locked" or key == "prunable" or key == "detached" then
        entry[key] = true
      end
    end
  end
  if entry or not repo then
    return nil, "Incomplete Git record"
  end
  table.sort(repo.children, function(a, b)
    if a.main ~= b.main then
      return a.main
    end
    if a.name ~= b.name then
      return a.name < b.name
    end
    return a.path < b.path
  end)
  return repo
end

function M.list(dir)
  local out, err = read(dir, { "worktree", "list", "--porcelain", "-z" })
  if not out then
    return nil, err
  end
  return M.parse(out)
end

function M.find(repo, path)
  for _, t in ipairs(repo.children) do
    if t.path == path then
      return t
    end
  end
end

function M.verify(tree)
  if tree.unavailable then
    return nil, tree.unavailable
  end
  local root, err = M.root(tree.path)
  if root ~= tree.path then
    return nil, err or "Checkout moved. Refresh to continue."
  end
  local repo, reason = M.list(root)
  if not repo then
    return nil, reason
  end
  local now = M.find(repo, tree.path)
  if not now or repo.id ~= tree.parent.id or now.name ~= tree.name or now.unavailable then
    return nil, "Worktree changed. Refresh to continue."
  end
  return now
end

function M.changes(data)
  local list, skip = {}, false
  for field in data:gmatch("([^%z]+)%z") do
    if skip then
      skip = false
    else
      local xy, file = field:sub(1, 2), field:sub(4)
      skip = xy:find("[RC]") ~= nil
      list[#list + 1] = { code = xy, name = Text.clean(file) }
    end
  end
  return list
end

-- The inspector runs on demand. A slow index must never delay keyboard input.
function M.inspect(tree)
  local opts = { cwd = tree.path, env = env, timeout = 5, text = false }
  local pending = {}
  local function start(key, args)
    local job = rex.exec.start(command(args), opts)
    if job then
      pending[key] = job
    end
  end
  start("status", { "status", "--porcelain=v1", "--ignore-submodules=all", "-z", "-unormal" })
  start("commit", { "log", "-1", "--no-show-signature", "--format=%s%x00%cr", "HEAD", "--" })
  return function(cancel)
    for _, h in pairs(pending) do
      if h:running() then
        if cancel then
          h:kill()
        else
          return
        end
      end
    end
    if cancel then
      return
    end
    local info = { error = "Changes unavailable" }
    if pending.status then
      local r = pending.status:wait()
      if r and r.ok then
        info.files, info.error = M.changes(r.stdout), nil
      end
    end
    if pending.commit then
      local r = pending.commit:wait()
      if r and r.ok then
        info.subject, info.age = r.stdout:match("^([^%z]+)%z(.-)\n$")
      end
    end
    return info
  end
end

function M.plan(tree, branch, demo)
  if
    not branch:match("^[a-zA-Z0-9][a-zA-Z0-9_./%-]*$")
    or #branch > 96
    or branch:find("..", 1, true)
    or branch:find("//", 1, true)
    or branch:find("/%.")
    or branch:find("[./]$")
    or branch:find("%.lock/")
    or branch:find("%.lock$")
  then
    return nil, "Enter a new branch name, for example feat/shortcuts."
  end
  if not tree or tree.unavailable or not tree.head or tree.head:match("^0+$") then
    return nil, "Choose a checkout with a commit."
  end
  local dir = tree.parent.path .. "." .. branch:gsub("/", "-")
  if Text.clean(dir) ~= dir then
    return nil, "Unsupported repository path"
  end
  for _, t in ipairs(tree.parent.children) do
    if t.branch == branch or t.path == dir then
      return nil, "That worktree already exists."
    end
  end
  if not demo then
    local now, why = M.verify(tree)
    if not now then
      return nil, why
    end
    if now.head ~= tree.head then
      return nil, "HEAD changed. Refresh and try again."
    end
    local valid = read(tree.path, { "check-ref-format", "refs/heads/" .. branch })
    if not valid then
      return nil, "Git refused that branch name."
    end
    local _, _, code = read(tree.path, { "show-ref", "--quiet", "--verify", "refs/heads/" .. branch })
    if code ~= 1 then
      return nil, "Branch already exists or could not be checked."
    end
    for _, flag in ipairs({ "-e", "-L" }) do
      local test = rex.exec({ "/bin/test", flag, dir }, { timeout = 2 })
      if not test or test.code ~= 1 then
        return nil, "Destination already exists or could not be checked."
      end
    end
  end
  return { branch = branch, path = dir, head = tree.head }
end

-- Once dispatched, an interrupted command has an unknown outcome. Never delete
-- anything or retry it. Even a failed checkout may have created a branch.
function M.start(tree, plan, timeout)
  local now, why = M.plan(tree, plan.branch, false)
  if not now then
    return nil, why
  end
  if now.head ~= plan.head or now.path ~= plan.path then
    return nil, "Plan changed. Refresh and try again."
  end
  local h, err = rex.exec.start(
    command({ "worktree", "add", "--no-track", "-b", plan.branch, "--", plan.path, plan.head }),
    { cwd = tree.path, env = env, timeout = timeout or 120, text = false }
  )
  if not h then
    return nil, err
  end
  return function(wait)
    if not wait and h:running() then
      return false
    end
    local r = h:wait()
    if not r or r.timed_out then
      return true, "Checkout outcome unknown. Inspect Git before retrying."
    end
    if not r.ok then
      return true, "Check Git before retrying. " .. (r.stderr or "Worktree add failed.")
    end
    return true
  end
end

return M
