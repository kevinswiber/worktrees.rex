-- Deliberately separate "resume" from "needs input".
package.path = "./lua/?.lua;./lua/?/init.lua;" .. package.path
local Demo = require("worktrees.demo")
local Git = require("worktrees.git")
local Host = require("worktrees.host")
local Model = require("worktrees.model")
local Picker = require("worktrees.picker")
local nav = Demo.new()
local editor = nav.current
local sid = editor.session_id
local work = Model.tree(editor)
local repo = work.parent
local cold = repo.children[4]
local prompts, replies = {}, {}
local rex = { ui = {} }
_G.rex = rex
function rex.ui.pick(q)
  prompts[#prompts + 1] = q
  local reply = table.remove(replies, 1)
  if reply == "escape" then
    return nil, "cancelled"
  end
  if reply == "unsupported" then
    return nil, reply, "No palette"
  end
  return assert(reply, "Unexpected prompt")
end
local function choose(...)
  replies, prompts = { ... }, {}
  return Picker.choose(nav, sid, true)
end

assert(work.target.name == "Codex" and work.waiting == 1 and editor.name == "nvim")
-- The current checkout has a split Review tab, Tests and Shell. All three
-- must be reachable even when a different tab has focus.
local selected = choose("tree-2", "tab-2")
assert(selected.target.id == work.children[2].children[1].id)
assert(#prompts == 2 and #prompts[2].items == 3)
assert(prompts[1].items[2].detail == "3 tabs…")
assert(prompts[2].items[1].title == "Review" and prompts[2].items[1].detail == "Current")
assert(prompts[2].items[2].title == "Tests")
assert(Picker.resolve(work, selected.target).id == selected.target.id)
assert(not Picker.resolve(work, nil))
assert(not choose("tree-2", "escape"))
assert(not pcall(choose, "tree-2", "tab-999"))
assert(not pcall(choose, "tree-2", { text = "feat/ignored" }))
assert(Picker.owner(repo, sid) == sid)
assert(Picker.owner(repo, "outside") == repo.children[1].target.session_id)
assert(choose("tree-2", "tab-1").target.id == editor.id)
assert(prompts[1].items[2].detail == "3 tabs…")
assert(prompts[1].items[1].detail == "Resume")
assert(prompts[1].items[4].detail == "New tab")
assert(prompts[1].items[8].detail == "New tab") -- Its sibling is open in another session.
-- An agent under another checkout reported this one. Its row is extra: the
-- checkout keeps its own row, its number and its New tab.
local link = prompts[1].items[5]
assert(link.title == "clutch.rex / chore/ci-matrix  ↗ codex" and link.detail == "Linked agent")
assert(link.subtitle == "Works from session-names.rex / feat/remote-projects")
local linked = choose(link.id)
assert(linked.target.id == nav.repos[2].children[2].target.id and #prompts == 1)
assert(linked.path == nav.repos[2].children[2].path and linked.target.exact and linked.target.explicit)
assert(choose("tree-7").owner == nav.repos[3].children[2].target.session_id)
assert(Picker.owner({ children = { cold } }, sid) == nil)
assert(#prompts[1].items == 11 and prompts[1].allow_other)
assert(choose({ text = work.branch }, "tab-1").target.id == editor.id and #prompts == 2)
assert(choose("tree-4").path == cold.path and not Picker.resolve(cold, nil))
assert(choose("tree-1").target and #prompts == 1)
replies = { "tree-2", "tab-3" }
assert(Picker.choose(nav, sid, false).target.id == work.children[3].children[1].id)
-- Closing, moving or refocusing the selected pane invalidates the snapshot.
local saved = choose("tree-2", "tab-2").target
local pane = work.children[2].children[1]
for _, field in ipairs({ "id", "session_id", "window_id", "focused" }) do
  local old = pane[field]
  pane[field] = field == "focused" and true or "moved"
  assert(not Picker.resolve(work, saved), field)
  pane[field] = old
end
local auto = choose("tree-1").target
local one = repo.children[1]
one.children[2] = work.children[2]
assert(not Picker.resolve(one, auto)) -- A second tab opened while the menu was up.
one.children[2] = nil
assert(Picker.resolve(one, auto).id == auto.id)

-- Two checkouts in one split. Focus is outside the selected checkout,
-- leaving two plausible destinations within one tab.
local first, second = work.children[1].children[1], editor
local all = work.children
work.children = { all[1] }
first.tab_index, second.tab_index = 3, 3
first.pane_index, second.pane_index = 1, 3
second.current, second.focused = false, false
assert(choose("tree-2", "tab-2").target.id == second.id)
assert(prompts[1].items[2].detail == "2 choices…")
assert(prompts[2].title:find("Choose a pane"))
assert(prompts[2].items[2].subtitle:find("Tab 3 · Pane 3", 1, true))
second.focused = true
assert(choose("tree-2").target.id == second.id and #prompts == 1)
second.current = true
work.children = all

-- Even session names, tab names, positions and programs can coincide.
local t1, t2 = work.children[2].children[1], work.children[3].children[1]
local original1, original2 = {}, {}
for _, field in ipairs({ "session", "window", "name", "session_id" }) do
  original1[field], original2[field] = t1[field], t2[field]
  t1[field], t2[field] = "Label\n", "Label\n"
end
t1.session_id, t2.session_id = "one", "two"
t1.session_index, t2.session_index = 1, 2
t1.tab_index, t2.tab_index = 1, 1
assert(choose("tree-2", "tab-3").target.session_id == "two")
local tabs = prompts[2].items
assert(not tabs[2].title:find("%c") and not tabs[3].subtitle:find("%c"))
assert(tabs[2].subtitle ~= tabs[3].subtitle, "Indistinguishable rows")
for field, value in pairs(original1) do
  t1[field], t2[field] = value, original2[field]
end
print("PASS  Tab identity, changes during selection, mixed-checkout splits and duplicate labels")
assert(not choose("escape"))
assert(not pcall(choose, "unsupported") and not pcall(choose, "tree-999"))
assert(not pcall(choose, { text = "../oops" }))
replies = { "escape" }
assert(not Picker.choose(nav, sid, false) and not prompts[#prompts].allow_other)
replies = { { text = "feat/not-allowed" } }
assert(not pcall(Picker.choose, nav, sid, false))

-- Only a positive response to an offered confirmation may produce a plan.
local original = Git.plan
function Git.plan(t, branch)
  return original(t, branch, true)
end
assert(not choose({ text = "feat/notes" }, "escape"))
assert(not choose({ text = "feat/notes" }, "cancel"))
assert(not choose({ text = "feat/notes" }, { text = "create" }))
local base, plan
selected, base, plan = choose({ text = "feat/notes" }, "create")
assert(base == work and selected.owner == sid and selected.created_head == work.head)
assert(plan.branch == "feat/notes" and plan.path == repo.path .. ".feat-notes")
assert(prompts[2].items[1].id == "cancel" and prompts[2].items[2].subtitle == plan.path)
nav.incomplete = true
assert(not pcall(choose, { text = "feat/notes" }, "create") and #prompts == 1)
nav.incomplete = false
nav.current = nil
assert(not choose({ text = "feat/notes" }, "escape"))
selected, base = choose({ text = "feat/notes" }, "repo-2", "create")
assert(#prompts == 3 and base.parent == nav.repos[2] and selected.parent.id == base.parent.id)
print("PASS  One row per checkout, last focus, placement, typed names, cancellation, explicit confirmation")

-- Reproduce a login shell with a briefly missing process directory. Only
-- the worker retries. A permanently unknown origin must not pick a repo.
local attempts, sleeps, pending = 0, 0, false
function rex.sleep(n)
  assert(n > 0 and n < 1)
  sleeps = sleeps + 1
end
function rex.call(method)
  if method == "server.status" then
    return {
      instance_id = "a",
      listeners = { { primary = true, transport = "unix", endpoint = "unix:///tmp/example" } },
    }
  elseif method == "session.attach_all" then
    return { sessions = { { session_id = "s" } } }
  elseif method == "session.view" then
    local b = { creator_name = "com.superlogical.terminal", block_id = "b" }
    return { windows = { { window_id = "w", layers = { { blocks = { b } } } } } }
  elseif method == "com.superlogical.terminal.process" then
    attempts = attempts + 1
    if attempts == 1 or pending then
      return {}
    end
    return { foreground = { cwd = "/example" } }
  end
  error("Unexpected call " .. method)
end
function Git.root(path)
  return path
end
function Git.list()
  return Git.parse("worktree /example\0HEAD abcde123\0branch refs/heads/main\0\0")
end
local opts = { origin = "b", session_id = "s", picker = true }
assert(Host.scan(opts).current.dir == "/example" and attempts == 2 and sleeps == 1)
pending = true
local ok, reason = pcall(Host.scan, opts)
assert(not ok and reason:find("directory yet") and attempts == 4 and sleeps == 2)
print("PASS  A missing foreground directory retries once, reads no activity and never invents a project")
