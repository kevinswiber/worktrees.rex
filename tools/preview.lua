os.getenv = function()
  return nil
end
local App = require("worktrees.app")
local View = require("worktrees.view")
local colors = require("worktrees.screen").palette
local app = App.new({ demo = true })

local function html(s)
  return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

-- The first argument is the JavaScript receiver.
function render(_, key, value, y, w, h)
  if key == "reset" then
    app = App.new({ demo = true })
  elseif key == "click" then
    app:handle("click", { x = value, y = y })
  elseif key ~= "" then
    app:handle(key, value)
  end
  if app.done then
    app = App.new({ demo = true })
    app.message = "Demo restarted. In Rex, q closes the browser."
  end
  local out = {}
  local rows = View.frame(app, w, h)
  local n = app.nav:selected()
  out[1] = '<div data-mode="'
    .. app.mode
    .. '" data-details="'
    .. tostring(app.details or false)
    .. '" data-local="'
    .. tostring(View.offer_local(app, n))
    .. '" data-return="'
    .. tostring(app.nav.route ~= nil)
    .. '">'
  for i, l in ipairs(rows) do
    local hit = app.hit[i]
    local a = hit and (' data-hit="' .. hit.width .. '"') or ""
    out[#out + 1] = '<div class="line" data-y="' .. i .. '"' .. a .. ">"
    l:space()
    for _, r in ipairs(l.runs) do
      local bold = r[4] and ";font-weight:700" or ""
      out[#out + 1] = '<span style="color:#'
        .. colors[r[2]]
        .. ";background:#"
        .. colors[r[3]]
        .. bold
        .. '">'
        .. html(r[1])
        .. "</span>"
    end
    out[#out + 1] = "</div>"
  end
  out[#out + 1] = "</div>"
  return table.concat(out)
end
