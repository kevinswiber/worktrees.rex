local file = debug.getinfo(1, "S").source:gsub("^@", "")
local root = assert(file:match("^(.*)/bin/worker%.lua$"))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path
local Worker = require("worktrees.worker")
local input = rex.args
local ok, result, err = pcall(Worker.run, input.task, input.opts)
if input.task == "refocus" then
  return
end
if not ok then
  err, result = tostring(result), nil
end
io.write(assert(rex.json.encode({ result = result, error = err })))
io.flush()
