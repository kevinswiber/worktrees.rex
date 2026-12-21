# Working with agents

Worktrees shows which panes are waiting, working or done. It places each pane under the checkout of its terminal directory. This page covers the cases where that needs help.

## When an agent works in a different checkout

Focus the agent and choose **Assign Pane to Worktree…** in the command palette. Pick a checkout or type an existing directory such as `~/src/editor`. With `discover = false`, choose from the listed checkouts. Choose **Follow terminal directory** to undo the assignment.

The tree marks an assigned pane with **↗** and shows its real terminal directory in the inspector. The two pickers and agent shortcuts use the assigned checkout too. **Worktrees…** uses that checkout as the starting point when you type a new branch. The action leaves the terminal, the agent’s working directory and every other pane alone.

An assignment follows that foreground program in that pane. It survives a config reload. A different program, a Rex server restart or a missing checkout sends the pane back to its terminal directory. If the original program regains the foreground, its assignment can apply again.

An agent can also [report its own checkouts](#let-an-agent-report-its-checkouts). Your assignment always wins over a report.

## Let an agent report its checkouts

An agent that starts in one repository and does its work in another can say so. This is optional. Nothing reports until you link the command below and a program calls it. Installing the plugin leaves every agent’s configuration alone.

```sh
worktrees-report set ~/worktrees/api/feat/tokens --also ~/src/web
worktrees-report show
worktrees-report clear
```

The first directory is the primary checkout. The agent’s pane moves under it in the tree. Each `--also` checkout gets a link to that same pane, up to eight. `set` replaces the previous report, so pass the full set each time. Any directory inside a checkout works. Each one must be a registered worktree of its repository. Add `--for 2h` for work with a known end and `--json` for scripts. The command changes no directory, Git state, focus or layout. It exits with 0 when done, 2 when no pane is identified, 3 for a bad argument and 4 when Rex is unavailable.

```text
Pane     codex in api / Agent
Linked   by pairing
Primary  api / feat/tokens
Related  web / main
Shown    yes
```

**In the tree.** The pane’s row shows **↗** and its number of links, such as `+1`. The related checkout shows **↗ 1 agent** and a row such as `↗ codex · api`. Enter on that row goes to the exact pane. `t` and `s` there still open or resume the related checkout itself. The native pickers add one **Linked agent** row next to the checkout’s usual choice. A link counts nothing. A question or a Done result counts once, and **Next**, **Done** and **Return** stop once at the pane. Try it with [`bin/worktrees --demo`](usage.md#try-the-browser-without-installing) under `clutch.rex / chore/ci-matrix`.

![A link to a Codex agent under a related checkout, with the agent’s home checkout in the inspector](links.png)

**Set it up.** Link the command from the plugin’s checkout into a directory on your `PATH`. Clutch keeps the checkout in `~/.local/share/rex/clutch/worktrees.rex` by default. The skill is a second, separate step. It teaches Claude Code or Codex to report when the checkouts of a task change and to stay quiet otherwise. Start a new conversation afterwards. Without the skill, ask the agent in your own words or call the command from a script.

```sh
mkdir -p ~/.local/bin
ln -s ~/.local/share/rex/clutch/worktrees.rex/bin/worktrees-report ~/.local/bin/worktrees-report
# Optional: the skill, for either agent or both
ln -s ~/.local/share/rex/clutch/worktrees.rex/skills/worktrees-report ~/.claude/skills/worktrees-report
ln -s ~/.local/share/rex/clutch/worktrees.rex/skills/worktrees-report ~/.codex/skills/worktrees-report
```

**Which pane.** Worktrees never guesses. It ignores `REX_BLOCK`, focus and directories, because a shared Codex daemon can hand several panes the same values. A report lands only on a pane Rex can confirm, in this order. [Decision 14](decisions.md#14-identify-the-pane-from-evidence-rex-can-check--trial) has the details.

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

**Remove it.** Delete the links. Set `agents = false` to ignore reports already on disk and hide the pairing action. The last command clears the stored reports and pairings.

```sh
rm ~/.local/bin/worktrees-report ~/.claude/skills/worktrees-report ~/.codex/skills/worktrees-report
find ~/.local/state/rex/worktrees.rex \( -name 'report-*.json' -o -name 'pair-*.json' \) -delete
```

## Review completed tasks

In the [full setup](configuration.md#install-with-clutch), set `done_key = "ctrl+cmd+m"` to enable the shortcut, the palette action and the tree controls. For just the action and tree controls, set `completions = true`. Both are off by default. The single-command setup (`picker_only`) skips activity tracking.

**● Done** means Worktrees has a result for you. Press `d` to preview it. Press `Enter` to open it, or `D` to dismiss it and stay in the tree. Either changes the dot to **✓ Done**. The shortcut opens the result directly. Running any Worktrees key or palette action from a Done pane reviews that pane too, since you’re looking at it. Previewing or closing the tree leaves it pending. A new report in that pane brings the dot back. The Done count includes only pending panes. Searching for `done` also finds reviewed results.

Rex exposes [program status](https://www.superlogical.com/rex/docs/build/program-status) and update times. Its [notification read state](https://discord.com/channels/1546797889009881158/1573121171795349535) is unavailable to the plugin. Existing Done reports appear on first use, even if you already saw them in Rex. Visiting a tab by hand, using a picker or clearing a Rex notification leaves the Worktrees dot alone until you run a Worktrees action from that pane. `D` also asks the Rex app you opened the tree from to mark the pane read. The message then says **Reviewed here and in Rex**. That needs Remote Control. Without it the message says **Reviewed in Worktrees** and Rex keeps its own mark.

![A finished test run selected in the tree, with its result in the inspector](done.png)
