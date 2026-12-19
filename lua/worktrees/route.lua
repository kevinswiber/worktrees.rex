-- One interruption, possibly with several waiting panes along the way.
-- Only exact IDs live here. A tab name or the system's focus history may
-- describe another client's work.
local M = {}
local function point(p)
  return { session_id = p.session_id, window_id = p.window_id, block_id = p.block_id }
end
function M.same(a, b)
  return a and b and a.session_id == b.session_id and a.window_id == b.window_id and a.block_id == b.block_id
end
function M.extend(old, from, to)
  local home = from
  if old and M.same(old.at, from) then
    home = old.home
  end
  if M.same(home, to) then
    return nil
  end
  return { home = point(home), at = point(to) }
end
return M
