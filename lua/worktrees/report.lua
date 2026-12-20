-- A program says which checkouts it works in. Its pane comes from facts Rex
-- can check: the process tree, the program's own resume record, or a code
-- the user confirmed. Focus, directories and REX_BLOCK never decide.
local Git = require("worktrees.git")
local Host = require("worktrees.host")
local State = require("worktrees.state")
local Text = require("worktrees.text")
local M = {}

-- 1 is left for an unexpected failure. The Rex CLI itself exits with 4
-- when no server is running.
M.exit = { ok = 0, unidentified = 2, invalid = 3, unavailable = 4 }

local agents = { claude = true, codex = true }
-- A wrapper script can be a pane's foreground program, and so can a tool call's shell.
local shells = { sh = true, bash = true, zsh = true, fish = true, dash = true, ksh = true, csh = true, tcsh = true }
local alphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
local methods = {
  ancestry = "by process tree",
  resume = "by the program's resume record",
  paired = "by pairing",
}

local function fail(code, message)
  error({ code = code, message = message }, 0)
end

-- The processes above this command, nearest first. The launcher and the
-- Rex CLI are this command, not the program reporting.
function M.lineage(wrapper)
  local shell = rex.exec({ "/bin/sh", "-c", "echo $PPID" }, { timeout = 2 })
  local self = shell and shell.ok and tonumber(shell.stdout:match("^%d+"))
  local listed = rex.exec({ "/bin/ps", "-A", "-o", "pid=,ppid=,comm=" }, { timeout = 3 })
  if not self or not listed or not listed.ok then
    return {}, {}
  end
  local parent, name = {}, {}
  for line in listed.stdout:gmatch("[^\n]+") do
    local pid, ppid, comm = line:match("^%s*(%d+)%s+(%d+)%s+(.-)%s*$")
    if pid then
      parent[tonumber(pid)], name[tonumber(pid)] = tonumber(ppid), Text.basename(comm)
    end
  end
  local own = { [self] = true }
  local pid = parent[self]
  if wrapper and pid == wrapper then
    own[pid], pid = true, parent[pid]
  end
  local chain, seen = {}, {}
  while pid and pid > 1 and #chain < 32 and not seen[pid] and not own[pid] do
    chain[#chain + 1] = { pid = pid, name = name[pid] or "" }
    seen[pid], pid = true, parent[pid]
  end
  return chain, own
end

-- A tag for the caller's conversation and a short name to show. A daemon
-- can pass on another agent's variables, so the nearest agent process
-- decides which variable counts. An explicit ID always wins.
function M.conversation(args, chain, env)
  local nearest
  for _, p in ipairs(chain) do
    if agents[p.name] then
      nearest = p.name
      break
    end
  end
  local codex, claude = env("CODEX_THREAD_ID"), env("CLAUDE_CODE_SESSION_ID")
  local id = args.id or env("WORKTREES_AGENT_ID")
  if not id or id == "" then
    if nearest == "codex" then
      id = codex
    elseif nearest == "claude" then
      id = claude
    elseif codex and not claude then
      id, nearest = codex, "codex"
    elseif claude and not codex then
      id, nearest = claude, "claude"
    end
  end
  local agent = args.agent or env("WORKTREES_AGENT") or nearest
  if agent and (#agent > 32 or not agent:match("^[%w][%w%._%-]*$")) then
    fail(M.exit.invalid, "Use a short agent name of letters, digits, dots, dashes or underscores.")
  end
  if id and id ~= "" then
    if #id < 8 or #id > 128 or id:find("[^!-~]") then
      fail(M.exit.invalid, "Use a conversation ID of 8 to 128 printable characters without spaces.")
    end
    return State.fingerprint(id), agent
  end
  return nil, agent
end

-- The pane whose foreground program started this command, however many
-- shells sit between them. Returns the pane and how far up it is, or nil
-- with a reason when the process tree says no.
function M.ancestor(list, who)
  local position = {}
  for i, p in ipairs(who.chain) do
    position[p.pid] = position[p.pid] or i
  end
  local found = {}
  for _, b in ipairs(list) do
    if who.own[b.fg.pid] then
      return nil, "direct"
    end
    if position[b.fg.pid] then
      found[#found + 1] = b
    end
  end
  if #found > 1 then
    return nil, "ambiguous"
  end
  local b = found[1]
  if not b then
    return
  end
  -- A headless or nested agent must not speak for the agent that started
  -- it: two agents on the way up, or a second copy of the pane's program.
  local last = position[b.fg.pid]
  local top, count = who.chain[last].name, 0
  for i = 1, last do
    local name = who.chain[i].name
    if agents[name] then
      count = count + 1
    end
    if count > 1 or (i < last and name == top and not shells[name]) then
      return nil, "nested"
    end
  end
  b.method = "ancestry"
  return b, last
end

-- Without the process tree, a conversation needs proof: a pairing the user
-- confirmed, or the one pane whose program names it in its resume record.
-- Returns the pane, or nil with a reason and any pending pairing.
function M.identify(st, who, list, complete)
  if not who.conv then
    return nil, complete and "anonymous" or "incomplete"
  end
  local pair = State.pairing(who.conv)
  if pair and pair.state == "paired" and pair.instance == st.instance_id then
    for _, b in ipairs(list) do
      local report = b.block_id == pair.block and State.report(st.instance_id, b.block_id, b.fg)
      -- A pairing ends when the same process names another conversation.
      if
        report
        and report.method == "paired"
        and report.conv == who.conv
        and Host.resumes(b.session_id, b.block_id, b.fg, who.conv) ~= false
      then
        b.method = "paired"
        return b
      end
    end
  end
  local found = {}
  for _, b in ipairs(list) do
    if Host.resumes(b.session_id, b.block_id, b.fg, who.conv) then
      found[#found + 1] = b
    end
  end
  if #found > 1 then
    return nil, "ambiguous"
  end
  -- One match is the only match when Rex showed every session.
  if not complete then
    return nil, "incomplete"
  end
  if found[1] then
    found[1].method = "resume"
    return found[1]
  end
  return nil, "unpaired", pair and pair.state == "pending" and pair or nil
end

-- Resolve through Git, then require the directory's checkout in the
-- repository's own worktree list.
function M.checkout(dir)
  if type(dir) ~= "string" or dir == "" or Text.clean(dir) ~= dir then
    fail(M.exit.invalid, "Name a checkout directory.")
  end
  if dir:sub(1, 2) == "~/" then
    dir = (os.getenv("HOME") or "") .. dir:sub(2)
  end
  local real = rex.exec({ "/bin/pwd", "-P" }, { cwd = dir, timeout = 2 })
  local absolute = real and real.ok and real.stdout:match("^(/[^\n]*)\n$")
  if not absolute then
    fail(M.exit.invalid, "No directory at " .. dir)
  end
  local root = Git.root(absolute)
  if not root then
    fail(M.exit.invalid, Text.short(absolute) .. " is not inside a Git checkout.")
  end
  local repo, why = Git.list(root)
  if not repo then
    fail(M.exit.invalid, Text.clean(why or "Git could not list worktrees."))
  end
  local tree = Git.find(repo, root)
  if not tree or tree.unavailable then
    fail(M.exit.invalid, Text.short(root) .. " is not an available worktree of " .. repo.name .. ".")
  end
  return { path = tree.path, repo = repo.id }, repo.name .. " / " .. tree.name
end

local function duration(text)
  if not text or text == "" then
    return
  end
  local n, unit = text:match("^(%d+)([smhd])$")
  local seconds = n and tonumber(n) * ({ s = 1, m = 60, h = 3600, d = 86400 })[unit]
  if not seconds or seconds < 60 or seconds > 30 * 86400 then
    fail(M.exit.invalid, "Use a duration from 1m to 30d, such as 90m or 2h.")
  end
  return seconds
end

local function code()
  local taken = {}
  for _, request in ipairs(State.requests()) do
    taken[request.code] = true
  end
  local source = io.open("/dev/urandom", "rb")
  local value
  for _ = 1, 24 do
    local bytes = source and source:read(4)
    local letters = {}
    for i = 1, 4 do
      local at = (bytes and #bytes == 4 and bytes:byte(i) or math.random(0, 255)) % #alphabet + 1
      letters[i] = alphabet:sub(at, at)
    end
    value = table.concat(letters)
    if not taken[value] then
      break
    end
  end
  if source then
    source:close()
  end
  return value
end

-- Keep one request per conversation. Its code stays the same while it waits.
local function request(who, places, seconds)
  local old = State.pairing(who.conv)
  local value = old and old.state == "pending" and old.code or code()
  local record = { state = "pending", code = value, agent = who.agent, created = os.time() }
  if places then
    record.primary, record.related, record.seconds = places.primary, places.related, seconds
  elseif old and old.state == "pending" and old.primary then
    record.primary, record.related, record.seconds = old.primary, old.related, old.seconds
  end
  State.save_pairing(who.conv, record)
  return value
end

local reasons = {
  direct = "Run this from an agent or another program that stays in its pane, not from a shell prompt.",
  nested = "A nested agent cannot report for the agent that started it. Nothing changed.",
  ambiguous = "More than one pane matches this program. Nothing changed.",
  incomplete = "Rex could not read every session. Nothing changed. Try again.",
  anonymous = "Rex cannot tell which pane runs this program. Pass --id with a stable conversation ID to pair it.",
}

local function pairing_steps(value)
  return {
    "Pairing code: " .. value,
    'Ask the user to focus this agent\'s pane, run "Pair Agent with Pane…" from the Rex command palette and pick '
      .. value
      .. ".",
  }
end

local function describe(pane)
  local where, tab = Text.clean(pane.session or "Session"), pane.window
  if tab and not tab:match("^Window %x+$") and not tab:match("^%s*$") then
    where = where .. " / " .. Text.clean(tab)
  end
  return Host.program(pane.fg) .. " in " .. where
end

local function who_am_i(args, st)
  local chain, own = M.lineage(args.wrapper)
  local who = { chain = chain, own = own }
  local list, complete = Host.blocks(st)
  local pane, depth = M.ancestor(list, who)
  local refused = not pane and depth or nil
  -- Only the processes up to the pane can name the agent. Anything above
  -- the pane started Rex, not this conversation.
  local scope = chain
  if pane then
    scope = {}
    for i = 1, depth do
      scope[i] = chain[i]
    end
  end
  who.conv, who.agent = M.conversation(args, scope, os.getenv)
  if pane or refused then
    return who, pane, refused
  end
  return who, M.identify(st, who, list, complete)
end

local function places(args)
  local primary, label = M.checkout(args.primary)
  local result = { primary = primary, related = {}, labels = { label } }
  local seen = { [primary.path] = true }
  for _, dir in ipairs(args.related or {}) do
    local place, name = M.checkout(dir)
    if not seen[place.path] then
      seen[place.path] = true
      result.related[#result.related + 1] = place
      result.labels[#result.labels + 1] = name
    end
  end
  if #result.related > State.related_limit then
    fail(M.exit.invalid, "Report at most " .. State.related_limit .. " related checkouts.")
  end
  return result
end

local function listing(out, labels)
  out[#out + 1] = "  Primary  " .. labels[1]
  for i = 2, #labels do
    out[#out + 1] = "  Related  " .. labels[i]
  end
end

local function manual(st, pane)
  local choice = State.assignment(st.instance_id, pane.block_id, pane.fg)
  if choice then
    return choice.follow and "its terminal directory" or Text.short(choice.path)
  end
end

-- A pairing the user confirmed belongs to the conversation. It stays
-- however this one call found the pane.
local function confirmed(st, pane, who)
  local old = who.conv and State.report(st.instance_id, pane.block_id, pane.fg)
  if old and old.method == "paired" and old.conv == who.conv then
    return old
  end
end

local commands = {}

function commands.set(args, st)
  local where = places(args)
  local seconds = duration(args.duration)
  local who, pane, why = who_am_i(args, st)
  -- The JSON encoder writes an empty table as an object, so leave it out.
  local result = { command = "set", agent = who.agent, primary = where.primary.path }
  for i, place in ipairs(where.related) do
    result.related = result.related or {}
    result.related[i] = place.path
  end
  if not pane then
    result.reason = why
    if why ~= "unpaired" then
      result.lines = { reasons[why] }
      return M.exit.unidentified, result
    end
    result.code = request(who, where, seconds)
    result.lines = { "This agent is not linked to a Rex pane yet, so nothing shows in Worktrees." }
    for _, line in ipairs(pairing_steps(result.code)) do
      result.lines[#result.lines + 1] = line
    end
    result.lines[#result.lines + 1] =
      "The report is saved with the code and applies when they do. Do not retry in a loop."
    return M.exit.unidentified, result
  end
  local at = os.time()
  local record = {
    instance = st.instance_id,
    pid = pane.fg.pid,
    program = pane.fg.name,
    agent = who.agent,
    conv = who.conv,
    method = confirmed(st, pane, who) and "paired" or pane.method,
    at = at,
    primary = where.primary,
    related = where.related,
    expires = seconds and at + seconds or nil,
  }
  -- Remember that Rex could confirm the conversation, so a later change
  -- of conversation in the same process can end this report.
  if who.conv and (pane.method == "resume" or Host.resumes(pane.session_id, pane.block_id, pane.fg, who.conv)) then
    record.resume = true
  end
  State.save_report(pane.block_id, record)
  result.pane, result.method, result.block_id = describe(pane), pane.method, pane.block_id
  local pinned = manual(st, pane)
  result.active = pinned == nil
  if pinned then
    result.lines = {
      "Saved, but not shown. The user pinned this pane to " .. pinned .. ", and that choice wins.",
      "Leave it. The report applies if they choose to follow it.",
    }
  else
    result.lines = { "Reported for " .. result.pane .. "." }
  end
  listing(result.lines, where.labels)
  if seconds then
    result.lines[#result.lines + 1] = "  Expires  in " .. args.duration
  end
  return M.exit.ok, result
end

function commands.clear(args, st)
  local who, pane, why = who_am_i(args, st)
  local result = { command = "clear" }
  if not pane then
    result.reason = why
    if why ~= "unpaired" then
      result.lines = { reasons[why] }
      return M.exit.unidentified, result
    end
    -- Nothing reached a pane. Withdraw a report that still waits for pairing.
    local waiting = State.pairing(who.conv)
    if waiting and waiting.state == "pending" then
      State.remove_pairing(who.conv)
    end
    result.lines = { "No pane is linked to this agent. Nothing to clear." }
    return M.exit.ok, result
  end
  local old = confirmed(st, pane, who)
  if old then
    -- Keep the pairing. Only the checkouts go.
    State.save_report(pane.block_id, {
      instance = st.instance_id,
      pid = pane.fg.pid,
      program = pane.fg.name,
      agent = old.agent,
      conv = old.conv,
      resume = old.resume or nil,
      method = "paired",
      at = os.time(),
    })
  else
    State.remove_report(pane.block_id)
  end
  result.pane, result.block_id = describe(pane), pane.block_id
  result.lines = { "Cleared the report for " .. result.pane .. ". It follows its terminal directory again." }
  return M.exit.ok, result
end

function commands.pair(args, st)
  local who, pane, why = who_am_i(args, st)
  local result = { command = "pair" }
  if pane then
    result.pane, result.method, result.block_id = describe(pane), pane.method, pane.block_id
    result.lines = { "Already linked: " .. result.pane .. ". No pairing needed." }
    return M.exit.ok, result
  end
  result.reason = why
  if why ~= "unpaired" then
    result.lines = { reasons[why] }
    return M.exit.unidentified, result
  end
  result.code = request(who)
  result.lines = pairing_steps(result.code)
  return M.exit.ok, result
end

function commands.unpair(args, st)
  local who, pane, why = who_am_i(args, st)
  local result = { command = "unpair" }
  if not pane and why ~= "unpaired" then
    result.reason = why
    result.lines = { reasons[why] }
    return M.exit.unidentified, result
  end
  if who.conv then
    State.remove_pairing(who.conv)
  end
  if pane then
    State.remove_report(pane.block_id)
    result.block_id = pane.block_id
  end
  result.lines = { "Forgot this agent's report and pairing." }
  return M.exit.ok, result
end

function commands.show(args, st)
  local who, pane, why, pending = who_am_i(args, st)
  local result = { command = "show", agent = who.agent }
  if not pane then
    result.reason = why
    if why ~= "unpaired" then
      result.lines = { reasons[why] }
    elseif pending then
      result.code = pending.code
      result.lines = { "Not linked to a Rex pane yet." }
      for _, line in ipairs(pairing_steps(pending.code)) do
        result.lines[#result.lines + 1] = line
      end
    else
      result.lines = { "Not linked to a Rex pane. Report a checkout to get a pairing code." }
    end
    return M.exit.unidentified, result
  end
  result.pane, result.method, result.block_id = describe(pane), pane.method, pane.block_id
  local lines = { "Pane     " .. result.pane, "Linked   " .. methods[pane.method] }
  local proof = Host.proof(pane.session_id, pane.block_id, pane.fg)
  local report = State.report(st.instance_id, pane.block_id, pane.fg, nil, proof)
  local pinned = manual(st, pane)
  result.active = false
  if report and report.primary then
    -- Say what the tree will do with each checkout right now.
    local function live(place)
      local ok, now, label = pcall(M.checkout, place.path)
      if ok and now.path == place.path and now.repo == place.repo then
        return label, true
      end
      return Text.short(place.path) .. " (no longer a worktree)", false
    end
    local label, valid = live(report.primary)
    result.primary = report.primary.path
    lines[#lines + 1] = "Primary  " .. label
    for i, place in ipairs(report.related) do
      result.related = result.related or {}
      result.related[i] = place.path
      lines[#lines + 1] = "Related  " .. live(place)
    end
    if pinned then
      lines[#lines + 1] = "Shown    no. The user pinned this pane to " .. pinned .. "."
    elseif not valid then
      lines[#lines + 1] = "Shown    no. The pane follows its terminal directory."
    elseif
      (report.resume or report.method == "paired")
      and Host.resumes(pane.session_id, pane.block_id, pane.fg, report.conv) == false
    then
      lines[#lines + 1] = "Shown    no. The pane moved to another conversation."
    else
      result.active = true
      lines[#lines + 1] = "Shown    yes"
    end
    if report.expires then
      lines[#lines + 1] = "Expires  in " .. math.max(1, math.floor((report.expires - os.time()) / 60)) .. " min"
    end
  elseif report and report.expired then
    lines[#lines + 1] = "Report   expired"
  else
    lines[#lines + 1] = "Report   none"
    if pinned then
      lines[#lines + 1] = "Shown    The user pinned this pane to " .. pinned .. "."
    end
  end
  result.lines = lines
  return M.exit.ok, result
end

-- Returns an exit code and a result with lines to print.
function M.run(args)
  local command = commands[args.command]
  if not command then
    return M.exit.invalid, { lines = { "Unknown command. Try worktrees-report --help." } }
  end
  local opts = {}
  local connected, st = pcall(Host.server, opts)
  if not connected then
    return M.exit.unavailable, { reason = "unavailable", lines = { Text.clean(st) } }
  end
  local ok, status, result = pcall(command, args, st)
  if ok then
    return status, result
  end
  if type(status) == "table" and status.code then
    return status.code, { reason = "invalid", lines = { status.message } }
  end
  return 1, { reason = "failed", lines = { Text.clean(status) } }
end

return M
