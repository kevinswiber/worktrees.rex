# Setup and options

## Install with Clutch

With [Clutch](https://github.com/kevinswiber/clutch.rex), save this spec as `plugins/worktrees.lua` beside your Rex config. Run `rex config reload`, then **Plugins: Install** in the command palette. Omit the key options for palette-only access. Choose unused bindings if your keymap already uses these.

```lua
return {
  "kevinswiber/worktrees.rex",
  opts = {
    -- repos = { "~/src/my-project" }, -- include even when closed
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

## The picker on its own

For just the **Worktrees…** command, use this spec instead. If another tool manages branch creation, set `create = false`. See [how Rexume, Worktrunk and rex-worktrunk fit](decisions.md#2-let-existing-tools-own-their-specialties--accepted).

```lua
return {
  "kevinswiber/worktrees.rex",
  opts = {
    picker_only = true,
    key = "ctrl+cmd+g",  -- omit for palette only
    -- repos = { "~/src/my-project" }, -- include even when closed
    -- create = false,                  -- disable new branches
  },
}
```

## Without Clutch

Clone the repo, add its `lua` directory to `package.path` in your Rex config and call `setup` with the same options.

```lua
local plugin = os.getenv("HOME") .. "/src/worktrees.rex"
package.path = plugin .. "/lua/?.lua;" .. plugin .. "/lua/?/init.lua;" .. package.path
require("worktrees").setup({ key = "ctrl+cmd+g" })
```

## Layouts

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

## What Worktrees saves

Closing the browser normally saves the expanded rows, selection, invoking checkout and scroll position. Reopening in the same checkout picks up where you left off. Changing checkouts follows you to the new checkout. A fresh scan supplies all destinations. Saved row IDs can include local paths and Rex IDs. No pane contents, program messages, Git changes or return points are saved.

Each platform has its own file, such as `$XDG_STATE_HOME/rex/worktrees.rex/tree-macos.json` or `tree-terminal.json`. The default state root is `~/.local/state`. Files are replaced atomically with owner-only permissions. Two viewers on one platform share the last saved view. Set `remember = false` to skip reading and writing it. The demo never uses this file.

**Assign Pane to Worktree…** records the server instance, foreground process ID and name, repository and checkout paths in an owner-only `assignment-<block UUID>.json` file in the same directory. Clients sharing that directory share assignments. Assigning the pane again replaces the file. **Follow terminal directory** removes the current assignment. When the pane has an agent report, it records that choice instead. An expired record can remain on disk.

An [agent report](agents.md#let-an-agent-report-its-checkouts) is an owner-only `report-<block UUID>.json` file in the same directory. It holds the server instance, foreground process ID and name, a short agent name, the checkout and repository paths, the times and how the pane was identified. A waiting pairing is a `pair-<tag>.json` file with its code and the checkouts to apply. Both store a 14-digit tag derived from the conversation ID. The ID, the resume command and its arguments are never stored or printed. No terminal content or transcript is read. The command and the plugin must resolve the same state directory.

Completion tracking stores the reviewed timestamps for each pane in a separate owner-only `done-<block UUID>.json` file in the same directory. Clients sharing that directory share reviews. The file is replaced on the next review of that pane. Removing a receipt makes any current result for that pane eligible again. `remember = false` controls only the tree view. The demo uses no state files.
