"""Real Rex tabs, splits, viewer and focus. Only the app's side is scripted."""

import json
import os

from integration import (
    ROOT,
    Floating,
    Server,
    config,
    fixtures,
    git,
    start,
    wait_until,
)
from navigation import add
from picker import block

# The test client can remember a different tab from the server. On selection
# it restores that tab's editor before answering, as a desktop client can.
APP = r"""
local call = rex.call
local dir = os.getenv("TEST_APP")
rex.call = function(method, args)
  if method == "client.inspect" then
    return {
      client = { client_id=args.client_id, connection_state="connected", info={kind="app", platform="macos"} },
      actions = {{ kind="client", name="session.select" }},
    }
  elseif method == "client.perform" and args.action == "client.tab.unread" then
    assert(args.client_id==rex.args.client)
    if not io.open(dir.."/allow", "r") then return nil, "Remote Control disabled" end
    local read = assert(io.open(dir.."/read","w"))
    read:write(rex.json.encode({session_id=args.session_id, block_id=args.block_id, args=args.args}))
    read:close()
    return { performed_by = args.client_id }
  elseif method == "client.perform" then
    assert(args.action=="session.select" and args.block_id==os.getenv("REX_BLOCK"))
    assert(args.client_id==rex.args.client)
    local file = io.open(dir.."/allow", "r")
    if not file then return nil, "Remote Control disabled" end
    local remembered = file:read("*a")
    file:close()
    if remembered~="" then
      assert(call("session.focus_block", {session_id=args.args.session_id,block_id=remembered}))
    end
    local shown = assert(io.open(dir.."/shown","w"))
    shown:write(rex.json.encode(args.args))
    shown:close()
    return { performed_by = args.client_id }
  end
  return call(method, args)
end
"""


def check():
    spec = config(bool(os.environ.get("CLUTCH"))).replace(
        "local opts={",
        'local opts={root=os.getenv("TEST_APP"),sidebar=true,completions=true,',
    )
    server = Server(APP + spec)
    base = server.root
    server.env["TEST_APP"] = str(base)
    (base / "bin").mkdir()
    for name in ("worker.lua", "terminal"):
        (base / "bin" / name).symlink_to(ROOT / "bin" / name)
    (base / "lua").symlink_to(ROOT / "lua")
    (base / "bin/view.lua").write_text(
        APP + "\nreturn dofile(" + json.dumps(str(ROOT / "bin/view.lua")) + ")\n"
    )

    with server as s:
        repo, checkout = fixtures(s)
        git(
            repo,
            "worktree",
            "add",
            "-b",
            "review/new-tab",
            "--",
            str(base / "new"),
            "HEAD",
        )
        sid, source = start(s, repo)

        def active(view=None):
            v = view or s.api("session.view", session_id=sid)
            return next(
                w for w in v["windows"] if w["window_id"] == v["active_window_id"]
            )

        first = active()["window_id"]
        review = add(s, sid, checkout, "Review", ["/bin/sleep", "60"])
        editor = review["block_ids"][0]
        question = s.api(
            "session.new_split",
            session_id=sid,
            anchor_id=editor,
            direction="horizontal",
            side="after",
            focus=False,
            layout=block(
                checkout,
                "Question",
                "/bin/sh",
                "-c",
                r'printf "\033]7501;state=blocked:app=review:msg=T2s/\007"; exec /bin/sleep 60',
            ),
        )["block_ids"][0]
        s.api("session.focus_block", session_id=sid, block_id=source)
        panel = Floating(s, sid, source, origin="key")
        show_first = [
            {
                "action": "session.select",
                "args": {"session_id": sid, "window_id": first},
            }
        ]
        assert panel.actions == show_first
        panel.expect("1 waiting")
        panel.send("!")
        panel.expect("Ok?")
        panel.send({"key": "enter"})
        panel.expect("Remote Control disabled")
        assert (
            active()["focused_block_id"] == panel.bid and not (base / "shown").exists()
        )
        reopened = Floating(s, sid, panel.bid, origin="key")
        assert reopened.bid == panel.bid and reopened.actions == show_first
        assert len(active()["layers"]) == 2
        (base / "allow").write_text(editor)
        panel.send({"key": "enter"})
        w = active(panel.closed())
        assert (
            w["window_id"] == review["window_id"] and w["focused_block_id"] == question
        )
        assert json.loads((base / "shown").read_text()) == {
            "session_id": sid,
            "window_id": review["window_id"],
        }
        print(
            "PASS  Refused switch keeps the browser. Repeat shows the same float. Enter wins over remembered split."
        )

        (base / "allow").unlink()
        s.api("session.focus_block", session_id=sid, block_id=editor)
        panel = Floating(s, sid, editor, origin="key")
        panel.expect("1 waiting")
        panel.send("!")
        panel.expect("Ok?")
        panel.send({"key": "enter"})
        assert active(panel.closed())["focused_block_id"] == question
        print(
            "PASS  A split in the same tab keeps focus after the float closes without Remote Control."
        )

        # A new tab stays in the background if the client refuses. Retrying
        # must reuse it even though the creation request already succeeded.
        panel = Floating(s, sid, question)
        panel.expect("3 worktrees")
        panel.send("/review/new-tab")
        panel.expect("Enter to choose")
        panel.send({"key": "enter"})
        panel.expect("Tab created.")
        view = s.api("session.view", session_id=sid)
        assert (
            len(view["windows"]) == 3 and active(view)["focused_block_id"] == panel.bid
        )
        (base / "allow").write_text("")
        panel.send("r")
        panel.expect("Resume")
        panel.send({"key": "enter"})
        view = panel.closed()
        assert len(view["windows"]) == 3 and "new-tab" in active(view)["label"]
        assert (
            json.loads((base / "shown").read_text())["window_id"]
            == active(view)["window_id"]
        )
        print(
            "PASS  Refused new tab remains in the background. Retry selects it without creating a duplicate."
        )

        git(
            repo,
            "worktree",
            "add",
            "-b",
            "review/fresh",
            "--",
            str(base / "fresh"),
            "HEAD",
        )
        panel = Floating(s, sid, active(view)["focused_block_id"], origin="key")
        panel.expect("4 worktrees")
        panel.send("/review/fresh")
        panel.expect("Enter to choose")
        panel.send({"key": "enter"})
        view = panel.closed()
        assert len(view["windows"]) == 4 and "review/fresh" in active(view)["label"]
        assert json.loads((base / "shown").read_text()) == {
            "session_id": sid,
            "window_id": active(view)["window_id"],
        }
        print(
            "PASS  First-time Enter makes the new tab visible in both the app and the session."
        )

        # The app keeps its own unread mark. Dismissing asks it to drop that
        # mark, and the review stands when the app refuses.
        checks = add(
            s,
            sid,
            checkout,
            "Checks",
            [
                "/bin/sh",
                "-c",
                r'while true; do printf "\033]7501;state=done:app=review:msg=T2s/\007"; read -r next || break; done',
            ],
        )
        result = checks["block_ids"][0]
        receipt = (
            base / "state/rex/worktrees.rex" / ("done-" + result.split(":")[1] + ".json")
        )

        def stamp():
            return s.api(
                "com.superlogical.terminal.program_status",
                session_id=sid,
                block_id=result,
            )["records"][0]["updated_at"]

        def dismiss(message):
            panel = Floating(s, sid, active()["focused_block_id"], origin="key")
            panel.expect("1 done")
            panel.send("d")
            panel.expect("D Dismiss")
            panel.send("D")
            panel.expect(message)
            panel.send("q")
            panel.closed()
            assert json.loads(receipt.read_text()) == {"timestamps": stamp()}

        dismiss("Reviewed here and in Rex")
        assert json.loads((base / "read").read_text()) == {
            "session_id": sid,
            "block_id": result,
            "args": {
                "block_id": result,
                "window_id": checks["window_id"],
                "unread": False,
            },
        }
        (base / "read").unlink()
        (base / "allow").unlink()
        old = stamp()
        s.call("send", "-s", sid, "-b", result, "\r")
        wait_until(stamp, lambda now: now != old)
        dismiss("Reviewed in Worktrees")
        assert not (base / "read").exists()
        print(
            "PASS  Dismissing marks the pane read in the app. A refusal still reviews it in Worktrees."
        )


if __name__ == "__main__":
    check()
