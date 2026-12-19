"""A dozen checkouts, two sessions, and one client stepping through real status reports."""

import json
import os
import time

from integration import Floating, Server, config, fixtures, git, start, wait_until

# Stay on one connection, the way keyboard actions in Rex for Mac do. This
# client only attaches to the second session after checking that the plugin
# did not already change its stream's subscriptions.
ROUTE = """
local a,b=rex.session_id,rex.block_id
local function press(name,sid,bid)
  local x,y=rex.call("client.action",{session_id=sid,block_id=bid,origin="key",action="worktrees_"..name})
  assert(x,y)
  return x
end
local first=press("next",a,b)
local other=rex.args.other
local view=rex.call("session.view",{session_id=other})
local at=assert(rex.call("session.view",{session_id=a}))
local second=press("next",a,first.result.block_id)
assert(rex.call("session.attach_all",{event_scope="session"}))
local back=press("return",other,second.result.block_id)
local again=press("return",a,b)
return {first=first,second=second,back=back,again=again,unattached=view==nil,active=at.active_window_id}
"""


def add(s, sid, cwd, name, command):
    return s.api(
        "session.new_window",
        session_id=sid,
        window_label=name,
        focus=False,
        layout={
            "block": {
                "flavor": "com.superlogical.terminal.shell",
                "options": {
                    "cwd": str(cwd),
                    "shell": "none",
                    "login": False,
                    "command": command,
                },
            }
        },
    )


def split_return(s, sid, window, editor, cwd):
    sibling = s.api(
        "session.new_split",
        session_id=sid,
        anchor_id=editor,
        direction="horizontal",
        side="after",
        focus=False,
        layout={
            "block": {
                "flavor": "com.superlogical.terminal.shell",
                "options": {
                    "cwd": str(cwd),
                    "login": False,
                    "shell": "none",
                    "command": [
                        "/bin/sh",
                        "-c",
                        r'printf "\033]7501;state=blocked:app=review:msg=T2s/\007"; exec /bin/sleep 30',
                    ],
                },
            }
        },
    )["block_ids"][0]
    wait_until(
        lambda: s.api(
            "com.superlogical.terminal.program_status",
            session_id=sid,
            block_id=sibling,
        ),
        lambda report: any(
            r["state"] == "blocked" for r in report.get("records") or []
        ),
    )
    test = """
local function focused()
  local v = assert(rex.call("session.view", {session_id=rex.session_id}))
  assert(v.active_window_id == rex.args.window)
  for _, w in ipairs(v.windows) do
    if w.window_id == v.active_window_id then return w.focused_block_id end
  end
end
local function press(name)
  local result, err = rex.call("client.action", {session_id=rex.session_id,
    block_id=focused(), origin="key", action="worktrees_"..name})
  assert(result,err)
  return result.result.moved
end
assert(focused()==rex.block_id)
assert(press("next") and focused()==rex.args.sibling)
assert(not press("next") and focused()==rex.args.sibling)
assert(press("return") and focused()==rex.block_id)
return {ok=true}
"""
    result = json.loads(
        s.call(
            "do",
            "-s",
            sid,
            "-b",
            editor,
            "--json",
            "-e",
            test,
            "window=" + window,
            "sibling=" + sibling,
        )
    )
    assert result["ok"]
    print("PASS  Exact split focus, skip the only waiting pane, return to the editor")


def check():
    server = Server(config(bool(os.environ.get("CLUTCH"))))
    # Reproduce a GUI server that lacks both REX_BIN_DIR and a CLI on PATH.
    # Put a real CLI inside the server bundle layout under a disposable HOME.
    bundle = (
        server.root
        / "home/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current"
        / "Rex Server.app/Contents/MacOS/rex"
    )
    bundle.parent.mkdir(parents=True)
    bundle.symlink_to(server.rex)
    del server.env["REX_BIN_DIR"]
    server.env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
    with server as s:
        bindings = json.loads(s.call("keymap", "--json"))
        assert not bindings["diagnostics"]
        for letter, action in {
            "g": "worktrees",
            "k": "worktrees_jump",
            "n": "worktrees_next",
            "b": "worktrees_return",
        }.items():
            assert any(
                b["keys"] == ["ctrl+cmd+" + letter] and b["action"] == action
                for b in bindings["bindings"]
            )
        repo, review = fixtures(s)
        paths = [s.root / f"task {i}" for i in range(10)]
        for i, path in enumerate(paths):
            git(repo, "worktree", "add", "-b", f"task/{i:02}", "--", str(path), "HEAD")
        sid, bid = start(s, repo)
        original = s.api("session.view", session_id=sid)["active_window_id"]
        panel = Floating(s, sid, bid)
        panel.expect("12 worktrees")
        panel.send("G")
        panel.expect("task 9")
        panel.send("q")
        panel.closed()
        state = s.root / "state/rex/worktrees.rex/tree-terminal.json"
        assert state.is_file() and state.stat().st_mode & 0o077 == 0
        panel = Floating(s, sid, bid)
        panel.expect("task 9")
        panel.send("gj")
        panel.expect("Main checkout")
        # The sh processes read a newline to change state. They run only in
        # this test's scratch server and receive no input from a user.
        pending = add(
            s,
            sid,
            review,
            "Ask",
            [
                "/bin/sh",
                "-c",
                r"""
printf "\033]7501;state=blocked:app=review:msg=QXBwcm92ZT8=\007"
read -r ignored
printf "\033]7501;state=done:app=review\007"
cd "$1" || exit 1
read -r ignored
""",
                "sh",
                str(paths[8]),
            ],
        )
        other, obid = start(s, paths[1])
        failed = add(
            s,
            other,
            paths[0],
            "Test",
            [
                "/bin/sh",
                "-c",
                r"""
printf "\033]7501;state=error:app=build\007"
read -r ignored
printf "\033]7501;state=done:app=build\007"
read -r ignored
""",
            ],
        )
        for i, path in enumerate(paths[2:], 2):
            add(s, other, path, "Tab " + str(i), ["/bin/sleep", "60"])
        first = panel.expect("2 waiting")
        assert "Main checkout" in first
        panel.send("!")
        panel.expect("Approve?")
        panel.send("q")
        panel.closed()
        assert (
            "Approve?" not in state.read_text()
            and "review:msg=" not in state.read_text()
        )
        print(
            "PASS  Four bindings, 12 worktrees, live sessions, private saved view and anchored cursor"
        )
        before = time.monotonic()
        route = json.loads(
            s.call(
                "do",
                "-s",
                sid,
                "-b",
                bid,
                "--json",
                "-e",
                ROUTE,
                "other=" + other,
                timeout=12,
            )
        )
        elapsed = time.monotonic() - before
        assert route["unattached"] and route["active"] == pending["window_id"], route
        for key, session, window, block in (
            ("first", sid, pending["window_id"], pending["block_ids"][0]),
            ("second", other, failed["window_id"], failed["block_ids"][0]),
            ("back", sid, original, bid),
        ):
            result = route[key]
            assert result["result"] == {
                "session_id": session,
                "window_id": window,
                "block_id": block,
                "moved": True,
            }, result
            assert result["client_actions"] == [
                {
                    "action": "session.select",
                    "args": {"session_id": session, "window_id": window},
                }
            ]
        assert (
            not route["again"]["result"]["moved"]
            and not route["again"]["client_actions"]
        )
        assert s.api("session.view", session_id=sid)["active_window_id"] == original
        assert (
            s.api("session.view", session_id=other)["active_window_id"]
            == failed["window_id"]
        )
        assert len(s.api("session.list")["sessions"]) == 2
        print(
            f"PASS  Next, next, exact return across two sessions in {elapsed:.2f}s including CLI, repeat and checks"
        )
        panel = Floating(s, sid, bid)
        panel.expect("Approve?")
        s.call("send", "-s", sid, "-b", pending["block_ids"][0], "\r")
        s.call("send", "-s", other, "-b", failed["block_ids"][0], "\r")

        def capture():
            return s.call("capture", "-s", sid, "-b", panel.bid, "--trim")

        wait_until(
            capture,
            lambda t: (
                "2 waiting" not in t
                and "1 waiting" not in t
                and "Selection changed" in t
            ),
            6,
        )
        panel.send("/", {"paste": "Ask"})
        panel.expect("task 8")
        panel.send({"key": "escape"})
        s.call("send", "-s", sid, "-b", pending["block_ids"][0], "\r")
        s.call("send", "-s", other, "-b", failed["block_ids"][0], "\r")
        wait_until(capture, lambda t: "✓ Done" not in t and "On disk" in t, 6)
        panel.send("q")
        panel.closed()
        gone = s.api(
            "client.action",
            session_id=sid,
            block_id=bid,
            origin="key",
            action="worktrees_next",
        )
        assert not gone["result"]["moved"] and not gone["client_actions"]
        assert obid != bid
        print(
            "PASS  Live activity, directory moves and exits, then no focus change with no waiting pane"
        )
        split_return(s, sid, original, bid, repo)


if __name__ == "__main__":
    check()
