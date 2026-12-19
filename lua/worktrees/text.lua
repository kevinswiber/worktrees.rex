-- Terminal text is data. Escape controls even in Git subjects, labels and status reports.
local M = {}

local function char(s, i)
  local b = s:byte(i)
  if not b then
    return
  end
  if b < 128 then
    return b, i + 1
  end
  if b < 194 or b > 244 then
    return nil, i + 1
  end
  local n = b < 224 and 2 or b < 240 and 3 or 4
  local u = b % (2 ^ (7 - n))
  for j = i + 1, i + n - 1 do
    local c = s:byte(j)
    if not c or c < 128 or c > 191 then
      return nil, i + 1
    end
    u = u * 64 + c - 128
  end
  if (n == 3 and u < 2048) or (n == 4 and u < 65536) or (u >= 0xd800 and u <= 0xdfff) or u > 0x10ffff then
    return nil, i + 1
  end
  return u, i + n
end

function M.clean(s)
  s = tostring(s or "")
  if not s:find("[^ -~]") then
    return s
  end
  local i, out = 1, {}
  while i <= #s do
    local u, next_i = char(s, i)
    if
      not u
      or u < 32
      or (u >= 127 and u <= 159)
      or (u >= 0x200b and u <= 0x200f)
      or (u >= 0x2028 and u <= 0x202e)
      or (u >= 0x2060 and u <= 0x206f)
      or u == 0x061c
      or u == 0xfeff
      or u == 0xad
    then
      out[#out + 1] = "�"
    else
      out[#out + 1] = s:sub(i, next_i - 1)
    end
    i = next_i
  end
  return table.concat(out)
end

local function cells(u)
  if not u then
    return 1
  end
  if (u >= 0x300 and u <= 0x36f) or (u >= 0xfe00 and u <= 0xfe0f) then
    return 0
  end
  if
    (u >= 0x1100 and u <= 0x115f)
    or (u >= 0x2e80 and u <= 0xa4cf)
    or (u >= 0xac00 and u <= 0xd7a3)
    or (u >= 0xf900 and u <= 0xfaff)
    or (u >= 0xfe30 and u <= 0xfe6f)
    or (u >= 0xff01 and u <= 0xff60)
    or (u >= 0x1f300 and u <= 0x1faff)
    or u >= 0x20000
  then
    return 2
  end
  return 1
end

function M.width(s)
  if not s:find("[^ -~]") then
    return #s
  end
  local i, n = 1, 0
  while i <= #s do
    local u, j = char(s, i)
    n = n + cells(u)
    i = j
  end
  return n
end

function M.fit(s, n)
  if n <= 0 then
    return ""
  end
  if M.width(s) <= n then
    return s
  end
  local i, used = 1, 0
  while i <= #s do
    local u, j = char(s, i)
    used = used + cells(u)
    if used >= n then
      return s:sub(1, i - 1) .. "…"
    end
    i = j
  end
  return s
end

function M.backspace(s)
  return (s:gsub("[^\128-\191][\128-\191]*$", ""))
end

function M.basename(dir)
  return dir:match("([^/]+)/?$") or dir
end

function M.short(dir)
  local home = os.getenv("HOME") or ""
  if home ~= "" and dir:sub(1, #home + 1) == home .. "/" then
    return "~" .. dir:sub(#home + 1)
  end
  return dir
end

return M
