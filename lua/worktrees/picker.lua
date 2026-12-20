-- One native command. Rows carry per-prompt IDs. Only those IDs can select a pane.
-- A request to resume work never gives a waiting agent priority over the editor.
local Git = require("worktrees.git")
local Model = require("worktrees.model")
local Text = require("worktrees.text")
local M = {}

-- The current session wins ties. Git lists the main checkout first, so a
-- different project's main session wins over its linked checkouts.
function M.owner(repo, session)
  local first
  for _, tree in ipairs(repo.children) do
    for _, window in ipairs(tree.children) do
      if window.session_id == session then
        return session
      end
      first = first or window.session_id
    end
  end
  return first
end

-- Keep a split together. A tab contributes its last focused pane in this
-- checkout. If focus is in a different checkout, a single matching pane is
-- still unambiguous. With several matches the user chooses between them.
local function targets(tree)
  local result = {}
  for _, tab in ipairs(tree.children) do
    local focused
    for _, p in ipairs(tab.children) do
      if p.current or p.focused then
        focused = p
        break
      end
    end
    if focused then
      result[#result + 1] = focused
    else
      for _, p in ipairs(tab.children) do
        result[#result + 1] = p
      end
    end
  end
  return result
end

-- The worker has a fresh inventory. Only an explicitly selected target
-- survives a change from one match to several. Never rematch a label.
function M.resolve(tree, target)
  local live = targets(tree)
  if #live > 1 and not (target and target.explicit) then
    return nil, "More than one destination now. Reopen Worktrees to choose."
  end
  if not target then
    return live[1]
  end
  if target.exact then
    -- A link names one pane, even when its tab last focused another.
    live = {}
    for _, tab in ipairs(tree.children) do
      for _, p in ipairs(tab.children) do
        live[#live + 1] = p
      end
    end
  end
  for _, p in ipairs(live) do
    if
      p.id == target.id
      and p.session_id == target.session_id
      and p.window_id == target.window_id
      and (target.exact or p.focused == target.focused)
    then
      return p
    end
  end
  return nil, "The selected pane or its focus changed. Reopen Worktrees."
end

local function item(tree, owner, p, explicit, exact)
  return {
    kind = "tree",
    id = tree.id,
    name = tree.name,
    path = tree.path,
    parent = { id = tree.parent.id, name = tree.parent.name },
    owner = owner,
    target = p and {
      id = p.id,
      session_id = p.session_id,
      window_id = p.window_id,
      focused = p.focused,
      assignment = p.assignment,
      explicit = explicit,
      exact = exact,
    },
  }
end

-- A row for an agent that reported this checkout while its pane lives under
-- another one. The checkout's own row keeps its usual Open or Resume.
function M.link_row(repo, tree, link)
  local p = link.target
  local home = Model.tree(p)
  local agent = Text.clean(p.assignment and p.assignment.agent or p.program or p.name)
  return {
    icon = "terminal",
    title = Text.clean(repo.name .. " / " .. tree.name .. "  ↗ " .. agent),
    subtitle = Text.clean("Works from " .. home.parent.name .. " / " .. home.name),
    detail = "Linked agent",
  }
end

local function ask(prompt)
  local choice, reason, detail = rex.ui.pick(prompt)
  if choice == nil and reason == "no_client" then
    error("Open Worktrees in a connected Rex app.", 0)
  end
  if choice == nil and reason ~= "cancelled" then
    error(Text.clean(detail or reason or "Worktree picker unavailable"), 0)
  end
  return choice
end

-- This changes grouping for one running program. No terminal input, tab
-- creation or focus change is needed, even for a different repository.
function M.assignment(nav, program, allow_path)
  local items, choices = {}, {}
  local manual, report = program.assignment, program.report
  items[1] = {
    id = "follow",
    icon = "terminal",
    title = "Follow terminal directory",
    subtitle = Text.short(program.dir),
    detail = ((manual and manual.follow) or not (manual or report)) and "Current" or nil,
  }
  if report then
    -- Offered only when an agent has reported. Choosing it drops the manual choice.
    items[2] = {
      id = "agent",
      icon = "terminal",
      title = "Follow " .. Text.clean(report.agent or program.label or program.name) .. "'s report",
      subtitle = Text.short(report.path),
      detail = not manual and "Current" or nil,
    }
  end
  for _, repo in ipairs(nav.repos) do
    for _, tree in ipairs(repo.children) do
      if not tree.unavailable then
        local id = "tree-" .. #items
        items[#items + 1] = {
          id = id,
          icon = "branch",
          title = Text.clean(repo.name .. " / " .. tree.name),
          subtitle = Text.short(tree.path),
          detail = manual and manual.path == tree.path and "Assigned" or nil,
        }
        choices[id] = tree
      end
    end
  end
  assert(#items <= 2000, "Too many worktrees. Narrow the configured repositories.")
  local choice = ask({
    title = "Assign " .. Text.clean(program.name) .. " to Worktree",
    placeholder = allow_path and "Choose a checkout or enter its path" or "Choose a checkout",
    allow_other = allow_path,
    items = items,
  })
  if choice == nil then
    return
  elseif choice == "follow" then
    return false
  elseif choice == "agent" and report then
    return "agent"
  elseif allow_path and type(choice) == "table" and type(choice.text) == "string" then
    local path, why = Git.root(choice.text)
    assert(path, Text.clean(why or "Use an absolute checkout path or ~/…"))
    local repo, problem = Git.list(path)
    assert(repo, Text.clean(problem or "Cannot list worktrees"))
    local tree = assert(Git.find(repo, path), "Choose a registered checkout.")
    tree.parent = repo
    return tree
  end
  return assert(choices[choice], "Unknown checkout. Choose again.")
end

-- The agent showed a code in its own pane. The user, focused on that pane,
-- confirms it here. Nothing else decides which pane an agent runs in.
function M.pair(program, requests, now)
  local items, choices = {}, {}
  for _, request in ipairs(requests) do
    local minutes = math.floor(((now or os.time()) - request.created) / 60)
    local wants = "Links this pane, no checkouts yet"
    if request.primary then
      wants = Text.short(request.primary.path)
      if #request.related > 0 then
        wants = wants .. "  + " .. #request.related .. " related"
      end
    end
    items[#items + 1] = {
      id = request.code,
      icon = "terminal",
      title = request.code .. " · " .. Text.clean(request.agent or "agent"),
      subtitle = Text.clean(wants),
      detail = minutes < 1 and "Just now" or (minutes .. " min ago"),
    }
    choices[request.code] = request
  end
  assert(#items > 0, "No agent is waiting to pair. Ask it to report its worktrees, then try again.")
  local choice = ask({
    title = "Pair " .. Text.clean(program.label or program.name) .. " with the agent showing this code",
    placeholder = "Choose the code shown in this pane",
    items = items,
  })
  if choice ~= nil then
    return assert(choices[choice], "Unknown code. Ask the agent to report again.")
  end
end

local function resume(tree, owner)
  local matches = targets(tree)
  if #matches < 2 then
    return item(tree, owner, matches[1])
  end
  assert(#matches <= 2000, "Too many destinations for this checkout.")
  local items, panes, labels = {}, {}, {}
  local mixed = #matches > #tree.children
  for i, p in ipairs(matches) do
    local id = "tab-" .. i
    panes[id] = p
    local location = "Tab " .. (p.tab_index or i)
    if mixed and #p.parent.children > 1 and not p.focused then
      location = location .. " · Pane " .. (p.pane_index or i)
    end
    local title = Text.clean(p.window or p.name)
    local subtitle = location .. " · " .. Text.clean(p.session or "Session")
    if p.name and p.name ~= p.window then
      subtitle = subtitle .. " · " .. Text.clean(p.name)
    end
    local key = title .. "\0" .. subtitle
    local prior = labels[key]
    if prior then
      -- Even the session names can be the same. Show positions in the
      -- current session list only when the rows would otherwise be identical.
      local first = matches[prior]
      items[prior].subtitle = subtitle .. " · Session " .. (first.session_index or prior)
      subtitle = subtitle .. " · Session " .. (p.session_index or i)
    else
      labels[key] = i
    end
    items[i] = {
      id = id,
      icon = "terminal",
      title = title,
      subtitle = subtitle,
      detail = p.current and "Current" or (p.active and "Active" or nil),
    }
  end
  local what = mixed and "Choose a pane" or "Choose a tab"
  local id = ask({ title = what .. " · " .. Text.clean(tree.name), items = items })
  if id == nil then
    return
  end
  return item(tree, owner, assert(panes[id], "Unknown destination. Reopen Worktrees."), true)
end

-- When invoked outside a checkout, creation needs a repository. Only ask
-- when there really is a choice, and never pick from an unrecognised ID.
local function base_for(nav)
  if nav.current then
    return Model.tree(nav.current)
  end
  local items, bases = {}, {}
  for _, repo in ipairs(nav.repos) do
    for _, tree in ipairs(repo.children) do
      if not tree.unavailable then
        local id = "repo-" .. (#items + 1)
        bases[id] = tree
        items[#items + 1] = {
          id = id,
          icon = "folder",
          title = Text.clean(repo.name),
          subtitle = Text.short(tree.path),
          detail = tree.name,
        }
        break
      end
    end
  end
  if #items == 1 then
    return bases[items[1].id]
  end
  local id = ask({ title = "Choose a repository", items = items })
  if id then
    return assert(bases[id], "Unknown repository. Reopen Worktrees.")
  end
end

local function create(nav, session, branch)
  local base = base_for(nav)
  if not base then
    return
  end
  local repo = base.parent
  local owner = M.owner(repo, session)
  for _, tree in ipairs(repo.children) do
    if tree.branch == branch then
      assert(not tree.unavailable, tree.unavailable)
      return resume(tree, owner)
    end
  end
  if nav.incomplete then
    error("Some sessions were unavailable. Reopen Worktrees before creating.", 0)
  end
  local plan, err = Git.plan(base, branch)
  if not plan then
    error(Text.clean(err), 0)
  end
  local id = ask({
    title = "Create " .. branch .. " in " .. Text.clean(repo.name) .. "?",
    items = {
      { id = "cancel", title = "Cancel" },
      {
        id = "create",
        icon = "plus",
        title = "Create from " .. base.name .. " · " .. plan.head:sub(1, 8),
        subtitle = Text.short(plan.path),
        detail = "Create & open",
      },
    },
  })
  if id ~= "create" then
    return
  end
  local selected =
    item({ id = "tree:" .. plan.path, name = plan.branch, path = plan.path, parent = repo, children = {} }, owner)
  selected.created_head = plan.head
  return selected, base, plan
end

function M.choose(nav, session, can_create)
  local current = Model.repo(nav.current)
  local items, choices, trees = {}, {}, 0
  local function add(repo)
    local owner = M.owner(repo, session)
    for _, tree in ipairs(repo.children) do
      if not tree.unavailable then
        -- Number checkouts on their own, so a link row never renames one.
        trees = trees + 1
        local id = "tree-" .. trees
        local count = #targets(tree)
        local action = owner and "New tab" or "Open project"
        if count > 1 then
          action = count .. (count > #tree.children and " choices…" or " tabs…")
        elseif count == 1 then
          action = tree.current and "Current" or "Resume"
        end
        items[#items + 1] = {
          id = id,
          icon = "branch",
          title = Text.clean(repo.name .. " / " .. tree.name),
          subtitle = Text.short(tree.path),
          detail = action,
        }
        choices[id] = { tree = tree, owner = owner }
        for _, link in ipairs(Model.links(tree)) do
          local row = M.link_row(repo, tree, link)
          row.id = "link-" .. trees .. "-" .. (#items + 1)
          items[#items + 1] = row
          choices[row.id] = { link = link }
        end
      end
    end
  end
  if current then
    add(current)
  end
  for _, repo in ipairs(nav.repos) do
    if repo ~= current then
      add(repo)
    end
  end
  if #items == 0 then
    error(nav.warnings[1] or "Open a Git checkout first or configure repos.", 0)
  end
  assert(#items <= 2000, "Too many worktrees. Narrow the configured repositories.")
  local hint = "Find a repository or branch"
  if can_create then
    hint = current and ("Find a worktree or type a new branch in " .. Text.clean(current.name))
      or "Find a worktree or type a new branch"
  end
  local choice = ask({ title = "Worktrees", placeholder = hint, allow_other = can_create, items = items })
  if choice == nil then
    return
  end
  if can_create and type(choice) == "table" and type(choice.text) == "string" and choice.text ~= "" then
    return create(nav, session, choice.text)
  end
  local selected = assert(choices[choice], "Unknown checkout. Reopen Worktrees.")
  if selected.link then
    local p = selected.link.target
    local home = Model.tree(p)
    return item(home, M.owner(home.parent, session), p, true, true)
  end
  return resume(selected.tree, selected.owner)
end

return M
