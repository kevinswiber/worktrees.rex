-- A cell budget for each column keeps long user-controlled labels out of the next one.
local Text = require("worktrees.text")
local M = {}

M.palette = {
  base = "10151d",
  rail = "151c26",
  cap = "192330",
  hover = "203e40",
  rule = "334151",
  selected = "6de1b7",
  ink = "e2ebf3",
  soft = "abbdcd",
  muted = "8598ac",
  leaf = "81e6bc",
  iris = "b9afff",
  sky = "86c8fa",
  sun = "ffca79",
  rose = "ff928f",
  paper = "ffffff",
}
local color = {}
for key, hex in pairs(M.palette) do
  color[key] =
    table.concat({ tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16) }, ";")
end

local Line = {}
Line.__index = Line

function M.line(width, bg)
  return setmetatable({ bg = bg or "base", left = math.max(0, width), runs = {} }, Line)
end

function Line:put(text, fg, bold, max, bg)
  if self.left <= 0 then
    return self
  end
  local s = Text.fit(Text.clean(text), math.min(self.left, max or self.left))
  if s ~= "" then
    self.runs[#self.runs + 1] = { s, fg or "ink", bg or self.bg, bold or false }
    self.left = self.left - Text.width(s)
  end
  return self
end

function Line:space(n)
  n = math.max(0, math.min(self.left, n or self.left))
  return self:put(string.rep(" ", n))
end

function Line:right(text, fg, bold)
  return self:space(self.left - Text.width(Text.clean(text))):put(text, fg, bold)
end

function Line:join(other)
  self:space()
  other:space()
  for _, r in ipairs(other.runs) do
    self.runs[#self.runs + 1] = r
  end
  return self
end

function Line:string(plain)
  self:space()
  local out = {}
  for _, r in ipairs(self.runs) do
    if not plain then
      out[#out + 1] = "\27[" .. (r[4] and "1" or "22") .. ";38;2;" .. color[r[2]] .. ";48;2;" .. color[r[3]] .. "m"
    end
    out[#out + 1] = r[1]
  end
  if not plain then
    out[#out + 1] = "\27[0m"
  end
  return table.concat(out)
end

-- Write changed rows in one flush. Leaving a stationary tree alone matters on a slow link.
function M.draw(lines, last, plain)
  local cache, buf = {}, {}
  if not last or #last ~= #lines then
    last = {}
    buf[1] = "\27[2J"
  end
  for i, l in ipairs(lines) do
    cache[i] = l:string(plain)
    if last[i] ~= cache[i] then
      buf[#buf + 1] = "\27[" .. i .. ";1H" .. cache[i]
    end
  end
  if #buf > 0 then
    io.write(table.concat(buf))
    io.flush()
  end
  return cache
end

return M
