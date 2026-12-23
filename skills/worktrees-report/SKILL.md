---
name: worktrees-report
description: Run this before your first edit, build or test in a Git repository or worktree other than the directory you were started in, even for a one-line change. It tells the Worktrees browser in Rex where you are working. Run it again when that set of checkouts changes and when that work ends. Reading and searching don't count. Skip it for subagents and when the worktrees-report command is missing.
---

# Report your worktrees

Worktrees groups Rex panes by Git checkout. It can only see the directory you
were started in. When your work is somewhere else, say so with
`worktrees-report`. The command records which checkouts you use. It never
changes a directory, Git state, focus or layout, so keep working the way you
were.

## When to report

Report once when the checkouts you work in change:

- You begin editing, building or testing in another worktree or repository.
- A second checkout joins the task, or one drops out.
- The work ends or returns to the starting directory. Run `clear`.

Leave these alone:

- Reading or searching files elsewhere, or one command in another repository.
- The same checkouts again. One call per change is enough.
- Subagents and headless child runs. Only the main conversation reports.
- A missing command. If `command -v worktrees-report` prints nothing, skip
  reporting for this conversation. Do not install it.

## Commands

```sh
worktrees-report set <primary> [--also <dir>]...   # replaces the last report
worktrees-report show                              # what is recorded now
worktrees-report clear                             # back to the terminal directory
```

`<primary>` is the checkout where most of the work lands. The pane moves
under it in the tree. Each `--also` is another checkout this task changes.
It gets a link to the same pane. Any directory inside a checkout works, up
to 8 with `--also`. `set` replaces everything, so pass the full set each
time. Add `--for 2h` only when the work has a known end.

```sh
worktrees-report set ~/worktrees/api/feat/tokens --also ~/src/web
```

## What the result means

| Exit | Meaning | What to do |
| --- | --- | --- |
| 0 | Recorded. | Continue. If it says the user pinned this pane, leave it. Their choice wins. |
| 2 with a pairing code | Rex cannot tell which pane runs this conversation. | Tell the user once, in your next message: the code, and to focus this pane, run **Pair Agent with Pane…** from the Rex command palette and pick the code. The report is saved and applies when they do. Continue the task. |
| 2 without a code | This caller cannot report, for example a nested agent. | Stop reporting in this conversation. |
| 3 | A path is not a Git checkout. | Fix the path, or skip. |
| 4 | Rex is not reachable. | Skip. In a sandbox the command needs Rex's local socket. If your harness can ask to run it outside the sandbox, ask once. |

Never retry in a loop, never wait for the user to pair, and never hold up the
task for a report. After pairing, later calls from this conversation need no
code. If a later call shows the same code, the user has not paired yet. Do
not repeat the request.
