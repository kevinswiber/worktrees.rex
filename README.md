# worktrees.rex

A local Rex plugin for working across Git checkouts. Start with **Worktrees…** in the command palette. One search covers open tabs and worktrees on disk.

[Why a separate plugin?](docs/decisions.md) · [Download the offline walkthrough](docs/picker.html) · [Try the original tree](docs/preview.html)

Open the downloaded HTML file in a browser. Try **Cancel** on frame 4, then create the branch. On frame 7 choose **Checks**, go back and choose **feat/preview**. Both tabs share one checkout. The menus are reconstructed from test prompts. The editor and shell text come from Rex captures. The reviewer is a local test program. Playback never contacts Rex or changes any files.

[![Choosing between an editor and a Checks tab in the same worktree](docs/picker.png)](docs/picker.html)

## One command

- **Resume** returns to a matching tab and its focused pane. A waiting agent in a different pane stays put. This also works for manually opened tabs and renamed sessions.
- **2 tabs…** means several tabs share this checkout. Pick one by its tab name, session and program. Each split keeps its own focus. If the focused pane is in a different checkout and several other panes match, choose the pane directly. Escape leaves you where you started.
- **New tab** opens a checkout alongside another checkout of the same repository. If several sessions qualify, the current one wins, then one with the main checkout, then the first sibling found.
- **Open project** creates a session named after the repository with one tab named after the branch. A second project gets its own session. Existing tabs and panes stay where they are.
- **Type a new branch** and choose the typed name. Verify the source commit and new directory before choosing **Create & open**. The first choice is **Cancel**. Outside Git, the picker asks which repository to use when several are available. An exact match for a checked-out branch in the chosen repository reuses that checkout. An existing branch with no checkout is refused.

The picker uses the active checkout as the starting point. A new worktree contains its committed files. Uncommitted edits stay in the original checkout. The same [Git safeguards](#create-a-real-worktree) apply as in the tree. If a slow checkout is interrupted, inspect Git before trying again. A failed open never triggers automatic removal or another checkout.

Rex [shows its prompt on eligible connected apps](https://www.superlogical.com/rex/docs/customize/custom-ui#which-apps-are-asked). They can see the branch names and paths and the first answer wins. Session selection is queued for the initiating client. Focus inside a session is shared. This prototype handles local Mac sessions.

For just this command, use the following local spec with [Clutch](https://github.com/kevinswiber/clutch.rex). If another tool manages branch creation, set `create = false`. See [how Rexume, Worktrunk and rex-worktrunk fit](docs/decisions.md#2-let-existing-tools-own-their-specialties--accepted).

```lua
{
  dir = "~/src/worktrees.rex",
  opts = {
    picker_only = true,
    key = "ctrl+cmd+g",  -- omit for palette only
    -- repos = { "~/src/clutch.rex" },  -- include even when closed
    -- create = false,                  -- disable new branches
  },
}
```

## Original tree experiment

The tree is still available for comparison. Fold a repo down to one row or expand it into checkouts, tabs and split panes. Waiting agents show up even when their checkout is folded.

**Browse Worktrees** opens one floating browser per tab. It fills the tab. Set `sidebar = true` for a strip on the left instead. Run it again to bring the same pane to the front and give it keyboard focus, even if you minimized it. Your search and selection stay in place. Close it with `q` to start a fresh browser next time.

The browser uses your terminal’s foreground, background and ANSI palette. The highlighted row swaps the foreground and background. With `NO_COLOR` set in the viewer’s environment, `▎>` marks the selection in plain text. The offline tree preview uses sample colors matched to your browser’s light or dark appearance.

[Open the offline preview](docs/preview.html) and try **Next agent**, **Next result**, then **Return**. You start in an editor, visit a question and a completed task, and land back in that editor with one action. The preview uses the plugin’s Lua tree, navigation and layout code against sample data. Everything stays in memory.

[![The worktree tree and inspector with two waiting agents and an editor in a split tab](docs/preview.png)](docs/preview.html)

### Tree and navigation actions in Rex

With the full setup, **Worktrees…** stays in the palette without a key. All bindings are optional. Enable completion tracking to add **Next Completed Task**.

| Example key | Palette action | What it does |
| --- | --- | --- |
| `⌃⌘G` | Browse Worktrees | Open or refocus the tree. Press `!` to reveal a waiting pane and `Enter` to switch to it. |
| `⌃⌘K` | Quick Switch Worktree… | Find a checkout in the native picker. Resume it or open a session there. |
| `⌃⌘N` | Next Waiting Agent | Go to the next pane that needs attention, skipping the pane you’re in. |
| `⌃⌘M` | Next Completed Task | Go to the next Done pane you haven’t reviewed in Worktrees. |
| `⌃⌘B` | Return to Previous Task | Go back to the exact pane you left before the first jump. |

**Working · Needs input** means Codex has a request open and can still make progress. The same pane counts once in each total. Press `!` or `Tab` to find it in the tree, or use **Next Waiting Agent** from another pane. When Codex clears the request, the next refresh removes it from the waiting list.

Both **Next** actions walk the full tree in order and wrap. They skip the current pane and leave focus alone when no other local Git pane qualifies. Neither jumping nor returning creates a tab, session or checkout.

**Return** remembers one starting point across both kinds of jumps. Each jump must start at the previous destination. A shortcut invoked from a different pane starts fresh. The return point belongs to that client connection and lives only in the running config. A successful return consumes it. A moved or closed destination is never replaced with a similarly named tab. Use the same connected Rex app for the whole sequence. Separate CLI invocations have separate client IDs.

**Focus is shared within a Rex session.** These actions queue session selection on the initiating client. Another person or device viewing the target session may see its active tab or focused pane change. The shortcuts do not change Rex’s Remote Control setting.

### When an agent works in a different checkout

Focus the agent and choose **Assign Pane to Worktree…** in the command palette. Pick a checkout or type an existing directory such as `~/src/editor`. With `discover = false`, choose from the listed checkouts. Choose **Follow terminal directory** to undo the assignment.

The tree marks an assigned pane with **↗** and shows its real terminal directory in the inspector. The two pickers and agent shortcuts use the assigned checkout too. **Worktrees…** uses that checkout as the starting point when you type a new branch. The action leaves the terminal, the agent’s working directory and every other pane alone.

An assignment follows that foreground program in that pane. It survives a config reload. A different program, a Rex server restart or a missing checkout sends the pane back to its terminal directory. If the original program regains the foreground, its assignment can apply again.

An agent can also [report its own checkouts](#let-an-agent-report-its-checkouts). Your assignment always wins over a report.

### Let an agent report its checkouts

An agent that starts in `clutch.rex` and does its work in `worktrees.rex` can say so. This is optional. Nothing reports until you link the command below and a program calls it. Installing the plugin leaves every agent’s configuration alone.

```fish
worktrees-report set ~/worktrees/api/feat/tokens --also ~/src/web
worktrees-report show
worktrees-report clear
```

The first directory is the primary checkout. The agent’s pane moves under it in the tree. Each `--also` checkout gets a link to that same pane, up to eight. `set` replaces the previous report, so pass the full set each time. Any directory inside a checkout works. Each one must be a registered worktree of its repository. Add `--for 2h` for work with a known end and `--json` for scripts. The command changes no directory, Git state, focus or layout. It exits with 0 when done, 2 when no pane is identified, 3 for a bad argument and 4 when Rex is unavailable.

```text
Pane     codex in worktrees.rex / Agent
Linked   by pairing
Primary  api / feat/tokens
Related  web / main
Shown    yes
```

**In the tree.** The pane’s row shows **↗** and its number of links, such as `+1`. The related checkout shows **↗ 1 agent** and a row such as `↗ codex · api`. Enter on that row goes to the exact pane. `t` and `s` there still open or resume the related checkout itself. The native pickers add one **Linked agent** row next to the checkout’s usual choice. A link counts nothing. A question or a Done result counts once, and **Next**, **Done** and **Return** stop once at the pane. Try it with `bin/worktrees --demo` under `clutch.rex / chore/ci-matrix`.

[![A link to a Codex agent under a related checkout, with the agent’s home checkout in the inspector](docs/links.png)](docs/preview.html)

**Set it up.** Link the command into a directory on your `PATH`. The skill is a second, separate step. It teaches Claude Code or Codex to report when the checkouts of a task change and to stay quiet otherwise. Start a new conversation afterwards. Without the skill, ask the agent in your own words or call the command from a script.

```fish
mkdir -p ~/.local/bin
ln -s ~/src/worktrees.rex/bin/worktrees-report ~/.local/bin/worktrees-report
# Optional: the skill, for either agent or both
ln -s ~/src/worktrees.rex/skills/worktrees-report ~/.claude/skills/worktrees-report
ln -s ~/src/worktrees.rex/skills/worktrees-report ~/.codex/skills/worktrees-report
```

**Which pane.** Worktrees never guesses. It ignores `REX_BLOCK`, focus and directories, because a shared Codex daemon can hand several panes the same values. A report lands only on a pane Rex can confirm, in this order. [Decision 14](docs/decisions.md#14-identify-the-pane-from-evidence-rex-can-check--trial) has the details.

1. The caller descends from one pane’s foreground program. This covers Claude Code, scripts and `codex --no-daemon`.
2. The pane’s program published a [resume record](https://www.superlogical.com/rex/docs/build/program-resume) for the caller’s conversation, and no other pane did.
3. You paired the conversation with a pane.

Two matching panes, a nested or headless child agent, a shell prompt and an unreadable session all change nothing. The command exits with 2.

**Codex.** By default Codex runs its tools in a shared background server, outside every pane, and it publishes no resume record yet. A Codex pane therefore pairs once for each conversation. After `/new` or `codex resume` the agent asks again. Until then the pane keeps showing the earlier report, unless Codex exits. `codex --no-daemon` runs tools under the pane, so the first check finds it and no pairing is needed.

**Pair once when asked.** When neither check finds the pane, `set` saves the report and prints a four-character code. The agent passes it on to you.

1. Focus the agent’s pane.
2. Run **Pair Agent with Pane…** from the command palette.
3. Pick the code.

The saved report applies right away. Later reports from that conversation need no code while the same program stays in the pane and names no other conversation. A code lasts 15 minutes. The action refuses a pane whose program reports a different conversation. `worktrees-report unpair` forgets the pairing.

**Your choice wins.** A report for a pane you assigned is saved and stays hidden. `show` says so. To refuse a report without picking a checkout, choose **Follow terminal directory** in **Assign Pane to Worktree…**. The same menu offers **Follow codex’s report** to hand placement back.

**When a report ends.** It lasts as long as the program that made it. A different program, a missing primary checkout, an expiry or `clear` sends the pane back to its terminal directory. A missing related checkout drops only its link. After the program or the Rex server restarts, a report returns only if the program now in the pane publishes a resume record for the same conversation. Otherwise the agent reports again.

**Sandboxes.** The command talks to Rex’s local socket. Codex’s read-only sandbox blocked that in testing, and the command exited with 4 without changing anything. Approve the command when the agent asks. In Claude Code you can allow `Bash(worktrees-report:*)` to skip the prompt.

**Remove it.** Delete the links. Set `agents = false` to ignore reports already on disk and hide the pairing action. The loop clears the stored reports and pairings.

```fish
rm ~/.local/bin/worktrees-report ~/.claude/skills/worktrees-report ~/.codex/skills/worktrees-report
for f in ~/.local/state/rex/worktrees.rex/{report,pair}-*.json; rm $f; end
```

### Review completed tasks

In the [full setup](#optional-clutch-setup), set `done_key = "ctrl+cmd+m"` to enable the shortcut, the palette action and the tree controls. For just the action and tree controls, set `completions = true`. Both are off by default. The single-command setup (`picker_only`) skips activity tracking.

**● Done** means Worktrees has a result for you. Press `d` to preview it. Press `Enter` to open it, or `D` to dismiss it and stay in the tree. Either changes the dot to **✓ Done**. The shortcut opens the result directly. Running any Worktrees key or palette action from a Done pane reviews that pane too, since you’re looking at it. Previewing or closing the tree leaves it pending. A new report in that pane brings the dot back. The Done count includes only pending panes. Searching for `done` also finds reviewed results.

Rex exposes [program status](https://www.superlogical.com/rex/docs/build/program-status) and update times. Its [notification read state](https://discord.com/channels/1546797889009881158/1573121171795349535) is unavailable to the plugin. Existing Done reports appear on first use, even if you already saw them in Rex. Visiting a tab by hand, using a picker or clearing a Rex notification leaves the Worktrees dot alone until you run a Worktrees action from that pane. `D` also asks the Rex app you opened the tree from to mark the pane read. The message then says **Reviewed here and in Rex**. That needs Remote Control. Without it the message says **Reviewed in Worktrees** and Rex keeps its own mark.

## Try the tree without installing the plugin

Run one of these commands in a **focused local Rex terminal** on macOS. No plugin install, config reload, or new key binding is needed. The demo also works in a regular terminal with a running Rex server.

```fish
~/src/worktrees.rex/bin/worktrees --demo
~/src/worktrees.rex/bin/worktrees
~/src/worktrees.rex/bin/worktrees --sidebar
~/src/worktrees.rex/bin/worktrees --sidebar ~/src/clutch.rex
```

The last three commands use your real local sessions and Git checkouts. In the demo, `]`, `m` and `[` simulate Next Waiting Agent, Next Completed Task and Return. The optional directory includes a project even when none of its checkouts are open. The sidebar is a temporary floating layer at the left of the active tab. It closes on a successful switch or when you press `q`. Rex's built-in sidebar and saved layouts stay as they are.

### Get around

| Key | What happens |
| --- | --- |
| `↑` `↓` or `k` `j` | Move through visible rows. The mouse wheel works too. |
| `←` `→` or `h` `l` | Fold a group or go up one level, expand it or enter it. |
| `Space` | Toggle the selected group. You can also click its arrow. |
| `/` | Find branches, paths, sessions, tabs, programs or status text inside folded groups. `Esc` restores the previous selection. |
| `!` or `Tab` | Reveal the next pane needing input or reporting a failure. Focus stays in the tree. |
| `d` / `D` | With completion tracking enabled, preview the next Done pane or dismiss the selected result. |
| `i` | Toggle a full-width inspector. Use it to read details in the sidebar. |
| `Enter` | Resume the selected pane or open an unused checkout in a tab here. On a repository row it toggles the group. On a **↗** link row it goes to the linked agent’s pane. A second click on a selected row does the same. |
| `t` | **Use this session**. When Enter would switch sessions, this option reuses a matching tab in the current session or opens one here. |
| `s` | Resume an existing destination or open an unused checkout as a separate session. |
| `n` or `+` | Review a new branch and worktree from the selected checkout's commit. A repository row uses its first checkout, normally the main one. |
| `r` | Rescan sessions, worktrees and Git changes. In the demo this restores the sample data. |
| `?`, `Esc`, `q` | Show keys, cancel or go back, close the browser. |

The `‹` marks the invoking checkout. A single-pane tab stands in for its pane. A split with panes in two checkouts appears under both, with only the relevant panes in each. Session labels appear on tabs when several sessions use the same checkout. The inspector shows which pane Enter will choose. The tree prioritizes blocked panes, then failures, then running panes that need input. Otherwise it preserves existing focus.

When Enter takes you to another tab, the floating tree asks the initiating Rex app to show that tab before focusing the selected pane. This works across sessions too. The app needs [Remote Control](https://www.superlogical.com/rex/docs/reference/mac-settings#setting-client-info-remote-control) for this step. If it declines, the tree stays open. An already created checkout, tab or session stays available. Switching splits in the same tab, using the native pickers, Next and Return all work without that permission.

### What the tree remembers

Closing the tree normally saves the expanded rows, selection, invoking checkout and scroll position. Reopening in the same checkout picks up where you left off. Changing checkouts follows you to the new checkout. A fresh scan supplies all destinations. Saved row IDs can include local paths and Rex IDs. No pane contents, program messages, Git changes or return points are saved.

Each platform has its own file, such as `$XDG_STATE_HOME/rex/worktrees.rex/tree-macos.json` or `tree-terminal.json`. The default state root is `~/.local/state`. Files are replaced atomically with owner-only permissions. Two viewers on one platform share the last saved view. Set `remember = false` to skip reading and writing it. The demo never uses this file.

**Assign Pane to Worktree…** records the server instance, foreground process ID and name, repository and checkout paths in an owner-only `assignment-<block UUID>.json` file in the same directory. Clients sharing that directory share assignments. Assigning the pane again replaces the file. **Follow terminal directory** removes the current assignment. When the pane has an agent report, it records that choice instead. An expired record can remain on disk.

An [agent report](#let-an-agent-report-its-checkouts) is an owner-only `report-<block UUID>.json` file in the same directory. It holds the server instance, foreground process ID and name, a short agent name, the checkout and repository paths, the times and how the pane was identified. A waiting pairing is a `pair-<tag>.json` file with its code and the checkouts to apply. Both store a 14-digit tag derived from the conversation ID. The ID, the resume command and its arguments are never stored or printed. No terminal content or transcript is read. The command and the plugin must resolve the same state directory.

Completion tracking stores the reviewed timestamps for each pane in a separate owner-only `done-<block UUID>.json` file in the same directory. Clients sharing that directory share reviews. The file is replaced on the next review of that pane. Removing a receipt makes any current result for that pane eligible again. `remember = false` controls only the tree view. The demo uses no state files.

### Create a real worktree

1. Select a repo or branch and press `n`. Type a fresh branch name such as `feat/shortcuts` and press Enter.
2. Review the source commit and full destination. The default is a tab in this session. Press Tab to choose a separate session.
3. Press `y` to create it, or Esc to cancel. If the plan doesn't fit, enlarge the pane before confirming.

For a main checkout at `~/src/editor`, the example creates a sibling at `~/src/editor.feat-shortcuts`. It starts from the selected commit. Uncommitted changes stay in the source checkout. Branches use a conservative ASCII subset. Existing branch names, destination paths and symlinks are refused during review and checked again before dispatch.

The only Git write the browser requests is `git worktree add --no-track -b` after confirmation. The prototype has no delete, prune, force, commit or push action. If Git is interrupted, inspect the branch and directory before retrying. A failed checkout can leave files or a branch. Closing the browser never requests cleanup.

## Optional Clutch setup

Add this local spec to the list you pass to `require("clutch").setup` and reload the config. Omit the key options for palette-only access. Choose unused bindings if your keymap already uses these.

```lua
{
  dir = "~/src/worktrees.rex",
  opts = {
    repos = { "~/src/clutch.rex", "~/src/session-names.rex", "~/src/workspaces.rex", "~/src/native.rex" },
    -- sidebar = true,         -- a strip on the left instead of the whole tab
    key = "ctrl+cmd+g",
    jump_key = "ctrl+cmd+k",
    next_key = "ctrl+cmd+n",
    -- done_key = "ctrl+cmd+m", -- opt in to reviewing completed tasks
    return_key = "ctrl+cmd+b",
    -- remember = false,       -- keep the view in memory for this invocation only
    -- discover = false,       -- limit Git discovery to repos above and the current project
    -- create = false,         -- hide new-branch actions
    -- agents = false,         -- ignore agent reports and hide the pairing action
    -- split = true,           -- start with two side-by-side shells
    -- rex = "/path/to/rex",   -- override CLI discovery
  },
}
```

The full setup registers `worktrees_pick`, `worktrees`, `worktrees_jump`, `worktrees_assign`, `worktrees_pair`, `worktrees_next` and `worktrees_return`. Completion tracking adds `worktrees_done`. `agents = false` leaves out `worktrees_pair`, which never takes a key. With `picker_only`, set `agents = true` to add it. Quick Switch uses the native picker. It queues a session selection on the client invoking the action and creates a full session for a checkout without a matching pane. It can also accept an absolute checkout root as its `path` argument. The floating browser offers the tree and the current-session workflow.

### Layouts

For a custom layout, add `windows` to `opts`. **Worktrees…** always uses the first layout for a new tab, including the first tab of a project. The original browser and Quick Switch use all layouts for a new session and request the first tab. This subset of the workspaces.rex window format keeps the experiment independent of workspace history and service startup.

```lua
windows = {
  {
    label = "Code",
    layout = {
      split = {
        direction = "horizontal",
        ratio = 0.65,
        before = { pane = { label = "Editor", command = { "nvim", "." } } },
        after = { pane = { label = "Shell" } },
      },
    },
  },
  { label = "Tests", layout = { pane = { label = "Tests" } } },
},
```

Every pane starts in the chosen checkout. A pane without a command uses the normal Rex shell. An explicit command is an argument list and runs when the tab or session is created. Keep secrets out of those arguments. Use trusted local repos and layouts. The plugin disables Git hooks and fsmonitor for its own Git commands, but a checkout can still use your configured Git filters, editor and shell startup behavior.

## What is live

- A local Rex Unix socket and Git with `worktree list --porcelain -z` are required. This prototype targets macOS. A remote action is declined and blocks identified as remote are skipped.
- Discovery asks Rex for terminal process directories and Git for the checkout root and registered worktrees. No directory crawl, label parsing or terminal content scraping is involved. A missing process directory is counted separately. This can happen during shell startup and may hide a matching tab until you refresh.
- **Worktrees…** skips activity checks, retries missing process directories once and rechecks focus and checkout identity after selection. It keeps only the last successful creation IDs per checkout in the running config to distinguish quick reopens from retries. By default, placement follows live terminal directories. [An explicit assignment](#when-an-agent-works-in-a-different-checkout) overrides that default for one program in one pane. An [agent report](#let-an-agent-report-its-checkouts) does the same when you have made no choice for that pane.
- Rex program status reports (OSC 7501) supply activity in the tree. A blocked or failed pane counts once even when it reports several tasks.
- For a working Codex pane, Worktrees also recognizes both frames of the `Action Required` terminal title. The title and status must belong to the foreground Codex process. Worktrees reads no terminal output and saves no title. If the title is disabled or ownership is unavailable, only the reported status applies. See [decision 9](docs/decisions.md#9-recognize-input-requests-while-codex-works--accepted).
- A tab you haven’t named is listed by its program and that program’s own title, such as `claude · Fix the parser`. The program is the name it was started with, since Rex names Claude Code by its file, a version number. The title counts only when the foreground process set it. A shell’s title is skipped because it repeats the directory. A leading spinner or mark is dropped so the row holds still. The title is shown and searched. It never places a pane and is never saved. See [decision 16](docs/decisions.md#16-call-an-unnamed-tab-by-its-program-and-title--trial).
- An agent report applies only to a pane confirmed by the process tree, the program’s resume record or a code you picked. Each refresh rechecks the program and the checkouts. Reports reach the tree on the next refresh, about two seconds while it is open. The reporting command is a one-shot `rex do` script.
- While browsing or searching, the viewer checks for changes to panes, directories and program status about every two seconds. It reuses the Git inventory for unchanged directories for about 14 seconds. Press `r` for an immediate refresh. Updates pause during branch review.
- Live updates keep the selected row by ID. When the row disappears or its destination changes, check the new highlight and press Enter again. Opening a destination rechecks its identity, checkout and source view. A session rename alone does not disturb a match.
- A short-lived `rex do` worker reads session metadata on its own connection. This keeps the app’s event subscriptions intact. The plugin does no discovery during config load. It uses Clutch’s CLI lookup when available and knows the standalone Rex Server bundle paths on Mac. No native helper, shell hook or background service is required.

## Local checks

```fish
cd ~/src/worktrees.rex
luajit tests/spec.lua
luajit tests/host_spec.lua
luajit tests/picker_spec.lua
luajit tests/report_spec.lua
env PICKER_CAPTURE=output/picker/story.json python3 tests/picker.py
python3 tools/build_picker.py
python3 tests/integration.py
python3 tests/browser.py
python3 tests/visible_tab.py
python3 tests/assignment.py
python3 tests/attention.py
python3 tests/completions.py
python3 tests/navigation.py
python3 tests/reporting.py
# Optional checks through a nearby Clutch checkout
env CLUTCH=../clutch.rex python3 tests/integration.py
env CLUTCH=../clutch.rex python3 tests/browser.py
env CLUTCH=../clutch.rex python3 tests/picker.py
env CLUTCH=../clutch.rex python3 tests/navigation.py
stylua --check lua bin/*.lua tests/*.lua tools/preview.lua
luacheck lua bin/*.lua tests/*.lua tools/preview.lua
shellcheck bin/terminal bin/worktrees bin/worktrees-report
```

[CI](.github/workflows/ci.yml) runs StyLua, Luacheck, ShellCheck and the four Lua specs on every pull request and on `main`. The Python tests need a Rex server, so they stay local.

The Lua specs also run on Lua 5.4. The Python tests create a temporary home, config, private Rex server, PTYs and Git clone. They clone the current repository’s committed files by default and remove the remotes. Set `SEED_REPO` to another local Git repo or `TEST_REX` to an alternate CLI. The integration suite exercises Rex focus, worktree creation and the queued app action. The browser test exercises repeated opens, stacking, minimize, splits and a simulated palette focus change. The attention test uses `cc` to build a temporary program that emits Codex’s title and status sequences without starting an agent. The [completion test](tests/completions.py) checks preview, dismissal, a visit by key, a shared return route, repeat reports and multiple tasks in one pane. See [decision 10](docs/decisions.md#10-keep-a-separate-list-of-completed-panes--trial). The navigation suite uses 12 checkouts and two sessions, a CLI outside PATH, real program reports, live moves, private view storage and exact return across sessions on one connection. Native keyboard dispatch and app rendering require a separate interactive check.

The [tab test](tests/visible_tab.py) scripts the app’s response while Rex manages the real floating layer, tabs and splits. It checks permission refusal, retry, a remembered split, first-time tab creation and the read mark after a dismissal. The [assignment test](tests/assignment.py) uses two repos and checks Enter, both pickers, the waiting shortcut, branch creation, a missing checkout, a program replacement and a config reload.

The [reporting test](tests/reporting.py) runs the real `worktrees-report` command against private servers. It uses `cc` to build [a small program](tests/agent.c) that stays in its pane and runs each line it is given, the way an agent runs tools. The same binary stands in for `codex`, `claude` and a daemon outside every pane. The test covers two agents in one directory, links, counts and routes, replacing and clearing, manual precedence, refusals, pairing, expiry, concurrent reports, a replaced program, removed checkouts, `agents = false`, resume records and a server restart. Only `rex.ui.pick` is scripted. No real agent runs in it. The [report spec](tests/report_spec.lua) checks the identity rules and the link rows without Rex.

The picker test labels its two scratch clones `clutch.rex` and `session-names.rex`. Only `rex.ui.pick` is scripted. It verifies both destinations for a single checkout, duplicate tab labels across sessions, cancellation and target changes while the menu is open. With `PICKER_CAPTURE`, the test needs Neovim and saves the prompts and terminal captures for `tools/build_picker.py`. The native UI path without a connected app is also exercised in `tests/integration.py`.

Rebuild the original tree preview with `python3 tools/preview.py`. It checks the SHA-512 of the Fengari Web 0.1.4 npm archive and embeds the runtime, its license and the Lua modules into one file. Pass a local copy of the archive as the sole argument for an offline build.
