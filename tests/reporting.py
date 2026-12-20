"""Simulated agents report their checkouts to private Rex servers.

The agents are a small fixture program, never a real Claude Code or Codex.
Only rex.ui.pick is scripted. Nothing here selects the user's server.
"""

import json
import os
import subprocess
import time
from pathlib import Path

from integration import (
    Floating,
    Server,
    clone_fixture,
    config,
    fixtures,
    git,
    wait_until,
)
from navigation import add
from picker import SCRIPTED_PICK
from scratch import ROOT

CLI = str(ROOT / "bin/worktrees-report")
RIGHT = "\033[C"

# What the tree would show, without drawing it.
MODEL = r"""
package.path = ROOT .. "/lua/?.lua;" .. ROOT .. "/lua/?/init.lua;" .. package.path
local Host = require("worktrees.host")
local Model = require("worktrees.model")
local opts = { session_id = rex.session_id, origin = rex.block_id, completions = true }
if rex.args.agents == "off" then
  opts.agents = false
end
local nav = Host.scan(opts)
local out = { waiting = nav.waiting, completed = nav.completed, where = {}, links = {}, panes = {}, stops = {} }
for _, repo in ipairs(nav.repos) do
  for _, t in ipairs(repo.children) do
    out.panes[t.path], out.stops[t.path] = t.panes, t.waiting + t.completed
    for _, w in ipairs(t.children) do
      for _, p in ipairs(w.children) do
        local a = p.assignment
        out.where[p.block_id] = { path = t.path, source = a and (a.source or "manual") or "terminal" }
      end
    end
    for _, l in ipairs(Model.links(t)) do
      out.links[#out.links + 1] = { path = t.path, block = l.target.block_id }
    end
  end
end
return out
"""

# One client, like keyboard shortcuts in the app. A link must not add a stop.
ROUTE = """
local function press(name, block)
  local r = assert(rex.call("client.action", {session_id=rex.session_id,
    block_id=block, origin="key", action="worktrees_"..name}))
  return r.result
end
local kind = rex.args.kind
local a = press(kind, rex.block_id)
assert(a.moved and a.block_id == rex.args.agent, "The first stop is the reporting pane")
local b = press(kind, a.block_id)
assert(not b.moved, "A linked checkout is not a second stop")
local c = press("return", a.block_id)
assert(c.moved and c.block_id == rex.block_id, "Return goes to the starting pane")
return {ok=true}
"""

EMIT = r"""#!/bin/sh
# Publish a resume record for the agent that runs this tool call.
args=$(for a in codex resume "$1"; do printf '%s' "$a" | base64 | tr -d '\n'; echo; done | paste -sd, -)
body=$(printf 'pid=%s:time=%s:argv=%s' "$AGENT_PID" "$(date +%s)" "$args")
mac=$(printf '%s:%s' "$body" "$OSC7577_TOKEN" | shasum -a 256 | cut -c1-64)
printf '\033]7577;%s:mac=%s\033\\' "$body" "$mac"
"""


def quoted(args):
    return " ".join("'" + str(a) + "'" for a in args)


def real(path):
    return str(Path(path).resolve())


class Lab:
    def __init__(self, s):
        self.s = s
        self.state = s.root / "state/rex/worktrees.rex"
        self.bin = s.root / "bin"
        self.bin.mkdir()
        for name in ("codex", "claude", "helper"):
            subprocess.run(
                ["cc", "-o", str(self.bin / name), str(ROOT / "tests/agent.c")],
                check=True,
            )
        self.emit = s.root / "emit"
        self.emit.write_text(EMIT)
        self.emit.chmod(0o755)
        self.calls = 0

    def session(self, cwd):
        created = json.loads(
            self.s.call(
                "new",
                "agents",
                "-c",
                str(cwd),
                "--json",
                "--shell=none",
                "--",
                "/bin/sleep",
                "600",
            )
        )
        return created["session_id"], created["initial_windows"][0]["block_ids"][0]

    def agent(self, sid, cwd, label, program="codex", command=None):
        bid = add(self.s, sid, cwd, label, command or [str(self.bin / program)])[
            "block_ids"
        ][0]
        wait_until(lambda: self.fg(sid, bid), lambda p: p and p.get("pid"))
        return bid

    def fg(self, sid, bid):
        return self.s.api(
            "com.superlogical.terminal.process", session_id=sid, block_id=bid
        ).get("foreground")

    def write(self, sid, bid, text):
        self.s.api(
            "com.superlogical.terminal.write",
            session_id=sid,
            block_id=bid,
            args={"data": text},
        )

    def start(self, sid, bid, body):
        """Type a tool call into the pane's program. A terminal line is short,
        so the work lives in a script, the way agents run their tools."""
        self.calls += 1
        out = self.s.root / f"call-{self.calls}"
        script = Path(f"{out}.sh")
        script.write_text(f"{body}\necho $? >'{out}.exit'\n")
        self.write(sid, bid, f"sh '{script}'\r")
        return out

    def finish(self, out, seconds=12):
        done = Path(f"{out}.exit")
        wait_until(done.exists, bool, seconds)
        return int(wait_until(done.read_text, lambda t: t.strip() != "").strip())

    def run(self, sid, bid, body):
        return self.finish(self.start(sid, bid, body))

    def tool(self, sid, bid, *args, via=None):
        """worktrees-report as a tool call of the program in this pane."""
        inner = f"'{CLI}' {quoted(args)} --json"
        if via:
            inner = f"'{via}' \"{inner}\""
        result = self.s.root / f"result-{self.calls + 1}.json"
        code = self.run(sid, bid, f"{inner} >'{result}' 2>&1")
        return code, self.parse(result.read_text())

    @staticmethod
    def parse(text):
        try:
            return json.loads(text)
        except ValueError:
            return {"message": text}

    def outside(self, *args, thread=None, raw=False):
        """A tool call from a process that no pane owns, like a shared daemon."""
        env = dict(self.s.env)
        if thread:
            env["CODEX_THREAD_ID"] = thread
        command = [CLI, *map(str, args)]
        if not raw:
            command = [str(self.bin / "codex"), f"'{CLI}' {quoted(args)} --json"]
        p = subprocess.run(
            command,
            env=env,
            cwd=self.s.root,
            capture_output=True,
            text=True,
            timeout=20,
            check=False,
        )
        return p.returncode, self.parse(p.stdout or p.stderr)

    def file(self, kind, bid):
        return self.state / (kind + "-" + bid.split(":")[1] + ".json")

    def report(self, bid):
        file = self.file("report", bid)
        return json.loads(file.read_text()) if file.exists() else None

    def focus(self, sid, bid):
        self.s.api("session.focus_block", session_id=sid, block_id=bid)

    def focused(self, sid):
        view = self.s.api("session.view", session_id=sid)
        window = next(
            w for w in view["windows"] if w["window_id"] == view["active_window_id"]
        )
        return window["focused_block_id"]

    def invoke(self, sid, bid, action, *answers, args=None):
        (self.s.root / "answers").write_text(json.dumps(answers))
        extra = {"args": args} if args else {}
        return self.s.api(
            "client.action",
            session_id=sid,
            block_id=bid,
            origin="palette",
            action="worktrees_" + action,
            **extra,
        )["result"]

    def prompt(self):
        return json.loads((self.s.root / "prompts").read_text().splitlines()[-1])

    def model(self, sid, bid, agents=True):
        out = json.loads(
            self.s.call(
                "do",
                "-s",
                sid,
                "-b",
                bid,
                "--json",
                "-e",
                "local ROOT = " + json.dumps(str(ROOT)) + MODEL,
                "agents=" + ("on" if agents else "off"),
            )
        )
        # The encoder writes an empty list as an object.
        out["links"] = sorted(
            (item["path"], item["block"]) for item in list(out["links"] or [])
        )
        out["where"] = dict(out["where"] or {})
        return out

    def status(self, sid, bid, state):
        self.run(sid, bid, rf"printf '\033]7501;state={state}:app=codex\007'")
        if state == "clear":
            return
        wait_until(
            lambda: self.s.api(
                "com.superlogical.terminal.program_status",
                session_id=sid,
                block_id=bid,
            ),
            lambda r: any(x["state"] == state for x in r.get("records") or []),
        )

    def blocks(self, sid):
        view = self.s.api("session.view", session_id=sid)
        return {
            b["block_id"]
            for w in view["windows"]
            for layer in w["layers"]
            for b in layer.get("blocks", [])
        }


def under(m, bid, path=None, source=None):
    at = m["where"].get(bid)
    if path is None:
        assert at is None, at
    else:
        assert at == {"path": real(path), "source": source}, (at, real(path), source)


def links_of(m, bid):
    return [path for path, block in m["links"] if block == bid]


def identity(s, lab):
    repo, linked = fixtures(s)
    other = s.root / "second repo"
    clone_fixture(other)
    launch = s.root / "launch dir"
    launch.mkdir()
    sid, shell = lab.session(launch)
    one = lab.agent(sid, launch, "One")
    two = lab.agent(sid, launch, "Two")
    assert lab.fg(sid, one)["cwd"] == lab.fg(sid, two)["cwd"]
    assert lab.focused(sid) == shell
    before = s.api("session.view", session_id=sid)

    code, shown = lab.tool(sid, one, "show")
    assert code == 0 and shown["method"] == "ancestry" and not shown["active"], shown
    assert not lab.state.exists()
    code, result = lab.tool(
        sid, one, "set", linked, "--also", other, "--agent", "scout"
    )
    assert code == 0 and result["block_id"] == one and result["active"], result
    assert result["primary"] == real(linked) and result["related"] == [real(other)]
    code, result = lab.tool(sid, two, "set", other / "lua")
    assert code == 0 and result["block_id"] == two, result
    assert result["primary"] == real(other) and "related" not in result

    saved = lab.report(one)
    assert lab.file("report", one).stat().st_mode & 0o777 == 0o600
    assert lab.state.stat().st_mode & 0o777 == 0o700
    assert set(saved) == {
        "version",
        "instance",
        "pid",
        "program",
        "agent",
        "method",
        "at",
        "primary",
        "related",
    }, saved
    assert saved["pid"] == lab.fg(sid, one)["pid"] and saved["method"] == "ancestry"
    # Reporting moved nothing: same focus, same tabs, same terminal directory.
    after = s.api("session.view", session_id=sid)
    assert lab.focused(sid) == shell
    assert [w["window_id"] for w in after["windows"]] == [
        w["window_id"] for w in before["windows"]
    ]
    assert after["active_window_id"] == before["active_window_id"]
    assert real(lab.fg(sid, one)["cwd"]) == real(launch)
    assert git(linked, "status", "--porcelain") == '?? "dirty file.md"'
    assert git(linked, "rev-parse", "--abbrev-ref", "HEAD") == "feat/review"

    m = lab.model(sid, shell)
    under(m, one, linked, "agent")
    under(m, two, other, "agent")
    assert m["links"] == [(real(other), one)], m
    assert m["panes"][real(linked)] == 1 and m["panes"][real(other)] == 1, m
    print(
        "PASS  Two agents from one directory report to their own panes. Focus, tabs, directories and Git stay put."
    )
    return repo, linked, other, launch, sid, shell, one, two


def navigation(s, lab, repo, linked, other, sid, shell, one, two):
    panel = Floating(s, sid, shell)
    panel.expect("second repo")
    panel.send("j", RIGHT, "j", "j", RIGHT, "j", RIGHT, "j", "j")

    def selected():
        screen = s.call("capture", "-s", sid, "-b", panel.bid, "--trim")
        return next((row for row in screen.splitlines() if row.startswith("▎")), "")

    wait_until(selected, lambda row: "↗ scout · example project / feat/review" in row)
    screen = panel.expect("LINKED AGENT")
    assert "scout works from example project / feat/review" in screen, screen
    assert "↗ One +1" in screen and "↗ Two" in screen, screen
    panel.send({"key": "enter"})
    panel.closed()
    assert lab.focused(sid) == one
    lab.focus(sid, shell)
    print(
        "PASS  A link row shows under the related checkout and Enter reaches the exact pane."
    )

    # The related checkout keeps its own row and its own pane.
    title = "second repo / main  ↗ scout"
    assert lab.invoke(sid, shell, "pick", {"title": title})["block_id"] == one
    rows = [row["title"] for row in lab.prompt()["items"]]
    assert rows.count(title) == 1 and "second repo / main" in rows, rows
    lab.focus(sid, shell)
    own = lab.invoke(sid, shell, "pick", {"title": "second repo / main"})
    assert own["block_id"] == two, own
    lab.focus(sid, shell)
    assert lab.invoke(sid, shell, "jump", {"title": title})["block_id"] == one
    lab.focus(sid, shell)
    resumed = lab.invoke(sid, shell, "jump", args={"path": real(other)})
    assert resumed["block_id"] == two and not resumed["created"], resumed
    lab.focus(sid, shell)
    home = lab.invoke(sid, shell, "jump", args={"path": real(linked)})
    assert home["block_id"] == one, home
    lab.focus(sid, shell)
    print(
        "PASS  Both native pickers add one link row. The related checkout's own row still resumes its own pane."
    )

    # One question and one result, each counted and visited once.
    lab.status(sid, one, "blocked")
    m = lab.model(sid, shell)
    assert m["waiting"] == 1, m
    assert m["stops"] == {real(repo): 0, real(linked): 1, real(other): 0}, m
    panel = Floating(s, sid, shell)
    screen = panel.expect("1 waiting")
    assert "2 waiting" not in screen, screen
    panel.send("q")
    panel.closed()

    def route(kind):
        return json.loads(
            s.call(
                "do",
                "-s",
                sid,
                "-b",
                shell,
                "--json",
                "-e",
                ROUTE,
                "agent=" + one,
                "kind=" + kind,
            )
        )

    assert route("next")["ok"]
    lab.status(sid, one, "done")
    m = lab.model(sid, shell)
    assert m["waiting"] == 0 and m["completed"] == 1, m
    assert m["stops"][real(other)] == 0, m
    assert route("done")["ok"]
    lab.status(sid, one, "clear")
    print(
        "PASS  Waiting and Done count the pane once. Next, Done and Return make one stop and come back."
    )


def replacing(s, lab, repo, linked, other, sid, shell, one, two):
    # A related checkout with no panes of its own gets a link, never a tab.
    code, result = lab.tool(sid, two, "set", other, "--also", repo, "--also", linked)
    assert code == 0 and result["related"] == [real(repo), real(linked)], result
    m = lab.model(sid, shell)
    assert m["links"] == sorted(
        [(real(repo), two), (real(linked), two), (real(other), one)]
    ), m
    assert m["panes"][real(repo)] == 0
    code, result = lab.tool(sid, two, "set", other)
    assert code == 0 and not lab.report(two)["related"], lab.report(two)
    assert lab.model(sid, shell)["links"] == [(real(other), one)]

    # Swap the primary and the related checkout.
    code, result = lab.tool(sid, one, "set", other, "--also", linked, "--also", other)
    assert code == 0 and result["related"] == [real(linked)], result
    m = lab.model(sid, shell)
    under(m, one, other, "agent")
    assert m["links"] == [(real(linked), one)] and m["panes"][real(other)] == 2, m
    code, shown = lab.tool(sid, one, "show")
    assert shown["active"] and shown["primary"] == real(other), shown
    print("PASS  A new report replaces the old one, including a swapped primary.")

    code, result = lab.tool(sid, one, "clear")
    assert code == 0 and lab.report(one) is None, result
    m = lab.model(sid, shell)
    under(m, one)
    assert not m["links"], m
    code, shown = lab.tool(sid, one, "show")
    assert code == 0 and not shown["active"] and "primary" not in shown, shown
    code, result = lab.tool(sid, one, "clear")
    assert code == 0, result
    print("PASS  Clear removes the report and the pane follows its terminal directory.")


def manual(s, lab, repo, linked, other, sid, shell, one, two):
    lab.tool(sid, one, "set", linked, "--also", other, "--agent", "scout")
    lab.focus(sid, one)
    chosen = lab.invoke(sid, one, "assign", {"title": "example project / main"})
    assert chosen["assigned"], chosen
    titles = [row["title"] for row in lab.prompt()["items"]]
    assert titles[:2] == ["Follow terminal directory", "Follow scout's report"], titles
    m = lab.model(sid, shell)
    under(m, one, repo, "manual")
    assert not m["links"], m
    # The agent keeps reporting and never moves the pane the user placed.
    code, result = lab.tool(sid, one, "set", other, "--also", linked)
    assert code == 0 and not result["active"] and "pinned" in result["message"], result
    assert lab.report(one)["primary"]["path"] == real(other)
    m = lab.model(sid, shell)
    under(m, one, repo, "manual")
    assert not m["links"], m
    code, shown = lab.tool(sid, one, "show")
    assert code == 0 and not shown["active"], shown
    assert json.loads(lab.file("assignment", one).read_text())["path"] == real(repo)

    back = lab.invoke(sid, one, "assign", {"id": "agent"})
    assert not back["assigned"] and not lab.file("assignment", one).exists()
    m = lab.model(sid, shell)
    under(m, one, other, "agent")
    assert m["links"] == [(real(linked), one)], m

    pinned = lab.invoke(sid, one, "assign", {"id": "follow"})
    assert pinned["pinned"] and not pinned["assigned"], pinned
    assert json.loads(lab.file("assignment", one).read_text())["follow"] is True
    code, result = lab.tool(sid, one, "set", linked)
    assert code == 0 and not result["active"], result
    assert "terminal directory" in result["message"], result
    m = lab.model(sid, shell)
    under(m, one)
    assert not m["links"], m
    lab.invoke(sid, one, "assign", {"id": "agent"})
    under(lab.model(sid, shell), one, linked, "agent")
    # With no report, following the terminal needs no pin.
    lab.tool(sid, one, "clear")
    cleared = lab.invoke(sid, one, "assign", {"id": "follow"})
    assert not cleared.get("pinned") and not lab.file("assignment", one).exists()
    lab.focus(sid, shell)
    print(
        "PASS  A manual checkout and a manual Follow both outrank reports until the user picks the report."
    )


def refusals(s, lab, repo, linked, other, launch, sid, shell, one, two):
    lab.tool(sid, one, "set", linked)
    kept = lab.report(one)
    codex = lab.bin / "codex"
    code, result = lab.tool(sid, one, "set", other, via=codex)
    assert code == 2 and result["reason"] == "nested", result
    assert lab.report(one) == kept

    # Any program can report. A second copy of it cannot speak for the first.
    tool = lab.agent(sid, launch, "Tool", "helper")
    code, result = lab.tool(sid, tool, "set", other)
    assert code == 0 and result["method"] == "ancestry", result
    assert result["block_id"] == tool and "agent" not in result, result
    code, result = lab.tool(sid, tool, "set", linked, via=lab.bin / "helper")
    assert code == 2 and result["reason"] == "nested", result
    assert lab.report(tool)["primary"]["path"] == real(other)
    lab.tool(sid, tool, "clear")

    # A launcher script in front of the agent is still that pane.
    wrapped = lab.agent(
        sid, launch, "Wrapped", command=["/bin/sh", "-c", f"'{codex}'; true"]
    )
    code, result = lab.tool(sid, wrapped, "set", other)
    assert code == 0 and result["block_id"] == wrapped, result
    code, result = lab.tool(sid, wrapped, "set", linked, via=codex)
    assert code == 2 and result["reason"] == "nested", result
    lab.tool(sid, wrapped, "clear")

    # The command itself in the foreground belongs to a person at a prompt.
    out = s.root / "direct.json"
    add(
        s,
        sid,
        launch,
        "Direct",
        ["/bin/sh", "-c", f"exec '{CLI}' set '{other}' --json >'{out}' 2>&1"],
    )
    direct = json.loads(
        wait_until(
            lambda: out.read_text() if out.exists() else "",
            lambda t: t.strip().endswith("}"),
        )
    )
    assert direct["exit"] == 2 and direct["reason"] == "direct", direct

    code, result = lab.outside("show", "--json", raw=True)
    assert code == 2 and result["reason"] == "anonymous", result
    code, result = lab.outside("set", linked, "--json", raw=True)
    assert code == 2 and result["reason"] == "anonymous", result

    bad = [
        (["set", s.root / "missing"], "No directory"),
        (["set", s.root], "not inside a Git checkout"),
        (["set", linked, "--for", "5s"], "duration"),
        (["set", linked, "--id", "a b c d e f"], "conversation ID"),
        (["set", linked, "--agent", "not a name"], "agent name"),
    ]
    for args, text in bad:
        code, result = lab.tool(sid, one, *args)
        assert code == 3 and text in result["message"], (args, result)
    many = []
    for i in range(9):
        extra = s.root / f"extra {i}"
        git(repo, "worktree", "add", "--detach", "--", str(extra), "HEAD")
        many += ["--also", extra]
    code, result = lab.tool(sid, one, "set", linked, *many)
    assert code == 3 and "at most 8" in result["message"], result
    for i in range(9):
        git(repo, "worktree", "remove", "--force", str(s.root / f"extra {i}"))
    for args in (["set"], ["set", linked, other], ["frobnicate"], ["set", "--nope"]):
        p = subprocess.run(
            [CLI, *map(str, args)],
            env=s.env,
            capture_output=True,
            text=True,
            check=False,
        )
        assert p.returncode == 3 and p.stderr, (args, p)
    p = subprocess.run(
        [CLI, "set", str(linked) + "\nx"],
        env=s.env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert p.returncode == 3 and "Unsupported character" in p.stderr, p
    assert (
        subprocess.run([CLI, "--help"], capture_output=True, check=False).returncode
        == 0
    )
    assert lab.report(one) == kept

    # No server: say so and change nothing. Never start one.
    empty = s.root / "nowhere"
    empty.mkdir()
    quiet = {**s.env, "HOME": str(empty), "REX_SERVER": f"unix://{empty}/gone.sock"}
    p = subprocess.run(
        [CLI, "set", str(linked)],
        env=quiet,
        capture_output=True,
        text=True,
        check=False,
    )
    assert p.returncode == 4 and not list(empty.iterdir()), p
    p = subprocess.run(
        [CLI, "show"],
        env={**s.env, "REX_SERVER": "tcp://203.0.113.1:1"},
        capture_output=True,
        text=True,
        check=False,
    )
    assert p.returncode == 4 and "local Rex server" in p.stderr, p
    print(
        "PASS  Nested agents, a second copy of a tool, a shell prompt, unknown callers, bad input and a missing server change nothing."
    )


def pairing(s, lab, repo, linked, other, launch, sid, shell, one, two):
    first, second = (
        "019a0000-1111-7222-8333-444455556666",
        "019a0000-9999-7222-8333-444455556666",
    )
    three = lab.agent(sid, launch, "Three")
    code, asked = lab.outside("set", linked, "--also", other, thread=first)
    assert code == 2 and asked["reason"] == "unpaired" and len(asked["code"]) == 4
    assert "Pair Agent with Pane" in asked["message"], asked
    under(lab.model(sid, shell), three)
    code, again = lab.outside("set", linked, "--also", other, thread=first)
    assert again["code"] == asked["code"]
    code, shown = lab.outside("show", thread=first)
    assert code == 2 and shown["code"] == asked["code"], shown
    code, rival = lab.outside("pair", thread=second)
    assert code == 0 and rival["code"] != asked["code"], rival
    pending = sorted(lab.state.glob("pair-*.json"))
    assert len(pending) == 2
    assert all(f.stat().st_mode & 0o777 == 0o600 for f in pending)
    text = "".join(f.read_text() for f in lab.state.iterdir() if f.is_file())
    assert first not in text and second not in text

    # The user focuses the pane that shows the code and confirms it there.
    lab.focus(sid, three)
    paired = lab.invoke(sid, three, "pair", {"id": asked["code"]})
    assert paired == {"block_id": three, "paired": True, "reported": True}, paired
    menu = lab.prompt()
    assert menu["title"] == "Pair codex with the agent showing this code", menu
    assert {row["id"] for row in menu["items"]} == {asked["code"], rival["code"]}
    saved = lab.report(three)
    assert saved["method"] == "paired" and saved["pid"] == lab.fg(sid, three)["pid"]
    assert len(saved["conv"]) == 14 and "resume" not in saved, saved
    m = lab.model(sid, shell)
    under(m, three, linked, "agent")
    assert links_of(m, three) == [real(other)], m

    code, shown = lab.outside("show", thread=first)
    assert code == 0 and shown["method"] == "paired" and shown["block_id"] == three
    code, result = lab.outside("set", other, thread=first)
    assert code == 0 and result["block_id"] == three and result["active"], result
    under(lab.model(sid, shell), three, other, "agent")
    # Another conversation is still a stranger to that pane.
    code, shown = lab.outside("show", thread=second)
    assert code == 2 and shown["code"] == rival["code"], shown
    code, result = lab.outside("clear", thread=second)
    assert code == 0 and len(list(lab.state.glob("pair-*.json"))) == 1, result
    assert lab.report(three)["primary"]["path"] == real(other)

    code, result = lab.outside("clear", thread=first)
    assert code == 0 and "primary" not in lab.report(three), result
    under(lab.model(sid, shell), three)
    code, result = lab.outside("set", linked, thread=first)
    assert code == 0 and result["method"] == "paired", result

    # The same conversation through a tool call under the pane. The process
    # tree finds the pane, and the pairing has to survive that call.
    code, result = lab.tool(sid, three, "set", other, "--id", first)
    assert code == 0 and result["method"] == "ancestry", result
    assert lab.report(three)["method"] == "paired", lab.report(three)
    code, shown = lab.outside("show", thread=first)
    assert code == 0 and shown["method"] == "paired" and shown["active"], shown
    code, result = lab.tool(sid, three, "clear", "--id", first)
    assert code == 0 and "primary" not in lab.report(three), result
    under(lab.model(sid, shell), three)
    code, result = lab.outside("set", linked, thread=first)
    assert code == 0 and result["method"] == "paired", result
    print(
        "PASS  A caller outside every pane gets a code, the user confirms it in the pane, and later reports need no code."
    )

    # A pairing ends with the program it named.
    lab.write(sid, three, "exit\r")
    wait_until(lambda: lab.blocks(sid), lambda blocks: three not in blocks)
    code, shown = lab.outside("show", thread=first)
    assert code == 2 and shown["reason"] == "unpaired", shown
    code, result = lab.outside("unpair", thread=first)
    assert code == 0 and not list(lab.state.glob("pair-*.json")), result

    # An old code is no longer offered.
    code, late = lab.outside("pair", thread=second)
    file = next(lab.state.glob("pair-*.json"))
    record = json.loads(file.read_text())
    record["created"] -= 16 * 60
    file.write_text(json.dumps(record))
    lab.focus(sid, two)
    try:
        lab.invoke(sid, two, "pair", {"id": late["code"]})
    except RuntimeError as exc:
        assert "No agent is waiting to pair" in str(exc), exc
    else:
        raise AssertionError("An expired code paired a pane")
    lab.outside("unpair", thread=second)
    # A code chosen in a pane that lost focus while the menu was open.
    code, moving = lab.outside("pair", thread=second)
    try:
        lab.invoke(
            sid,
            two,
            "pair",
            {
                "id": moving["code"],
                "event": {
                    "method": "session.focus_block",
                    "args": {"session_id": sid, "block_id": shell},
                },
            },
        )
    except RuntimeError as exc:
        assert "original terminal changed" in str(exc) or "Focus changed" in str(exc)
    else:
        raise AssertionError("Pairing survived a focus change")
    assert lab.report(two)["method"] == "ancestry"
    lab.outside("unpair", thread=second)
    lab.focus(sid, shell)
    print(
        "PASS  Pairing ends with its program. Expired codes and a changed focus pair nothing."
    )


def lifetimes(s, lab, repo, linked, other, launch, sid, shell, one, two):
    # The agent exits and another starts in the same pane.
    pane = lab.agent(sid, launch, "Prompt", command=["/bin/sh", "-i"])
    codex = lab.bin / "codex"
    lab.write(sid, pane, f"'{codex}'\r")
    first = wait_until(lambda: lab.fg(sid, pane), lambda p: p["name"] == "codex")
    code, result = lab.tool(sid, pane, "set", linked, "--also", other)
    assert code == 0 and result["block_id"] == pane, result
    under(lab.model(sid, shell), pane, linked, "agent")
    lab.write(sid, pane, "exit\r")
    wait_until(lambda: lab.fg(sid, pane), lambda p: p["name"] != "codex")
    m = lab.model(sid, shell)
    under(m, pane)
    assert not links_of(m, pane), m
    lab.write(sid, pane, f"'{codex}'\r")
    second = wait_until(lambda: lab.fg(sid, pane), lambda p: p["name"] == "codex")
    assert second["pid"] != first["pid"]
    under(lab.model(sid, shell), pane)
    code, shown = lab.tool(sid, pane, "show")
    assert code == 0 and "primary" not in shown and not shown["active"], shown
    assert lab.report(pane)["pid"] == first["pid"]
    code, result = lab.tool(sid, pane, "set", other)
    assert code == 0 and lab.report(pane)["pid"] == second["pid"], result
    lab.tool(sid, pane, "clear")
    print("PASS  A replaced agent starts without the old agent's report.")

    # Checkouts can move or disappear under a report.
    code, result = lab.tool(sid, one, "set", linked, "--also", other, "--also", repo)
    assert code == 0, result
    parked = s.root / "parked"
    other.rename(parked)
    m = lab.model(sid, shell)
    under(m, one, linked, "agent")
    assert links_of(m, one) == [real(repo)], m
    code, shown = lab.tool(sid, one, "show")
    assert code == 0 and shown["active"] and "no longer a worktree" in shown["message"]
    parked.rename(other)
    assert real(other) in links_of(lab.model(sid, shell), one)
    linked.rename(parked)
    m = lab.model(sid, shell)
    under(m, one)
    assert not links_of(m, one), m
    code, shown = lab.tool(sid, one, "show")
    assert code == 0 and not shown["active"], shown
    code, result = lab.tool(sid, one, "set", linked)
    assert code == 3, result
    parked.rename(linked)
    under(lab.model(sid, shell), one, linked, "agent")
    git(repo, "worktree", "remove", "--force", str(linked))
    m = lab.model(sid, shell)
    under(m, one)
    assert not links_of(m, one), m
    print(
        "PASS  A missing related checkout drops its link. A missing primary sets the whole report aside."
    )

    # An optional lifetime.
    code, result = lab.tool(sid, one, "set", other, "--for", "1m")
    saved = lab.report(one)
    assert code == 0 and saved["expires"] - saved["at"] == 60, saved
    under(lab.model(sid, shell), one, other, "agent")
    saved["expires"] = int(time.time()) - 1
    lab.file("report", one).write_text(json.dumps(saved))
    under(lab.model(sid, shell), one)
    code, shown = lab.tool(sid, one, "show")
    assert code == 0 and "expired" in shown["message"] and not shown["active"], shown

    # Many writers, one valid file each time.
    theirs = lab.report(two)
    burst = "\n".join(
        f"'{CLI}' set '{repo if i % 2 else other}' --also '{other if i % 2 else repo}' >/dev/null 2>&1 &"
        for i in range(8)
    )
    job = lab.start(sid, one, burst + "\nwait")
    code, result = lab.tool(sid, two, "set", other, "--also", repo)
    assert code == 0 and lab.finish(job, 30) == 0, result
    saved = lab.report(one)
    pair = {saved["primary"]["path"], saved["related"][0]["path"]}
    assert pair == {real(repo), real(other)} and len(saved["related"]) == 1, saved
    assert lab.report(two)["pid"] == theirs["pid"]
    assert lab.report(two)["related"][0]["path"] == real(repo)
    assert not [f.name for f in lab.state.iterdir() if f.name.startswith(".")]
    under(lab.model(sid, shell), one, saved["primary"]["path"], "agent")
    print(
        "PASS  Expiry on request, and concurrent reports leave one whole record per pane."
    )

    # Junk in the state directory is ignored, never repaired or trusted.
    file = lab.file("report", one)
    good = file.read_text()
    for junk in (
        "{",
        "[]",
        json.dumps({**saved, "version": 2}),
        json.dumps({**saved, "method": "guess"}),
        json.dumps({**saved, "primary": {"path": "relative", "repo": "x"}}),
        json.dumps({**saved, "primary": {"path": "/tmp/\u001b[31m", "repo": "x"}}),
        json.dumps({**saved, "related": [{"path": 7}]}),
        json.dumps({**saved, "pid": saved["pid"] + 1}),
        json.dumps({**saved, "instance": "another"}),
    ):
        file.write_text(junk)
        under(lab.model(sid, shell), one)
    file.write_text(good)
    under(lab.model(sid, shell), one, saved["primary"]["path"], "agent")
    print("PASS  Malformed, foreign and outdated report files are ignored whole.")


def disabled():
    spec = config(bool(os.environ.get("CLUTCH"))).replace(
        "local opts={", "local opts={agents=false,"
    )
    with Server(spec) as s:
        lab = Lab(s)
        repo, linked = fixtures(s)
        launch = s.root / "launch"
        launch.mkdir()
        sid, shell = lab.session(launch)
        one = lab.agent(sid, repo, "One")
        code, result = lab.tool(sid, one, "set", linked, "--also", repo)
        assert code == 0 and lab.report(one), result
        m = lab.model(sid, shell, agents=False)
        under(m, one, repo, "terminal")
        assert not m["links"], m
        panel = Floating(s, sid, shell)
        screen = panel.expect("example project")
        assert "↗" not in screen, screen
        panel.send("q")
        panel.closed()
        check = json.loads(s.call("config", "check", str(s.config), "--json"))
        names = {a["name"] for a in check["actions"]}
        assert "worktrees_assign" in names and "worktrees_pair" not in names, names
    with Server(config(bool(os.environ.get("CLUTCH")))) as s:
        check = json.loads(s.call("config", "check", str(s.config), "--json"))
        assert "worktrees_pair" in {a["name"] for a in check["actions"]}
        keys = json.loads(s.call("keymap", "--json"))
        assert not any(b["action"] == "worktrees_pair" for b in keys["bindings"])
    print(
        "PASS  agents=false ignores reports and offers no pairing. Pairing never takes a key."
    )


def records():
    """Program resume records need a server that saves its sessions."""
    server = Server(
        SCRIPTED_PICK + config(bool(os.environ.get("CLUTCH"))), restore=True
    )
    server.env["TEST_PICKER"] = str(server.root)
    with server as s:
        lab = Lab(s)
        repo, linked = fixtures(s)
        launch = s.root / "launch"
        launch.mkdir()
        sid, shell = lab.session(launch)
        one = lab.agent(sid, launch, "One")
        two = lab.agent(sid, launch, "Two")
        x, y, z, w, v = (f"019a0000-0000-7000-8000-00000000000{i}" for i in range(5))

        def publish(bid, thread):
            assert lab.run(sid, bid, f"'{lab.emit}' {thread}") == 0
            pid = lab.fg(sid, bid)["pid"]
            wait_until(
                lambda: s.api(
                    "com.superlogical.terminal.program_resume_records",
                    session_id=sid,
                    block_id=bid,
                ),
                lambda r: any(
                    rec["owner"]["pid"] == pid and thread in rec["command"]
                    for rec in r.get("records") or []
                ),
            )

        publish(one, x)
        code, result = lab.outside("set", linked, "--also", repo, thread=x)
        assert code == 0 and result["method"] == "resume", result
        assert result["block_id"] == one, result
        saved = lab.report(one)
        assert saved["resume"] is True and saved["method"] == "resume", saved
        text = "".join(f.read_text() for f in lab.state.iterdir() if f.is_file())
        assert x not in text and "resume " not in text, text
        under(lab.model(sid, shell), one, linked, "agent")
        # The agent's own tool call in the pane records the same link.
        code, result = lab.tool(sid, one, "set", linked, "--id", x)
        assert code == 0 and result["method"] == "ancestry", result
        assert lab.report(one)["resume"] is True

        # The same conversation resumed in two panes names neither.
        publish(two, x)
        code, result = lab.outside("set", repo, thread=x)
        assert code == 2 and result["reason"] == "ambiguous", result
        assert lab.report(one)["primary"]["path"] == real(linked)
        assert lab.report(two) is None
        publish(two, y)
        code, result = lab.outside("show", thread=x)
        assert code == 0 and result["block_id"] == one, result
        print(
            "PASS  A resume record identifies a caller outside the pane. Two matching panes identify none."
        )

        # The same process moves to another conversation.
        publish(one, z)
        m = lab.model(sid, shell)
        under(m, one)
        assert not m["links"], m
        code, result = lab.outside("show", thread=x)
        assert code == 2 and result["reason"] == "unpaired", result
        lab.outside("unpair", thread=x)
        code, shown = lab.outside("show", thread=z)
        assert code == 0 and shown["method"] == "resume" and not shown["active"], shown
        assert "another conversation" in shown["message"], shown
        code, result = lab.outside("set", repo, thread=z)
        assert code == 0 and result["active"], result
        under(lab.model(sid, shell), one, repo, "agent")

        # A code confirmed in a pane that names a different conversation.
        code, asked = lab.outside("set", linked, thread=w)
        assert code == 2 and asked["code"], asked
        lab.focus(sid, one)
        try:
            lab.invoke(sid, one, "pair", {"id": asked["code"]})
        except RuntimeError as exc:
            assert "different conversation" in str(exc), exc
        else:
            raise AssertionError("Paired a pane that names another conversation")
        assert lab.report(one)["primary"]["path"] == real(repo)
        lab.outside("unpair", thread=w)

        # A paired pane whose program then names another conversation. The
        # first conversation can no longer set or clear what that pane shows.
        three = lab.agent(sid, launch, "Three")
        code, asked = lab.outside("set", linked, thread=w)
        assert code == 2 and asked["code"], asked
        lab.focus(sid, three)
        assert lab.invoke(sid, three, "pair", {"id": asked["code"]})["paired"]
        lab.focus(sid, shell)
        under(lab.model(sid, shell), three, linked, "agent")
        paired = lab.report(three)
        assert paired["method"] == "paired" and "resume" not in paired, paired
        publish(three, v)
        under(lab.model(sid, shell), three)
        code, shown = lab.outside("show", thread=w)
        assert code == 2 and shown["reason"] == "unpaired", shown
        code, result = lab.outside("set", repo, thread=w)
        assert code == 2 and result["reason"] == "unpaired", result
        code, result = lab.outside("clear", thread=w)
        assert code == 0 and "block_id" not in result, result
        assert lab.report(three) == paired
        code, shown = lab.outside("show", thread=v)
        assert code == 0 and shown["block_id"] == three and not shown["active"], shown
        assert "another conversation" in shown["message"], shown
        # The first conversation returns to that process and to its report.
        publish(three, w)
        under(lab.model(sid, shell), three, linked, "agent")
        code, shown = lab.outside("show", thread=w)
        assert code == 0 and shown["block_id"] == three and shown["active"], shown
        print(
            "PASS  A changed conversation ends its report and its pairing, and a code cannot claim a pane that names another."
        )

        # A restarted server restores the panes under the same IDs, each
        # with a new shell. The agent returns there with a new process.
        old = lab.report(one)
        s.restart()
        wait_until(lambda: lab.blocks(sid), lambda blocks: one in blocks, 8)
        wait_until(lambda: lab.fg(sid, one), lambda p: p and p.get("pid"), 8)
        assert s.api("server.status")["instance_id"] != old["instance"]
        under(lab.model(sid, shell), one)
        code, result = lab.outside("show", thread=z)
        assert code == 2, result
        lab.outside("unpair", thread=z)
        lab.write(sid, one, f"'{lab.bin / 'codex'}'\r")
        now = wait_until(lambda: lab.fg(sid, one), lambda p: p["name"] == "codex", 8)
        assert now["pid"] != old["pid"]
        # A new process alone proves nothing, and neither does another conversation.
        code, shown = lab.tool(sid, one, "show")
        assert code == 0 and "primary" not in shown and not shown["active"], shown
        publish(one, y)
        under(lab.model(sid, shell), one)
        # The same conversation, named by the program itself, keeps its report.
        publish(one, z)
        under(lab.model(sid, shell), one, repo, "agent")
        assert lab.report(one) == old
        code, shown = lab.outside("show", thread=z)
        assert code == 0 and shown["active"] and shown["method"] == "resume", shown
        code, result = lab.tool(sid, one, "set", linked)
        assert code == 0 and result["active"], result
        fresh = lab.report(one)
        assert fresh["instance"] != old["instance"] and fresh["pid"] == now["pid"]
        under(lab.model(sid, shell), one, linked, "agent")
        print(
            "PASS  After a server restart a report returns only with its own conversation, or when the agent reports again."
        )


def check():
    spec = SCRIPTED_PICK + config(bool(os.environ.get("CLUTCH"))).replace(
        "local opts={", 'local opts={done_key="ctrl+cmd+m",'
    )
    server = Server(spec)
    server.env["TEST_PICKER"] = str(server.root)
    with server as s:
        lab = Lab(s)
        repo, linked, other, launch, sid, shell, one, two = identity(s, lab)
        places = (repo, linked, other)
        panes = (sid, shell, one, two)
        navigation(s, lab, *places, *panes)
        replacing(s, lab, *places, *panes)
        manual(s, lab, *places, *panes)
        refusals(s, lab, *places, launch, *panes)
        pairing(s, lab, *places, launch, *panes)
        lifetimes(s, lab, *places, launch, *panes)
    disabled()
    records()


if __name__ == "__main__":
    check()
