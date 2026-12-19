"""Codex's two title frames and working status in a private Rex session."""

import json
import os
import subprocess

from integration import Floating, Server, config, fixtures, start, wait_until
from navigation import add

# A tiny fixture named codex so Rex can attribute the title, foreground
# process and OSC 7501 record to one PID. Never launch an actual agent.
PROGRAM = r"""
#include <stdio.h>
int main(void) {
    setbuf(stdout, NULL);
    printf("\033]7501;state=working:app=codex\007");
    const char *titles[] = {"Review", "[ ! ] Action Required | Private",
                            "[ . ] Action Required | Private", "Working"};
    for (int i = 0; i < 4; ++i) {
        printf("\033]0;%s\007", titles[i]);
        if (getchar() == EOF) break;
    }
}
"""

# Keep the invoking client connected so Return can use its saved route.
ROUTE = """
local function press(action, block)
  local r = assert(rex.call("client.action", {session_id=rex.session_id,
    block_id=block, origin="key", action="worktrees_"..action}))
  local v = assert(rex.call("session.view", {session_id=rex.session_id}))
  for _, w in ipairs(v.windows) do
    if w.window_id == v.active_window_id then
      assert(w.focused_block_id == r.result.block_id)
    end
  end
  return r.result.block_id
end
assert(press("next",rex.block_id)==rex.args.agent)
assert(press("return",rex.args.agent)==rex.block_id)
return {ok=true}
"""


def check():
    with Server(config(bool(os.environ.get("CLUTCH")))) as s:
        repo, checkout = fixtures(s)
        sid, bid = start(s, repo)
        binary = s.root / "codex"
        subprocess.run(
            ["cc", "-x", "c", "-o", str(binary), "-"],
            input=PROGRAM,
            text=True,
            check=True,
        )
        agent = add(s, sid, checkout, "Review", [str(binary)])["block_ids"][0]

        def advance(prefix):
            s.call("send", "-s", sid, "-b", agent, "\r")
            wait_until(
                lambda: s.api(
                    "com.superlogical.terminal.title", session_id=sid, block_id=agent
                ),
                lambda r: r["title"].startswith(prefix),
            )

        panel = Floating(s, sid, bid)
        panel.resize(46, 18)
        panel.expect("1 working")
        panel.send("!")
        panel.expect("No panes need attention")
        advance("[ ! ]")
        screen = panel.expect("1 waiting")
        assert "1 working" in screen and "No panes need attention" not in screen, screen
        panel.send("!")
        screen = panel.expect("Working · Needs input")
        assert "Private" not in screen
        assert any("▎" in row and "Review" in row for row in screen.splitlines())
        advance("[ . ]")
        panel.send("r", "i")
        assert "Working · Needs input" in panel.expect("REX")
        panel.send("q")
        panel.closed()
        print(
            "PASS  Live question, both title frames and narrow sidebar without title text."
        )

        result = s.call(
            "do", "-s", sid, "-b", bid, "--json", "-e", ROUTE, "agent=" + agent
        )
        assert json.loads(result)["ok"]
        panel = Floating(s, sid, bid)
        panel.expect("1 waiting")
        advance("Working")
        wait_until(
            lambda: s.call("capture", "-s", sid, "-b", panel.bid, "--trim"),
            lambda screen: (
                "1 working" in screen
                and "waiting" not in screen
                and "Needs input" not in screen
            ),
        )
        panel.send("q")
        panel.closed()
        result = s.api(
            "client.action",
            session_id=sid,
            block_id=bid,
            origin="key",
            action="worktrees_next",
        )
        assert not result["result"]["moved"] and not result["client_actions"]
        print(
            "PASS  Next, Return and clearing the title without ending the running task."
        )


if __name__ == "__main__":
    check()
