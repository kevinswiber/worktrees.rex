"""One checkout can host two agents working on different repositories."""

import json
import os
from pathlib import Path

from integration import (
    Floating,
    Server,
    clone_fixture,
    config,
    fixtures,
    git,
    start,
    wait_until,
)
from navigation import add
from picker import SCRIPTED_PICK


def check():
    server = Server(SCRIPTED_PICK + config(bool(os.environ.get("CLUTCH"))))
    server.env["TEST_PICKER"] = str(server.root)
    with server as s:
        repo, linked = fixtures(s)
        project = s.root / "different project.rex"
        clone_fixture(project)
        sid, source = start(s, repo)
        agent = add(
            s,
            sid,
            repo,
            "Agent",
            [
                "/bin/sh",
                "-c",
                r'printf "\033]7501;state=blocked:app=agent\007"; read -r answer; exec /bin/sleep 60',
            ],
        )["block_ids"][0]

        def focus(bid):
            s.api("session.focus_block", session_id=sid, block_id=bid)

        def invoke(bid, action, *answers):
            (s.root / "answers").write_text(json.dumps(answers))
            return s.api(
                "client.action",
                session_id=sid,
                block_id=bid,
                origin="palette",
                action="worktrees_" + action,
            )

        def process():
            return s.api(
                "com.superlogical.terminal.process", session_id=sid, block_id=agent
            )["foreground"]

        focus(agent)
        original = process()
        state = s.root / "state/rex/worktrees.rex"
        file = state / ("assignment-" + agent.split(":")[1] + ".json")
        invoke(agent, "assign", {"cancel": True})
        assert not file.exists()
        assignment = invoke(agent, "assign", {"text": str(project)})
        assert assignment["result"]["assigned"] and not assignment["client_actions"]
        assert file.stat().st_mode & 0o777 == 0o600
        record = json.loads(file.read_text())
        assert record["pid"] == original["pid"] and record["path"] == str(
            project.resolve()
        )
        assert process()["cwd"] == original["cwd"]
        s.call("config", "reload", "--json")
        panel = Floating(s, sid, agent)
        screen = panel.expect("↗ Assigned")
        assert "different project.rex" in screen and "example project" in screen, screen
        panel.resize(46, 18)
        panel.expect("Assigned · Terminal")
        panel.send("q")
        panel.closed()
        print(
            "PASS  Typed checkout, config reload, private assignment, actual terminal directory and narrow view."
        )

        focus(source)
        selected = invoke(source, "pick", {"title": "different project.rex / main"})
        assert selected["result"]["block_id"] == agent
        selected = invoke(agent, "pick", {"title": "example project / main"})
        assert selected["result"]["block_id"] == source
        jumped = invoke(
            source,
            "jump",
            {"subtitle": str(project.resolve()).replace(s.env["HOME"], "~")},
        )
        assert jumped["result"]["block_id"] == agent
        focus(source)
        result = invoke(source, "next")
        assert result["result"]["block_id"] == agent
        assert process()["cwd"] == original["cwd"]
        assert len(s.api("session.view", session_id=sid)["windows"]) == 2
        print(
            "PASS  Both pickers and the waiting shortcut resolve the agent, preserving its sibling and both tabs."
        )

        # A missing checkout stops owning this pane even with the old
        # assignment on disk. Never guess another Git root from its parent.
        moved = project.rename(s.root / "renamed")
        invoke(agent, "pick", {"cancel": True})
        prompt = json.loads((s.root / "prompts").read_text().splitlines()[-1])
        assert prompt["items"][0]["title"] == "example project / main"
        assert prompt["items"][0]["detail"] == "2 tabs…"
        assert not any("different project" in row["title"] for row in prompt["items"])
        moved.rename(project)
        print(
            "PASS  An unavailable checkout falls back to the real terminal directory."
        )

        try:
            invoke(
                agent,
                "assign",
                {
                    "title": "example project / feat/review",
                    "event": {
                        "method": "session.focus_block",
                        "args": {"session_id": sid, "block_id": source},
                    },
                },
            )
        except RuntimeError as exc:
            assert "original terminal changed" in str(exc), exc
        else:
            raise AssertionError("assignment survived a focus change")
        assert json.loads(file.read_text()) == record
        panel = Floating(s, sid, source, origin="key")
        panel.expect("1 waiting")
        panel.send("!")
        panel.expect("↗ Assigned")
        panel.send({"key": "enter"})
        view = panel.closed()
        active = next(
            w for w in view["windows"] if w["window_id"] == view["active_window_id"]
        )
        assert active["focused_block_id"] == agent and len(view["windows"]) == 2

        # The confirmation and Git write must agree on the assigned
        # repository, even though the foreground cwd is in another clone.
        created = invoke(agent, "pick", {"text": "fix/assigned"}, {"id": "create"})
        assert created["result"]["created"]
        assert git(project, "branch", "--list", "fix/assigned")
        assert not git(repo, "branch", "--list", "fix/assigned")
        assert process()["cwd"] == original["cwd"]
        print(
            "PASS  Enter finds the assigned pane. Confirmed creation uses only the assigned repo."
        )

        focus(agent)
        cleared = invoke(agent, "assign", {"id": "follow"})
        assert not cleared["result"]["assigned"] and not file.exists()
        invoke(agent, "assign", {"title": "example project / feat/review"})
        assert json.loads(file.read_text())["path"] == str(linked.resolve())
        s.call("send", "-s", sid, "-b", agent, "\r")
        replacement = wait_until(process, lambda p: p["name"] == "sleep")
        assert replacement["pid"] == original["pid"]
        panel = Floating(s, sid, agent)
        screen = panel.expect("On disk")
        assert (
            "↗ Assigned" not in screen
            and Path(process()["cwd"]).resolve() == repo.resolve()
        )
        panel.send("q")
        panel.closed()
        print(
            "PASS  Stale menu refused, Follow clears the pin, and a replacement program uses its own directory."
        )


if __name__ == "__main__":
    check()
