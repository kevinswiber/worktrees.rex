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

**Browse Worktrees** opens one floating browser per tab. Run it again to bring the same pane to the front and give it keyboard focus, even if you minimized it. Your search and selection stay in place. Close it with `q` to start a fresh browser next time.

The browser uses your terminal’s foreground, background and ANSI palette. The highlighted row swaps the foreground and background. With `NO_COLOR` set in the viewer’s environment, `▎>` marks the selection in plain text. The offline tree preview uses sample colors matched to your browser’s light or dark appearance.

[Open the offline preview](docs/preview.html) and try **Next agent** twice, then **Return**. You start in an editor, visit two questions in different checkouts, and land back in that editor with one action. The preview uses the plugin’s Lua tree, navigation and layout code against sample data. Everything stays in memory.

[![The worktree tree and inspector with two waiting agents and an editor in a split tab](docs/preview.png)](docs/preview.html)

### Four additional actions in Rex

With the full setup, **Worktrees…** stays in the palette without a key. These four shortcuts keep their original behavior. All bindings are optional.

| Example key | Palette action | What it does |
| --- | --- | --- |
| `⌃⌘G` | Browse Worktrees | Open or refocus the tree. Press `!` to reveal a waiting pane and `Enter` to switch to it. |
| `⌃⌘K` | Quick Switch Worktree… | Find a checkout in the native picker. Resume it or open a session there. |
| `⌃⌘N` | Next Waiting Agent | Go to the next pane that needs attention, skipping the pane you’re in. |
| `⌃⌘B` | Return to Previous Task | Go back to the exact pane you left before the first jump. |

**Working · Needs input** means Codex has a request open and can still make progress. The same pane counts once in each total. Press `!` or `Tab` to find it in the tree, or use **Next Waiting Agent** from another pane. When Codex clears the request, the next refresh removes it from the waiting list.

**Next** walks the full tree in order and wraps. It uses the local Git panes that Rex can identify. No other waiting pane means focus stays where it is. No new tabs, sessions or worktrees are created by Next or Return.

**Return** remembers one starting point for a chain of jumps. Each jump must start at the previous destination. A shortcut invoked from a different pane starts fresh. The return point belongs to that client connection and lives only in the running config. A successful return consumes it. A moved or closed destination is never replaced with a similarly named tab. Use the same connected Rex app for the whole sequence. Separate CLI invocations have separate client IDs.

**Focus is shared within a Rex session.** These actions queue session selection on the initiating client. Another person or device viewing the target session may see its active tab or focused pane change. The shortcuts do not change Rex’s Remote Control setting.

## Try the tree without installing the plugin

Run one of these commands in a **focused local Rex terminal** on macOS. No plugin install, config reload, or new key binding is needed. The demo also works in a regular terminal with a running Rex server.

```fish
~/src/worktrees.rex/bin/worktrees --demo
~/src/worktrees.rex/bin/worktrees
~/src/worktrees.rex/bin/worktrees --sidebar
~/src/worktrees.rex/bin/worktrees --sidebar ~/src/clutch.rex
```

The last three commands use your real local sessions and Git checkouts. In the demo, `]` and `[` simulate Next and Return. The optional directory includes a project even when none of its checkouts are open. The sidebar is a temporary floating layer at the left of the active tab. It closes on a successful switch or when you press `q`. Rex's built-in sidebar and saved layouts stay as they are.

### Get around

| Key | What happens |
| --- | --- |
| `↑` `↓` or `k` `j` | Move through visible rows. The mouse wheel works too. |
| `←` `→` or `h` `l` | Fold a group or go up one level, expand it or enter it. |
| `Space` | Toggle the selected group. You can also click its arrow. |
| `/` | Find branches, paths, sessions, tabs, programs or status text inside folded groups. `Esc` restores the previous selection. |
| `!` or `Tab` | Reveal the next pane needing input or reporting a failure. Focus stays in the tree. |
| `i` | Toggle a full-width inspector. Use it to read details in the sidebar. |
| `Enter` | Resume the selected pane or open an unused checkout in a tab here. On a repository row it toggles the group. A second click on a selected row does the same. |
| `t` | **Use this session**. When Enter would switch sessions, this option reuses a matching tab in the current session or opens one here. |
| `s` | Resume an existing destination or open an unused checkout as a separate session. |
| `n` or `+` | Review a new branch and worktree from the selected checkout's commit. A repository row uses its first checkout, normally the main one. |
| `r` | Rescan sessions, worktrees and Git changes. In the demo this restores the sample data. |
| `?`, `Esc`, `q` | Show keys, cancel or go back, close the browser. |

The `‹` marks the invoking checkout. A single-pane tab stands in for its pane. A split with panes in two checkouts appears under both, with only the relevant panes in each. Session labels appear on tabs when several sessions use the same checkout. The inspector shows which pane Enter will choose. The tree prioritizes blocked panes, then failures, then running panes that need input. Otherwise it preserves existing focus.

Crossing sessions from the floating tree needs the initiating app and its Remote Control permission. If the switch fails, use `t` to stay here or use the native Quick Switch action. An already created checkout or session stays available. Quick Switch, Next and Return use Rex’s action queue on the invoking client and require no remote-control request.

### What the tree remembers

Closing the tree normally saves the expanded rows, selection, invoking checkout and scroll position. Reopening in the same checkout picks up where you left off. Changing checkouts follows you to the new checkout. A fresh scan supplies all destinations. Saved row IDs can include local paths and Rex IDs. No pane contents, program messages, Git changes or return points are saved.

Each platform has its own file, such as `$XDG_STATE_HOME/rex/worktrees.rex/tree-macos.json` or `tree-terminal.json`. The default state root is `~/.local/state`. Files are replaced atomically with owner-only permissions. Two viewers on one platform share the last saved view. Set `remember = false` to skip reading and writing it. The demo never uses this file.

### Create a real worktree

1. Select a repo or branch and press `n`. Type a fresh branch name such as `feat/shortcuts` and press Enter.
2. Review the source commit and full destination. The default is a tab in this session. Press Tab to choose a separate session.
3. Press `y` to create it, or Esc to cancel. If the plan doesn't fit, enlarge the pane before confirming.

For a main checkout at `~/src/editor`, the example creates a sibling at `~/src/editor.feat-shortcuts`. It starts from the selected commit. Uncommitted changes stay in the source checkout. Branches use a conservative ASCII subset. Existing branch names, destination paths and symlinks are refused during review and checked again before dispatch.

The only Git write the browser requests is `git worktree add --no-track -b` after confirmation. The prototype has no delete, prune, force, commit or push action. If Git is interrupted, inspect the branch and directory before retrying. A failed checkout can leave files or a branch. Closing the browser never requests cleanup.

## Optional Clutch setup

Add this local spec to the list you pass to `require("clutch").setup` and reload the config. Omit the four key options for palette-only access. Choose unused bindings if your keymap already uses these.

```lua
{
  dir = "~/src/worktrees.rex",
  opts = {
    repos = { "~/src/clutch.rex", "~/src/session-names.rex", "~/src/workspaces.rex", "~/src/native.rex" },
    sidebar = true,             -- leave out for a centered browser
    key = "ctrl+cmd+g",
    jump_key = "ctrl+cmd+k",
    next_key = "ctrl+cmd+n",
    return_key = "ctrl+cmd+b",
    -- remember = false,       -- keep the view in memory for this invocation only
    -- discover = false,       -- limit Git discovery to repos above and the current project
    -- create = false,         -- hide new-branch actions
    -- split = true,           -- start with two side-by-side shells
    -- rex = "/path/to/rex",   -- override CLI discovery
  },
}
```

The full setup registers `worktrees_pick`, `worktrees`, `worktrees_jump`, `worktrees_next` and `worktrees_return`. Quick Switch uses the native picker. It queues a session selection on the client invoking the action and creates a full session for a checkout without a matching pane. It can also accept an absolute checkout root as its `path` argument. The floating browser offers the tree and the current-session workflow.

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
- **Worktrees…** skips activity checks, retries missing process directories once and rechecks focus and checkout identity after selection. It keeps only the last successful creation IDs per checkout in the running config to distinguish quick reopens from retries. Placement depends on live terminal directories. A shell that changes directories can change which project its tab represents.
- Rex program status reports (OSC 7501) supply activity in the tree. A blocked or failed pane counts once even when it reports several tasks.
- For a working Codex pane, Worktrees also recognizes both frames of the `Action Required` terminal title. The title and status must belong to the foreground Codex process. Worktrees reads no terminal output and saves no title. If the title is disabled or ownership is unavailable, only the reported status applies. See [decision 9](docs/decisions.md#9-recognize-input-requests-while-codex-works--accepted).
- While browsing or searching, the viewer checks for changes to panes, directories and program status about every two seconds. It reuses the Git inventory for unchanged directories for about 14 seconds. Press `r` for an immediate refresh. Updates pause during branch review.
- Live updates keep the selected row by ID. When the row disappears or its destination changes, check the new highlight and press Enter again. Opening a destination rechecks its identity, checkout and source view. A session rename alone does not disturb a match.
- A short-lived `rex do` worker reads session metadata on its own connection. This keeps the app’s event subscriptions intact. The plugin does no discovery during config load. It uses Clutch’s CLI lookup when available and knows the standalone Rex Server bundle paths on Mac. No native helper, shell hook or background service is required.

## Local checks

```fish
cd ~/src/worktrees.rex
luajit tests/spec.lua
luajit tests/host_spec.lua
luajit tests/picker_spec.lua
env PICKER_CAPTURE=output/picker/story.json python3 tests/picker.py
python3 tools/build_picker.py
python3 tests/integration.py
python3 tests/browser.py
python3 tests/attention.py
python3 tests/navigation.py
# Optional checks through a nearby Clutch checkout
env CLUTCH=../clutch.rex python3 tests/integration.py
env CLUTCH=../clutch.rex python3 tests/browser.py
env CLUTCH=../clutch.rex python3 tests/picker.py
env CLUTCH=../clutch.rex python3 tests/navigation.py
stylua --check lua bin/*.lua tests/*.lua tools/preview.lua
luacheck lua bin/*.lua tests/*.lua tools/preview.lua
shellcheck bin/terminal bin/worktrees
```

The Lua specs also run on Lua 5.4. The Python tests create a temporary home, config, private Rex server, PTYs and Git clone. They clone the current repository’s committed files by default and remove the remotes. Set `SEED_REPO` to another local Git repo or `TEST_REX` to an alternate CLI. The integration suite exercises Rex focus, worktree creation and the queued app action. The browser test exercises repeated opens, stacking, minimize, splits and a simulated palette focus change. The attention test uses `cc` to build a temporary program that emits Codex’s title and status sequences without starting an agent. The navigation suite uses 12 checkouts and two sessions, a CLI outside PATH, real program reports, live moves, private view storage and exact return across sessions on one connection. Native keyboard dispatch and app rendering require a separate interactive check.

The picker test labels its two scratch clones `clutch.rex` and `session-names.rex`. Only `rex.ui.pick` is scripted. It verifies both destinations for a single checkout, duplicate tab labels across sessions, cancellation and target changes while the menu is open. With `PICKER_CAPTURE`, the test needs Neovim and saves the prompts and terminal captures for `tools/build_picker.py`. The native UI path without a connected app is also exercised in `tests/integration.py`.

Rebuild the original tree preview with `python3 tools/preview.py`. It checks the SHA-512 of the Fengari Web 0.1.4 npm archive and embeds the runtime, its license and the Lua modules into one file. Pass a local copy of the archive as the sole argument for an offline build.
