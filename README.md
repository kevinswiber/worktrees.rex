# worktrees.rex

Find your Git worktrees across projects and get back to the right tab and pane in [Rex](https://www.superlogical.com/rex/docs).

![The Worktrees browser with two waiting agents, a finished test run and an editor in a split tab](docs/browser.png)

- **See every checkout in one tree.** A repo folds down to one row or opens into worktrees, tabs and split panes.
- **Find the agent that needs you.** Panes that need input are counted at the top and marked in the tree, even inside a folded repo.
- **Jump and come back.** Go to the next waiting agent with a key, then return to the exact pane you left.
- **Open or create a worktree.** One palette command resumes a matching tab, opens a checkout in a new tab or creates a branch and worktree after you confirm.
- **Review finished tasks.** Opt in to see which results you haven’t looked at yet.
- **Let agents say where they work.** Claude Code or Codex can report the checkouts of a task, so its pane shows up under the worktree it edits.

This is an early prototype for local sessions on macOS. The [decisions](docs/decisions.md) explain what it does and why.

## Requirements

- [Rex](https://www.superlogical.com/rex/docs) on macOS. Run `rex version` to check.
- Git 2.36 or later. Run `git --version` to check.
- [Clutch](https://github.com/kevinswiber/clutch.rex) to install the plugin. You can also [load it without Clutch](docs/configuration.md#without-clutch).

## Install

1. Run `rex config check` in a local Rex pane. Look for `path:` to find your config.
2. Save this as `plugins/worktrees.lua` beside your config.

   ```lua
   return {
     "kevinswiber/worktrees.rex",
     opts = {
       key = "ctrl+cmd+g",        -- Browse Worktrees
       next_key = "ctrl+cmd+n",   -- Next Waiting Agent
       return_key = "ctrl+cmd+b", -- Return to Previous Task
     },
   }
   ```

3. Run `rex config reload`, then **Plugins: Install** in the command palette.
4. Press `⌃⌘G` in a local terminal, or run **Browse Worktrees** from the command palette.

Every key is optional. Leave them out and use the command palette. [Setup and options](docs/configuration.md) has the full list, including a setup with just the **Worktrees…** picker.

## Try it first

The demo runs the browser on sample data. It needs the Rex CLI and changes nothing.

```sh
git clone https://github.com/kevinswiber/worktrees.rex
worktrees.rex/bin/worktrees --demo
```

Press `?` for the keys and `q` to close. In the demo, `]`, `m` and `[` stand in for **Next Waiting Agent**, **Next Completed Task** and **Return to Previous Task**.

You can also download the [offline preview](docs/preview.html) and open it in a browser. It runs the same tree code with no Rex at all.

## Documentation

- [Using Worktrees](docs/usage.md) covers the picker, the browser and its keys, jumping between agents and creating a worktree.
- [Working with agents](docs/agents.md) covers an agent that works in another checkout, agent reports and reviewing finished tasks.
- [Setup and options](docs/configuration.md) covers every option, layouts for new tabs and what the plugin saves.
- [How it works and how to test it](docs/development.md) covers where the data comes from and the test suites.
- [Decisions](docs/decisions.md) records why the plugin works the way it does.

## License

[MIT](LICENSE)
