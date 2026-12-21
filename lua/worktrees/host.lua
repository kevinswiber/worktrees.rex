local Git = require("worktrees.git")
local Model = require("worktrees.model")
local State = require("worktrees.state")
local Text = require("worktrees.text")
local Layout = require("worktrees.layout")
local Picker = require("worktrees.picker")
local M = {}

local function call(name, args)
  local result, why = rex.call(name, args or {})
  if not result then
    error(why or ("Unavailable: " .. name), 0)
  end
  return result
end

function M.server(opts)
  if opts.server then
    error("Open Worktrees from a local Rex session.", 0)
  end
  local st = call("server.status")
  if opts.instance and opts.instance ~= st.instance_id then
    error("Rex restarted. Reopen Worktrees.", 0)
  end
  opts.instance = assert(st.instance_id, "Cannot identify this Rex server")
  for _, l in ipairs(st.listeners or {}) do
    if l.primary and l.transport == "unix" and l.endpoint:match("^unix://") then
      return st, l.endpoint
    end
  end
  error("Worktrees needs a local Rex socket.", 0)
end

local function terminal(sid, bid, method)
  return rex.call("com.superlogical.terminal." .. method, { session_id = sid, block_id = bid })
end

local function codex_owner(fg, owner)
  return fg
    and fg.name == "codex"
    and type(fg.pid) == "number"
    and fg.pid > 0
    and owner
    and owner.name == fg.name
    and owner.pid == fg.pid
end

-- Codex keeps reporting "working" while it can continue past a question.
-- Both animation frames mean the same thing. Discard the title itself.
local function codex_needs_input(p, fg, owner)
  if p.state ~= "working" or p.program ~= "codex" or not codex_owner(fg, owner) then
    return false
  end
  local t = terminal(p.session_id, p.block_id, "title")
  if not t or not codex_owner(fg, t.owner) or type(t.title) ~= "string" then
    return false
  end
  local title = t.title:gsub("^● ", "")
  local suffix = title:match("^%[ [!.] %] Action Required()")
  return suffix ~= nil and (suffix > #title or title:sub(suffix, suffix + 2) == " | ")
end

local function activity(p, fg, completions)
  local status = terminal(p.session_id, p.block_id, "program_status")
  local records
  if status then
    records = status.records or {}
  end
  local owner
  p.state, p.detail, p.program, p.progress, owner = Model.report(records)
  p.needs_input = codex_needs_input(p, fg, owner)
  p.completion = nil
  if completions and p.state == "done" then
    local fresh
    p.completion, fresh = State.pending(p.block_id, records)
    -- An older, already reviewed task can still be the first record.
    if fresh then
      p.state, p.detail, p.program, p.progress = Model.report({ fresh })
    end
  end
end

local function local_block(st, b)
  return b.creator_name == "com.superlogical.terminal"
    and not b.host
    and (not b.host_id or (st.host_id and b.host_id == st.host_id))
end

-- A viewer names its launcher after its own Rex block. A label can be
-- renamed, and "Worktrees" is also a perfectly good name for a normal shell.
local function viewer(b, res)
  return res and res.child and res.child.argv0 == "worktrees.rex:" .. b.block_id
end

-- Rex names a process by its file. Claude Code's file is a version number,
-- so prefer the name it was started with.
function M.program(fg)
  local name = Text.basename(fg.script or fg.argv0 or fg.name or ""):gsub("^%-", "")
  return Text.clean(name ~= "" and name or fg.name or "program")
end

local function process(sid, b)
  local res = terminal(sid, b.block_id, "process")
  if not res then
    return
  end
  if viewer(b, res) then
    return nil, nil, nil, true
  end
  local proc = res.foreground or res.child
  if not proc or not proc.cwd or proc.cwd:sub(1, 1) ~= "/" then
    return
  end
  local named = proc.script or proc.argv0 or proc.name
  return proc.cwd, named and M.program(proc) or Text.basename(b.label or "Shell"), res.foreground
end

-- A shell titles its pane with the directory, which the tree already shows.
local shells = {}
for name in ("sh bash zsh fish dash ksh csh tcsh nu pwsh xonsh elvish"):gmatch("%S+") do
  shells[name] = true
end

-- What the pane's program calls its work, such as an agent's name for the
-- conversation. Only a title this foreground process set counts. Agents put
-- an animated mark in front. Drop it so the label holds still. The text is
-- shown and searched. It never chooses a pane or a checkout.
function M.title(sid, block, fg)
  if not fg or type(fg.pid) ~= "number" or fg.pid <= 0 or not fg.name or shells[M.program(fg)] then
    return
  end
  local t = terminal(sid, block, "title")
  local owner = t and t.owner
  if not owner or owner.pid ~= fg.pid or owner.name ~= fg.name or type(t.title) ~= "string" then
    return
  end
  -- U+2500 to U+28FF: shapes, dingbats and braille spinners. Then Codex's
  -- two frames of a request marker.
  local title = Text.clean(t.title):gsub("^\226[\148-\163][\128-\191] +", "")
  title = title:gsub("^%[ [!.] %] ", ""):gsub("^%s+", ""):gsub("%s+$", "")
  if title ~= "" then
    return title
  end
end

local function identifier(text)
  return type(text) == "string"
    and #text == 36
    and text:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") ~= nil
end

-- Does this program's own resume record name the conversation? Compare
-- fingerprints and keep nothing: a resume command can hold a secret.
-- Returns true, false for another conversation, or nil when Rex has no answer.
function M.resumes(sid, block, fg, conv)
  local res = terminal(sid, block, "program_resume_records")
  local other
  for _, record in ipairs(res and res.records or {}) do
    local owner = record.owner
    if owner and owner.pid == fg.pid and owner.name == fg.name then
      for _, arg in ipairs(record.command or {}) do
        if identifier(arg) then
          if State.fingerprint(arg) == conv then
            return true
          end
          other = false
        end
      end
    end
  end
  return other
end

-- For a report whose process is gone: does the program now in this pane
-- name the same conversation? True after a resume or a restored session.
function M.proof(sid, block, fg)
  return function(conv)
    return M.resumes(sid, block, fg, conv) == true
  end
end

-- A manual choice, else the agent's report. A report that was tied to a
-- resume record or a pairing ends when the same process moves to another
-- conversation.
-- A missing record proves nothing, since programs may withhold it.
-- Returns the placement in use, a report set aside by a manual choice, and
-- that choice.
local function placement(opts, sid, block, fg)
  local place, aside, manual = State.placement(opts.instance, block, fg, opts.agents, M.proof(sid, block, fg))
  local report = aside or (place and place.source == "agent" and place) or nil
  if report and report.resume then
    local same = M.resumes(sid, block, fg, report.resume)
    report.resume = nil
    if same == false then
      if aside then
        aside = nil
      else
        place = nil
      end
    end
  end
  return place, aside, manual
end

-- Every local terminal, for callers that need no tree.
function M.blocks(st)
  local result, complete = {}, true
  local list = call("session.attach_all", { event_scope = "session" })
  for _, s in ipairs(list.sessions or {}) do
    local v = rex.call("session.view", { session_id = s.session_id })
    if not v then
      complete = false
    end
    for _, w in ipairs(v and v.windows or {}) do
      for _, l in ipairs(w.layers or {}) do
        for _, b in ipairs(l.blocks or {}) do
          if local_block(st, b) and not b.availability then
            local res = terminal(s.session_id, b.block_id, "process")
            local fg = res and not viewer(b, res) and res.foreground
            if fg and type(fg.pid) == "number" and fg.pid > 0 and fg.name then
              result[#result + 1] = {
                session_id = s.session_id,
                window_id = w.window_id,
                block_id = b.block_id,
                session = s.label,
                window = w.label,
                fg = fg,
              }
            end
          end
        end
      end
    end
  end
  return result, complete
end

local function panes(opts, st, warnings)
  local result = {}
  -- rex do needs a stream attachment to inspect other sessions. Request only
  -- session events, never the terminal contents. This claims no panes.
  local list = call("session.attach_all", { event_scope = "session" })
  local incomplete, unknown, known = false, 0, {}
  for session_index, s in ipairs(list.sessions or {}) do
    known[s.session_id] = true
    local v = rex.call("session.view", { session_id = s.session_id })
    if not v then
      incomplete = true
    end
    for tab_index, w in ipairs(v and v.windows or {}) do
      local pane_index = 0
      for _, l in ipairs(w.layers or {}) do
        for _, b in ipairs(l.blocks or {}) do
          pane_index = pane_index + 1
          if b.block_id ~= opts.viewer and local_block(st, b) and not b.availability then
            local dir, program, fg, browser = process(s.session_id, b)
            if dir then
              -- Rex gives an unnamed tab a placeholder. Use what the
              -- program calls its work, else the program itself.
              local title, own = w.label or "Terminal", nil
              if title:match("^Window %x+$") or title:match("^%s*$") then
                own = M.title(s.session_id, b.block_id, fg)
                title = own or program
              end
              local p = {
                session_id = s.session_id,
                window_id = w.window_id,
                block_id = b.block_id,
                session = s.label,
                window = title,
                session_index = session_index,
                tab_index = tab_index,
                pane_index = pane_index,
                name = program,
                title = own,
                dir = dir,
                current = b.block_id == opts.origin,
                active = w.window_id == v.active_window_id,
                focused = w.focused_block_id == b.block_id,
              }
              p.assignment = placement(opts, s.session_id, b.block_id, fg)
              if not opts.picker then
                activity(p, fg, opts.completions)
              end
              result[#result + 1] = p
            elseif not browser then
              unknown = unknown + 1
              local previous = opts.picker and opts.selected and opts.selected.previous
              if previous and previous.session == s.session_id and previous.window == w.window_id then
                -- The previous tab is still starting. Don't duplicate it.
                incomplete = true
              end
            end
          end
        end
      end
    end
  end
  if incomplete then
    warnings[#warnings + 1] = "Some sessions could not be read"
  end
  return result, incomplete, unknown, known
end

-- Keep the snapshot acyclic. The background reader can send it across a
-- private rex do pipe and the foreground script owns the mutable tree.
function M.snapshot(opts)
  local warnings, groups, trees, checked, roots = {}, {}, {}, {}, {}
  local st = M.server(opts)
  local items, incomplete, unknown, known = panes(opts, st, warnings)
  if opts.picker and unknown > 0 then
    -- A login shell can briefly have no foreground cwd. One retry for the
    -- whole inventory, never a delay per pane or a guess from a tab label.
    rex.sleep(0.16)
    warnings = {}
    items, incomplete, unknown, known = panes(opts, st, warnings)
    if unknown > 0 then
      local found = false
      for _, p in ipairs(items) do
        if p.current then
          found = true
        end
      end
      if not found then
        error("Rex cannot see this terminal's directory yet. Reopen Worktrees.", 0)
      end
    end
  end
  local data = { items = items, warnings = warnings, incomplete = incomplete, unknown = unknown, known = known }
  local dirs = {}
  local same = opts.dirs ~= nil
  for _, p in ipairs(items) do
    dirs[p.dir] = p.current and "source" or dirs[p.dir] or "seen"
    if p.assignment then
      -- Identical process directories can have different assignments.
      dirs[p.block_id] = Model.placement_key(p.assignment)
    end
  end
  if same then
    for dir, tag in pairs(opts.dirs) do
      if dirs[dir] ~= tag then
        same = false
        break
      end
    end
    for dir in pairs(dirs) do
      if not opts.dirs[dir] then
        same = false
        break
      end
    end
  end
  if same then
    return data
  end
  data.catalog = { repos = groups, roots = roots, dirs = dirs }
  local function root(dir)
    if roots[dir] == nil then
      roots[dir] = Git.root(dir) or false
    end
    return roots[dir]
  end
  local function discover(top)
    if not top or checked[top] then
      return
    end
    checked[top] = true
    local repo, err = Git.list(top)
    if not repo then
      warnings[#warnings + 1] = err
      return
    end
    for _, t in ipairs(repo.children) do
      checked[t.path] = true
      trees[t.path] = t
    end
    groups[#groups + 1] = repo
  end
  for _, dir in ipairs(opts.repos or {}) do
    local top = root(dir)
    if not top then
      warnings[#warnings + 1] = "Cannot open " .. Text.short(dir)
    end
    discover(top)
  end
  for _, p in ipairs(items) do
    if opts.discover ~= false or p.current then
      p.root = root(p.dir)
      discover(p.root)
    end
    if p.assignment and opts.discover ~= false then
      local places = { p.assignment }
      for _, item in ipairs(p.assignment.related or {}) do
        places[#places + 1] = item
      end
      for _, place in ipairs(places) do
        if not trees[place.path] and root(place.path) == place.path then
          discover(place.path)
        end
      end
    end
  end
  for _, p in ipairs(items) do
    if p.root == nil then
      -- Discovery is off. Don't run Git on unrelated pane directories. A
      -- subdirectory may be a nested repository, so it still needs rev-parse.
      for path in pairs(trees) do
        if p.dir == path or p.dir:sub(1, #path + 1) == path .. "/" then
          p.root = root(p.dir)
          break
        end
      end
    end
  end
  table.sort(groups, function(a, b)
    if a.name == b.name then
      return a.path < b.path
    end
    return a.name:lower() < b.name:lower()
  end)
  return data
end

local function copy(node)
  local result = {}
  for k, v in pairs(node) do
    result[k] = v
  end
  result.children = {}
  return result
end

function M.model(data, previous)
  local catalog = assert(data.catalog or (previous and previous.catalog), "Missing checkout inventory")
  local groups, trees = {}, {}
  for _, r in ipairs(catalog.repos) do
    local repo = copy(r)
    for _, raw in ipairs(r.children) do
      local t = copy(raw)
      local was = previous and previous.index[t.id]
      if not data.catalog and was then
        t.info = was.info
      end
      t.parent = repo
      trees[t.path] = t
      repo.children[#repo.children + 1] = t
    end
    groups[#groups + 1] = repo
  end
  local function registered(place)
    local tree = trees[place.path]
    if tree and not tree.unavailable and tree.parent.id == place.repo then
      return tree
    end
  end
  local linked = {}
  for _, p in ipairs(data.items) do
    local tree = trees[catalog.roots[p.dir]]
    if p.assignment then
      local assigned = registered(p.assignment)
      if assigned then
        tree = assigned
        linked[#linked + 1] = p
      else
        -- A report stands on its primary checkout. Without it, nothing links.
        p.assignment = nil
      end
    end
    if tree then
      Model.add(tree, p)
    end
  end
  -- Panes first. A link is never the reason a tab or a count exists.
  for _, p in ipairs(linked) do
    local home, also = trees[p.assignment.path], {}
    for _, item in ipairs(p.assignment.related or {}) do
      local tree = registered(item)
      if tree and tree ~= home then
        Model.link(tree, p)
        also[#also + 1] = { id = tree.id, repo = tree.parent.name, name = tree.name }
      end
    end
    p.also = also
  end
  local nav = Model.new(groups)
  nav.catalog, nav.known, nav.unknown = catalog, data.known, data.unknown
  nav.warnings, nav.incomplete = data.warnings, data.incomplete
  return nav
end

function M.scan(opts)
  return M.model(M.snapshot(opts))
end

local function source(opts, background)
  local st = M.server(opts)
  local v = call("session.view", { session_id = opts.session_id })
  local expected = opts.viewer or opts.origin
  local window = background and opts.window_id or v.active_window_id
  for _, w in ipairs(v.windows or {}) do
    if w.window_id == window then
      for _, l in ipairs(w.layers or {}) do
        for _, b in ipairs(l.blocks or {}) do
          if b.block_id == expected and local_block(st, b) and not b.availability then
            if opts.viewer and b.owner and b.owner ~= opts.client then
              error("The viewer lost focus. Return to it and try again.", 0)
            end
            if
              (not background and w.focused_block_id ~= expected) or (opts.window_id and opts.window_id ~= w.window_id)
            then
              error("Focus changed. Try again in the active pane.", 0)
            end
            return w, v, st, l
          end
        end
      end
    end
  end
  error("The original terminal changed. Reopen Worktrees.", 0)
end

function M.check_source(opts)
  local w = source(opts)
  return { session_id = opts.session_id, window_id = w.window_id, block_id = w.focused_block_id }
end

-- A palette can give focus back before the viewer's first frame. It may
-- draw in the background, but actions still require a focused source.
function M.check_viewer(opts)
  assert(opts.viewer and opts.window_id)
  source(opts, true)
end

-- A floating layer remembers its last focused block. When the user has
-- split the layer, that can be a different terminal.
local function raise(opts, layer, b)
  local result = call("session.set_layer_state", {
    session_id = opts.session_id,
    layer_id = layer.layer_id,
    state = "normal",
    focus = true,
  })
  if #layer.blocks > 1 then
    result = call("session.focus_block", { session_id = opts.session_id, block_id = b.block_id })
  end
  return { layer_id = layer.layer_id, block_id = b.block_id }, result.revision
end

-- Search only the invoking tab, from front to back, including minimized layers.
function M.resume_browser(opts, last)
  local w, v, st = source(opts)
  for i = #w.layers, 1, -1 do
    local layer = w.layers[i]
    if layer.kind == "floating" then
      for _, b in ipairs(layer.blocks or {}) do
        if local_block(st, b) and not b.availability then
          local known = last and b.block_id == last.block_id and layer.layer_id == last.layer_id
          if known or viewer(b, terminal(opts.session_id, b.block_id, "process")) then
            return raise(opts, layer, b)
          end
        end
      end
    end
  end
  return nil, v.revision
end

-- Only undo a direct hand-back to the invoking pane. A new terminal can
-- also change ownership once while the palette closes.
function M.recover_browser(opts)
  local dest = opts.dest
  local w, v, _, layer = source(opts, true)
  if w.window_id ~= v.active_window_id or w.focused_block_id ~= opts.origin then
    return
  end
  if layer ~= w.layers[#w.layers] or layer.layer_id ~= dest.layer_id or layer.state == "minimized" then
    return
  end
  local changes = v.revision - dest.revision
  if changes ~= 1 and not (dest.created and changes == 2) then
    return
  end
  if os.time() <= dest.expires then
    call("session.focus_block", { session_id = opts.session_id, block_id = opts.viewer })
  end
end

function M.assignment_source(opts)
  source(opts)
  local dir, _, fg = process(opts.session_id, { block_id = opts.origin })
  assert(dir and fg and fg.pid and fg.pid > 0 and fg.name, "Choose a running terminal program.")
  local place, aside, manual = placement(opts, opts.session_id, opts.origin, fg)
  return {
    dir = dir,
    pid = fg.pid,
    name = fg.name,
    label = M.program(fg),
    assignment = manual,
    -- The agent's report, whether in use or set aside by the manual choice.
    report = aside or (not manual and place) or nil,
  }
end

-- choice is a checkout, false for the terminal directory or "agent".
function M.assign(opts, previous, choice)
  local tree = type(choice) == "table" and choice or nil
  if tree then
    local verified, why = Git.verify(tree)
    assert(verified, why)
  end
  local now = M.assignment_source(opts)
  if now.pid ~= previous.pid or now.name ~= previous.name or now.dir ~= previous.dir then
    error("The foreground program changed. Choose again.", 0)
  end
  if
    not Model.same_assignment(previous.assignment, now.assignment)
    or not Model.same_assignment(previous.report, now.report)
  then
    error("The pane assignment changed. Choose again.", 0)
  end
  -- Once an agent has reported, staying with the terminal is a choice to keep.
  local follow = choice == false and now.report ~= nil
  State.assign(opts.instance, opts.origin, now, tree, follow)
  return { block_id = opts.origin, assigned = tree ~= nil, pinned = follow or nil }
end

-- Bind the conversation behind a code to this pane's program and apply
-- what it reported while it waited. The agent's own later reports find the
-- pane through this record, never through focus.
function M.pair(opts, previous, request)
  local now = M.assignment_source(opts)
  if now.pid ~= previous.pid or now.name ~= previous.name then
    error("The foreground program changed. Pair again.", 0)
  end
  local live = State.pairing(request.tag)
  if not live or live.state ~= "pending" or live.code ~= request.code then
    error("That code is no longer waiting. Ask the agent to report again.", 0)
  end
  local fg = { pid = now.pid, name = now.name }
  local same = M.resumes(opts.session_id, opts.origin, fg, request.tag)
  if same == false then
    error("This pane's program reports a different conversation. Check the code.", 0)
  end
  local at = os.time()
  local record = {
    instance = opts.instance,
    pid = now.pid,
    program = now.name,
    agent = live.agent,
    conv = request.tag,
    resume = same or nil,
    method = "paired",
    at = at,
  }
  if live.primary then
    record.primary, record.related = live.primary, live.related
    record.expires = live.seconds and at + live.seconds or nil
  end
  State.save_report(opts.origin, record)
  State.save_pairing(request.tag, { state = "paired", instance = opts.instance, block = opts.origin })
  return {
    block_id = opts.origin,
    paired = true,
    reported = live.primary ~= nil,
    -- The user's earlier choice for this pane still decides where it shows.
    manual = now.assignment ~= nil or nil,
  }
end

-- Determine this while the caller is still connected. A CLI invoking the
-- action may disconnect before the floating terminal starts.
function M.app_client(opts)
  if not opts.client then
    return
  end
  local info = call("client.inspect", { client_id = opts.client })
  local c = info.client
  if c and c.client_id == opts.client and c.info and c.info.kind == "app" and c.connection_state ~= "lost" then
    return info
  end
end

local function check_app(opts)
  if opts.palette then
    return
  end
  local info = M.app_client(opts)
  if info then
    for _, action in ipairs(info.actions or {}) do
      if action.kind == "client" and action.name == "session.select" then
        return
      end
    end
  end
  error("App unavailable. Use Quick Switch in the palette.", 0)
end

local function assigned_to(opts, dest, fg)
  local live = placement(opts, dest.session_id, dest.block_id, fg)
  return Model.same_assignment(dest.assignment, live)
end

local function destination(opts, dest)
  local view = call("session.view", { session_id = dest.session_id })
  for _, w in ipairs(view.windows or {}) do
    if w.window_id == dest.window_id then
      if not dest.block_id then
        return w, view.active_window_id
      end
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          if b.block_id == dest.block_id and not b.availability then
            if dest.assignment then
              local _, _, fg = process(dest.session_id, b)
              if not assigned_to(opts, dest, fg) then
                return
              end
            end
            return w, view.active_window_id
          end
        end
      end
    end
  end
end

-- The app's visible tab and the server's active window can differ. Select
-- the tab first. The app can restore its own remembered split on selection.
local function select_session(opts, dest)
  local switch = dest.session_id ~= opts.session_id or (opts.app and dest.window_id ~= opts.window_id)
  local target = { session_id = dest.session_id, window_id = dest.window_id }
  if not opts.palette and switch then
    local ok, err = rex.call("client.perform", {
      client_id = opts.client,
      session_id = opts.session_id,
      block_id = opts.viewer,
      action = "session.select",
      args = target,
      timeout_ms = 1800,
    })
    if not ok or ok.performed_by ~= opts.client then
      return nil, "Use Quick Switch. " .. tostring(err or "App did not switch tabs.")
    end
    -- The app can take time to answer. The selected split can move or close.
    local w, active = destination(opts, dest)
    if not w then
      return nil, "The selected pane changed or closed. Refresh."
    end
    if not dest.block_id and active ~= dest.window_id then
      call("session.focus_window", target)
    end
  end
  if dest.block_id then
    local focused, why = rex.call("session.focus_block", { session_id = dest.session_id, block_id = dest.block_id })
    if not focused then
      return nil, why or "Could not focus that pane"
    end
  end
  if opts.viewer then
    local w, active = destination(opts, dest)
    if not w or active ~= dest.window_id or (dest.block_id and w.focused_block_id ~= dest.block_id) then
      return nil, "Rex did not focus the selected pane. Refresh."
    end
  end
  return dest
end

local function create(opts, tree, snapshot)
  local label = Text.fit(Text.clean(tree.parent.name .. " · " .. tree.name), 112)
  local initial = Layout.windows(opts, tree.path)
  local key = Git.creation_key(tree, opts.picker and opts.selected.previous)
  if opts.picker then
    label = Text.fit(Text.clean(tree.parent.name), 112)
    initial = { { window_label = Text.fit(tree.name, 112), layout = initial[1].layout } }
    key = "pick." .. key
  end
  local created, err = rex.call("session.create", { label = label, initial_windows = initial, idempotency_key = key })
  if not created or not created.session_id then
    return nil, "Check Rex before retrying. " .. tostring(err or "Unknown creation result.")
  end
  local windows = created.initial_windows or {}
  local primary = windows[1] or {}
  if snapshot.known[created.session_id] then
    return nil, "A session was just opened here. Check its directory and refresh."
  end
  local found = false
  for _, s in ipairs(call("session.list").sessions or {}) do
    if s.session_id == created.session_id then
      found = true
    end
  end
  if not found then
    return nil, "That session recently closed. Try again in a moment."
  end
  return { session_id = created.session_id, session = label, window_id = primary.window_id, created = true }
end

-- Reuse a matching tab in this session before making one. Never move panes.
local function tab(opts, tree, session, preferred)
  if preferred and preferred.session_id == session then
    return select_session(opts, preferred)
  end
  for _, w in ipairs(tree.children) do
    if w.session_id == session and w.target then
      return select_session(opts, w.target)
    end
  end
  local first = Layout.windows(opts, tree.path)[1]
  local new, why = rex.call("session.new_window", {
    session_id = session,
    -- Keep the browser active until the app agrees to show the new tab.
    focus = not opts.app,
    idempotency_key = Git.creation_key(tree, opts.picker and opts.selected.previous) .. "." .. session,
    window_label = Text.fit(Text.clean(opts.picker and tree.name or (tree.parent.name .. " · " .. tree.name)), 112),
    layout = first.layout,
  })
  if not new or not new.window_id then
    return nil, why or "Inspect the current session before retrying."
  end
  -- An idempotency replay returns the first result, even for a closed tab.
  local dest = { session_id = session, window_id = new.window_id, created = true }
  local w, active = destination(opts, dest)
  if not w or (not opts.app and active ~= new.window_id) then
    return nil, "This tab was recently opened. Check your tabs and refresh."
  end
  if opts.app then
    source(opts)
    local shown, reason = select_session(opts, dest)
    if not shown then
      return nil, "Tab created. " .. reason, true
    end
  end
  return dest
end

-- Re-discover after a prompt. Refuse an old selection if the pane was moved,
-- changed directories, or disappeared. Never recreate a tab that went away.
function M.open(opts, selected, in_session)
  local tree = assert(Model.tree(selected))
  source(opts)
  local ok, reason = Git.verify(tree)
  if not ok then
    return nil, reason
  end
  local snapshot = M.scan(opts)
  local current = snapshot.index[tree.id]
  if
    not current
    or current.parent.id ~= tree.parent.id
    or current.name ~= tree.name
    or current.unavailable
    or (selected.created_head and current.head ~= selected.created_head)
  then
    return nil, "Checkout changed. Refresh."
  end
  local dest, owner = current.target, nil
  if opts.picker then
    dest, reason = Picker.resolve(current, selected.target)
    if reason then
      return nil, reason
    end
    owner = Picker.owner(current.parent, opts.session_id)
    if not dest and owner ~= selected.owner then
      return nil, "Project session changed. Reopen Worktrees."
    end
  elseif selected.target then
    dest = snapshot.index[selected.target.id]
    if
      not dest
      or Model.tree(dest) ~= current
      or dest.session_id ~= selected.target.session_id
      or dest.window_id ~= selected.target.window_id
    then
      return nil, "The selected pane moved. Refresh to see its new location."
    end
    if selected.target.completion and dest.completion ~= selected.target.completion then
      return nil, "Completion changed. Refresh before opening."
    end
  end
  if selected.target and dest and not Model.same_assignment(selected.target.assignment, dest.assignment) then
    return nil, "The pane assignment changed. Refresh."
  end
  -- Enter resumes an existing destination wherever it lives. For an unused
  -- checkout it opens a tab here. Explicit t / s request a tab / session.
  if in_session or (in_session == nil and not dest) then
    source(opts)
    if snapshot.incomplete then
      return nil, "Incomplete session list. Refresh before opening."
    end
    return tab(opts, current, opts.session_id, dest)
  end
  if not dest or opts.session_id ~= dest.session_id then
    check_app(opts)
  end
  source(opts)
  if not dest then
    if snapshot.incomplete then
      return nil, "Incomplete session list. Refresh before opening."
    end
    if opts.picker and owner then
      return tab(opts, current, owner)
    end
    if opts.pending and opts.pending[tree.id] then
      return nil, "Already opened. Check the Rex sidebar."
    end
    local err
    dest, err = create(opts, current, snapshot)
    if not dest then
      return nil, err
    end
    opts.pending = opts.pending or {}
    opts.pending[tree.id] = true
  end
  local shown, why = select_session(opts, dest)
  if not shown then
    return nil, why, dest.created
  end
  return {
    session_id = dest.session_id,
    window_id = dest.window_id,
    block_id = dest.block_id,
    created = dest.created or false,
  }
end

-- Rex keeps its own unread mark for a pane and shares it with no one. A
-- result dismissed here would keep that mark. Ask the app that opened the
-- browser to mark the pane read. An older app, a script or an app without
-- Remote Control keeps its mark, and the review here still stands.
local function mark_read(opts, p)
  if not opts.app then
    return false
  end
  local told = rex.call("client.perform", {
    client_id = opts.client,
    session_id = p.session_id,
    block_id = p.block_id,
    action = "client.tab.unread",
    args = { block_id = p.block_id, window_id = p.window_id, unread = false },
    timeout_ms = 1800,
  })
  return told ~= nil and told.performed_by == opts.client
end

-- Dismiss only what was on screen. A live update may be in flight. The
-- third result says whether Rex dropped its own mark as well.
function M.review(opts, p)
  source(opts)
  local current = { session_id = p.session_id, block_id = p.block_id }
  activity(current, nil, true)
  if not p.completion or current.completion ~= p.completion then
    return nil, "Completion changed. Review the updated list."
  end
  local ok, why = State.review(current)
  if not ok then
    return nil, why
  end
  return true, nil, mark_read(opts, p)
end

-- Someone ran a Worktrees action from this pane, so its result is on their
-- screen. Rex has already dropped its own mark there. This is the one visit
-- outside Worktrees that Rex lets us be sure of.
function M.seen(session_id, block_id)
  local current = { session_id = session_id, block_id = block_id }
  activity(current, nil, true)
  if not current.completion then
    return false
  end
  return State.review(current)
end

-- A direct visit is a focus-only operation. Never start a tab or session.
-- Confirm the live block in its original window before touching shared focus.
function M.visit(opts, dest, kind)
  local st = M.server(opts)
  if kind == "return" then
    call("session.attach_all", { event_scope = "session" })
  end
  local v = rex.call("session.view", { session_id = dest.session_id })
  for _, w in ipairs(v and v.windows or {}) do
    if w.window_id == dest.window_id then
      for _, l in ipairs(w.layers or {}) do
        for _, b in ipairs(l.blocks or {}) do
          if b.block_id == dest.block_id and local_block(st, b) and not b.availability then
            if kind ~= "return" then
              local dir, _, fg = process(dest.session_id, b)
              if not dir or dest.dir ~= dir then
                return nil, "The pane changed directories. Try again."
              end
              if dest.assignment and not assigned_to(opts, dest, fg) then
                return nil, "The pane assignment changed. Try again."
              end
              local expected = dest.completion
              activity(dest, fg, kind == "done")
              if kind == "done" then
                if not expected or expected ~= dest.completion then
                  return nil, "Completion changed. Try again."
                end
              elseif not Model.needs_attention(dest) then
                return nil, "The pane is no longer waiting."
              end
            end
            source(opts)
            local focused, err = select_session(opts, dest)
            if not focused then
              return nil, err
            end
            return {
              session_id = dest.session_id,
              window_id = dest.window_id,
              block_id = dest.block_id,
              completion = dest.completion,
            }
          end
        end
      end
    end
  end
  return nil, "The pane moved or closed. No focus change requested."
end

return M
