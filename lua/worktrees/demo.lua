-- Entirely in memory. Demo keystrokes never reach Git, Rex actions, or a shell.
local Model = require("worktrees.model")
local Route = require("worktrees.route")
local M = {}

function M.new()
  local repos = {}
  local function repo(name)
    local path = "~/src/" .. name
    local r = { kind = "repo", id = "repo:" .. path, name = name, path = path, children = {} }
    repos[#repos + 1] = r
    return r
  end
  local function tree(r, branch, hash, subject, files)
    local main = branch == "main"
    local path = main and r.path or "~/worktrees/" .. r.name .. "/" .. branch
    local t = {
      kind = "tree",
      id = "tree:" .. path,
      name = branch,
      path = path,
      branch = branch,
      head = hash,
      main = main,
      children = {},
      info = { subject = subject, files = files or {} },
    }
    r.children[#r.children + 1] = t
    return t
  end
  local id = 0
  local function pane(t, win, name, state, detail, current)
    id = id + 1
    local p = {
      session = t.name,
      session_id = t.id,
      window = win,
      window_id = t.id .. win,
      block_id = "b" .. id,
      name = name,
      state = state,
      completion = state == "done" and "sample" or nil,
      detail = detail,
      current = current,
      focused = current,
      active = current,
    }
    Model.add(t, p)
    return p
  end
  local c = repo("clutch.rex")
  local main = tree(c, "main", "4855d1b7", "Check Lua API stubs")
  pane(main, "Shell", "fish", "idle")
  local plugin = tree(c, "feat/json-manifests", "ca824675", "Read bounded plugin manifests", {
    { code = " M", name = "lua/clutch/core/manifest.lua" },
    { code = " M", name = "docs/writing-plugins.md" },
    { code = "??", name = "tests/manifest_spec.lua" },
  })
  pane(plugin, "Review", "Codex", "blocked", "Approve the updated hook?")
  pane(plugin, "Review", "nvim", "open", nil, true)
  pane(plugin, "Tests", "luajit", "done", "42 checks passed")
  pane(plugin, "Shell", "fish", "idle")
  local ui = tree(c, "fix/viewer-focus", "6f639cc2", "Keep focus on the invoking client")
  pane(ui, "Viewer", "Claude", "working", "Checking navigation on reopen")
  local ci = tree(c, "chore/ci-matrix", "12f7348f", "Split Windows config checks")
  local s = repo("session-names.rex")
  pane(tree(s, "main", "bd39c0a0", "Remember the first directory"), "Terminal", "fish", "idle")
  local remote = tree(s, "feat/remote-projects", "be7a0064", "Recheck the remote connection")
  local agent = pane(remote, "Agent", "Codex", "working", "Verifying the session host")
  -- This agent started in the main checkout and reported two others. Its
  -- pane sits under the first and the second shows a link to it.
  agent.dir = s.path
  agent.assignment = { source = "agent", agent = "codex", at = os.time() - 240, path = remote.path, repo = s.id }
  agent.also = { { id = ci.id, repo = c.name, name = ci.name } }
  Model.link(ci, agent)
  local ws = repo("workspaces.rex")
  tree(ws, "main", "b63aee61", "Read isolated history")
  pane(
    tree(ws, "feat/checkout-layout", "131e5b21", "Reuse the saved layout"),
    "Layout",
    "Claude",
    "blocked",
    "Which checkout should use this layout?"
  )
  tree(ws, "fix/history", "451fa991", "Handle sparse history")
  local nr = repo("native.rex")
  pane(tree(nr, "main", "8fa26137", "Add a native helper"), "Build", "go", "done", "Tests passed")
  local nav = Model.new(repos)
  nav.open[nav.current.parent.id] = true
  nav:rebuild()
  return nav
end

function M.open(nav, n, here, back)
  local tree = Model.tree(n)
  local p = n.target
  if here or (here == nil and not p) then
    local current = nav.current
    if current and (not p or current.session_id ~= p.session_id) then
      p = nil
      for _, w in ipairs(tree.children) do
        if w.session_id == current.session_id then
          p = w.target
        end
      end
      if not p then
        local id = "demo:" .. current.session_id .. tree.id
        p = {
          session = current.session,
          session_id = current.session_id,
          window = tree.name,
          window_id = id,
          block_id = id,
          name = "fish",
          state = "idle",
        }
        Model.add(tree, p)
      end
    end
  end
  if not p then
    local id = "demo:" .. tree.path
    Model.add(tree, {
      session = tree.name,
      session_id = id,
      window = "Shell",
      window_id = id,
      block_id = id,
      name = "fish",
      state = "idle",
    })
    p = tree.children[1].children[1]
  end
  for _, item in pairs(nav.index) do
    if item.kind == "pane" then
      item.current = false
    end
  end
  nav.route = nil
  p.current = true
  if not back then
    p.completion = nil
  end
  nav:recount()
  nav.open[tree.id] = true
  nav:reveal(Model.expandable(p.parent) and p or p.parent)
  return "Demo  /  " .. p.session .. "  /  " .. p.window .. "  /  " .. p.name
end

function M.shortcut(nav, key)
  local back = key == "["
  local origin = nav.current
  local p
  if back then
    if not nav.route or not Route.same(nav.route.at, origin) then
      return "No return point for this pane"
    end
    p = nav.index["pane:" .. nav.route.home.block_id]
  elseif key == "m" then
    p = nav:completed_after(origin.block_id)
    if not p then
      return "No other new completions"
    end
  else
    p = nav:waiting_after(origin.block_id)
    if not p then
      return "No other panes need attention"
    end
  end
  local route
  if not back then
    route = Route.extend(nav.route, origin, p)
  end
  M.open(nav, p, nil, back)
  nav.route = route
  return (back and "Back to " or "Jumped to ") .. p.name .. "  /  " .. p.session .. "  /  " .. p.window
end

function M.create(nav, plan, base, here)
  local t = {
    kind = "tree",
    id = "tree:" .. plan.path,
    name = plan.branch,
    branch = plan.branch,
    path = plan.path,
    head = base.head,
    info = { subject = base.info.subject, files = {} },
    children = {},
  }
  table.insert(base.parent.children, t)
  nav:recount()
  return M.open(nav, t, here)
end

return M
