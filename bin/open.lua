-- One-shot launcher, independent of init.lua. Never guess which client to control.
local file = debug.getinfo(1, "S").source:gsub("^@", "")
local root = assert(file:match("^(.*)/bin/open%.lua$"))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path
local view = assert(rex.call("session.view", { session_id = assert(rex.session_id) }))
local bid = assert(rex.block_id)
for _, w in ipairs(view.windows or {}) do
  if w.window_id == view.active_window_id and w.focused_block_id == bid then
    for _, l in ipairs(w.layers or {}) do
      for _, b in ipairs(l.blocks or {}) do
        if b.block_id == bid then
          local opts = { root = root, rex = rex.args.bin, sidebar = rex.args.sidebar == "yes" }
          if rex.args.dir then
            opts.repos = { rex.args.dir }
          end
          require("worktrees").open(opts, { session_id = view.session_id, block_id = bid, client_id = b.owner })
          return
        end
      end
    end
  end
end
error("Run this in the focused Rex terminal.", 0)
