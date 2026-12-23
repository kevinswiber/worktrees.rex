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
chain. Those shortcuts and the [tree experiment](usage.md#the-browser)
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

## 10. Keep a separate list of completed panes · Trial

A question can stop a task. A finished task can wait. Keep `!`, Tab and
**Next Waiting Agent** for questions and errors. Opt in with `done_key`
or `completions = true`. In the tree, `d` previews the next result and
`D` dismisses the selected pane’s result. **Next Completed Task** jumps
directly. Both shortcuts share the same return point. Cycling through
pending panes works across folded groups without adding a filter mode.

Rex’s [program status](https://www.superlogical.com/rex/docs/build/program-status)
records include `state` and `updated_at`. The API we tested on stable 1.0.1
and snapshot 3416 gives no [read receipt](https://discord.com/channels/1546797889009881158/1573121171795349535).
A tab can keep a focused pane even when nobody is looking at it. Treating
focus as a read receipt would silently hide some results.

A **● Done** dot means the pane has a timestamped result still to review
in Worktrees. On first use this includes existing results. A pane with
several finished tasks gets one stop. Show a fresh report in the inspector.
An active, blocked or failed task in the same pane takes priority. Store
the exact set of Done timestamps when the user opens that result from the
tree, jumps to it or explicitly dismisses it. A shortcut counts once Rex
focuses the block and queues selection for the client. There is no delivery
confirmation from the app. Recheck the result before acting. A new report
can then bring back the dot, while clearing an old one cannot.

A key or palette action runs in the pane the user is looking at. Count
that as a visit and store the pane’s timestamps before the action runs. It
is the one visit outside the tree that Rex lets us be sure of. A script or
the CLI can name any pane, so those count for nothing. A failed save never
stops the action.

Each pane has its own private file, shared by clients using the same state
directory. Files contain only timestamps. A missing or unreadable file can
show a result again.

Opening a result or jumping to it shows the pane, so the app drops its own
unread mark. `D` stays in the tree and the mark would remain. After saving
the review, ask the app that opened the browser to run its **Mark as Unread**
action with `unread = false` for that pane. This needs Remote Control. An
older app, a refusal or a terminal client keeps its mark and the review still
stands. The message says which happened. Other apps keep their own marks.
On the Mac app’s 1.0.2 snapshot 2468, `D` cleared the pane’s Done mark.

Rex still tells us nothing when a pane is visited by hand. If Rex exposes
native read state, revisit the first-run behavior and those visits. The
[completion tests](../tests/completions.py) exercise repeated reports,
multiple tasks, dismissal, a visit by key and return on an isolated server.
The [tab test](../tests/visible_tab.py) scripts the app’s answer to a
dismissal.

## 11. Show the selected tab before focusing its pane · Trial

Rex can [focus a pane on the server while the app still shows the previous tab](https://discord.com/channels/1546797889009881158/1564508870465036289).
Closing the tree then reveals the previous terminal. Opening it again can put a
new floating layer in the hidden tab. A successful server call alone cannot
tell us which tab the user sees.

On a key or palette invocation, queue the browser’s tab on the initiating app.
Keep one browser per tab and the bounded focus check from decision 8. For
Enter across tabs, ask that app to [select the destination](https://www.superlogical.com/rex/docs/reference/mac-actions#action-session-select)
with [`client.perform`](https://www.superlogical.com/rex/docs/reference/api#clientperform).
This step comes first because [the app can restore a remembered split](https://discord.com/channels/1546797889009881158/1577864785599398031).
Check the destination again, focus the exact block and read back the active
window and focused block before closing. A switch between splits in the same
tab needs only the server.

This costs an app round trip and requires Remote Control for an app’s
cross-tab switch from the floating terminal. On refusal, keep the browser
open and recommend Quick Switch. Create a new tab in the background so a
refusal leaves the browser focused and a retry can reuse the tab. The native
actions can queue selection directly. The [tab tests](../tests/visible_tab.py)
use a real Rex server and script the app response. The server readback cannot
confirm what the app rendered. Revisit this if Rex offers one client action
that selects an exact block and confirms it is visible.

## 12. Let a running agent belong to another checkout · Trial

Two agents can start in the same directory and work on different repositories.
Rex exposes a foreground directory and program status. Neither identifies every
checkout an agent edits. Tab names can be renamed or duplicated. Guessing from
a title, a transcript or recent file changes could send another pane to the
wrong project.

Keep directory discovery as the default. **Assign Pane to Worktree…** gives
one running program an explicit checkout. Accept a listed checkout or, when
discovery is enabled, a path resolved through Git. Recheck the source pane,
program and destination before saving. Reuse this placement in the tree,
pickers, branch creation and agent navigation. Show **↗** and the actual
directory so the difference is visible. **Follow terminal directory** clears
the assignment. No command is sent to the terminal.

The browser and actions run in separate processes. Share one private file per
block and require the same server instance, process ID and program name. Check
the repository and checkout against the current Git inventory. An assignment
can resume when the original program returns to the foreground. It cannot
follow a task across agent restarts. The [assignment tests](../tests/assignment.py)
exercise two programs in one directory, a different repository, a missing
checkout, a stale menu and a replacement program. Decision 13 adds reports
from the agent itself. Manual assignment stays, and it wins.

## 13. Let agents report their checkouts · Trial

A manual assignment depends on the user noticing that an agent moved. The
agent already knows. One task can also change two repositories, and a single
assignment has room for one.

Ship [`bin/worktrees-report`](../bin/worktrees-report), a small command any
agent or script can call. `set` names one primary checkout and up to eight
related ones and replaces the previous report. `show` prints the pane, the
report and whether the tree uses it. `clear` removes it. Each path is
resolved through Git and must be a registered, available worktree of its
repository. The command writes one private file. It sends nothing to the
terminal and changes no directory, Git state, focus or layout.

A manual choice always wins. A report for a pinned pane is saved and stays
hidden. With a report present, **Follow terminal directory** becomes a pin
too, so the user can refuse a report without assigning a checkout. The
assignment menu then names the report, such as **Follow codex’s report**,
to hand placement back.

A report has no timer by default. It ends with the program and conversation
that made it, as [decision 14](#14-identify-the-pane-from-evidence-rex-can-check--trial)
describes. `--for 2h` adds an expiry for work with a known end. The primary
must still be a registered worktree on every refresh. A missing primary
sets the whole report aside. A missing related checkout drops only its link.

Reports are honored by default because writing one takes an explicit
command. Set `agents = false` to ignore them. Installing the plugin adds
nothing to any agent’s configuration. The [skill](../skills/worktrees-report/SKILL.md)
and the command are opt-in links the user creates and can delete. The
command is a `rex do` script over the plugin’s own Lua modules. It needs no
background service, native helper or key binding.

The cost is that an agent has to call it, and a sandboxed agent needs
permission to reach Rex’s local socket. An agent that forgets to clear
leaves a report until its program ends. Move to a Rex API if programs can
[report metadata for their own pane](https://www.superlogical.com/rex/docs/build/program-status)
beyond status. The [reporting tests](../tests/reporting.py) run the real
command against isolated Rex servers with a stand-in agent program. In a
separate hands-on check, a headless Claude Code 2.1.353 with the skill
reported the two checkouts it edited, left out one it only read and cleared
the report when it finished. A read-only task produced no report. A Codex
0.179.0 with the skill in its project reported in one of two tasks that did
not mention reporting. The quick two-file edit went unreported. When the
command asked for pairing, Codex passed the code on once and kept working.
It cleared the report when told the work was over.

A short edit in another checkout should report too. On 2026-12-22 we asked
for one appended line in each of two other checkouts, without mentioning
reporting. With a description that led with the purpose, Claude Code 2.1.356
(Sonnet 5.5) reported in none of four runs. With one that leads with the
trigger, it reported in four of four and cleared each report. In two tasks
that only read those checkouts, it didn't report. These runs left out user
settings and user skills.

Codex 0.179.0 (GPT-6.3-Astra) reported in none of four runs with the first
description. By default it lists skills to the model by name and path, with no
description, so the wording never reaches it. With
`--disable omit_skill_descriptions`, it reported in none of three runs with
the first description and tried to in two of four with the new one. It didn't
try in two read-only tasks. Small samples, so these are counts and not rates.

## 14. Identify the pane from evidence Rex can check · Trial

A report is only useful on the right pane. A
[shared Codex daemon](https://discord.com/channels/1546797889009881158/1566880967162069044)
can run tools with the environment and directory of whichever pane started
it.
By default Codex 0.179.0 runs each tool call under that daemon, a child of
no pane. The call had `CODEX_THREAD_ID`, the conversation’s directory and
the daemon’s `PATH`. `REX_BLOCK` and `REX_SERVER` were absent. A wrong guess
moves another agent’s pane, so a missing or ambiguous identity changes
nothing.

| Signal | Use | Why |
| --- | --- | --- |
| `REX_BLOCK`, `REX_SESSION`, `rex whoami` | Never. The command unsets them. | Inherited from the pane that started a daemon, or missing. |
| Terminal directory | Never | Two agents can start in one directory. |
| Focus | Never for a report | The user is often in another tab. |
| Titles, transcripts, terminal output | Never | Private, and they can be imitated. |
| Process tree | First | The caller descends from one pane’s foreground process. |
| [Resume record](https://www.superlogical.com/rex/docs/build/program-resume) | Second | The pane’s program told Rex which conversation it runs. |
| Pairing code | Last | The user confirms the pane once. |

**Process tree.** Claude Code runs tools as its own children, and so does
any script. The command walks its parents and looks for exactly one pane
whose foreground process is among them. It refuses when two agents sit on
the way up, or when a second copy of the pane’s program does. A headless
child agent cannot speak for the agent that started it. It refuses at a
shell prompt, where no program stays in the pane. Only `claude` and `codex`
are known by name. Any other program is a wrapper, so an agent it starts
reports for its pane.

**Resume record.** A caller outside every pane needs a conversation ID. It
comes from `--id`, or from `CODEX_THREAD_ID` or `CLAUDE_CODE_SESSION_ID`.
If exactly one pane’s foreground program published a resume record naming
that ID, that pane is the one. Two matches identify none. Neither does one
match while Rex cannot read every session, because another match could be
out of sight. Rex accepts these records only with session restore enabled.

**Pairing.** Otherwise `set` saves the report under a four-character code
and exits with 2. The user focuses the agent’s pane, runs **Pair Agent with
Pane…** and picks the code. The action checks the focused pane and its
program again and refuses a pane whose resume record names another
conversation. Codes last 15 minutes. Later calls from that conversation
need no code while the same process stays in the pane and names no other
conversation.

A report is tied to the server instance, the foreground process and its
name. It ends when that process ends. It returns after a restart of the
program or the Rex server only when the program now in the pane publishes a
resume record for the same conversation. When Rex confirmed the
conversation at report time, or the user paired it, a record naming a
different one ends the report in the same process. The earlier conversation
can then no longer set or clear what that pane shows.

Stored files hold a 14-digit tag derived from the conversation ID. The ID,
the resume command and its arguments are never written or printed. The tag
is a short checksum for matching, and it protects nothing by itself. All
files are owner-only. These checks prevent mistakes between cooperating
agents. Any program running as the user can call the command, and one that
knows another conversation’s ID can report for it. A hostile local program
could already write the files.

The cost is one manual step for an agent behind a daemon without resume
records. Without those records Worktrees also cannot see a conversation
change inside one process, so that report lasts until the process ends or
the agent clears it. Retire pairing if Rex can tell a caller which pane it
serves without trusting the environment. The [reporting tests](../tests/reporting.py)
cover two agents in one directory, callers outside every pane, nested
agents, ambiguous records, stale codes, a replaced program and a server
restart. A real Claude Code session identified its pane by process tree and
by resume record.

A hands-on check with Codex 0.179.0 on an isolated Rex server matched the
design. Two default sessions started from one directory were unidentified,
each got its own code, and each report landed on its own pane after
pairing. Later calls needed no code. After `/new` the new conversation was
unidentified again, and the earlier report stayed until the new one paired.
After exit and `codex resume` the report did not return and Codex had to
pair again. With `--no-daemon`, tools ran under the pane and the process
tree identified it. A `codex exec` child was refused as nested. Codex
[publishes no resume record yet](https://www.superlogical.com/rex/docs/features/session-restore#programs-that-resume),
so that path stays covered by the stand-in program only. The pairing action
ran with a scripted pick, not the native menu.

## 15. Show a related checkout as a link · Trial

A pane placed under two checkouts counts twice. In the first prototype,
inserting it twice doubled the waiting and Done totals.

Keep the pane once, under its primary checkout. Each related checkout gets
a link row such as `↗ codex · session-names.rex`. A link shows the pane’s
status and counts nothing. **Next**, **Done** and **Return** visit the pane
once. `!` and `d` reveal the pane itself. Enter on a link goes to that exact
pane. `t` and `s` on a link act on the checkout that shows it, so Open and
Resume there work as before. The checkout row shows **↗ 1 agent**, and the
pane’s own row shows **+1** for its links.

The native pickers add one row per link, labeled **Linked agent**. The
related checkout keeps its own row with its usual Resume or Open choice. In
a narrow sidebar the link fits one line and the info line names where the
agent works from. The inspector shows the agent, its home checkout and its
status under **LINKED AGENT**, and a checkout lists its visitors under
**ALSO HERE**.

The cost is a new row kind, and a link is navigation only. A related
checkout with a link and no pane of its own still says Open. Revisit this
if several links per checkout crowd the tree, or if people expect a link
to count toward waiting totals. The [model spec](../tests/report_spec.lua)
and the reporting tests check counts, stops and both routes to the pane.

## 16. Call an unnamed tab by its program and title · Trial

Rex names a process by its file. Claude Code’s file is a version number, so
three agents in three checkouts all read `2.1.353`. Rex also gives a new tab
a placeholder such as `Window 9c5dbbb2`, and the tree showed that same file
name in its place.

Take the program’s name from the first of `script`, `argv0` and `name`, as
Rex’s own description of a process suggests. That gives `claude`. For a tab
with a placeholder name, also ask for the terminal title. Use it when the
foreground process set it, matching both the PID and the name. The row reads
`claude · Fix the parser`. The program comes first so a narrow row still
says which agent it is. The picker puts the title first and the program in
the second line.

A tab you named keeps its name, and its title is never read. A shell’s title
is skipped because it repeats the directory the tree already shows. One
leading mark is dropped, such as a spinner frame, along with Codex’s `[ ! ]`
and `[ . ]`. Otherwise the row would change with every refresh.

The title is shown and can be searched. It never places a pane, picks a
destination or reaches a file, so decisions 12 and 14 stand. Decision 9
still reads only the request flag from a Codex title.

The cost is one more request for each pane in an unnamed tab, in the picker
too. There is a fixed list of shell names and a guess about which leading
characters are decoration. A title is the program’s own text and can say
anything. Revisit this if Rex names a tab after its program, if titles
change too often to find a pane by, or if the list of shells keeps growing.
The [host spec](../tests/host_spec.lua) checks names, owners, marks and
shells. The [view spec](../tests/spec.lua) checks the row and the search.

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
