# Decisions about worktrees in Rex

**2026-12-18 · Local macOS prototype · [Try the recorded example](picker.html)**

Can I get back to the task I have in mind, even if I opened it by hand?
Start with **Worktrees…**. If `feat/preview` has a split with my editor and a waiting
reviewer, selecting that branch returns to the editor I left focused. If I also
opened a **Checks** tab there, I get one more question. Both tabs stay where I put them.

The decisions below apply to **Worktrees…**. The earlier tree, Quick Switch and
agent shortcuts remain available for comparison. Each section names the option
we chose, its cost and what would make us reconsider it.

## 1. Keep a standalone plugin · Accepted

The original [request for nested groups](https://discord.com/channels/1546797889009881158/1560389517544783962)
suggested a Herdr-like path from a repository to a checkout to a running task.
A Rex session, tab and pane already cover those three levels when opening new work.
The useful gap is finding **existing** work across projects and layouts.

| Option | What it gives us | Decision |
| --- | --- | --- |
| Add this to Clutch | Plugin loading, settings, key bindings and CLI discovery | Use Clutch optionally. Its plugin manager can stay independent of Git navigation. |
| Extend workspaces.rex | Project layouts, startup commands and history | Accept the useful layout subset. Revisit integration if choosing a checkout regularly needs the rest of a workspace launch. |
| Infer projects from session-names.rex | Recognizable names | Show names as hints. A rename should never strand a running pane. |
| Add a native.rex helper | Another place to run discovery | Start with Lua, Rex and Git. Measure slow real projects before shipping another binary. |
| Wait for nested Rex sidebars | Persistent, native hierarchy | Keep a separate plugin that works with today's public actions. Reassess if Rex adds native grouping and focus recovery. |

## 2. Let existing tools own their specialties · Accepted

| Tool | Where it overlaps | How to use it alongside this plugin |
| --- | --- | --- |
| [Rexume](https://github.com/Entwining/rexume/blob/0d496d016be60657ba0099ac87116f605c4b384c/docs/usage.md#hand-work-to-a-worker) | Restores conversations and manages visible and detached workers. | Let Rexume restore and coordinate workers. A visible terminal with a discoverable checkout can appear here. Detached workers are outside our tab inventory. |
| [Worktrunk](https://worktrunk.dev/switch/) | Switches and creates worktrees, including from PRs. | Keep project hooks, naming policy, merge and cleanup in [Worktrunk](https://github.com/max-sixty/worktrunk). Set `create = false` here to use its creation flow exclusively. |
| [rex-worktrunk](https://github.com/haxybaxy/rex-worktrunk/blob/70b5b7df46b20ff0286f0e876f2c855b05425162/README.md#tabs) | Already offers a session per repository and a tab per worktree with `group = "tab"`. | Use it alone if that mapping solves the problem. This picker earns its place when a checkout has several live tasks or tabs opened outside a registry. |

In an isolated Rex server, rex-worktrunk 0.6.0's direct `worktree_go` action
reused its own tab on a repeat. With a hand-opened tab it created another on
first use. Its [lookup uses a registry](https://github.com/haxybaxy/rex-worktrunk/blob/70b5b7df46b20ff0286f0e876f2c855b05425162/init.lua#L1007-L1041).
Our picker found tabs by directory, including one it didn't create. **Choose
one tool to open new tabs** if using both. This check covered the direct Rex
action with explicit paths. The Worktrunk CLI and its interactive picker were
outside the test.

Revisit a shared opener if there is a supported way to adopt an existing tab
and disambiguate several tabs for one path.

## 3. Use a single native command first · Trial

A nested tree makes relationships visible, but opening it, expanding a project
and choosing a pane costs several steps for an ordinary switch. A floating
window per task would add a second set of rules for minimizing, restoring and
tracking focus. Keep the existing layout. Use a native search across repositories
and put the current project first. Try `picker_only = true` for this experience.

| Situation after choosing a checkout | Result |
| --- | --- |
| One matching tab with the editor focused in a split | Resume the editor, even if a reviewer is waiting beside it. |
| Two or more matching tabs | Show the count on the checkout row. Ask which tab, showing the session, tab position and program. |
| Focus is in another checkout in the same tab | Use the single matching pane or offer the matching panes if several qualify. |
| No matching tab, repository already open | Open one branch tab. Prefer the invoking session when it contains this repository, then a session with its main checkout, then the first sibling found. |
| Repository closed but configured | Open a repository session with one branch tab. |

Typing an exact checked-out branch follows the same path. Escape at either
question leaves focus alone. A selection never closes, rearranges or renames
existing panes. The first configured layout supplies new tabs. Existing tabs
may span checkouts, and a checkout may span sessions.

**Next Waiting Agent** answers a different question, “Who needs me?”
**Return** takes the invoking connection back to the starting pane of that
chain. Those shortcuts and the [tree experiment](../README.md#original-tree-experiment)
stay optional. The tree can prioritize attention. Ordinary resume preserves focus.
Reconsider a persistent tree only if seeing several projects at once materially
changes which task people choose.

## 4. Resolve from current Git and Rex state · Accepted

Read local terminal process directories and Git's registered worktrees, including
configured repos that have no open tab. Use a short-lived `rex do` worker so
the app's session subscriptions stay intact. Skip activity queries in the
picker. Do no discovery during config load and keep no persistent tab registry.

- Paths identify checkouts. A session, window and block ID identify a destination.
  Labels can collide or change. A shell that changes directory can change its
  apparent project. A process with no directory yet can be missed after one retry.
- Scan again after the choice. Reject a moved or closed target, a changed focus
  or a newly ambiguous automatic match. Never substitute a similarly named tab.
  Refuse a new opening when the session inventory is incomplete.
- A repeat should reuse an open tab. A close followed by an immediate reopen
  must work too. Rex can replay the prior creation response. Keep just the last
  successful creation IDs per checkout in memory to vary the next request key.
  They never select a destination. Config reload clears this state and any
  in-memory agent return point.

The cost is a fresh lookup on every invocation. A persistent index would need a
way to invalidate entries after moves, shell changes, reconnects and closes.
Measure the lookup on real workloads before adding a cache.

## 5. Keep creation small and explicit · Trial

Navigation works with existing checkouts even when `create = false`. When
enabled, a new branch starts at the selected source commit. Outside Git, ask
which repository when there is a choice. Show the destination and commit,
put **Cancel** first and require **Create & open**. Recheck the source and Git
plan before requesting `git worktree add --no-track -b`. Uncommitted changes
stay behind. Existing unchecked-out branches and occupied paths are refused.

Creating a checkout and opening its terminal are separate operations. Failure
can leave a useful checkout or partial Git state. Report the problem, inspect
Git and reopen an existing checkout if appropriate. Never automatically retry
the write, delete a directory, remove a branch or prune. Prefer a lifecycle tool
if a project needs custom setup or cleanup.

## 6. Keep client boundaries visible · Accepted

The first scope is one local Mac Rex server. Skip remote blocks and decline
remote action contexts. A connected iPad can be a client of that Mac.
[Rex can offer the same prompt to multiple eligible apps](https://www.superlogical.com/rex/docs/customize/custom-ui#which-apps-are-asked).
They may see paths and branch names. The first answer wins. Session selection
is queued for the invoking client, while focus within a session is shared.
A private per-device menu would require a stronger Rex UI contract.

## 7. Let the terminal style the floating tree · Accepted

The original tree painted a fixed dark background and RGB text to match the
prototype. That obscured the terminal theme, especially in light mode. Use
default text and background colors, ANSI accents for status and reverse video
for selection. Keep text labels and a plain selection marker with `NO_COLOR`.
Each client can render its own palette without the plugin reading or setting
any device preferences. Only the offline preview needs example colors.

## 8. Bring the existing browser forward · Accepted

**Browse Worktrees** opens one floating browser per Rex tab. Reopening it
restores the search, folds and selection by keeping the same process alive.
A shared browser for the whole session would take you away from the tab
where you invoked it. Closing a browser ends its lifetime.

Look for the browser in the active tab’s floating layers, including minimized
ones. Its launcher identifies itself with its own Rex block ID. This also
works after renaming the pane or reloading the config. A terminal named
“Worktrees” is safe to use for anything else. Keep the most recently created
IDs in memory while Rex starts the launcher. A creation key scoped to the
tab and session revision lets simultaneous retries share one result.

Raising the layer and focusing the block are distinct in Rex. Restore and
raise with `session.set_layer_state` and focus the tree explicitly if the
layer has a split. The command palette can return focus to its original
pane as it closes. Check once after a quarter second and correct only a
direct return to that pane while the browser is still on top. A tab switch,
minimize or other focus change cancels the correction. The browser can draw
its first frame in the background. Acting on a selection still requires focus.

[Browser tests](../tests/browser.py) check the focused block and the front
layer on a private Rex server and simulate the palette handing focus back.

## 9. Recognize input requests while Codex works · Accepted

A Codex question can be open while the agent continues working.
[Codex 0.178.0](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/tui/src/bottom_pane/mod.rs#L2006-L2040)
signals this in its terminal title while its OSC 7501 state stays `working`.
A status-only check misses the request. Treating it as blocked would hide
the ongoing work.

Show **Working · Needs input** and count the pane once in each group. For
a working Codex report, match the foreground process name and PID against
both the status owner and the title owner. Recognize both frames of
`Action Required`. Discard the title and keep only the flag. A tab label,
a title without a matching owner or a finished process cannot trigger it.
An explicit blocked or error report still wins. **Next Waiting Agent**
checks again before switching, and the ordinary **Worktrees…** picker
continues to skip activity checks.

This depends on Codex’s title format and its title settings. Retire the
fallback if [Rex exposes pending questions directly](https://discord.com/channels/1546797889009881158/1569727664309141534).
The [attention test](../tests/attention.py) exercises both title frames,
a cleared request, live refresh, Next and Return on an isolated Rex server.

## What would change the decision

Try **Worktrees…** with one existing split, two tabs for the same checkout,
and a second repository. Keep it if the first case takes one choice, both
tabs are reachable in the second, and the third returns to the right session
without duplicating work. If a single tool already does all three in everyday
use, retire the overlapping experiment.

[Lua tests](../tests/picker_spec.lua) cover selection policy.
[Isolated Rex tests](../tests/picker.py) exercise real Git worktrees, sessions,
panes and queued selections with scripted answers at `rex.ui.pick`.
[Navigation tests](../tests/navigation.py) cover the optional agent workflow.
The [walkthrough](picker.html) reconstructs menus from those prompts and shows
captured terminal text. It demonstrates the choices and outcomes. Native app
rendering and physical iPad input require a separate hands-on check.
