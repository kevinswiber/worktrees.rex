# Using Worktrees

Worktrees has two ways in. The picker is one command in the palette. The browser is a tree of every checkout, tab and pane. Both read the same live state from Rex and Git.

## The picker

Run **Worktrees…** from the command palette. One search covers open tabs and worktrees on disk.

- **Resume** returns to a matching tab and its focused pane. A waiting agent in a different pane stays put. This also works for manually opened tabs and renamed sessions.
- **2 tabs…** means several tabs share this checkout. Pick one by its tab name, session and program. Each split keeps its own focus. If the focused pane is in a different checkout and several other panes match, choose the pane directly. Escape leaves you where you started.
- **New tab** opens a checkout alongside another checkout of the same repository. If several sessions qualify, the current one wins, then one with the main checkout, then the first sibling found.
- **Open project** creates a session named after the repository with one tab named after the branch. A second project gets its own session. Existing tabs and panes stay where they are.
- **Type a new branch** and choose the typed name. Verify the source commit and new directory before choosing **Create & open**. The first choice is **Cancel**. Outside Git, the picker asks which repository to use when several are available. An exact match for a checked-out branch in the chosen repository reuses that checkout. An existing branch with no checkout is refused.

The picker uses the active checkout as the starting point. A new worktree contains its committed files. Uncommitted edits stay in the original checkout. The same [Git safeguards](#create-a-worktree) apply as in the browser. If a slow checkout is interrupted, inspect Git before trying again. A failed open never triggers automatic removal or another checkout.

Rex [shows its prompt on eligible connected apps](https://www.superlogical.com/rex/docs/customize/custom-ui#which-apps-are-asked). They can see the branch names and paths and the first answer wins. Session selection is queued for the initiating client. Focus inside a session is shared. This prototype handles local Mac sessions.

[![Choosing between an editor and a Checks tab in the same worktree](picker.png)](picker.html)

The [offline walkthrough](picker.html) plays the picker back in a browser. Download the HTML file and open it. Try **Cancel** on frame 4, then create the branch. On frame 7 choose **Checks**, go back and choose **feat/preview**. Both tabs share one checkout. The menus are reconstructed from test prompts. The editor and shell text come from Rex captures. The reviewer is a local test program. Playback never contacts Rex or changes any files.

## The browser

Fold a repo down to one row or expand it into checkouts, tabs and split panes. Waiting agents show up even when their checkout is folded.

![The tree and inspector with two waiting agents and an editor in a split tab](browser.png)

**Browse Worktrees** opens one floating browser per tab. It fills the tab. Set `sidebar = true` for a strip on the left instead. Run it again to bring the same pane to the front and give it keyboard focus, even if you minimized it. Your search and selection stay in place. Close it with `q` to start a fresh browser next time.

The browser uses your terminal’s foreground, background and ANSI palette. The highlighted row swaps the foreground and background. With `NO_COLOR` set in the viewer’s environment, `▎>` marks the selection in plain text. The [offline preview](preview.html) uses sample colors matched to your browser’s light or dark appearance.

Download it, open it in a browser and try **Next agent**, **Next result**, then **Return**. You start in an editor, visit a question and a completed task, and land back in that editor with one action. The preview uses the plugin’s Lua tree, navigation and layout code against sample data. Everything stays in memory.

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

## Jump between agents

With the [full setup](configuration.md#install-with-clutch), **Worktrees…** stays in the palette without a key. All bindings are optional. Enable [completion tracking](agents.md#review-completed-tasks) to add **Next Completed Task**.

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

## Create a worktree

1. Select a repo or branch and press `n`. Type a fresh branch name such as `feat/shortcuts` and press Enter.
2. Review the source commit and full destination. The default is a tab in this session. Press Tab to choose a separate session.
3. Press `y` to create it, or Esc to cancel. If the plan doesn't fit, enlarge the pane before confirming.

For a main checkout at `~/src/editor`, the example creates a sibling at `~/src/editor.feat-shortcuts`. It starts from the selected commit. Uncommitted changes stay in the source checkout. Branches use a conservative ASCII subset. Existing branch names, destination paths and symlinks are refused during review and checked again before dispatch.

The only Git write the browser requests is `git worktree add --no-track -b` after confirmation. The prototype has no delete, prune, force, commit or push action. If Git is interrupted, inspect the branch and directory before retrying. A failed checkout can leave files or a branch. Closing the browser never requests cleanup.

## Try the browser without installing

Clone the repo and run one of the `bin/worktrees` commands in a **focused local Rex terminal** on macOS. No plugin install, config reload, or new key binding is needed. The demo also works in a regular terminal with a running Rex server.

```sh
git clone https://github.com/kevinswiber/worktrees.rex
cd worktrees.rex
bin/worktrees --demo
bin/worktrees
bin/worktrees --sidebar
bin/worktrees --sidebar ~/src/my-project
```

The last three use your real local sessions and Git checkouts. In the demo, `]`, `m` and `[` simulate Next Waiting Agent, Next Completed Task and Return. The optional directory includes a project even when none of its checkouts are open. The sidebar is a temporary floating layer at the left of the active tab. It closes on a successful switch or when you press `q`. Rex's built-in sidebar and saved layouts stay as they are.
