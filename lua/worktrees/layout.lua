-- The window / split / pane shape matches workspaces.rex. Apply the chosen
-- checkout to every leaf. Only explicit local config may supply a command.
local M = {}
local function build(node, path, depth)
  assert(type(node) == "table" and depth < 10, "Expected a pane or split")
  assert((node.pane ~= nil) ~= (node.split ~= nil), "Use either pane or split")
  if node.pane then
    local p = node.pane
    assert(type(p) == "table" and not p.cwd, "Pane directories come from the selected worktree")
    local opts = { cwd = path }
    if p.command then
      assert(type(p.command) == "table" and #p.command > 0, "Expected a list of arguments")
      for _, arg in ipairs(p.command) do
        assert(type(arg) == "string", "Expected a string argument")
      end
      opts.command, opts.shell, opts.login = p.command, "none", false
    end
    return rex.layout.block({ flavor = "com.superlogical.terminal.shell", label = p.label, options = opts })
  end
  local s = node.split
  local ratio = s.ratio or 0.5
  assert(type(ratio) == "number" and ratio > 0 and ratio < 1, "Expected a split ratio between 0 and 1")
  local a, b = build(s.before, path, depth + 1), build(s.after, path, depth + 1)
  if s.direction == "vertical" then
    return rex.layout.vertical(ratio, a, b)
  end
  assert(s.direction == "horizontal", "Expected horizontal or vertical")
  return rex.layout.horizontal(ratio, a, b)
end

function M.windows(options, path)
  local result = {}
  for _, w in ipairs(options.windows or {}) do
    result[#result + 1] = { window_label = w.label, layout = build(w.layout, path, 1) }
  end
  if #result == 0 then
    local function shell()
      return build({ pane = {} }, path, 1)
    end
    local layout = shell()
    if options.split then
      layout = rex.layout.horizontal(0.62, layout, shell())
    end
    result[1] = { layout = layout }
  end
  return result
end
return M
