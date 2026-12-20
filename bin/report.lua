-- rex do .../bin/report.lua, started by bin/worktrees-report. Arguments come
-- through the environment, so a path never needs quoting or a JSON escape.
local file = debug.getinfo(1, "S").source:gsub("^@", "")
local root = assert(file:match("^(.*)/bin/report%.lua$"), "Use an absolute path to bin/report.lua")
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path
local Report = require("worktrees.report")

local function option(name)
  local value = os.getenv("WORKTREES_REPORT_" .. name)
  if value and value ~= "" then
    return value
  end
end

local args = {
  command = option("COMMAND"),
  primary = option("PRIMARY"),
  id = option("ID"),
  agent = option("AGENT"),
  duration = option("FOR"),
  wrapper = tonumber(option("PID") or ""),
  related = {},
}
for dir in (option("RELATED") or ""):gmatch("[^\31]+") do
  args.related[#args.related + 1] = dir
end
local code, result = Report.run(args)
local text = table.concat(result.lines or {}, "\n")
if option("JSON") then
  result.lines, result.ok, result.exit, result.message = nil, code == 0, code, text
  io.stdout:write(assert(rex.json.encode(result)), "\n")
else
  local out = code == 0 and io.stdout or io.stderr
  out:write(text, "\n")
end
io.stdout:flush()
os.exit(code)
