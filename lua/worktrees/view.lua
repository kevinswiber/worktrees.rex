local Model = require("worktrees.model")
local Screen = require("worktrees.screen")
local Text = require("worktrees.text")
local M = {}
local colors = {
  blocked = "sun",
  error = "rose",
  working = "leaf",
  done = "sky",
  unknown = "muted",
  idle = "muted",
  open = "soft",
  closed = "muted",
}
local indent = { repo = 0, tree = 1, tab = 2, pane = 3, link = 2 }

local function tone(n)
  if n.state == "working" and n.waiting > 0 then
    return "sun"
  end
  return colors[n.state]
end

local function count(n, label)
  return n .. " " .. label .. (n == 1 and "" or "s")
end

local function ago(at)
  local seconds = at and os.time() - at
  if not seconds or seconds < 0 then
    return ""
  elseif seconds < 90 then
    return " just now"
  elseif seconds < 5400 then
    return " " .. math.floor(seconds / 60 + 0.5) .. "m ago"
  elseif seconds < 129600 then
    return " " .. math.floor(seconds / 3600 + 0.5) .. "h ago"
  end
  return " " .. math.floor(seconds / 86400 + 0.5) .. "d ago"
end

-- The checkout a linked pane lives under.
local function home(p)
  local t = Model.tree(p)
  return t.parent.name .. " / " .. t.name, t.parent.name
end

-- The name an agent gave itself, else what Rex knows about the program.
local function agent(p)
  return p.assignment and p.assignment.agent or p.program or p.name
end

-- Say how a pane came to sit outside its terminal directory. From a link,
-- name the checkout that holds the pane instead.
local function placed(p, link)
  local a = p.assignment
  if link then
    return "↗ " .. agent(p) .. " works from " .. home(p)
  elseif a and a.source == "agent" then
    return "↗ Reported by " .. agent(p) .. ago(a.at) .. " · Terminal " .. Text.short(p.dir)
  elseif a then
    return "↗ Assigned · Terminal " .. Text.short(p.dir)
  end
end

local function also(p)
  local names = {}
  for i, item in ipairs(p.also or {}) do
    names[i] = item.repo .. " / " .. item.name
  end
  if #names > 0 then
    return "Also in " .. table.concat(names, ", ")
  end
end

local function header(app, width)
  local nav = app.nav
  local l = Screen.line(width):put("  ⑂  ", "leaf", true):put("Worktrees", "paper", true)
  if app.demo then
    l:put("   DEMO", "iris", true)
  end
  -- Keep requests for input visible first as the sidebar gets narrower.
  local labels, used = {}, 0
  local function add(value, name, color)
    if value == 0 then
      return
    end
    local text = (#labels > 0 and "   " or "") .. "● " .. value .. " " .. name
    local size = Text.width(text)
    if used + size + 2 <= l.left then
      labels[#labels + 1] = { text, color }
      used = used + size
    end
  end
  add(nav.waiting, "waiting", "sun")
  add(nav.completed, "done", "sky")
  add(nav.running, "working", "leaf")
  local total = "   " .. count(#nav.repos, "repo") .. "  /  " .. count(nav.total, "worktree")
  if l.left > Text.width(total) + used + 4 then
    l:put(total, "soft")
  end
  l:space(l.left - used - 2)
  for _, item in ipairs(labels) do
    l:put(item[1], item[2], item[2] ~= "leaf")
  end
  return l
end

local note
function note(n, room)
  if n.kind == "link" then
    -- Show the pane's state without adding it to this checkout's totals.
    return note(n.target, room)
  end
  if n.unavailable then
    return n.prunable and "Missing" or "Unavailable", "rose"
  end
  if n.kind == "repo" and room >= 38 then
    local prefix = count(#n.children, "tree") .. " · "
    if n.waiting > 0 then
      return prefix .. n.waiting .. " waiting", "sun"
    elseif n.completed > 0 then
      return prefix .. n.completed .. " done", "sky"
    elseif n.running > 0 then
      return prefix .. n.running .. " working", "leaf"
    end
  end
  if n.waiting > 0 then
    if room < 30 then
      return "! " .. n.waiting, tone(n)
    end
    if n.kind == "repo" then
      return n.waiting .. " waiting", "sun"
    end
    -- A single-pane tab stands in for its pane in the tree.
    if n.state == "working" and n.panes == 1 and n.kind ~= "tree" and room >= 34 then
      return "● " .. Model.summary(n), "sun"
    end
    return n.state == "error" and "● Failed" or "● Needs input", tone(n)
  end
  if n.completed > 0 then
    if n.kind == "repo" or n.panes > 1 then
      return n.completed .. " done", "sky"
    end
    return "● Done", "sky"
  end
  if n.running > 0 then
    if room < 30 then
      return "●", "leaf"
    end
    if n.kind == "repo" then
      return n.running .. " working", "leaf"
    end
    return "● Working", "leaf"
  end
  if n.kind == "repo" then
    return count(#n.children, "tree"), "muted"
  end
  if n.state == "done" then
    return "✓ Done", "sky"
  end
  if n.locked then
    return "Locked", "iris"
  end
  if n.kind == "tree" then
    if not n.target then
      local links = #Model.links(n)
      if links > 0 then
        return "↗ " .. count(links, "agent"), "iris"
      end
      return "On disk", "muted"
    end
    return count(#n.children, "tab"), "muted"
  end
  if n.kind == "tab" and n.panes > 1 then
    return count(n.panes, "pane"), "muted"
  end
  return "", "muted"
end

local function row(nav, n, width, selected, plain, create)
  local l = Screen.line(width, selected)
  l:put(selected and "▎" or " ", selected and "leaf" or "muted", true)
  if plain and selected then
    l:put(">", "leaf")
  else
    l:space(1)
  end
  l:space(indent[n.kind] * 2)
  local arrow = "· "
  if Model.expandable(n) or (nav.query ~= "" and #n.children > 0) then
    arrow = (nav.open[n.id] or nav.query ~= "") and "▾ " or "▸ "
  elseif n.kind == "tree" then
    arrow = n.main and "⌂ " or "○ "
  elseif n.kind == "tab" then
    arrow = "─ "
  elseif n.kind == "link" then
    arrow = "↗ "
  end
  l:put(arrow, (n.kind == "repo" or n.kind == "link") and "iris" or "muted")
  local badge, fg = note(n, l.left)
  local mark = n.current and (n.kind == "tree" or n.kind == "pane") and " ‹" or ""
  local extra = Text.width(mark .. badge) + 3
  local plus = n.kind == "repo" and create and #n.children > 0 and l.left >= extra + 14
  if plus then
    extra = extra + 4
  end
  if l.left < extra + 8 and n.waiting == 0 and n.running == 0 and n.completed == 0 then
    badge = ""
    extra = Text.width(mark) + 2
  end
  local color = selected and "paper" or (n.kind == "repo" and "iris" or (n.kind == "tree" and "ink" or "soft"))
  local label = n.program or n.name
  -- A pane called by its program's own title says which program first.
  local titled = n.kind == "pane" and n or (n.kind == "tab" and n.panes == 1 and n.target) or nil
  if titled and titled.title then
    label = (n.kind == "pane" and label or titled.name) .. " · " .. titled.title
  end
  if n.kind == "tab" and n.parent.multi then
    label = n.session .. " / " .. label
  end
  if n.kind == "link" then
    local p = n.target
    local full, short = home(p)
    label = agent(p) .. " · "
    label = label .. (Text.width(label .. full) <= l.left - extra and full or short)
  elseif n.target and n.target.assignment and (n.kind == "pane" or (n.kind == "tab" and n.panes == 1)) then
    label = "↗ " .. label
    local links = #(n.target.also or {})
    if links > 0 then
      label = label .. " +" .. links
    end
  end
  l:put(label, color, selected or n.kind == "repo", l.left - extra):put(mark, "leaf", true)
  local button
  if plus then
    button = width - l.left + 2
    l:put("  + ", "leaf", true)
  end
  l:right(badge .. "  ", fg, n.waiting > 0)
  return l, button
end

local function inspector(app, n, width, height)
  local out = {}
  local function add()
    local l = Screen.line(width - 2):space(3)
    out[#out + 1] = l
    return l
  end
  local function section(name, detail)
    add()
    add():put(name, "muted", true):right(detail or "", "muted")
  end
  local function wrap(value, fg, max_lines)
    local rest = Text.clean(value)
    local room = width - 5
    for i = 1, max_lines do
      if i == max_lines or Text.width(rest) <= room then
        add():put(rest, fg)
        return
      end
      local head = Text.fit(rest, room):gsub("…$", "")
      local point = head:match("^.*[/ ]()")
      if point and point > #head / 2 then
        head = head:sub(1, point - 1)
      end
      add():put(head, fg)
      rest = rest:sub(#head + 1)
    end
  end
  local link = n and n.kind == "link"
  local function assignment(p)
    local text = placed(p, link)
    if text then
      wrap(text, "iris", 2)
    end
    local more = not link and also(p)
    if more then
      wrap(more, "iris", 2)
    end
  end
  -- Agents that also work here while their pane lives under another checkout.
  local function visitors(tree, heading)
    local links = Model.links(tree)
    if heading and #links > 0 and #out < height - 3 then
      section("ALSO HERE", count(#links, "agent"))
    end
    for _, item in ipairs(links) do
      if #out >= height - 1 then
        break
      end
      wrap(placed(item.target, true), "iris", 1)
    end
  end
  local repo = Model.repo(n)
  local t = Model.tree(n)
  if height >= 12 then
    add()
  end
  if t and height < 12 then
    add():put(repo.name, "iris", true):put(" / ", "muted"):put(t.name, "paper", true)
    local p = n.target
    if p then
      add():put(Model.status(p), tone(p), true):put("  " .. (p.program or p.name), "soft")
      assignment(p)
      if p.detail and p.detail ~= "" then
        wrap(p.detail, "ink", math.max(1, math.min(3, height - 4)))
      end
      add():put(p.session, "soft"):put(" / ", "muted"):put(p.window, "soft")
    else
      add():put(t.unavailable or "Enter opens a tab here", "soft")
    end
    if not link then
      visitors(t)
    end
    add():put(Text.short(t.path), "soft")
    local info = t.info or {}
    add():put(t.head:sub(1, 8), "sky"):put("  " .. (info.subject or "HEAD"), "ink")
    if info.files then
      add():put(#info.files == 0 and "Clean" or count(#info.files, "changed file"), "muted")
      for _, f in ipairs(info.files) do
        if #out >= height then
          break
        end
        add():put(f.code .. "  ", "sun"):put(f.name, "soft")
      end
    end
  elseif not n then
    add():put("No selection", "soft")
  elseif not t then
    add():put(repo.name, "paper", true)
    add():put(Text.short(repo.path), "soft")
    section("WORKTREES", count(repo.panes, "pane"))
    for _, tree in ipairs(repo.children) do
      if #out >= height then
        break
      end
      local status, fg = note(tree, width)
      add():put(tree.name, "ink", false, width - Text.width(status) - 7):right(status, fg)
    end
  else
    local info = t.info or {}
    add():put(repo.name, "iris", true):put(t.main and "  /  Main checkout" or "  /  Worktree", "muted")
    add():put(t.name, "paper", true)
    local path = Text.short(t.path)
    wrap(path, "soft", app.details and height >= 16 and 3 or 1)
    if t.head then
      add()
      add()
        :put(t.head:sub(1, 8), "sky")
        :put("  ")
        :put(info.subject or (t.detached and "Detached HEAD" or "HEAD"), "ink")
    end
    if n.target then
      local p = n.target
      if link then
        section("LINKED AGENT", "Enter goes there")
      else
        section("REX", count(#t.children, "tab") .. "  ·  " .. count(t.panes, "pane"))
      end
      add():put(p.session, "ink", true):put("  /  ", "muted"):put(p.window, "soft")
      add():put("● ", tone(p)):put(Model.status(p), tone(p), true):put("   " .. (p.program or p.name), "soft")
      assignment(p)
      if p.detail and p.detail ~= "" then
        wrap(p.detail, "ink", math.max(1, math.min(3, height - #out)))
      end
      if not link then
        visitors(t, true)
      end
    elseif t.unavailable then
      section("REX")
      add():put(t.unavailable, "rose")
    else
      section("REX")
      add():put("No open panes", "soft")
      local windows = app.opts.windows
      local msg = app.opts.split and "Enter opens a split tab here." or "Enter opens a tab here."
      add():put(msg, "muted")
      local other = "s opens a separate session."
      if windows and #windows > 0 then
        other = "s opens " .. count(#windows, "configured tab") .. " in a session."
      end
      add():put(other, "muted")
      visitors(t, true)
    end
    if not t.unavailable and #out < height - 2 then
      local files = info.files
      section("CHANGES", files and (#files == 0 and "Clean" or count(#files, "file")) or "")
      if not files then
        add():put(info.error or "Checking…", "muted")
      else
        for i, f in ipairs(files) do
          if #out >= height - 1 and #files > i then
            add():put("+ " .. (#files - i + 1) .. " more", "muted")
            break
          end
          local code = f.code:gsub(" ", "")
          add():put(f.code .. "  ", code == "??" and "leaf" or (code == "D" and "rose" or "sun")):put(f.name, "soft")
        end
      end
    end
  end
  for i = 1, height do
    local x = out[i] or Screen.line(width - 2)
    x:space()
    x:join(Screen.line(2))
    out[i] = x
  end
  return out
end

-- Offer the alternate destination only when Enter would leave this session.
function M.offer_local(app, n)
  local session = app.opts.session_id or (app.nav.current and app.nav.current.session_id)
  return n ~= nil and n.kind ~= "repo" and n.target ~= nil and n.target.session_id ~= session
end

local function hint(app, width)
  local n = app.nav:selected()
  local l = Screen.line(width):space(2)
  if app.mode == "search" then
    return l:put("/  ", "leaf", true):put(app.nav.query):put("▏", "leaf")
  end
  local function key(k, v)
    if l.left >= Text.width(k .. v) + 1 then
      l:put(k, "leaf", true):put(" " .. v, "soft"):space(3)
    end
  end
  if app.mode == "new" then
    key("↵", "Review")
    key("Esc", "Cancel")
    key("Ctrl U", "Clear")
  elseif app.mode == "help" then
    if app.help_pages and app.help_pages > 1 then
      key("Space", "More")
    end
    key("Esc", "Back")
  elseif app.mode == "confirm" then
    key("y", "Create & open")
    key("Tab", "Switch")
    key("Esc", "Cancel")
  elseif app.mode == "busy" then
    l:put("Creating worktree…", "sun")
  else
    local action = n and n.kind == "repo" and (app.nav.open[n.id] and "Fold" or "Expand")
      or (n and n.target and "Resume" or "Open")
    key("↵", action)
    if app.nav.completed > 0 then
      if app.nav.waiting > 0 then
        key("!", "Waiting")
      end
      key("d", "Done")
      if Model.reviewable(n) then
        key("D", "Dismiss")
      end
    end
    key("/", "Find")
    key("i", app.details and "Tree" or "Info")
    if app.nav.waiting > 0 and app.nav.completed == 0 then
      key("!", "Waiting")
    end
    if app.opts.create ~= false then
      key("n", "New")
    end
    if M.offer_local(app, n) then
      key("t", "Use this session")
    end
    key("?", "Keys")
    key("q", "Close")
    key("← →", "Fold")
    key("r", "Refresh")
  end
  return l
end

local function sheet(app, w, h)
  local rows = {}
  local pad = w < 48 and 1 or 3
  local label_width = w < 48 and 11 or 15
  local function add(k, v, fg)
    local l = Screen.line(w):space(pad)
    if v then
      l:put(k, "leaf", true):space(math.max(1, label_width - Text.width(k))):put(v, fg or "ink")
    else
      l:put(k, fg or "paper", true)
    end
    rows[#rows + 1] = l
  end
  local function field(title, value, fg)
    local part = w - pad - label_width - 1
    while #value > 0 do
      local text = Text.fit(value, part)
      if text ~= value then
        text = text:gsub("…$", "")
      end
      add(title, text, fg)
      title = ""
      value = value:sub(#text + 1)
    end
  end
  if app.mode == "help" then
    add("Keyboard & mouse")
    add("↑ ↓   k j", "Move selection")
    add("← →   h l", "Fold or unfold")
    add("Space", "Toggle a group")
    add("Enter", "Resume or open")
    add("t", "Stay in this session")
    add("s", "Use a session")
    add("i", "Toggle details")
    add("!   Tab", "Next waiting pane")
    if app.opts.completions then
      add("d", "Preview next Done")
      add("D", "Dismiss this result")
    end
    if app.demo then
      add("]  m  [", "Waiting, Done, back")
    end
    add("/", "Search all groups")
    add("Esc", "Clear or cancel")
    if app.opts.create ~= false then
      add("n   +", "New from HEAD")
    end
    add("r", "Rescan Git and Rex")
    add("Click", "Select, again opens")
    add("q", "Close browser")
    add("‹", "Current checkout")
    add("↗", "Assigned or linked agent")
    app.help_pages = math.ceil(#rows / h)
    app.help_page = math.min(app.help_page or 1, app.help_pages)
    local offset = (app.help_page - 1) * h
    for i = 1, h do
      rows[i] = rows[i + offset]
    end
  else
    local t = app.base
    if h >= 16 then
      add("")
    end
    add(app.mode == "busy" and "Creating worktree…" or "New worktree")
    if h >= 14 then
      add("")
    end
    field("Repository", t.parent.name)
    field("From", t.name .. "  ·  " .. t.head:sub(1, 8))
    if app.plan then
      field("New branch", app.plan.branch, "leaf")
      field("Directory", app.plan.path)
      field("Open in", app.here and "Tab here" or "New session", "leaf")
      if h >= 14 then
        add("")
      end
      add(app.demo and "Demo only. No files will change." or "Creates a branch and checkout.", nil, "sun")
      app.can_confirm = #rows <= h
      if not app.can_confirm then
        app.message = "Enlarge to review the full plan."
      elseif app.message == "Enlarge to review the full plan." then
        app.message = nil
      end
      if h >= #rows + 3 and app.mode == "confirm" then
        add("")
        add("Tab", app.here and "Use a new session" or "Use a tab here", "soft")
      end
    else
      if h >= 9 then
        add("")
      end
      field("New branch", app.input .. "▏", "leaf")
      if app.input == "" then
        add("", "e.g. feat/sidebar", "muted")
      end
      if h >= 12 then
        add("")
        add("Starts at the selected commit.", nil, "soft")
        add("Uncommitted edits stay here.", nil, "soft")
      end
    end
  end
  for i = 1, h do
    rows[i] = rows[i] or Screen.line(w)
  end
  return rows
end

function M.frame(app, width, height)
  app.can_confirm = false
  local nav = app.nav
  local lines = {}
  app.hit = {}
  if width < 30 or height < 6 then
    for i = 1, height do
      lines[i] = Screen.line(width)
    end
    if lines[1] then
      lines[1]:put("Enlarge window · q exits", "sun")
    end
    return lines
  end
  lines[1] = header(app, width)
  local h = height - 3
  local active = nav:selected()
  local panel = app.mode == "help" or app.mode == "new" or app.mode == "confirm" or app.mode == "busy"
  local wide = width >= 88 and height >= 14
  local rail = wide and math.floor(width * 0.49) or width
  local beside = panel and app.mode ~= "help" and wide and sheet(app, width - rail, h)
  if beside and app.mode == "confirm" and not app.can_confirm then
    beside = nil
  end
  app.page = h
  if panel and not beside then
    local modal = sheet(app, width, h)
    for y = 1, h do
      lines[y + 1] = modal[y]
    end
  elseif app.details and app.mode ~= "search" and not beside then
    local detail = inspector(app, active, width, h)
    for y = 1, h do
      lines[y + 1] = detail[y]
    end
  else
    local right = beside or (wide and inspector(app, active, width - rail, h))
    nav.top = math.max(1, math.min(nav.top, math.max(1, #nav.rows - h + 1)))
    if nav.cursor < nav.top then
      nav.top = math.max(1, nav.cursor)
    end
    if nav.cursor >= nav.top + h then
      nav.top = nav.cursor - h + 1
    end
    for y = 1, h do
      local idx = nav.top + y - 1
      local n = nav.rows[idx]
      local l, button
      if n then
        l, button = row(nav, n, rail, n == active, app.plain, app.opts.create ~= false)
        if not panel then
          app.hit[y + 1] = { index = idx, width = rail, arrow = 3 + indent[n.kind] * 2, button = button }
        end
      else
        l = Screen.line(rail)
        if #nav.rows == 0 and y == 2 then
          l:put(nav.query ~= "" and "   Nothing matched" or "   No Git worktrees found", "ink", true)
        end
        if #nav.rows == 0 and y == 3 then
          l:put(nav.query ~= "" and "   Esc clears the filter." or "   Open a checkout or set repos in opts.", "soft")
        end
      end
      if right then
        l:join(right[y])
      end
      lines[y + 1] = l
    end
  end
  local info = Screen.line(width):space(2)
  local status = app.message or app.live_error
  if not status and nav.warnings then
    status = nav.warnings[1]
  end
  if status then
    info:put(status, app.error and "rose" or "sun")
  elseif app.mode == "search" then
    info:put("Enter to choose a result    Esc to cancel", "soft")
  elseif app.mode == "help" and app.help_pages > 1 then
    info:put("Keys   " .. app.help_page .. " / " .. app.help_pages, "soft")
  elseif not panel and active then
    local t = Model.tree(active)
    local p = active.target
    local place = Text.short(t and t.path or active.path)
    if nav.query ~= "" then
      info:put("/ " .. nav.query .. "   ", "leaf")
    end
    local index = nav.cursor .. " / " .. #nav.rows .. "  "
    if nav.unknown and nav.unknown > 0 and width >= 68 then
      index = nav.unknown .. " without cwd   " .. index
    end
    if not app.details and p and p.needs_input and width < 44 then
      info:put(Model.status(p), "sun", true):put("  " .. (p.program or p.name), "soft")
    elseif not wide and not app.details and p and (p.waiting > 0 or p.completion) and p.detail and p.detail ~= "" then
      -- Surface the question or result while moving through the narrow sidebar.
      -- The full path, checkout and program remain available with i.
      info:put(p.detail, tone(p), true, info.left - 1)
    elseif not wide and not app.details and p and t and (p.assignment or active.kind == "link") then
      -- Lead with what the row cannot show: where the pane really is.
      local text = placed(p, active.kind == "link")
      local _, stop = text:find(" · Terminal ", 1, true)
      if stop then
        info:put(text:sub(1, stop), "iris"):put(text:sub(stop + 1), "soft")
      else
        info:put(text, "iris")
      end
    else
      info:put(place, "soft", false, info.left - Text.width(index) - 1):right(index, "muted")
    end
  end
  lines[height - 1] = info
  lines[height] = hint(app, width)
  return lines
end

return M
