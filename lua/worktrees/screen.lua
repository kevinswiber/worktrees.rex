-- A cell budget for each column keeps long user-controlled labels out of the next one.
local Text = require("worktrees.text")
local M = {}

-- Leave text and backgrounds at the terminal defaults. The client resolves
-- these ANSI accents and reverse video against its own palette at draw time.
local accents = { muted = 2, rose = 31, leaf = 32, sun = 33, iris = 35, sky = 36 }

local Line = {}
Line.__index = Line

function M.line(width, reverse)
  return setmetatable({ reverse = reverse, left = math.max(0, width), runs = {} }, Line)
end

function Line:put(text, fg, bold, max)
  if self.left <= 0 then
    return self
  end
  local s = Text.fit(Text.clean(text), math.min(self.left, max or self.left))
  if s ~= "" then
    -- Use one contrasting pair for the whole selection, including badges
    -- and padding. Keep the attribute on each run when joining the inspector.
    local attr = self.reverse and 7 or accents[fg] or 0
    if attr == 2 and bold then
      attr = 0
    end
    self.runs[#self.runs + 1] = { s, attr, bold or false }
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
  local out, last = {}, nil
  for _, r in ipairs(self.runs) do
    if not plain and (not last or last[2] ~= r[2] or last[3] ~= r[3]) then
      out[#out + 1] = "\27[0" .. (r[3] and ";1" or "") .. (r[2] == 0 and "" or ";" .. r[2]) .. "m"
      last = r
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
