-- Run under a standalone Lua, or via rex do with an absolute filename.
local path = debug.getinfo(1, "S").source:gsub("^@", "")
local root = path:match("^(.*)/tests/spec%.lua$") or "."
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path
local App = require("worktrees.app")
local Git = require("worktrees.git")
local Text = require("worktrees.text")
local Model = require("worktrees.model")
local View = require("worktrees.view")
local Keys = require("worktrees.keys")
local function eq(a, b)
  assert(a == b, tostring(a) .. " ~= " .. tostring(b))
end
local function frame(a, w, h)
  local rows = View.frame(a, w, h)
  eq(#rows, h)
  local output = {}
  for _, row in ipairs(rows) do
    local plain = row:string(true)
    eq(Text.width(plain), w)
    eq(Text.clean(plain), plain)
    local styled = row:string(false)
    local visible = styled:gsub("\27%[([%d;]+)m", function(codes)
      for code in codes:gmatch("%d+") do
        -- Reset, bold, dim, reverse and ANSI foreground accents only.
        assert(code:match("^[0127]$") or code:match("^3[1-6]$"), "Unexpected SGR " .. code)
      end
      return ""
    end)
    eq(visible, plain)
    output[#output + 1] = plain
  end
  return table.concat(output, "\n")
end
local function key(a, s)
  a:handle("text", s)
end
local function parse(s, reader)
  local i = 0
  return Keys.read(function()
    i = i + 1
    if i <= #s then
      return s:sub(i, i)
    end
  end, function() end, reader)
end

-- NUL protocol. Primary identity comes from Git regardless of the invoking tree.
local fields = {
  "worktree /tmp/work space",
  "HEAD 11111111",
  "branch refs/heads/trunk",
  "",
  "worktree /tmp/other (1)",
  "HEAD 22222222",
  "branch refs/heads/fix/dialog",
  "locked maintenance",
  "",
  "worktree /tmp/lost",
  "HEAD 33333333",
  "detached",
  "prunable missing file",
  "",
  "",
}
local raw = table.concat(fields, "\0")
local repo = assert(Git.parse(raw))
eq(repo.name, "work space")
eq(#repo.children, 3)
eq(repo.children[1].name, "trunk")
eq(repo.children[1].main, true)
eq(Git.find(repo, "/tmp/other (1)").locked, true)
eq(Git.find(repo, "/tmp/lost").unavailable, "Checkout missing")
eq(Git.find(repo, "/tmp/lost").name, "detached · 33333333")
assert(not Git.parse(raw:sub(1, -2)))
assert(not Git.parse("worktree relative\0bare\0\0"))
assert(not Git.parse("worktree /path\0branch refs/heads/b\0\0"))
local bare = assert(Git.parse("worktree /p.git\0bare\0\0worktree /p\nabc\0HEAD aaaa\0detached\0\0"))
eq(#bare.children, 1)
assert(bare.children[1].unavailable)
local files = Git.changes(" M file a\0R  new name\0old name\0?? b\nc\0")
eq(#files, 3)
eq(files[2].name, "new name")
eq(files[3].name, "b�c")
-- A malicious label or message cannot write terminal control codes.
eq(Text.clean("a\27]52;\7\194\155\255\226\128\174"), "a�]52;����")
eq(Text.width("a界e\204\129"), 4)
eq(Text.backspace("abc界"), "abc")
eq(Text.fit("ab界c", 4), "ab…")
eq(parse("\27[D"), "left")
eq(parse("\27"), "esc")
eq(parse("\27[<65;9;2M"), "down")
local input, payload = parse("\27[200~ny\r\27[A\27[201~")
eq(input, "paste")
eq(payload, "ny\r\27[A")
local reader = {}
eq(parse("\27[200~nfeat/", reader), nil)
eq(parse("foo\r", reader), nil)
local finished, text = parse("y\27[201~", reader)
eq(finished, "paste")
eq(text, "nfeat/foo\ry")
local typ, hit = parse("\27[<0;7;4M")
eq(typ, "click")
eq(hit.x, 7)
eq(hit.y, 4)
eq(Model.report(nil), "unknown")
eq(Model.report({}), "open")
eq(Model.report({ { state = "newer-state" } }), "idle")
eq(Model.status({ progress = 40, state = "working" }), "Working  40%")
eq(Model.status({ progress = 0, state = "done" }), "Done")
local state, msg = Model.report({ { state = "working" }, { state = "blocked", msg = "Review" }, { state = "error" } })
eq(state, "blocked")
eq(msg, "Review")
local function pane(s, w, b, activity)
  return { session_id = s, session = s, window_id = w, window = w, block_id = b, name = b, state = activity }
end
local first = repo.children[1]
Model.add(first, pane("s1", "w1", "b1", "working"))
Model.add(first, pane("s1", "w1", "b2", "idle"))
Model.add(first, pane("s2", "w2", "b3", "blocked"))
local nav = Model.new({ repo })
eq(nav.waiting, 1)
eq(nav.running, 1)
eq(first.target.name, "b3")
eq(first.multi, true)
eq(#first.children, 2)
eq(first.children[1].panes, 2)
nav.index["pane:b3"].state = "done"
nav:recount()
eq(nav.waiting, 0)
assert(not nav:next_waiting())
for _, bad in ipairs({
  "-xo",
  "../x",
  "fix/a/b.lock",
  "a/.b",
  "a//b",
  "a..b",
  "a@{b",
  "a..",
  "bad name",
  "a/",
  "a/;echo",
  "fix/dialog",
  string.rep("x", 97),
}) do
  assert(not Git.plan(first, bad, true), bad)
end
eq(Git.plan(first, "feat/one-two", true).path, "/tmp/work space.feat-one-two")
first.head = "000000"
assert(not Git.plan(first, "feat/unborn", true))

-- An async request keeps its activity and stays reachable through a
-- folded branch, the narrow sidebar, search, and both waiting-pane keys.
do
  local app = App.new({ demo = true })
  local tree = app.nav
  local p = tree:waiting_after("outside")
  p.state, p.needs_input, p.detail = "working", true, nil
  tree:recount()
  eq(tree.waiting, 2)
  eq(tree.running, 3)
  eq(Model.tree(p).target, p)
  tree.open = {}
  tree:rebuild()
  eq(tree:waiting_after("outside"), p)
  key(app, "!")
  eq(tree:selected().target.name, "Claude")
  app:handle("tab")
  eq(tree:selected().target, p)
  for _, width in ipairs({ 30, 46, 88, 110 }) do
    assert(frame(app, width, 18):find("Working · Needs input", 1, true))
  end
  tree:search("needs input")
  assert(tree:selected().target == p)
  p.needs_input = nil
  tree:recount()
  eq(tree.waiting, 1)
  eq(tree.running, 3)
  eq(Model.tree(p).target, tree.current)
end

-- Selection reverses the terminal's own defaults. On wide screens the
-- inspector starts on the same line and must not inherit that reversal.
local function check_style(width)
  local app = App.new({ demo = true })
  app.plain = false
  local rows = View.frame(app, width, 18)
  local idx = app.nav.cursor - app.nav.top + 2
  local selected = rows[idx]
  local reversed, cells = false, 0
  for codes, segment in selected:string(false):gmatch("\27%[([%d;]+)m([^\27]*)") do
    for num in codes:gmatch("%d+") do
      if num == "0" then
        reversed = false
      elseif num == "7" then
        reversed = true
      end
    end
    if reversed then
      cells = cells + Text.width(segment)
    end
  end
  eq(cells, app.hit[idx].width)
  eq(reversed, false)
  assert(rows[1]:string(false):find("33m● 2 waiting", 1, true))
  app.plain = true
  local monochrome = frame(app, width, 18)
  assert(monochrome:find("▎>", 1, true) and not monochrome:find("\27", 1, true))
end
check_style(46)
check_style(110)

local a = App.new({ demo = true })
nav = a.nav
eq(nav.total, 10)
eq(nav.waiting, 2)
eq(nav:selected().name, "feat/json-manifests")
assert(not frame(a, 125, 24):find("Use this session", 1, true))
key(a, "h")
eq(nav.open[nav:selected().id], false)
key(a, "h")
key(a, " ")
eq(#nav.rows, 4)
eq(nav:selected().waiting, 1)
key(a, "!")
eq(nav:selected().name, "Layout")
assert(frame(a, 125, 24):find("t Use this session", 1, true))
local saved = nav:bookmark()
local reopened = App.new({ demo = true })
reopened.nav:restore(saved)
eq(reopened.nav:selected().name, "Layout")
eq(reopened.nav.open[nav.repos[1].id], nil)
key(reopened, "!")
eq(reopened.nav:selected().name, "Codex")
eq(nav:waiting_after(nav.current.block_id).name, "Claude")
local update = App.new({ demo = true })
update.nav:restore(saved)
local change = App.new({ demo = true }).nav
table.remove(change.repos[3].children, 2)
change:recount()
update:update(change, true)
eq(update.nav:selected().kind, "repo")
assert(update.replaced)
update:handle("enter")
eq(update.nav:selected().kind, "repo")
assert(update.message:find("Selection changed"))
-- A change of default pane underneath a stable checkout row must not
-- redirect an in-flight Enter. Renames and ordinary status changes are fine.
local shifted = App.new({ demo = true })
local renamed = App.new({ demo = true }).nav
renamed:selected().target.name = "Renamed"
shifted:update(renamed, true)
assert(not shifted.replaced)
local switched = App.new({ demo = true }).nav
switched:selected().target.state = "done"
switched:recount()
shifted:update(switched, true)
assert(shifted.replaced)
shifted:handle("enter")
assert(shifted.message:find("Selection changed"))
-- A search can lose all matches and gain them again while typing.
local filtered = App.new({ demo = true })
key(filtered, "/")
filtered:handle("paste", "Live run")
filtered:update(App.new({ demo = true }).nav, true)
eq(#filtered.nav.rows, 0)
eq(filtered.nav:selected(), nil)
local appeared = App.new({ demo = true }).nav
appeared.current.name = "Live run"
filtered:update(appeared, true)
eq(filtered.nav:selected().name, "Live run")
filtered:update(App.new({ demo = true }).nav, true)
assert(filtered.replaced)
key(filtered, "s")
eq(filtered.nav.query, "Live runs")
eq(#filtered.nav.rows, 0)
local empty = App.new({ demo = true }).nav
for _, p in pairs(empty.index) do
  if p.kind == "pane" and not p.current then
    p.state = "idle"
  end
end
empty.current.state = "blocked"
empty:recount()
eq(empty:waiting_after(empty.current.block_id), nil)
eq(empty:waiting_after("outside").name, "nvim")
empty:next_waiting()
eq(empty:selected().name, "nvim")
-- Navigation through results and questions shares one return point. A
-- preview does not move focus or mark the highlighted result as reviewed.
do
  local browser = App.new({ demo = true })
  local live = browser.nav
  local origin = live.current
  eq(live.completed, 2)
  key(browser, "D")
  eq(live.completed, 2) -- A checkout is not an individual result.
  key(browser, "d")
  eq(live:selected().name, "Tests")
  eq(live.current, origin)
  eq(live.waiting, 2)
  assert(frame(browser, 46, 18):find("D Dismiss", 1, true))
  assert(frame(browser, 110, 24):find("Done · New", 1, true))
  key(browser, "d")
  eq(live:selected().name, "Build")
  eq(live.completed, 2)
  key(browser, "D")
  eq(live.completed, 1)
  eq(live.current, origin)
  eq(live.waiting, 2)
  key(browser, "]")
  eq(live.current.name, "Claude")
  key(browser, "m")
  eq(live.current.name, "luajit")
  eq(live.completed, 0)
  key(browser, "m")
  eq(live.current.name, "luajit")
  key(browser, "[")
  eq(live.current, origin)
  key(browser, "d")
  eq(browser.message, "No new completions")
  local other = App.new({ demo = true })
  key(other, "d")
  local update_done = App.new({ demo = true }).nav
  update_done:completed_after("missing").completion = "newer"
  other:update(update_done, true)
  assert(other.replaced)
  key(other, "D")
  assert(other.message:find("Selection changed", 1, true))
  eq(other.nav.completed, 2)
end

local trail = App.new({ demo = true })
key(trail, "]")
eq(trail.nav.current.name, "Claude")
key(trail, "]")
eq(trail.nav.current.name, "Codex")
key(trail, "[")
eq(trail.nav.current.name, "nvim")
eq(trail.nav.route, nil)
local start = trail.nav.current
key(trail, "]")
key(trail, "!")
eq(trail.nav:selected().name, "Codex")
assert(trail.nav.current ~= start)
local again = App.new({ demo = true }).nav
again:restore({ version = 1, selected = "bogus", expanded = { "bogus" } })
eq(again:selected().name, "feat/json-manifests")
assert(frame(a, 42, 11):find("1 waiting", 1, true))
assert(frame(a, 46, 18):find("Which checkout should use this layout?", 1, true))
assert(frame(a, 46, 18):find("! Waiting", 1, true))
key(a, "i")
assert(frame(a, 42, 11):find("Which checkout", 1, true))
a:handle("esc")
eq(a.details, false)
key(a, "/")
a:handle("paste", "updated hook")
eq(nav:selected().name, "Codex")
a:handle("esc")
eq(nav:selected().name, "Layout")
key(a, "/")
a:handle("paste", "ci-matrix")
eq(nav:selected().name, "chore/ci-matrix")
a:handle("enter")
eq(nav.query, "")
eq(nav:selected().kind, "tab")
eq(nav:selected().current, true)
local previous = nav:selected().session_id
key(a, "r")
nav = a.nav
frame(a, 108, 24)
local plus = assert(a.hit[2].button)
a:handle("click", { x = plus, y = 2 })
eq(a.mode, "new")
eq(a.base.name, "main")
a:handle("paste", "feat/ui-demo")
a:handle("enter")
eq(a.mode, "confirm")
assert(frame(a, 32, 7):find("Enlarge", 1, true))
key(a, "y")
eq(nav.total, 10)
eq(a.mode, "confirm")
assert(frame(a, 110, 24):find("Tab here", 1, true))
a:handle("tab")
assert(frame(a, 110, 24):find("New session", 1, true))
a:handle("paste", "y")
eq(nav.total, 10)
eq(a.mode, "browse")
key(a, "n")
a:handle("paste", "feat/final")
a:handle("enter")
frame(a, 108, 24)
key(a, "y")
eq(nav.total, 11)
eq(nav:selected().session_id, previous)
eq(Model.tree(nav:selected()).branch, "feat/final")
key(a, "t")
eq(#Model.tree(nav:selected()).children, 1)
local disabled = App.new({ demo = true, create = false })
key(disabled, "n")
key(disabled, "+")
frame(disabled, 120, 27)
eq(disabled.mode, "browse")
eq(disabled.hit[2].button, nil)

-- Rows always occupy their exact terminal width, including Unicode and two columns.
a = App.new({ demo = true })
a.nav:selected().name = "工作树 \27]0;sneaky\7 " .. string.rep("long", 48)
for _, k in ipairs({ "!", "i", "i", "?", "?", "/", "esc", "n" }) do
  if k == "esc" then
    a:handle(k)
  else
    key(a, k)
  end
  for _, size in ipairs({
    { 0, 0 },
    { 1, 1 },
    { 28, 5 },
    { 30, 6 },
    { 39, 11 },
    { 72, 18 },
    { 87, 25 },
    { 88, 14 },
    {
      98,
      17,
    },
    {
      129,
      29,
    },
  }) do
    frame(a, size[1], size[2])
  end
end
-- A pane called by its program's own title: the program leads, and the
-- title finds it in a search, whether the row is a tab or a pane in a split.
do
  local titled = App.new({ demo = true })
  local single, split
  for _, n in pairs(titled.nav.index) do
    if n.kind == "tab" and n.panes == 1 and not n.target.assignment and not single then
      single = n
    elseif n.kind == "tab" and n.panes > 1 and not split then
      split = n
    end
  end
  assert(single and split, "The demo needs a single tab and a split tab")
  single.name, single.target.name, single.target.title = "Fix the parser", "claude", "Fix the parser"
  single.target.program = nil
  local second = split.children[2]
  second.title, second.program = "Other thread", "codex"
  key(titled, "/")
  titled:handle("paste", "fix the par")
  local out = frame(titled, 120, 27)
  assert(out:find("claude · Fix the parser", 1, true), out)
  assert(not out:find("Other thread", 1, true))
  titled:handle("esc")
  key(titled, "/")
  titled:handle("paste", "other thr")
  out = frame(titled, 120, 27)
  assert(out:find("codex · Other thread", 1, true), out)
  -- An untitled row is unchanged.
  second.title = nil
  eq(#titled.nav:rows_for("other thr"), 0)
end
print("PASS  Git records, input safety, nested navigation, activity, layout and demo creation")
