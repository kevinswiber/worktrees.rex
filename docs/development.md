# How it works and how to test it

## How it works

- A local Rex Unix socket and Git with `worktree list --porcelain -z` are required. This prototype targets macOS. A remote action is declined and blocks identified as remote are skipped.
- Discovery asks Rex for terminal process directories and Git for the checkout root and registered worktrees. No directory crawl, label parsing or terminal content scraping is involved. A missing process directory is counted separately. This can happen during shell startup and may hide a matching tab until you refresh.
- **Worktrees…** skips activity checks, retries missing process directories once and rechecks focus and checkout identity after selection. It keeps only the last successful creation IDs per checkout in the running config to distinguish quick reopens from retries. By default, placement follows live terminal directories. [An explicit assignment](agents.md#when-an-agent-works-in-a-different-checkout) overrides that default for one program in one pane. An [agent report](agents.md#let-an-agent-report-its-checkouts) does the same when you have made no choice for that pane.
- Rex program status reports (OSC 7501) supply activity in the tree. A blocked or failed pane counts once even when it reports several tasks.
- For a working Codex pane, Worktrees also recognizes both frames of the `Action Required` terminal title. The title and status must belong to the foreground Codex process. Worktrees reads no terminal output and saves no title. If the title is disabled or ownership is unavailable, only the reported status applies. See [decision 9](decisions.md#9-recognize-input-requests-while-codex-works--accepted).
- A tab you haven’t named is listed by its program and that program’s own title, such as `claude · Fix the parser`. The program is the name it was started with, since Rex names Claude Code by its file, a version number. The title counts only when the foreground process set it. A shell’s title is skipped because it repeats the directory. A leading spinner or mark is dropped so the row holds still. The title is shown and searched. It never places a pane and is never saved. See [decision 16](decisions.md#16-call-an-unnamed-tab-by-its-program-and-title--trial).
- An agent report applies only to a pane confirmed by the process tree, the program’s resume record or a code you picked. Each refresh rechecks the program and the checkouts. Reports reach the tree on the next refresh, about two seconds while it is open. The reporting command is a one-shot `rex do` script.
- While browsing or searching, the viewer checks for changes to panes, directories and program status about every two seconds. It reuses the Git inventory for unchanged directories for about 14 seconds. Press `r` for an immediate refresh. Updates pause during branch review.
- Live updates keep the selected row by ID. When the row disappears or its destination changes, check the new highlight and press Enter again. Opening a destination rechecks its identity, checkout and source view. A session rename alone does not disturb a match.
- A short-lived `rex do` worker reads session metadata on its own connection. This keeps the app’s event subscriptions intact. The plugin does no discovery during config load. It uses Clutch’s CLI lookup when available and knows the standalone Rex Server bundle paths on Mac. No native helper, shell hook or background service is required.

## Checks

Run these from the repo root.

```sh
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

[CI](../.github/workflows/ci.yml) runs StyLua, Luacheck, ShellCheck and the four Lua specs on every pull request and on `main`. The Python tests need a Rex server, so they stay local.

The Lua specs also run on Lua 5.4. The Python tests create a temporary home, config, private Rex server, PTYs and Git clone. They clone the current repository’s committed files by default and remove the remotes. Set `SEED_REPO` to another local Git repo or `TEST_REX` to an alternate CLI. The integration suite exercises Rex focus, worktree creation and the queued app action. The browser test exercises repeated opens, stacking, minimize, splits and a simulated palette focus change. The attention test uses `cc` to build a temporary program that emits Codex’s title and status sequences without starting an agent. The [completion test](../tests/completions.py) checks preview, dismissal, a visit by key, a shared return route, repeat reports and multiple tasks in one pane. See [decision 10](decisions.md#10-keep-a-separate-list-of-completed-panes--trial). The navigation suite uses 12 checkouts and two sessions, a CLI outside PATH, real program reports, live moves, private view storage and exact return across sessions on one connection. Native keyboard dispatch and app rendering require a separate interactive check.

The [tab test](../tests/visible_tab.py) scripts the app’s response while Rex manages the real floating layer, tabs and splits. It checks permission refusal, retry, a remembered split, first-time tab creation and the read mark after a dismissal. The [assignment test](../tests/assignment.py) uses two repos and checks Enter, both pickers, the waiting shortcut, branch creation, a missing checkout, a program replacement and a config reload.

The [reporting test](../tests/reporting.py) runs the real `worktrees-report` command against private servers. It uses `cc` to build [a small program](../tests/agent.c) that stays in its pane and runs each line it is given, the way an agent runs tools. The same binary stands in for `codex`, `claude` and a daemon outside every pane. The test covers two agents in one directory, links, counts and routes, replacing and clearing, manual precedence, refusals, pairing, expiry, concurrent reports, a replaced program, removed checkouts, `agents = false`, resume records and a server restart. Only `rex.ui.pick` is scripted. No real agent runs in it. The [report spec](../tests/report_spec.lua) checks the identity rules and the link rows without Rex.

The picker test labels its two scratch clones `clutch.rex` and `session-names.rex`. Only `rex.ui.pick` is scripted. It verifies both destinations for a single checkout, duplicate tab labels across sessions, cancellation and target changes while the menu is open. With `PICKER_CAPTURE`, the test needs Neovim and saves the prompts and terminal captures for `tools/build_picker.py`. The native UI path without a connected app is also exercised in `tests/integration.py`.

Rebuild the offline preview with `python3 tools/preview.py`. It checks the SHA-512 of the Fengari Web 0.1.4 npm archive and embeds the runtime, its license and the Lua modules into one file. Pass a local copy of the archive as the sole argument for an offline build.

## Screenshots

Take the screenshots again with `python3 tools/screenshots.py`. It runs the browser’s demo in a terminal on a disposable Rex server, captures the screen with `rex capture --format=html` and renders it with headless Chrome. Set `CHROME` to another Chrome or Chromium binary. The colors are the sample palettes of the offline preview. In Rex your terminal theme supplies them.
