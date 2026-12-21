local M = {}
local Nav = {}
Nav.__index = Nav

M.label = {
  blocked = "Needs input",
  error = "Failed",
  working = "Working",
  done = "Done",
  idle = "Idle",
  unknown = "Unknown",
  open = "Open",
  closed = "On disk",
}
local rank = { blocked = 6, error = 5, working = 4, done = 3, unknown = 2, idle = 1, open = 0, closed = -1 }

function M.report(records)
  if not records then
    return "unknown"
  end
  local state, detail, program, progress, owner = "open"
  for _, r in ipairs(records) do
    local status = rank[r.state] and r.state or "idle"
    if rank[status] > rank[state] then
      state, detail = status, r.msg or r.title or r.kind
      program, progress, owner = r.effective_app or r.app, r.progress, r.owner
    end
  end
  return state, detail, program, progress, owner
end

-- Attention and progress can overlap. Keep the program's reported state.
function M.needs_attention(p)
  return p.state == "blocked" or p.state == "error" or (p.state == "working" and p.needs_input == true)
end

-- A single-pane tab represents its pane. Never dismiss a whole group.
function M.reviewable(n)
  if n and (n.kind == "pane" or (n.kind == "tab" and n.panes == 1)) and n.target.completion then
    return n.target
  end
end

function M.summary(n)
  if n.state == "working" and (n.target or n).needs_input then
    return M.label.working .. " · " .. M.label.blocked
  end
  return M.label[n.state]
end

function M.status(p)
  local label = M.summary(p)
  if p.completion then
    return label .. " · New"
  end
  if p.progress and p.progress >= 0 and p.progress <= 100 and (p.state == "working" or p.state == "blocked") then
    return label .. "  " .. p.progress .. "%"
  end
  return label
end

-- The checkouts an agent reported besides its primary one, in order.
local function related(a)
  local paths = {}
  for i, item in ipairs(a.related or {}) do
    paths[i] = item.repo .. "\0" .. item.path
  end
  return table.concat(paths, "\0")
end

-- An agent can be replaced in the same pane and the same checkout. A report
-- and a manual choice for the same checkout are still different placements.
function M.same_assignment(a, b)
  if not a or not b then
    return a == b
  end
  return a.repo == b.repo
    and a.path == b.path
    and a.pid == b.pid
    and a.program == b.program
    and a.source == b.source
    and a.follow == b.follow
    and related(a) == related(b)
end

-- Rescan Git when a pane's placement changes, even in the same directory.
function M.placement_key(a)
  return (a.source or "") .. "\0" .. a.path .. "\0" .. related(a)
end

function M.add(tree, p)
  local tab
  for _, w in ipairs(tree.children) do
    if w.session_id ~= p.session_id then
      tree.multi = true
    end
    if w.session_id == p.session_id and w.window_id == p.window_id then
      tab = w
    end
  end
  if not tab then
    tab = {
      kind = "tab",
      id = tree.id .. "\0" .. p.session_id .. "\0" .. p.window_id,
      window_id = p.window_id,
      session_id = p.session_id,
      session = p.session,
      name = p.window,
      children = {},
    }
    tree.children[#tree.children + 1] = tab
  end
  p.kind, p.id, p.children = "pane", "pane:" .. p.block_id, {}
  tab.children[#tab.children + 1] = p
end

-- A second way to reach a pane that lives under another checkout. Links stay
-- out of children, so no count, default target or Next stop sees them twice.
function M.link(tree, p)
  tree.links = tree.links or {}
  tree.links[#tree.links + 1] = {
    kind = "link",
    id = "link:" .. p.block_id .. ":" .. tree.id,
    pane = p,
    name = p.name,
    session = p.session,
    children = {},
  }
end

function M.links(n)
  return n.links or {}
end

-- One pane can report a parent and several child tasks. Count that pane at most once.
local function aggregate(n, parent, index, nav)
  n.parent = parent
  index[n.id] = n
  if n.kind == "pane" then
    if n.current then
      nav.current = n
    end
    n.target = n
    n.state = n.state or "open"
    n.panes = 1
    n.waiting = M.needs_attention(n) and 1 or 0
    n.running = n.state == "working" and 1 or 0
    n.completed = n.completion and 1 or 0
    return
  end
  n.target, n.current, n.state = nil, false, "closed"
  n.panes, n.waiting, n.running, n.completed = 0, 0, 0, 0
  for _, link in ipairs(M.links(n)) do
    link.parent, link.target, link.current = n, link.pane, false
    link.state, link.panes, link.waiting, link.running, link.completed = "open", 0, 0, 0, 0
    index[link.id] = link
  end
  for _, child in ipairs(n.children) do
    aggregate(child, n, index, nav)
    n.panes = n.panes + child.panes
    n.waiting = n.waiting + child.waiting
    n.running = n.running + child.running
    n.completed = n.completed + child.completed
    if child.current then
      n.current = true
    end
    if rank[child.state] > rank[n.state] then
      n.state = child.state
    end
    -- Within a group, consider blocked panes, errors and working panes
    -- with a request in that order. Otherwise preserve existing focus.
    local p = child.target
    if p then
      local score = (p.waiting > 0 and rank[p.state] * 10 or 0)
        + (p.current and 4 or 0)
        + (p.active and 2 or 0)
        + (p.focused and 1 or 0)
      if not n.target or score > n.score then
        n.target, n.score = p, score
      end
    end
  end
end

function M.tree(n)
  while n and n.kind ~= "tree" do
    n = n.parent
  end
  return n
end

function M.repo(n)
  while n and n.kind ~= "repo" do
    n = n.parent
  end
  return n
end

function M.expandable(n)
  if #M.links(n) > 0 then
    return true
  end
  return #n.children > 0 and not (n.kind == "tab" and #n.children == 1)
end

local function matches(n, query)
  local text = n.name
    .. " "
    .. (n.session or "")
    .. " "
    .. (n.path or "")
    .. " "
    .. (n.detail or "")
    .. " "
    .. M.summary(n)
    .. " "
    .. (n.program or "")
    .. " "
    .. (n.assignment and n.assignment.agent or "")
    .. " "
    .. (n.title or "")
  if n.kind == "link" then
    -- Find a linked agent by its own name or by the checkout it works from.
    local p = n.target
    local home = M.tree(p)
    text = text .. " " .. (p.program or "") .. " " .. (p.assignment and p.assignment.agent or "")
    text = text .. " " .. home.parent.name .. " " .. home.name
  end
  return text:lower():find(query, 1, true) ~= nil
end

function Nav:rows_for(query)
  local rows = {}
  local function append(n, inherited)
    local pass = query == "" or inherited or matches(n, query)
    local at = #rows + 1
    rows[at] = n
    local expand = M.expandable(n) and self.open[n.id]
    if query ~= "" then
      expand = #n.children > 0 or #M.links(n) > 0
    end
    if expand then
      for _, child in ipairs(n.children) do
        append(child, pass)
      end
      for _, link in ipairs(M.links(n)) do
        append(link, pass)
      end
    end
    if not pass and #rows == at then
      rows[at] = nil
    end
  end
  for _, repo in ipairs(self.repos) do
    append(repo, false)
  end
  return rows
end

function Nav:select(i)
  if #self.rows == 0 then
    self.cursor = 0
    return
  end
  self.cursor = math.min(math.max(1, i), #self.rows)
end

function Nav:selected()
  return self.rows[self.cursor]
end

function Nav:rebuild(wanted)
  local prev = self:selected()
  local key = wanted or (prev and prev.id)
  self.rows = self:rows_for(self.query:lower())
  for i, n in ipairs(self.rows) do
    if n.id == key then
      self:select(i)
      return
    end
  end
  self:select(self.cursor)
end

function Nav:recount()
  self.index = {}
  self.total, self.waiting, self.running, self.completed = 0, 0, 0, 0
  self.current = nil
  for _, r in ipairs(self.repos) do
    aggregate(r, nil, self.index, self)
    self.total = self.total + #r.children
    self.waiting, self.running = self.waiting + r.waiting, self.running + r.running
    self.completed = self.completed + r.completed
  end
end

function Nav:load(repos)
  local first_load = not self.repos
  self.repos = repos
  self:recount()
  local initial
  for _, r in ipairs(repos) do
    for _, t in ipairs(r.children) do
      if t.current then
        initial = t
      end
    end
  end
  if first_load then
    initial = initial or (repos[1] and repos[1].children[1])
    if initial then
      self.open[initial.parent.id] = true
      self.open[initial.id] = true
    end
  end
  self:rebuild(first_load and initial and initial.id)
end

function Nav:reveal(n)
  if not n then
    return
  end
  self.query = ""
  local parent = n.parent
  while parent do
    self.open[parent.id] = true
    parent = parent.parent
  end
  self:rebuild(n.id)
end

function Nav:fold(key)
  local n = self:selected()
  if not n then
    return
  end
  if self.query ~= "" then
    if n.kind == "pane" and not M.expandable(n.parent) then
      n = n.parent
    end
    self:reveal(n)
    return
  end
  if
    M.expandable(n)
    and (key == "toggle" or (self.open[n.id] and key == "left") or (not self.open[n.id] and key == "right"))
  then
    self.open[n.id] = not self.open[n.id]
    self:rebuild()
  elseif key == "left" and n.parent then
    self:rebuild(n.parent.id)
  elseif key == "right" and self.open[n.id] then
    self:select(self.cursor + 1)
  end
end

function Nav:search(q)
  self.query = q
  self:rebuild()
  if q ~= "" then
    -- A tab called "Ask" should beat every branch containing "task".
    -- Keep the result tree in its usual order and move only the cursor.
    local needle = q:lower()
    local best, index = 0, nil
    for i, n in ipairs(self.rows) do
      if n.kind ~= "repo" and matches(n, needle) then
        local name = n.name:lower()
        local score = 1
        if name == needle then
          score = 5
        elseif (n.program or ""):lower() == needle or (n.session or ""):lower() == needle then
          score = 4
        elseif name:sub(1, #needle) == needle then
          score = 3
        elseif name:find(needle, 1, true) then
          score = 2
        end
        if score > best then
          best, index = score, i
        end
      end
    end
    if index then
      self:select(index)
    end
  end
end

-- Use pane IDs even for a single-pane tab and for a folded checkout. Start
-- after the anchor in the full tree, wrapping once without visiting it again.
local function after(self, block, field)
  local passed = false
  local first
  for _, r in ipairs(self.repos) do
    for _, t in ipairs(r.children) do
      for _, w in ipairs(t.children) do
        for _, p in ipairs(w.children) do
          if p.block_id == block then
            passed = true
          elseif p[field] > 0 and not t.unavailable then
            if passed then
              return p
            end
            first = first or p
          end
        end
      end
    end
  end
  return first
end

function Nav:waiting_after(block)
  return after(self, block, "waiting")
end

function Nav:completed_after(block)
  return after(self, block, "completed")
end

local function reveal_next(self, field)
  local selected = self:selected()
  local anchor = self.current
  if
    selected
    and (selected.kind == "pane" or selected.kind == "link" or (selected.kind == "tab" and #selected.children == 1))
  then
    anchor = selected.target
  end
  local next_item = after(self, anchor and anchor.block_id, field)
  -- Unlike a direct jump, the browser can preview the current pane.
  if not next_item and anchor and anchor[field] > 0 and not M.tree(anchor).unavailable then
    next_item = anchor
  end
  if not next_item then
    return false
  end
  self:reveal(M.expandable(next_item.parent) and next_item or next_item.parent)
  return true
end

function Nav:next_waiting()
  return reveal_next(self, "waiting")
end

function Nav:next_completed()
  return reveal_next(self, "completed")
end

-- Save only row identities and disclosure state. A restored ID is looked up
-- in the fresh model and never used as a directory, command or focus target.
function Nav:bookmark()
  local current = self:selected()
  local expanded = {}
  for id, value in pairs(self.open) do
    if value and self.index[id] then
      expanded[#expanded + 1] = id
    end
  end
  table.sort(expanded)
  return {
    version = 1,
    expanded = expanded,
    selected = current and current.id,
    checkout = self.current and M.tree(self.current).id,
    top = self.top,
  }
end

function Nav:restore(bookmark)
  if type(bookmark) ~= "table" or bookmark.version ~= 1 or type(bookmark.expanded) ~= "table" then
    return
  end
  local open = {}
  for _, id in ipairs(bookmark.expanded) do
    if type(id) == "string" and self.index[id] then
      open[id] = true
    end
  end
  self.open = open
  local current = M.tree(self.current)
  local item = self.index[bookmark.selected]
  if current and (not item or (current.id ~= bookmark.checkout and M.tree(item) ~= current)) then
    -- Changing checkouts follows the user. Reopening in the same checkout
    -- restores even a deliberate selection in a different folded group.
    self:reveal(current)
  else
    self:rebuild(item and item.id)
    if type(bookmark.top) == "number" then
      self.top = math.max(1, math.floor(bookmark.top))
    end
  end
end

function M.new(repos)
  local nav = setmetatable({ open = {}, cursor = 1, rows = {}, query = "", top = 1 }, Nav)
  nav:load(repos)
  return nav
end

return M
