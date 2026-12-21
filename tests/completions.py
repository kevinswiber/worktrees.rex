"""Review real OSC 7501 results on a disposable server with two clients."""

import json
import os

from integration import Floating, Server, config, fixtures, start, wait_until
from navigation import add

# Reuse the same pane, app and message. Only Rex's update time changes.
RESULTS = r"""
while true; do
    printf '\033]7501;state=done:app=review:msg=VGVzdHMgcGFzc2Vk\007'
    read -r next || break
done
"""

# The old record stays first when the second task finishes.
CHILDREN = r"""
printf '\033]7501;id=alpha:state=done:app=review:msg=QnVpbHQ=\007'
read -r next
printf '\033]7501;id=beta:state=done:app=review:msg=VGVzdHMgcGFzc2Vk\007'
read -r next
printf '\033]7501;id=beta:state=clear\007'
read -r next
"""

# A single client calling both shortcuts keeps its original return point.
ROUTE = """
local function press(name, block, expected)
  local r = assert(rex.call("client.action", {session_id=rex.session_id,
    block_id=block, origin="key", action="worktrees_"..name}))
  if expected then
    assert(r.result.moved and r.result.block_id == expected)
    assert(not r.result.completion and not r.result.warning)
    assert(#r.client_actions == 1 and r.client_actions[1].action == "session.select")
  else
    assert(not r.result.moved and #r.client_actions == 0)
  end
  local view = assert(rex.call("session.view", {session_id=rex.session_id}))
  for _, w in ipairs(view.windows) do
    if view.active_window_id == w.window_id then
      assert(w.focused_block_id == (expected or block))
    end
  end
end
press("next", rex.block_id, rex.args.question)
press("done", rex.args.question, rex.args.result)
press("done", rex.args.result, nil)
press("return", rex.args.result, rex.block_id)
return {ok=true}
"""


def check():
    spec = config(bool(os.environ.get("CLUTCH"))).replace(
        "local opts={", 'local opts={done_key="ctrl+cmd+m",'
    )
    with Server(spec) as s:
        keys = json.loads(s.call("keymap", "--json"))
        assert not keys["diagnostics"]
        assert any(
            b["keys"] == ["ctrl+cmd+m"] and b["action"] == "worktrees_done"
            for b in keys["bindings"]
        )
        repo, checkout = fixtures(s)
        sid, home = start(s, repo)
        result = add(s, sid, checkout, "Checks", ["/bin/sh", "-c", RESULTS])[
            "block_ids"
        ][0]
        directory = s.root / "state/rex/worktrees.rex"
        receipt = directory / ("done-" + result.split(":")[1] + ".json")

        def report():
            return s.api(
                "com.superlogical.terminal.program_status",
                session_id=sid,
                block_id=result,
            )["records"][0]

        def again():
            old = report()
            s.call("send", "-s", sid, "-b", result, "\r")
            return wait_until(
                report, lambda now: now["updated_at"] != old["updated_at"]
            )

        def seen(status):
            assert json.loads(receipt.read_text()) == {
                "timestamps": status["updated_at"]
            }
            assert receipt.stat().st_mode & 0o777 == 0o600
            assert report() == status  # Worktrees never edits the publisher's status.

        def no_jump(origin):
            response = s.api(
                "client.action",
                session_id=sid,
                block_id=origin,
                origin="key",
                action="worktrees_done",
            )
            assert not response["result"]["moved"] and not response["client_actions"]

        panel = Floating(s, sid, home)
        panel.resize(46, 18)
        panel.expect("1 done")
        panel.send("!")
        panel.expect("No panes need attention")
        panel.send("d")
        screen = panel.expect("D Dismiss")
        assert "Tests passed" in screen and "● Done" in screen
        panel.send("q")
        panel.closed()
        assert not receipt.exists()
        print(
            "PASS  Previewing a folded completion leaves it available and separate from waiting panes."
        )

        question = add(
            s,
            sid,
            repo,
            "Question",
            [
                "/bin/sh",
                "-c",
                r'printf "\033]7501;state=blocked:app=review\007"; read -r answer',
            ],
        )["block_ids"][0]
        first = report()
        outcome = s.call(
            "do",
            "-s",
            sid,
            "-b",
            home,
            "--json",
            "-e",
            ROUTE,
            "question=" + question,
            "result=" + result,
        )
        assert json.loads(outcome)["ok"]
        seen(first)
        no_jump(home)
        print(
            "PASS  Waiting → Done → no-op → Return, exact focus and a private timestamp-only receipt."
        )

        panel = Floating(s, sid, home)
        panel.expect("✓ Done")
        panel.send("d")
        panel.expect("No new completions")
        second = again()
        screen = panel.expect("1 done")
        assert "No new completions" not in screen
        panel.send("d")
        panel.expect("D Dismiss")
        panel.send("D")
        screen = panel.expect("Reviewed in Worktrees")
        assert "✓ Done" in screen and "1 done" not in screen and "1 waiting" in screen
        panel.send("q")
        panel.closed()
        seen(second)
        no_jump(home)
        print(
            "PASS  A new result reappears during live polling. Dismiss keeps focus and leaves waiting intact."
        )

        third = again()
        panel = Floating(s, sid, home)
        panel.expect("1 done")
        panel.send("d")
        panel.expect("D Dismiss")
        panel.send({"key": "enter"})
        view = panel.closed()
        assert len(view["windows"]) == 3
        assert any(
            w["window_id"] == view["active_window_id"]
            and w["focused_block_id"] == result
            for w in view["windows"]
        )
        seen(third)
        fourth = again()
        # A script can name a pane nobody is looking at.
        scripted = s.api(
            "client.action",
            session_id=sid,
            block_id=result,
            origin="cli",
            action="worktrees_done",
        )
        assert not scripted["result"]["moved"] and not scripted["client_actions"]
        assert scripted["result"]["reason"] == "Already at the only new completion"
        assert json.loads(receipt.read_text())["timestamps"] == third["updated_at"]
        no_jump(result)
        seen(fourth)
        fifth = again()
        panel = Floating(s, sid, result)
        panel.expect("✓ Done")
        panel.send("d")
        panel.expect("No new completions")
        panel.send("q")
        panel.closed()
        seen(fifth)
        print(
            "PASS  Enter reviews the exact pane. A key or the palette reviews the pane it ran in. A script does not."
        )

        more = add(s, sid, repo, "Pipeline", ["/bin/sh", "-c", CHILDREN])["block_ids"][
            0
        ]

        def advance(count):
            s.call("send", "-s", sid, "-b", more, "\r")
            wait_until(
                lambda: s.api(
                    "com.superlogical.terminal.program_status",
                    session_id=sid,
                    block_id=more,
                ),
                lambda data: len(data["records"]) == count,
            )

        panel = Floating(s, sid, result)
        panel.resize(46, 18)
        panel.expect("1 done")
        panel.send("d")
        panel.expect("Built")
        panel.send("D")
        panel.expect("Reviewed in Worktrees")
        advance(2)
        panel.send("r", "d")
        screen = panel.expect("D Dismiss")
        assert "1 done" in screen and "Tests passed" in screen, screen
        panel.send("D")
        panel.expect("Reviewed in Worktrees")
        advance(1)
        panel.send("r", "d")
        panel.expect("No new completions")
        panel.send("q")
        panel.closed()
        no_jump(result)
        print(
            "PASS  A pane shows its new task. Clearing that task doesn't revive an older result."
        )


if __name__ == "__main__":
    check()
