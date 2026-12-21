local Host = require("worktrees.host")
local Worker = require("worktrees.worker")
local Route = require("worktrees.route")
local State = require("worktrees.state")
local Text = require("worktrees.text")
local Model = require("worktrees.model")
local Picker = require("worktrees.picker")
local Git = require("worktrees.git")
local M = {}
local source = (debug.getinfo(1, "S").source or ""):gsub("^@", "")
local root = source:match("^(.*)/lua/worktrees/init%.lua$")

-- A GUI server and the terminal it starts can have different PATHs. Reuse
-- Clutch's lookup if it is already running. Standalone installs also need
-- the versioned server bundle. Contents/MacOS/Rex is the GUI, never a CLI.
local function binary()
  local process = package.loaded["clutch.core.process"]
  if type(process) == "table" and type(process.find_rex_cli) == "function" then
    local path = process.find_rex_cli()
    if path then
      return path
    end
  end
  local home = os.getenv("HOME") or ""
  local bundled = "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
  local candidates = {
    home
      .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex",
    bundled,
    home .. bundled,
  }
  local dir = os.getenv("REX_BIN_DIR")
  if dir and dir:sub(1, 1) == "/" then
    table.insert(candidates, 1, dir .. "/rex")
  end
  for _, path in ipairs(candidates) do
    local test = rex.exec({ "/bin/test", "-x", path }, { timeout = 1 })
    if test and test.ok then
      return path
    end
  end
  return "rex"
end

local function context(config, ctx)
  if ctx.server then
    error("Worktrees currently opens from local Rex sessions only.", 0)
  end
  if not ctx.session_id or not ctx.block_id then
    error("Open Worktrees from a terminal.", 0)
  end
  local opts = {
    session_id = ctx.session_id,
    origin = ctx.block_id,
    client = ctx.client_id,
    repos = config.repos,
    discover = config.discover,
    agents = config.agents,
    split = config.split,
    windows = config.windows,
    create = config.create,
  }
  local from = Host.check_source(opts)
  opts.window_id = from.window_id
  local _, socket = Host.server(opts)
  opts.socket = socket
  opts.root = config.root or root
  assert(opts.root and opts.root:sub(1, 1) == "/", "Set opts.root to this plugin's absolute directory.")
  opts.bin = config.rex or binary()
  opts.remember = config.remember
  return opts, from
end

-- Keep the UI calls in this action. Rex cannot yield through pcall.
local function pick(config, ctx, opened)
  local opts = context(config, ctx)
  opts.picker = true
  local nav = Host.model(Worker.call("scan", opts))
  local selected, base, plan = Picker.choose(nav, opts.session_id, config.create ~= false)
  if not selected then
    return
  end
  if plan then
    if base.current then
      -- A task can change projects without changing its terminal directory.
      local current = Host.model(Worker.call("scan", opts)).current
      local live = Model.tree(current)
      if not live or live.id ~= base.id or not Model.same_assignment(nav.current.assignment, current.assignment) then
        error("The starting checkout changed. Reopen Worktrees.", 0)
      end
    end
    Host.check_source(opts)
    local finish, why = Git.start(base, plan, 7)
    if not finish then
      error(Text.clean(why), 0)
    end
    local _, problem = finish(true)
    if problem then
      error(Text.clean(problem), 0)
    end
  end
  -- Repeating the same Rex key after closing a tab returns its old ID.
  -- Only a confirmed creation advances the key. Never replay a command
  -- after a failure and never use these IDs to choose where to focus.
  selected.previous = opened[selected.id]
  opts.selected = selected
  local ok, result = pcall(Worker.call, "open", opts)
  if not ok then
    local prefix = plan and ("Created " .. plan.path .. ". ") or ""
    error(prefix .. Text.clean(result), 0)
  end
  if result.created and result.window_id then
    opened[selected.id] = { session = result.session_id, window = result.window_id }
  end
  rex.client.queue("session.select", { session_id = result.session_id, window_id = result.window_id })
  return result
end

local function assign(config, ctx)
  local opts = context(config, ctx)
  local program = Host.assignment_source(opts)
  opts.picker = true
  local nav = Host.model(Worker.call("scan", opts))
  local choice = Picker.assignment(nav, program, opts.discover ~= false)
  if choice ~= nil then
    return Host.assign(opts, program, choice)
  end
end

-- Focus proves which pane the user means. The code proves which agent.
local function pair(config, ctx)
  local opts = context(config, ctx)
  local program = Host.assignment_source(opts)
  local request = Picker.pair(program, State.requests())
  if request then
    return Host.pair(opts, program, request)
  end
end

local function jump(config, ctx, args)
  local opts = context(config, ctx)
  local nav = Host.model(Worker.call("scan", opts))
  local selected
  if args.path then
    local tree = nav.index["tree:" .. args.path]
    if not tree then
      error("No worktree at that path in this list.", 0)
    end
    selected = { tree = tree, pane = tree.target }
  else
    local items, choices = {}, {}
    for _, repo in ipairs(nav.repos) do
      for _, tree in ipairs(repo.children) do
        if not tree.unavailable then
          local detail = "Open session"
          if tree.target then
            detail = tree.target.session .. " · " .. Model.summary(tree)
          end
          local key = "tree-" .. (#items + 1)
          choices[key] = { tree = tree, pane = tree.target }
          items[#items + 1] = {
            id = key,
            title = Text.clean(repo.name .. "  /  " .. tree.name),
            icon = "branch",
            subtitle = Text.clean(Text.short(tree.path)),
            detail = Text.clean(detail),
          }
          -- An agent that reported this checkout from a pane under another one.
          for _, link in ipairs(Model.links(tree)) do
            local row = Picker.link_row(repo, tree, link)
            row.id = "link-" .. (#items + 1)
            row.detail = Text.clean(link.target.session .. " · " .. Model.summary(link.target))
            choices[row.id] = { tree = Model.tree(link.target), pane = link.target }
            items[#items + 1] = row
          end
        end
      end
    end
    if #items == 0 then
      error(nav.warnings[1] or "Open a Git checkout first or configure repos.", 0)
    end
    if #items > 2000 then
      error("Too many choices. Use the Worktrees browser.", 0)
    end
    local id, why =
      rex.ui.pick({ title = "Switch worktree", placeholder = "Find a repository or branch", items = items })
    if not id then
      if why == "cancelled" then
        return
      end
      error(why or "Picker unavailable", 0)
    end
    selected = choices[id]
  end
  local tree, p = assert(selected).tree, selected.pane
  opts.selected = {
    id = tree.id,
    kind = "tree",
    name = tree.name,
    path = tree.path,
    unavailable = tree.unavailable,
    parent = { id = tree.parent.id },
    target = p and { id = p.id, session_id = p.session_id, window_id = p.window_id, assignment = p.assignment },
  }
  local result = Worker.call("open", opts)
  rex.client.queue("session.select", { session_id = result.session_id, window_id = result.window_id })
  return result
end

-- Config actions on a client share this closure. Store no command text,
-- process data or paths. Reconnects and server reloads start with no route.
local function navigation(config)
  local routes, active = {}, {}
  local function visit(kind, ctx)
    local opts, from = context(config, ctx)
    local client = assert(opts.client, "Run this shortcut from Rex.")
    local route = routes[client]
    if route and (route.instance ~= opts.instance or not Route.same(route.at, from)) then
      routes[client], route = nil, nil
    end
    if kind == "return" then
      if not route then
        return { moved = false, reason = "No return point for this pane" }
      end
      opts.dest = route.home
    end
    local result = Worker.call(kind, opts)
    if result.moved == false then
      return result
    end
    rex.client.queue("session.select", { session_id = result.session_id, window_id = result.window_id })
    if kind == "done" then
      -- Only acknowledge after Rex accepted both the focus and client action.
      local _, warning = State.review(result)
      result.completion, result.warning = nil, warning
    end
    if kind ~= "return" then
      route = Route.extend(route, from, result)
      if route then
        route.instance = opts.instance
      end
      routes[client] = route
    else
      routes[client] = nil
    end
    result.moved = true
    return result
  end
  return function(kind, ctx)
    local id = assert(ctx.client_id, "An initiating Rex client is required")
    if active[id] then
      return { moved = false, reason = "Already switching" }
    end
    active[id] = true
    local ok, result = pcall(visit, kind, ctx)
    active[id] = nil
    if not ok then
      error(Text.clean(result), 0)
    end
    return result
  end
end

local function create_browser(config, ctx, opts, revision)
  local encoded = assert(rex.json.encode(opts))
  local bin, path, socket = opts.bin, opts.root, opts.socket
  local command = {
    -- The new terminal supplies its own REX_BLOCK. Keep the viewer argv
    -- separate from the fixed shell text, including paths containing spaces.
    "/bin/bash",
    "-c",
    'exec -a "worktrees.rex:${REX_BLOCK:?}" /bin/sh "$@"',
    "worktrees.rex",
    path .. "/bin/terminal",
    bin,
    "--autostart=false",
    "-S",
    socket,
    "do",
    "-s",
    ctx.session_id,
    path .. "/bin/view.lua",
    "--args",
    encoded,
  }
  -- The browser fills the tab unless the user asks for a strip beside their work.
  local bounds = { 0, 0, 1, 1 }
  if config.sidebar and not config.bounds then
    local size = rex.call("com.superlogical.terminal.size", { session_id = ctx.session_id, block_id = ctx.block_id })
    -- Keep at least 46 columns when possible. A narrow phone may need
    -- the full width. A split only gives us a lower bound on tab width.
    local columns = size and size.columns or 100
    bounds = { 0, 0, math.min(1, math.max(0.36, 46 / math.max(1, columns))), 1 }
  end
  Host.check_source(opts)
  local layer, err = rex.call("session.new_layer", {
    idempotency_key = "worktrees.browse." .. opts.window_id .. "." .. revision,
    session_id = ctx.session_id,
    window_id = opts.window_id,
    focus = true,
    bounds = config.bounds or bounds,
    layout = rex.layout.block({
      flavor = "com.superlogical.terminal.shell",
      label = "Worktrees",
      options = { command = command, shell = "none", login = false },
    }),
  })
  if not layer then
    error(err or "Could not open Worktrees.", 0)
  end
  return { layer_id = layer.layer_id, block_id = layer.block_ids[1] }, layer.revision
end

local function completions(config)
  return config.completions == true or type(config.done_key) == "string"
end

-- A key or the palette runs an action in the pane the user is looking at.
-- A script or the CLI can name any pane, so those prove nothing. Never let
-- this stop the action itself.
local function seen(config, ctx)
  local shown = ctx.origin == "key" or ctx.origin == "palette"
  if shown and completions(config) and not ctx.server and ctx.session_id and ctx.block_id then
    pcall(Host.seen, ctx.session_id, ctx.block_id)
  end
end

-- The first process visible in a brand-new terminal can still be Rex's
-- launcher. Remember just the last creation to bridge that brief interval.
local last_browser
function M.open(config, ctx)
  local opts = context(config, ctx)
  opts.completions = completions(config)
  opts.app = Host.app_client(opts) ~= nil
  local target, revision = Host.resume_browser(opts, last_browser)
  local created = target == nil
  if created then
    target, revision = create_browser(config, ctx, opts, revision)
    last_browser = target
  end
  -- The app may still be showing another tab after a server-side switch.
  -- Queue on the initiating key/palette action only, never from a script.
  local show = opts.app and (ctx.origin == "key" or ctx.origin == "palette")
  if show then
    rex.client.queue("session.select", { session_id = opts.session_id, window_id = opts.window_id })
  end
  if (show or ctx.origin == "palette") and opts.origin ~= target.block_id then
    Worker.after_open(opts, target, revision, created)
  end
  return target
end

function M.setup(opts)
  opts = opts or {}
  local opened = {}
  -- Every action first counts the pane it was run from as visited.
  local function action(def)
    local run = def.run
    def.run = function(ctx, args)
      seen(opts, ctx)
      return run(ctx, args)
    end
    rex.action(def)
  end
  action({
    name = "worktrees_pick",
    title = "Worktrees…",
    category = "Worktrees",
    description = opts.create == false and "Open or resume a checkout."
      or "Resume a checkout or type a new branch name.",
    keywords = "git branch worktree switch create",
    run = function(ctx)
      return pick(opts, ctx, opened)
    end,
  })
  local function pairing()
    action({
      name = "worktrees_pair",
      title = "Pair Agent with Pane…",
      category = "Worktrees",
      description = "Link the agent in this pane to the code it showed, so it can report its worktrees.",
      keywords = "agent codex claude pair link report worktree identity",
      run = function(ctx)
        return pair(opts, ctx)
      end,
    })
  end
  if opts.picker_only then
    if opts.key then
      rex.bind(opts.key, "worktrees_pick")
    end
    if opts.agents == true then
      pairing()
    end
    return
  end
  action({
    name = "worktrees",
    title = "Browse Worktrees",
    category = "Worktrees",
    description = "Browse Git worktrees, tabs and panes on this machine.",
    keywords = "git branch tree activity",
    run = function(ctx)
      return M.open(opts, ctx)
    end,
  })
  action({
    name = "worktrees_jump",
    title = "Quick Switch Worktree…",
    category = "Worktrees",
    description = "Open or resume a checkout from the command palette.",
    keywords = "git branch worktree",
    args = { path = "string?" },
    run = function(ctx, args)
      return jump(opts, ctx, args or {})
    end,
  })
  action({
    name = "worktrees_assign",
    title = "Assign Pane to Worktree…",
    category = "Worktrees",
    description = "Group this running program with another checkout or follow its terminal directory.",
    keywords = "agent pane worktree pin assign directory project",
    run = function(ctx)
      return assign(opts, ctx)
    end,
  })
  if opts.agents ~= false then
    pairing()
  end
  local switch = navigation(opts)
  action({
    name = "worktrees_next",
    title = "Next Waiting Agent",
    category = "Worktrees",
    description = "Focus the next pane that needs input or reports a failure.",
    keywords = "jump agent question waiting error worktree",
    run = function(ctx)
      return switch("next", ctx)
    end,
  })
  if completions(opts) then
    action({
      name = "worktrees_done",
      title = "Next Completed Task",
      category = "Worktrees",
      description = "Focus the next Done result you haven't reviewed in Worktrees.",
      keywords = "jump agent done review result worktree",
      run = function(ctx)
        return switch("done", ctx)
      end,
    })
    if opts.done_key then
      rex.bind(opts.done_key, "worktrees_done")
    end
  end
  action({
    name = "worktrees_return",
    title = "Return to Previous Task",
    category = "Worktrees",
    description = "Return to the pane you left before the first jump.",
    keywords = "back agent return worktree",
    run = function(ctx)
      return switch("return", ctx)
    end,
  })
  if opts.next_key then
    rex.bind(opts.next_key, "worktrees_next")
  end
  if opts.return_key then
    rex.bind(opts.return_key, "worktrees_return")
  end
  if opts.key then
    rex.bind(opts.key, "worktrees")
  end
  if opts.jump_key then
    rex.bind(opts.jump_key, "worktrees_jump")
  end
end
return M
