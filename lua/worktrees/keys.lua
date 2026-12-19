-- Decode terminal keys without treating the tail of an escape sequence as shortcuts.
local M = {}
local named = {
  ["\r"] = "enter",
  ["\n"] = "enter",
  ["\127"] = "back",
  ["\8"] = "back",
  ["\3"] = "interrupt",
  ["\9"] = "tab",
  ["\21"] = "clear",
  ["\4"] = "interrupt",
}
local sequences = {
  A = "up",
  B = "down",
  C = "right",
  D = "left",
  H = "home",
  F = "end",
  ["5~"] = "pgup",
  ["6~"] = "pgdown",
  ["1~"] = "home",
  ["4~"] = "end",
}

-- Input can arrive in several writes. Keep incomplete bracketed pastes out
-- of the shortcut handler, even if a read returns no data between chunks.
local function paste(get, state)
  local chunk = state.paste
  for _ = 1, 4096 do
    local b = get()
    if not b or b == "" then
      return
    end
    chunk.tail = chunk.tail .. b
    if chunk.tail == "\27[201~" then
      state.paste = nil
      return "paste", table.concat(chunk.text)
    end
    if #chunk.tail >= 6 then
      if #chunk.text < 256 then
        chunk.text[#chunk.text + 1] = chunk.tail:sub(1, 1)
      end
      chunk.tail = chunk.tail:sub(2)
    end
  end
end

function M.read(get, wait, state)
  state = state or {}
  if state.paste then
    return paste(get, state)
  end
  local c = get()
  if not c or c == "" then
    return
  end
  local function more()
    local b = get()
    if not b then
      wait(0.016)
      b = get()
    end
    return b
  end
  if c ~= "\27" then
    if named[c] then
      return named[c]
    end
    if c:byte() < 32 then
      return "other"
    end
    local n = c:byte() >= 240 and 4 or c:byte() >= 224 and 3 or c:byte() >= 194 and 2 or 1
    for _ = 2, n do
      c = c .. (more() or "")
    end
    return "text", c
  end
  local intro = more()
  if not intro then
    return "esc"
  end
  if intro ~= "[" and intro ~= "O" then
    return "other"
  end
  local seq = ""
  for _ = 1, 32 do
    local b = more()
    if not b then
      return "other"
    end
    seq = seq .. b
    if b:byte() >= 64 and b:byte() <= 126 then
      break
    end
  end
  if seq == "200~" then
    state.paste = { text = {}, tail = "" }
    return paste(get, state)
  end
  local button, x, y = seq:match("^<(%d+);(%d+);(%d+)M$")
  if button == "0" then
    return "click", { x = tonumber(x), y = tonumber(y) }
  end
  if button == "64" then
    return "up"
  end
  if button == "65" then
    return "down"
  end
  return sequences[seq] or "other"
end
return M
