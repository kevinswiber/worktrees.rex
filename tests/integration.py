"""Functional exercise against temporary repositories, an isolated Rex and real PTYs."""

import json
import os
import subprocess
import time
from pathlib import Path

from scratch import ROOT, Server


def git(cwd, *args):
    return subprocess.run(
        [
            "git",
            "-c",
            "core.hooksPath=" + os.devnull,
            "-c",
            "core.fsmonitor=false",
            *args,
        ],
        cwd=cwd,
        capture_output=True,
        text=True,
        check=True,
        env={
            "PATH": "/usr/bin:/bin:/opt/homebrew/bin",
            "HOME": str(cwd),
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CONFIG_GLOBAL": os.devnull,
        },
    ).stdout.strip()


def clone_fixture(repo):
    # A standalone clone can run these tests without any sibling projects.
    seed = Path(os.environ.get("SEED_REPO", ROOT)).resolve()
    git(
        repo.parent,
        "clone",
        "--no-local",
        "--depth=1",
        "--no-tags",
        "--",
        str(seed),
        str(repo),
    )
    git(repo, "remote", "remove", "origin")
    git(repo, "branch", "-M", "main")


def fixtures(s):
    repo = s.root / "example project"
    alt = s.root / "linked #1"
    clone_fixture(repo)
    git(repo, "worktree", "add", "-b", "feat/review", "--", str(alt), "HEAD")
    (alt / "dirty file.md").write_text("untracked")
    return repo, alt


def wait_until(read, condition, seconds=4):
    deadline = time.monotonic() + seconds
    while True:
        value = read()
        if condition(value):
            return value
        if time.monotonic() > deadline:
            raise AssertionError(value)
        time.sleep(0.05)


def start(s, path):
    created = json.loads(
        s.call(
            "new",
            "starting",
            "-c",
            str(path),
            "--json",
            "--shell=none",
            "--",
            "/bin/sleep",
            "60",
        )
    )
    return created["session_id"], created["initial_windows"][0]["block_ids"][0]


def config(clutch=False):
    path = str(ROOT)
    opts = """local pane={pane={command={"/bin/sleep","60"}}}
local opts={key="ctrl+cmd+g",jump_key="ctrl+cmd+k",next_key="ctrl+cmd+n",return_key="ctrl+cmd+b",windows={{label="Code",layout={split={direction="horizontal",before=pane,after=pane}}},
                     {label="Test",layout=pane}}}
"""
    if clutch:
        manager = Path(
            os.environ.get("CLUTCH", str(ROOT.parent / "clutch.rex"))
        ).resolve()
        return (
            opts
            + f'''
package.path="{manager}/lua/?.lua;{manager}/lua/?/init.lua;"..package.path
require("clutch").setup({{spec={{{{dir="{path}",opts=opts}}}},install={{missing=false}}}})
'''
        )
    return (
        opts
        + f'''
package.path="{path}/lua/?.lua;{path}/lua/?/init.lua;"..package.path
require("worktrees").setup(opts)
'''
    )


class Floating:
    def __init__(self, s, sid, bid, origin="palette"):
        self.s = s
        response = s.api(
            "client.action",
            session_id=sid,
            block_id=bid,
            origin=origin,
            action="worktrees",
        )
        self.actions = response.get("client_actions", [])
        layer = response["result"]
        self.sid = sid
        self.bid = layer["block_id"]
        self.resize(110, 24)

    def term(self, method, **args):
        return self.s.api(
            "com.superlogical.terminal." + method,
            session_id=self.sid,
            block_id=self.bid,
            args=args,
        )

    def send(self, *parts):
        # Rex 1.0.1 predates terminal.input.
        def encode(p):
            if isinstance(p, str):
                return p
            if "paste" in p:
                return "\033[200~" + p["paste"] + "\033[201~"
            return {"enter": "\r", "escape": "\033"}[p["key"]]

        self.term("write", data="".join(map(encode, parts)))

    def resize(self, width, height):
        self.term("resize", columns=width, rows=height)

    def expect(self, text):
        return wait_until(
            lambda: self.s.call("capture", "-s", self.sid, "-b", self.bid, "--trim"),
            lambda v: text in v,
        )

    def closed(self):
        def read():
            return self.s.api("session.view", session_id=self.sid)

        return wait_until(
            read,
            lambda v: all(
                b["block_id"] != self.bid
                for w in v["windows"]
                for l in w["layers"]
                for b in l.get("blocks", [])
            ),
        )


def smoke(clutch=False):
    with Server(config(clutch)) as s:
        print(s.call("do", str(ROOT / "tests/spec.lua")).strip())
        check = json.loads(s.call("config", "check", str(s.config), "--json"))
        assert not check["diagnostics"], check["diagnostics"]
        assert {
            "worktrees",
            "worktrees_pick",
            "worktrees_jump",
            "worktrees_next",
            "worktrees_return",
        } <= {a["name"] for a in check["actions"]}
        repo, alt = fixtures(s)
        sid, bid = start(s, repo)

        def jump(path):
            return s.api(
                "client.action",
                session_id=sid,
                block_id=bid,
                origin="palette",
                action="worktrees_jump",
                args={"path": str(path.resolve())},
            )

        # Exercise the real UI boundary in a server with no connected app.
        # The separate picker test scripts responses for the interactive path.
        try:
            s.api(
                "client.action",
                session_id=sid,
                block_id=bid,
                origin="palette",
                action="worktrees_pick",
            )
        except RuntimeError as exc:
            assert "connected Rex app" in str(exc), exc
        else:
            raise AssertionError("Expected a missing app to stop the picker")
        assert len(s.api("session.view", session_id=sid)["windows"]) == 1
        assert jump(repo)["result"]["created"] is False
        # Test a real OSC report in an inactive window, starting in a checkout subdirectory.
        (alt / "src").mkdir(exist_ok=True)
        command = [
            "/bin/sh",
            "-c",
            r'printf "\033]7501;state=blocked:app=review:msg=QXBwcm92ZT8=\007"; exec /bin/sleep 60',
        ]
        target = s.api(
            "session.new_window",
            session_id=sid,
            window_label="Agent",
            focus=False,
            layout={
                "block": {
                    "flavor": "com.superlogical.terminal.shell",
                    "options": {
                        "cwd": str(alt / "src"),
                        "command": command,
                        "shell": "none",
                        "login": False,
                    },
                }
            },
        )
        panel = Floating(s, sid, bid)
        first = panel.expect("1 waiting")
        assert "2 worktrees" in first, first
        panel.send("!")
        detail = panel.expect("dirty file.md")
        assert "Approve?" in detail and "review" in detail
        panel.send({"key": "enter"})
        view = panel.closed()
        assert view["active_window_id"] == target["window_id"], view
        print("PASS  Float, live program status, nested checkout, direct focus")
        s.api("session.focus_block", session_id=sid, block_id=bid)
        panel = Floating(s, sid, bid)
        panel.expect("2 worktrees")
        panel.resize(46, 11)
        panel.send("/", {"paste": "review"})
        panel.expect("Esc to cancel")
        panel.send({"key": "escape"})
        panel.expect("Resume")
        panel.send("!i")
        panel.expect("Approve?")
        panel.send("igj")
        panel.resize(110, 24)
        panel.expect("CHANGES")
        # These are all reviewed plans. Lose the race to each of a path, a
        # branch and a checkout rename. None should change the user's Git state.
        collision = s.root / "example project.fix-collision"
        panel.send("n", {"paste": "fix/collision"}, {"key": "enter"})
        panel.expect("Create & open")
        collision.mkdir()
        panel.send("y")
        panel.expect("Destination already exists")
        assert not list(collision.iterdir())
        assert "fix/collision" not in git(repo, "branch", "--list")
        panel.send("n", {"paste": "fix/existing"}, {"key": "enter"})
        panel.expect("Create & open")
        git(repo, "branch", "fix/existing")
        panel.send("y")
        panel.expect("Branch already exists")
        assert not (s.root / "example project.fix-existing").exists()
        panel.send("n", {"paste": "fix/stale"}, {"key": "enter"})
        panel.expect("Create & open")
        git(repo, "branch", "-m", "renamed-in-git")
        panel.send("y")
        panel.expect("Worktree changed")
        assert not (s.root / "example project.fix-stale").exists()
        git(repo, "branch", "-m", "main")
        print(
            "PASS  Refuse new collisions, existing branches and stale selections after review"
        )
        panel.send("n", {"paste": "feat/new-flow"}, {"key": "enter"})
        assert "Tab here" in panel.expect("Create & open")
        dest = s.root / "example project.feat-new-flow"
        assert not dest.exists()
        panel.send({"key": "escape"})
        panel.expect("Resume")
        assert not dest.exists()
        panel.send("n", {"paste": "feat/new-flow"}, {"key": "enter"})
        panel.expect("Create & open")
        panel.send("\t")
        panel.expect("New session")
        hook = repo / ".git/hooks/post-checkout"
        hook.parent.mkdir(exist_ok=True)
        hook.write_text("#!/bin/sh\necho unexpected > checkout-hook-ran\n")
        hook.chmod(0o700)
        panel.send("y")
        # CLI-originated calls have no interactive app to select. Git must remain usable.
        panel.expect("Created feat/new-flow")
        assert git(dest, "branch", "--show-current") == "feat/new-flow"
        assert git(repo, "branch", "--show-current") == "main"
        assert not (dest / "checkout-hook-ran").exists()
        panel.send("q")
        panel.closed()
        print("PASS  Resize, filter, cancel, Git creation and unavailable app")
        made = jump(dest)
        assert made["result"]["created"], made
        created = made["result"]["session_id"]
        assert made["client_actions"] == [
            {
                "action": "session.select",
                "args": {
                    "session_id": created,
                    "window_id": made["result"]["window_id"],
                },
            }
        ], made
        created_view = s.api("session.view", session_id=created)
        assert made["result"]["window_id"] == created_view["windows"][0]["window_id"]
        assert [w["label"] for w in created_view["windows"]] == ["Code", "Test"]
        assert len(created_view["windows"][0]["layers"][0]["blocks"]) == 2
        s.call("session", "rename", created, "renamed")
        again = jump(dest)
        assert (
            not again["result"]["created"] and again["result"]["session_id"] == created
        ), again
        assert len(s.api("session.list")["sessions"]) == 2
        print("PASS  Quick Switch, split layout, queued app action, reuse after rename")
        panel = Floating(s, sid, bid)
        panel.expect("3 worktrees")
        panel.expect("renamed")
        panel.send("t")
        view = panel.closed()
        assert len(view["windows"]) == 3, view
        win = next(
            w for w in view["windows"] if w["window_id"] == view["active_window_id"]
        )
        assert win["label"] == "example project · feat/new-flow"
        assert len(win["layers"][0]["blocks"]) == 2
        for b in win["layers"][0]["blocks"]:
            info = s.api(
                "com.superlogical.terminal.process",
                session_id=sid,
                block_id=b["block_id"],
            )
            assert Path(info["child"]["cwd"]).resolve() == dest.resolve(), info
        s.api("session.focus_block", session_id=sid, block_id=bid)
        panel = Floating(s, sid, bid)
        panel.expect("3 worktrees")
        panel.send("t")
        view = panel.closed()
        assert (
            len(view["windows"]) == 3 and win["window_id"] == view["active_window_id"]
        )
        print(
            "PASS  Current-session shortcut, both panes in checkout, no duplicate tab"
        )
        s.api("session.focus_block", session_id=sid, block_id=bid)
        panel = Floating(s, sid, bid)
        panel.expect("3 worktrees")
        panel.send("n", {"paste": "fix/no-control"}, {"key": "enter"})
        assert "Tab here" in panel.expect("Create & open")
        panel.send("y")
        view = panel.closed()
        assert len(view["windows"]) == 4
        new = s.root / "example project.fix-no-control"
        assert git(new, "branch", "--show-current") == "fix/no-control"
        assert len(s.api("session.list")["sessions"]) == 2
        print("PASS  Default create opens a tab in the invoking session")


def try_launcher(s, repo, demo):
    cmd = [
        "/bin/sh",
        "-c",
        '"$@"; echo "result=$?"; exec /bin/sleep 60',
        "sh",
        str(ROOT / "bin/worktrees"),
    ]
    cmd.extend(["--demo"] if demo else ["--sidebar", str(repo)])
    c = json.loads(
        s.call("new", "try", "-c", str(repo), "--json", "--shell=none", "--", *cmd)
    )
    sid = c["session_id"]
    origin = c["initial_windows"][0]["block_ids"][0]

    def layers():
        return s.api("session.view", session_id=sid)["windows"][0]["layers"]

    def capture(block):
        return s.call("capture", "-s", sid, "-b", block, "--trim")

    if demo:
        viewer = origin
    else:
        layer = wait_until(layers, lambda rows: len(rows) == 2)[-1]
        viewer = layer["blocks"][0]["block_id"]
        assert viewer != origin
    s.api(
        "com.superlogical.terminal.resize",
        session_id=sid,
        block_id=viewer,
        args={"columns": 60, "rows": 23},
    )
    wait_until(
        lambda: capture(viewer),
        lambda x: ("feat/json-manifests" if demo else "feat/review") in x,
    )
    if demo:
        s.call("send", "-s", sid, "-b", viewer, "!i")
        wait_until(lambda: capture(viewer), lambda x: "Which checkout" in x)
    s.call("send", "-s", sid, "-b", viewer, "q")
    wait_until(layers, lambda rows: len(rows) == 1)
    wait_until(lambda: capture(origin), lambda x: "result=0" in x)


def launchers():
    with Server() as s:
        repo, _ = fixtures(s)
        try_launcher(s, repo, True)
        try_launcher(s, repo, False)
        print("PASS  Demo and sidebar launchers, no plugin installation or autostart")


if __name__ == "__main__":
    smoke(bool(os.environ.get("CLUTCH")))
    launchers()
