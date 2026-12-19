"""Exercise Browse Worktrees with overlapping layers on an isolated Rex."""

import json
import os
import time

from integration import ROOT, Server, config, fixtures, start, wait_until


def check():
    opts = config(bool(os.environ.get("CLUTCH"))).replace(
        "local opts={", "local opts={sidebar=true,"
    )
    with Server(opts) as server:
        repo, _ = fixtures(server)
        sid, source = start(server, repo)

        def api(method, **kwargs):
            return server.api(method, session_id=sid, **kwargs)

        def window():
            state = api("session.view")
            return next(
                w
                for w in state["windows"]
                if w["window_id"] == state["active_window_id"]
            )

        def focus(bid):
            api("session.focus_block", block_id=bid)

        def browse(bid, origin="key"):
            return api(
                "client.action", block_id=bid, action="worktrees", origin=origin
            )["result"]

        def screen(bid):
            return server.call("capture", "-s", sid, "-b", bid, "--trim")

        def wait_for(bid, text):
            return wait_until(lambda: screen(bid), lambda data: text in data)

        def send(bid, text):
            server.call("send", "-s", sid, "-b", bid, text)

        def front(target, count):
            w = window()
            top = w["layers"][-1]
            assert len(w["layers"]) == count, "Unexpected number of layers"
            assert top["layer_id"] == target["layer_id"]
            assert top.get("state") != "minimized"
            assert w["focused_block_id"] == target["block_id"]

        def script(code):
            return json.loads(
                server.call("do", "-s", sid, "-b", source, "--json", "-e", code)
            )

        # No round trip to Python between the first two key presses.
        first = script("""
        local function key(block)
          return assert(rex.call("client.action", {
            session_id=rex.session_id, block_id=block, action="worktrees", origin="key"
          })).result
        end
        local a = key(rex.block_id)
        assert(key(a.block_id).block_id == a.block_id, "Second key opened a duplicate at startup")
        return a
        """)
        bid = first["block_id"]
        wait_for(bid, "2 worktrees")
        front(first, 2)
        send(bid, "/feat/review")
        wait_for(bid, "Enter to choose")
        focus(source)
        second = browse(source)
        assert second["block_id"] == bid, "Repeat opened a second browser"
        front(first, 2)
        assert "Enter to choose" in screen(bid)
        assert browse(bid)["block_id"] == bid
        front(first, 2)
        print(
            "PASS  Repeated key preserves the exact pane and search, including from itself."
        )

        # An ordinary floating terminal with the original label must be
        # left alone, even after renaming the viewer and reloading config.
        api("session.set_block_label", block_id=bid, label="My tree")
        layout = {
            "block": {
                "flavor": "com.superlogical.terminal.shell",
                "label": "Worktrees",
                "options": {
                    "command": ["/bin/sleep", "90"],
                    "shell": "none",
                    "login": False,
                },
            }
        }
        cover = api(
            "session.new_layer",
            window_id=window()["window_id"],
            focus=True,
            bounds=[0, 0, 0.6, 1],
            layout=layout,
        )
        other = cover["block_ids"][0]
        server.call("config", "reload", "--json")
        assert browse(other)["block_id"] == bid
        front(first, 3)
        api("session.set_layer_state", layer_id=first["layer_id"], state="minimized")
        focus(source)
        # The standalone launcher has a separate Lua state.
        server.call(
            "do",
            "-s",
            sid,
            "-b",
            source,
            str(ROOT / "bin/open.lua"),
            "bin=" + server.rex,
        )
        front(first, 3)
        assert "Enter to choose" in screen(bid)
        print(
            "PASS  Renamed, obscured and minimized viewer restored across reload and launcher."
        )

        sibling = api(
            "session.new_split",
            anchor_id=bid,
            direction="horizontal",
            side="after",
            layout=layout,
            focus=True,
        )["block_ids"][0]
        assert browse(sibling)["block_id"] == bid
        front(first, 3)
        api("block.close", block_id=sibling)
        print("PASS  A split in the floating layer returns to the browser itself.")

        focus(source)
        assert browse(source, "palette")["block_id"] == bid
        focus(source)  # Model a closing palette handing focus back.
        wait_until(window, lambda w: w["focused_block_id"] == bid, seconds=2)
        front(first, 3)
        focus(source)
        browse(source, "palette")
        focus(other)
        time.sleep(0.65)
        assert window()["focused_block_id"] == other
        print("PASS  Palette return recovered once. Another pane keeps its focus.")

        focus(source)
        browse(source, "palette")
        api("session.set_layer_state", layer_id=first["layer_id"], state="minimized")
        time.sleep(0.65)
        assert window()["layers"][-1]["state"] == "minimized"
        focus(source)
        browse(source, "palette")
        tab = api(
            "session.new_window", window_label="Second", focus=True, layout=layout
        )
        time.sleep(0.65)
        assert window()["window_id"] == tab["window_id"]
        new = browse(window()["focused_block_id"])
        assert new["block_id"] != bid
        wait_for(new["block_id"], "2 worktrees")
        front(new, 2)
        focus(source)
        assert browse(source)["block_id"] == bid
        front(first, 3)
        print(
            "PASS  Explicit minimize and tab switch respected. Each tab has its own viewer."
        )

        api("block.close", block_id=bid)
        focus(source)
        # Trigger the hand-back before the viewer even draws its first frame.
        instant = """
        local action = assert(rex.call("client.action", {
          session_id=rex.session_id, block_id=rex.block_id, action="worktrees", origin="palette"
        }))
        assert(rex.call("session.focus_block", {session_id=rex.session_id, block_id=rex.block_id}))
        return action.result
        """
        fresh = script(instant)
        wait_until(
            window, lambda w: w["focused_block_id"] == fresh["block_id"], seconds=2
        )
        front(fresh, 3)
        assert fresh["block_id"] != bid
        wait_for(fresh["block_id"], "2 worktrees")
        send(fresh["block_id"], "q")
        wait_until(window, lambda w: len(w["layers"]) == 2)
        assert other in [
            b["block_id"] for layer in window()["layers"] for b in layer["blocks"]
        ]
        print(
            "PASS  Fresh viewer after close, initial palette return, and unrelated pane preserved."
        )


if __name__ == "__main__":
    check()
