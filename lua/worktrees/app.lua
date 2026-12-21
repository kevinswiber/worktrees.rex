local Git = require("worktrees.git")
local Host = require("worktrees.host")
local Text = require("worktrees.text")
local Model = require("worktrees.model")
local Route = require("worktrees.route")
local Demo = require("worktrees.demo")

local NO_WAITING = "No panes need attention"
local NO_DONE = "No new completions"
local App = {}
App.__index = App

function App.new(opts)
  if opts.demo then
    opts.completions = true
  end
  local nav = opts.demo and Demo.new() or Host.scan(opts)
  return setmetatable({
    opts = opts,
    nav = nav,
    mode = "browse",
    demo = opts.demo,
    hit = {},
    page = 10,
    plain = os.getenv("NO_COLOR") ~= nil,
  }, App)
end

function App:warn(message)
  self.message, self.error = Text.clean(message), true
end

function App:update(snapshot, automatic)
  if (snapshot.waiting > 0 and self.message == NO_WAITING) or (snapshot.completed > 0 and self.message == NO_DONE) then
    self.message = nil
  end
  local old = self.nav
  local previous = old:selected()
  if not previous then
    -- A zero-result search is still a search when a live update arrives.
    -- Recompute its matches before allowing Enter or the arrow keys.
    if old.query ~= "" then
      snapshot.open = old.open
      snapshot:search(old.query)
    end
    self.nav = snapshot
    return
  end
  snapshot.open, snapshot.top, snapshot.query = old.open, old.top, old.query
  snapshot.cursor = old.cursor
  local anchor = previous
  while anchor and not snapshot.index[anchor.id] do
    anchor = anchor.parent
  end
  if anchor then
    snapshot:rebuild(anchor.id)
    -- A split shrank to one pane, so its tab now represents that pane.
    if snapshot:selected() ~= snapshot.index[anchor.id] and anchor.parent then
      snapshot:rebuild(anchor.parent.id)
    end
  else
    snapshot:rebuild()
  end
  self.nav = snapshot
  if automatic then
    local n = snapshot:selected()
    -- A branch or tab can retain its ID while a split starts waiting or
    -- disappears. Never send the next Enter to a different default pane.
    if
      not n
      or n.id ~= previous.id
      or (n.kind ~= "repo" and (previous.target or n.target) and not Route.same(previous.target, n.target))
      or (
        n.target
        and previous.target
        and (
          not Model.same_assignment(previous.target.assignment, n.target.assignment)
          or (previous.target.completion and previous.target.completion ~= n.target.completion)
        )
      )
    then
      self.message = "Selection changed. Check the highlighted row."
      self.replaced = true
    end
  end
end

function App:refresh()
  if self.demo then
    self.nav = Demo.new()
    return
  end
  self:update(Host.scan(self.opts))
  self.live_error = nil
end

function App:open(n, here)
  if n.kind == "repo" then
    self.nav:fold("toggle")
    return
  end
  if n.kind == "link" then
    -- Enter follows the link to the pane under its own checkout. t and s
    -- keep their meaning for the checkout that shows the link.
    n = here == nil and n.target or Model.tree(n)
  end
  local t = Model.tree(n)
  if t.unavailable then
    self:warn(t.unavailable)
    return
  end
  if self.demo then
    self.message = Demo.open(self.nav, n, here)
    return
  end
  local result, err, created = Host.open(self.opts, n, here)
  if not result then
    self:warn(err)
    if created then
      self:refresh()
    end
  else
    if n.target and n.target.completion and Route.same(n.target, result) then
      require("worktrees.state").review(n.target)
    end
    self.done = true
  end
end

function App:review(n)
  local p = Model.reviewable(n)
  if not p then
    self.message = self.nav.completed > 0 and "Press d to select a new result" or NO_DONE
    return
  end
  if self.demo then
    p.completion = nil
    self.nav:recount()
  else
    local ok, why, told = Host.review(self.opts, p)
    self:refresh()
    if not ok then
      self:warn(why)
      return
    end
    if told then
      self.message = "Reviewed here and in Rex"
      return
    end
  end
  self.message = "Reviewed in Worktrees"
end

function App:finish_creation(err)
  self.mode, self.job = "browse", nil
  local plan = self.plan
  self.plan, self.base = nil, nil
  self:refresh()
  if err then
    self:warn(err)
    return
  end
  local tree = self.nav.index["tree:" .. plan.path]
  if not tree or tree.branch ~= plan.branch or tree.head ~= plan.head then
    self:warn("Worktree added. Check Git before opening " .. plan.path)
    return
  end
  self.nav:reveal(tree)
  local ok, reason = pcall(self.open, self, tree, self.here)
  if not ok or self.error then
    self:warn("Created " .. plan.branch .. ". " .. tostring(reason or self.message))
  end
end

function App:tick()
  if self.job then
    local finished, err = self.job()
    if finished then
      self:finish_creation(err)
      return true
    end
    return false
  end
  if self.demo then
    return false
  end
  local tree = Model.tree(self.nav:selected())
  if self.read and tree and self.inspecting and tree.id == self.inspecting.id and tree.head == self.inspecting.head then
    self.inspecting = tree
  end
  if tree ~= self.inspecting then
    if self.read then
      self.read(true)
      self.read = nil
    end
    self.inspecting, self.delay = tree, 3
  end
  if tree and not tree.info and not tree.unavailable and not self.read then
    self.delay = self.delay - 1
    if self.delay <= 0 then
      self.read = Git.inspect(tree)
    end
  end
  if self.read then
    local info = self.read()
    if info then
      self.read = nil
      tree.info = info
      return true
    end
  end
  return false
end

function App:cancel()
  if self.mode == "search" then
    self.nav.query = ""
    self.nav:rebuild(self.previous)
  end
  self.mode, self.plan, self.base = "browse", nil, nil
end

function App:edit(key, value)
  local new = self.mode == "new"
  local s = new and self.input or self.nav.query
  if key == "text" or key == "paste" then
    if #s + #value <= 160 then
      s = s .. Text.clean(value)
    end
  elseif key == "back" then
    s = Text.backspace(s)
  elseif key == "clear" then
    s = ""
  elseif key == "enter" then
    if new then
      local plan, why = Git.plan(self.base, s, self.demo)
      if not plan then
        self:warn(why)
        return
      end
      self.plan, self.mode, self.here = plan, "confirm", true
    else
      local n = self.nav:selected()
      if n then
        self.mode = "browse"
        if n.kind == "repo" then
          self.nav:reveal(n)
          self.nav.open[n.id] = true
          self.nav:rebuild()
        else
          if n.kind == "pane" and not Model.expandable(n.parent) then
            n = n.parent
          end
          self.nav:reveal(n)
          self:open(n)
        end
      end
    end
    return
  elseif not new and (key == "up" or key == "down" or key == "tab") then
    self.nav:select(self.nav.cursor + (key == "up" and -1 or 1))
    return
  else
    return
  end
  if new then
    self.input = s
  else
    self.nav:search(s)
  end
end

function App:handle(key, value)
  local nav = self.nav
  local n = nav:selected()
  self.message, self.error = nil, false
  if self.replaced then
    self.replaced = false
    if
      key == "enter"
      or key == "click"
      or (
        self.mode == "browse"
        and key == "text"
        and (value == "t" or value == "s" or value == "n" or value == "+" or value == "D")
      )
    then
      self.message = "Selection changed. Check the highlighted row and try again."
      return
    end
  end
  if self.mode == "busy" then
    return
  end
  if key == "interrupt" then
    self.done = true
    return
  end
  if key == "esc" then
    if self.mode ~= "browse" then
      self:cancel()
    elseif self.details then
      self.details = false
    elseif nav.query ~= "" then
      nav:search("")
    else
      self.done = true
    end
    return
  end
  if self.mode == "help" then
    if (key == "text" and value == " " or key == "pgdown") and self.help_pages and self.help_pages > 1 then
      self.help_page = self.help_page % self.help_pages + 1
    else
      self:cancel()
    end
    return
  end
  if self.mode == "new" or self.mode == "search" then
    self:edit(key, value)
    return
  end
  if self.mode == "confirm" then
    if key == "tab" then
      self.here = not self.here
    elseif key == "text" and value == "y" then
      if not self.can_confirm then
        self:warn("Enlarge the window to review the full path.")
        return
      end
      if self.demo then
        self.message = Demo.create(nav, self.plan, self.base, self.here)
        self:cancel()
      else
        Host.check_source(self.opts)
        local job, why = Git.start(self.base, self.plan)
        if not job then
          self:warn(why)
          self:cancel()
          return
        end
        self.job, self.mode = job, "busy"
      end
    else
      self:cancel()
    end
    return
  end
  if key == "text" then
    key = value
  end
  if key == "q" then
    self.done = true
  elseif self.demo and (key == "]" or key == "[" or key == "m") then
    self.message = Demo.shortcut(nav, key)
  elseif key == "i" then
    self.details = not self.details
  elseif key == "?" then
    self.mode, self.help_page = "help", 1
  elseif key == "/" then
    self.previous = n and n.id
    self.mode = "search"
  elseif key == "r" then
    self:refresh()
  elseif key == "!" or key == "tab" then
    if not nav:next_waiting() then
      self.message = NO_WAITING
    end
  elseif key == "d" and self.opts.completions then
    if not nav:next_completed() then
      self.message = NO_DONE
    end
  elseif key == "D" and self.opts.completions then
    self:review(n)
  elseif key == "up" or key == "k" then
    nav:select(nav.cursor - 1)
  elseif key == "down" or key == "j" then
    nav:select(nav.cursor + 1)
  elseif key == "pgup" then
    nav:select(nav.cursor - self.page)
  elseif key == "pgdown" then
    nav:select(nav.cursor + self.page)
  elseif key == "home" or key == "g" then
    nav:select(1)
  elseif key == "end" or key == "G" then
    nav:select(#nav.rows)
  elseif key == "left" or key == "h" then
    nav:fold("left")
  elseif key == "right" or key == "l" then
    nav:fold("right")
  elseif key == " " then
    nav:fold("toggle")
  elseif key == "enter" and n then
    self:open(n)
  elseif key == "t" and n and n.kind ~= "repo" then
    self:open(n, true)
  elseif key == "s" and n and n.kind ~= "repo" then
    self:open(n, false)
  elseif key == "click" then
    local hit = self.hit[value.y]
    if hit and value.x <= hit.width then
      nav:select(hit.index)
      if hit.button and value.x >= hit.button and value.x < hit.button + 3 then
        self:handle("text", "n")
      elseif value.x <= hit.arrow + 1 then
        nav:fold("toggle")
      elseif nav:selected() == n then
        self:open(n)
      end
    end
  elseif (key == "n" or key == "+") and n and self.opts.create ~= false then
    local base = Model.tree(n) or n.children[1]
    if not base or base.unavailable then
      self:warn("Choose an available checkout.")
      return
    end
    self.mode, self.base, self.input = "new", base, ""
  end
end

return App
