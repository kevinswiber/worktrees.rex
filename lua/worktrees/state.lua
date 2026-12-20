-- Tree bookmarks, pane assignments, agent reports and optional Done receipts
-- live on disk. Return destinations belong to the initiating client and stay
-- in memory.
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
local function checkout(saved)
  if
    type(saved) == "table"
    and type(saved.repo) == "string"
    and type(saved.path) == "string"
    and saved.path:sub(1, 1) == "/"
    and #saved.path <= 1024
    and Text.clean(saved.path) == saved.path
  then
    return { path = saved.path, repo = saved.repo }
  end
end

local function owned(saved, instance, fg)
  return type(saved) == "table" and saved.instance == instance and saved.pid == fg.pid and saved.program == fg.name
end

function M.assignment(instance, block, fg)
  if not instance or not fg or not fg.pid or not fg.name then
    return
  end
  local _, path = pane_file("assignment", block)
  local ok, saved = pcall(load, path)
  if not ok or not owned(saved, instance, fg) then
    return
  end
  if saved.follow == true then
    -- The user chose the terminal directory over an agent's report.
    return { follow = true, pid = saved.pid, program = saved.program }
  end
  local place = checkout(saved)
  if place then
    place.pid, place.program = saved.pid, saved.program
    return place
  end
end

-- follow keeps the pane with its terminal directory while an agent reports.
function M.assign(instance, block, fg, tree, follow)
  local dir, path = pane_file("assignment", block)
  assert(dir and instance and fg and fg.pid and fg.pid > 0 and fg.name, "Cannot identify the foreground program.")
  if not tree and not follow then
    if M.assignment(instance, block, fg) then
      assert(os.remove(path), "Could not remove the pane assignment.")
    end
    return
  end
  local record = { instance = instance, pid = fg.pid, program = fg.name }
  if tree then
    record.path, record.repo = tree.path, tree.parent.id
  else
    record.follow = true
  end
  local ok, saved = pcall(save, dir, path, record)
  assert(ok and saved, "Could not save the pane assignment.")
end

-- Compare conversations without keeping their IDs. Two small moduli keep
-- every product exact in a Lua 5.1 number. This is a tag, not a secret.
function M.fingerprint(text)
  local a, b = 7, 11
  for i = 1, #text do
    local c = text:byte(i)
    a = (a * 257 + c) % 67108859
    b = (b * 263 + c) % 67108837
  end
  return string.format("%07x%07x", a, b)
end

M.related_limit = 8
local methods = { ancestry = true, resume = true, paired = true }

-- An agent says where it works. Like an assignment, a report belongs to one
-- foreground program on one server. It outlives that program only with its
-- conversation: proves(tag) says whether the program now in the pane names
-- the same one. A report with no primary only keeps a pairing. Anything
-- malformed is ignored as a whole.
function M.report(instance, block, fg, now, proves)
  if not instance or not fg or not fg.pid or not fg.name then
    return
  end
  local _, path = pane_file("report", block)
  local ok, saved = pcall(load, path)
  if not ok or type(saved) ~= "table" or saved.version ~= 1 or not methods[saved.method] then
    return
  end
  local conv = type(saved.conv) == "string" and #saved.conv == 14 and saved.conv:match("^%x+$") and saved.conv
  local resumed = false
  if not owned(saved, instance, fg) then
    if not (conv and proves and proves(conv)) then
      return
    end
    resumed = true
  end
  local report = { pid = fg.pid, program = fg.name, method = saved.method, related = {} }
  if type(saved.agent) == "string" and #saved.agent <= 32 and saved.agent:match("^[%w][%w%._%-]*$") then
    report.agent = saved.agent
  end
  if conv then
    report.conv, report.resume, report.resumed = conv, saved.resume == true or resumed, resumed or nil
  end
  if type(saved.at) == "number" and saved.at > 0 then
    report.at = saved.at
  end
  if saved.primary ~= nil then
    report.primary = checkout(saved.primary)
    if not report.primary or type(saved.related) ~= "table" or #saved.related > M.related_limit then
      return
    end
    local seen = { [report.primary.path] = true }
    for _, item in ipairs(saved.related) do
      local place = checkout(item)
      if not place then
        return
      end
      if not seen[place.path] then
        seen[place.path] = true
        report.related[#report.related + 1] = place
      end
    end
    if saved.expires ~= nil then
      if type(saved.expires) ~= "number" or (now or os.time()) >= saved.expires then
        report.primary, report.related, report.expired = nil, {}, true
      else
        report.expires = saved.expires
      end
    end
  end
  return report
end

function M.save_report(block, record)
  local dir, path = pane_file("report", block)
  assert(dir, "Cannot store a report for this pane.")
  record.version = 1
  local ok, saved = pcall(save, dir, path, record)
  assert(ok and saved, "Could not save the report.")
end

function M.remove_report(block)
  local _, path = pane_file("report", block)
  if path then
    os.remove(path)
  end
end

-- What the tree should use for this program. The user's choice always wins,
-- including a choice to stay with the terminal directory. With a manual
-- choice, the second value is the report it set aside and the third is the
-- choice itself.
function M.placement(instance, block, fg, agents, proves)
  local manual = M.assignment(instance, block, fg)
  local report = agents ~= false and M.report(instance, block, fg, nil, proves) or nil
  local reported
  if report and report.primary then
    reported = {
      path = report.primary.path,
      repo = report.primary.repo,
      pid = report.pid,
      program = report.program,
      source = "agent",
      agent = report.agent,
      related = report.related,
      at = report.at,
      -- The conversation to hold the program to: one its resume record
      -- confirmed, or the one the user paired.
      resume = (report.resume or report.method == "paired") and report.conv or nil,
    }
  end
  if manual then
    return not manual.follow and manual or nil, reported, manual
  end
  return reported
end

-- A pairing links one conversation to one pane after the user confirmed
-- it. Before that, the same file holds the request and its short code.
local function pair_file(tag)
  local dir = directory()
  if dir and type(tag) == "string" and #tag == 14 and tag:match("^%x+$") then
    return dir, dir .. "/pair-" .. tag .. ".json"
  end
end

M.request_seconds = 15 * 60

function M.pairing(tag, now)
  local _, path = pair_file(tag)
  local ok, saved = pcall(load, path)
  if not ok or type(saved) ~= "table" or saved.version ~= 1 then
    return
  end
  if saved.state == "paired" and type(saved.instance) == "string" and pane_file("report", saved.block) then
    return { state = "paired", instance = saved.instance, block = saved.block }
  end
  if
    saved.state == "pending"
    and type(saved.code) == "string"
    and saved.code:match("^[A-Z2-9]+$")
    and #saved.code == 4
    and type(saved.created) == "number"
    and (now or os.time()) - saved.created < M.request_seconds
    and (now or os.time()) >= saved.created - 60
  then
    local request = { state = "pending", tag = tag, code = saved.code, created = saved.created, related = {} }
    if type(saved.agent) == "string" and #saved.agent <= 32 and saved.agent:match("^[%w][%w%._%-]*$") then
      request.agent = saved.agent
    end
    if saved.primary ~= nil then
      request.primary = checkout(saved.primary)
      if not request.primary or type(saved.related) ~= "table" or #saved.related > M.related_limit then
        return
      end
      for _, item in ipairs(saved.related) do
        request.related[#request.related + 1] = checkout(item)
      end
      if type(saved.seconds) == "number" and saved.seconds > 0 then
        request.seconds = saved.seconds
      end
    end
    return request
  end
end

function M.save_pairing(tag, record)
  local dir, path = pair_file(tag)
  assert(dir, "Cannot store a pairing for this conversation.")
  record.version = 1
  local ok, saved = pcall(save, dir, path, record)
  assert(ok and saved, "Could not save the pairing.")
end

function M.remove_pairing(tag)
  local _, path = pair_file(tag)
  if path then
    os.remove(path)
  end
end

-- Requests waiting for the user. Names come from a fixed pattern and the
-- contents are validated like any other state file.
function M.requests(now)
  local dir = directory()
  local listed = dir and rex.exec({ "/bin/ls", "-1", dir }, { timeout = 2 })
  local result = {}
  if not listed or not listed.ok then
    return result
  end
  for name in listed.stdout:gmatch("[^\n]+") do
    local tag = name:match("^pair%-(%x+)%.json$")
    local request = tag and M.pairing(tag, now)
    if request and request.state == "pending" then
      result[#result + 1] = request
      if #result >= 32 then
        break
      end
    end
  end
  table.sort(result, function(a, b)
    if a.created ~= b.created then
      return a.created > b.created
    end
    return a.code < b.code
  end)
  return result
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
