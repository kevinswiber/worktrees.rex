-- rex do .../bin/view.lua, launched by the Rex action or bin/worktrees.
local src = debug.getinfo(1, "S").source:gsub("^@", "")
local root = assert(src:match("^(.*)/bin/view%.lua$"), "Use an absolute path to bin/view.lua")
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path
local Screen = require("worktrees.screen")
local App = require("worktrees.app")
local Keys = require("worktrees.keys")
local View = require("worktrees.view")
local Host = require("worktrees.host")
local State = require("worktrees.state")
local Worker = require("worktrees.worker")
local Text = require("worktrees.text")
local opts = rex.args or {}
local block = os.getenv("REX_BLOCK")

local function dimensions()
  if block and block ~= "" then
    local term = rex.call("com.superlogical.terminal.size", { session_id = opts.session_id, block_id = block })
    if term and term.columns and term.rows and term.columns > 0 and term.rows > 0 then
      return term.columns, term.rows
    end
  end
  return tonumber(os.getenv("COLUMNS")) or 90, tonumber(os.getenv("LINES")) or 24
end

local function get()
  return io.read(1)
end
local function run()
  if not opts.demo then
    opts.viewer = assert(block)
    Host.check_source(opts)
  else
    opts.session_id = rex.session_id
  end
  local app = App.new(opts)
  local save = State.start(opts, app.nav)
  local due, full = os.time() + 2, os.time() + 14
  local poll, prior
  local function monitor()
    if app.demo then
      return false
    end
    local now = os.time()
    if app.mode ~= "browse" and app.mode ~= "search" or (poll and prior ~= app.nav) then
      if poll then
        poll(true)
        poll = nil
      end
      return false
    end
    if not poll and now >= due then
      prior = app.nav
      opts.dirs = nil
      if now < full and #prior.warnings == 0 then
        opts.dirs = prior.catalog.dirs
      end
      local why
      poll, why = Worker.poll(opts)
      opts.dirs = nil
      if not poll then
        app.live_error = why or "Live update unavailable. r to retry."
        due = now + 4
        return true
      end
    end
    if not poll then
      return false
    end
    local data, err = poll()
    if not data and not err then
      return false
    end
    poll = nil
    due = now + 2
    if err or data.incomplete then
      app.live_error = "Live update incomplete. Keeping the previous tree."
      return true
    end
    if data.catalog then
      full = now + 14
    end
    app:update(Host.model(data, prior), true)
    app.live_error = nil
    return true
  end
  local input = {}
  local last
  local width, height = dimensions()
  local redraw, step = true, 0
  while not app.done do
    if step % 15 == 0 then
      local w, h = dimensions()
      if width ~= w or height ~= h then
        width, height, redraw = w, h, true
        last = nil
      end
    end
    local healthy, changed = pcall(monitor)
    if not healthy then
      poll = nil
      app.live_error = "Live update failed. Press r to refresh."
      due = os.time() + 4
      redraw = true
    elseif changed then
      redraw = true
    end
    if app:tick() then
      redraw = true
    end
    if redraw then
      last = Screen.draw(View.frame(app, width, height), last, app.plain)
      redraw = false
    end
    local key, value = Keys.read(get, rex.sleep, input)
    if key then
      local ok, err = pcall(app.handle, app, key, value)
      if not ok then
        app:warn(err)
      end
      redraw = true
    else
      rex.sleep(0.025)
      step = (step + 1) % 15
    end
  end
  if poll then
    poll(true)
  end
  if save then
    save(app.nav)
  end
end

io.write("\27[?1049h\27[?25l\27[?7l\27[?2004h\27[?1000h\27[?1006h\27[2J\27[H  Worktrees    Reading local checkouts…")
io.flush()
local ok, reason = pcall(run)
if not ok then
  io.write("\27[2J\27[H  Worktrees\r\n\r\n  " .. Text.clean(reason) .. "\r\n\r\n  Press any key to close.")
  io.flush()
  while not get() do
    rex.sleep(0.05)
  end
end
