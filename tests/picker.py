"""One native command against real local Rex, Git and PTYs.

Only rex.ui.pick is scripted. Save the actual prompt tables + controlled Rex
captures for the optional walkthrough. No contact with the desktop server.
"""

import json
import os
import shutil
from pathlib import Path

from integration import ROOT, Server, clone_fixture, git, wait_until

# Prompt callbacks run inside the actual action, so use the same no-pcall
# boundary as the app. The test config exists only under Server.tmp.
SCRIPTED_PICK = r"""
local dir = os.getenv("TEST_PICKER")
local function reply(prompt)
  local f = assert(io.open(dir.."/prompts","a"))
  f:write(rex.json.encode(prompt), "\n")
  f:close()
  local answers = assert(io.open(dir.."/answers"))
  local list = rex.json.decode(answers:read("*a"))
  answers:close()
  local step = assert(table.remove(list,1),"Unexpected question")
  local out = assert(io.open(dir.."/answers","w"))
  out:write(rex.json.encode(list))
  out:close()
  if step.event then
    assert(rex.call(step.event.method,step.event.args))
  end
  if step.text then
    assert(prompt.allow_other)
    return {text=step.text}
  end
  if step.cancel then return nil,"cancelled" end
  for _,v in ipairs(prompt.items) do
    if step.title==v.title or step.id==v.id or (step.subtitle and step.subtitle==v.subtitle) then
      return v.id
    end
  end
  error("Unexpected menu "..prompt.title.." for "..rex.json.encode(step))
end
rex.ui.pick=reply
"""

PROMPTS = (
    SCRIPTED_PICK
    + r"""
local shell={pane={label="Shell",command={"/bin/sh","-c","export PS1='❯ '; exec /bin/sh -i"}}}
local opts={key="ctrl+cmd+g",picker_only=true,repos={"~/src/clutch.rex","~/src/session-names.rex"},
            windows={{label="Code",layout=shell},{label="Unused",layout=shell}}}
"""
)


def config(manager):
    path = json.dumps(str(ROOT))
    if manager:
        manager = json.dumps(str(Path(manager).resolve()))
        return (
            PROMPTS
            + f"""
package.path={manager}.."/lua/?.lua;"..{manager}.."/lua/?/init.lua;"..package.path
require("clutch").setup({{spec={{{{dir={path},opts=opts}}}},install={{missing=false}}}})
"""
        )
    return (
        PROMPTS
        + f"""
package.path={path}.."/lua/?.lua;"..{path}.."/lua/?/init.lua;"..package.path
require("worktrees").setup(opts)
"""
    )


def block(path, label, *args):
    return {
        "block": {
            "flavor": "com.superlogical.terminal.shell",
            "label": label,
            "options": {
                "command": list(args),
                "shell": "none",
                "login": False,
                "cwd": str(path),
            },
        }
    }


def exercise(server, save):
    s = server
    story = {}
    src = Path(s.env["HOME"]) / "src"
    src.mkdir()
    project, other = src / "clutch.rex", src / "session-names.rex"
    for repo in (project, other):
        clone_fixture(repo)
    preview = src / "clutch.rex.preview"
    for path, branch, root in [
        (preview, "feat/preview", project),
        (src / "clutch.rex.digest", "fix/digest", project),
        (src / "name test #1", "feat/names", other),
    ]:
        git(root, "worktree", "add", "-b", branch, "--", str(path), "HEAD")
    (preview / "review.md").write_text(
        "# Plugin preview\n\nCompare the selected revision.\n\n"
        "- [x] Read the Git object\n- [ ] Check its digest\n- [ ] Review the update\n"
    )
    editor = shutil.which("nvim")
    if save and not editor:
        raise RuntimeError("Capture needs Neovim.")
    command = (
        [
            editor,
            "--clean",
            "-n",
            "-i",
            "NONE",
            "-R",
            "+set number nowrap",
            "+6",
            "review.md",
        ]
        if editor
        else ["/bin/sleep", "120"]
    )
    review = block(
        preview,
        "Review",
        "/bin/sh",
        "-c",
        r'printf "\033]7501;state=blocked:app=review:msg=UmV2aWV3IHRoZSBkaWdlc3Q/\007'
        r"\033[1;33m●  Waiting for input\033[0m\n\n"
        r"Review the digest?\n\n"
        r'\033[2mLocal demo reviewer\033[0m\n"; exec /bin/sleep 120',
    )
    split = {
        "split": {
            "direction": "horizontal",
            "before": review,
            "after": block(preview, "Editor", *command),
        }
    }
    session = s.api(
        "session.create",
        label="clutch.rex",
        initial_windows=[
            {
                "window_label": "main",
                "layout": block(project, "Terminal", "/bin/sleep", "120"),
            },
            {"window_label": "feat/preview", "layout": split},
        ],
    )
    sid = session["session_id"]
    main, work = session["initial_windows"]
    agent, edit = work["block_ids"]
    first = main["block_ids"][0]

    def view(at=sid):
        return s.api("session.view", session_id=at)

    def active(at=sid):
        v = view(at)
        return next(w for w in v["windows"] if w["window_id"] == v["active_window_id"])

    def capture(b, fmt="text"):
        return s.call("capture", "-s", sid, "-b", b, "--trim", "--format", fmt)

    def proc(b):
        return s.api("com.superlogical.terminal.process", session_id=sid, block_id=b)[
            "child"
        ]

    def focus(b):
        s.api("session.focus_block", session_id=sid, block_id=b)

    def pick(at, *steps):
        answers = [{"title": x} if isinstance(x, str) else x for x in steps]
        (s.root / "answers").write_text(json.dumps(answers))
        log = s.root / "prompts"
        log.write_text("")
        response = s.api(
            "client.action",
            session_id=at,
            block_id=active(at)["focused_block_id"],
            origin="palette",
            action="worktrees_pick",
        )
        prompts = [json.loads(x) for x in log.read_text().splitlines()]
        assert len(prompts) == len(answers)
        result = response.get("result") or {}
        if result:
            target = {k: result[k] for k in ("session_id", "window_id")}
            assert response["client_actions"] == [
                {"action": "session.select", "args": target}
            ]
            assert active(target["session_id"])["window_id"] == result["window_id"]
        else:
            assert not response.get("client_actions")
        return result, prompts

    def reject(reason, *steps):
        try:
            pick(sid, *steps)
        except RuntimeError as exc:
            assert reason in str(exc), exc
        else:
            raise AssertionError("Expected a refusal: " + reason)

    wait_until(
        lambda: s.api(
            "com.superlogical.terminal.program_status", session_id=sid, block_id=agent
        ),
        lambda r: any(a["state"] == "blocked" for a in r.get("records", [])),
    )
    if editor:
        wait_until(lambda: capture(edit), lambda x: "Check its digest" in x, seconds=6)
    focus(edit)
    pid = proc(edit)["pid"]
    layout = active()["layers"][0]["layout"]
    original_screen = capture(edit)
    focus(first)
    result, prompts = pick(sid, "clutch.rex / feat/preview")
    assert result["block_id"] == edit == active()["focused_block_id"]
    assert len(view()["windows"]) == 2 and proc(edit)["pid"] == pid
    story["choose"] = prompts[0]
    story["editor"] = capture(edit, "html")
    story["review"] = capture(agent, "html")
    story["tabs"] = [w["label"] for w in view()["windows"]]
    print(
        "PASS  Waiting reviewer stays in its split. Resume restores the focused editor."
    )

    before = git(project, "worktree", "list", "--porcelain")
    branch = {"text": "fix/checksum"}
    assert not pick(sid, {"cancel": True})[0]
    assert not pick(sid, branch, {"id": "cancel"})[0]
    assert not pick(sid, branch, {"cancel": True})[0]
    assert pick(sid, {"text": "feat/preview"})[0]["block_id"] == edit
    reject("Enter a new branch", {"text": "../escape"})
    git(project, "branch", "already-exists")
    reject("Branch already exists", {"text": "already-exists"})
    (src / "clutch.rex.collision").symlink_to(src / "missing")
    reject("Destination already exists", {"text": "collision"})
    assert before == git(project, "worktree", "list", "--porcelain")
    assert not git(project, "branch", "--list", "fix/checksum", "collision")
    print(
        "PASS  Escape, Cancel, typed existing branch, invalid branch, Git ref and path collisions."
    )

    result, prompts = pick(sid, branch, {"id": "create"})
    created = src / "clutch.rex.fix-checksum"
    assert result["created"] and result["session_id"] == sid
    assert active()["label"] == "fix/checksum" and len(view()["windows"]) == 3
    assert git(created, "branch", "--show-current") == "fix/checksum"
    assert git(created, "rev-parse", "HEAD") == git(preview, "rev-parse", "HEAD")
    assert (preview / "review.md").exists() and not (created / "review.md").exists()
    shell = active()["focused_block_id"]
    wait_until(lambda: proc(shell), lambda p: p.get("cwd") == str(created))
    story["type"], story["confirm"] = prompts
    story["branch"] = branch["text"]
    story["after"] = [w["label"] for w in view()["windows"]]

    def commands(b, lines):
        wait_until(lambda: capture(b), lambda text: "❯" in text)
        for index, line in enumerate(lines, 2):
            s.call("send", "-s", sid, "-b", b, line)
            s.call("send-key", "-s", sid, "-b", b, "enter")
            wait_until(
                lambda: capture(b), lambda x, expected=index: x.count("❯") >= expected
            )
        return capture(b, "html")

    if save:
        story["shell"] = commands(
            shell,
            [
                "git branch --show-current",
                'basename "$PWD"',
                "git rev-parse --short=8 HEAD",
            ],
        )
    print("PASS  Explicit confirmation gives a clean Git worktree and one branch tab.")

    # An independently opened tab for the same checkout. The first split
    # and this tab should both be selectable, including the non-first one.
    label = "clutch.rex / feat/preview"
    checks = s.api(
        "session.new_window",
        session_id=sid,
        window_label="Checks",
        focus=False,
        layout=block(
            preview, "Shell", "/bin/sh", "-c", "export PS1='❯ '; exec /bin/sh -i"
        ),
    )
    checker = checks["block_ids"][0]
    wait_until(lambda: proc(checker), lambda p: p.get("cwd") == str(preview))
    story["parallel"] = [w["label"] for w in view()["windows"]]
    assert active()["focused_block_id"] == shell
    git_before = git(project, "worktree", "list", "--porcelain")
    cancelled, questions = pick(sid, label, {"cancel": True})
    assert (
        not cancelled and len(questions) == 2 and active()["focused_block_id"] == shell
    )
    assert [r["detail"] for r in questions[0]["items"] if r["title"] == label] == [
        "2 tabs…"
    ]
    assert [r["title"] for r in questions[1]["items"]] == ["feat/preview", "Checks"]
    assert not questions[1].get("allow_other")
    result, prompts = pick(sid, label, "Checks")
    assert (
        result["block_id"] == checker == active()["focused_block_id"]
        and not result["created"]
    )
    story["return"], story["tasks"] = prompts
    if save:
        story["checks"] = commands(
            checker,
            [
                "git branch --show-current",
                "git diff --check && echo 'No whitespace errors'",
                "git status --short -- review.md",
            ],
        )
    focus(shell)
    result, prompts = pick(sid, {"text": "feat/preview"}, "feat/preview")
    assert result["block_id"] == edit == active()["focused_block_id"]
    assert active()["layers"][0]["layout"] == layout and proc(edit)["pid"] == pid
    assert capture(edit) == original_screen
    assert len(view()["windows"]) == 4 and not result["created"]
    assert git_before == git(project, "worktree", "list", "--porcelain")
    print(
        "PASS  Two tabs, one split. Cancel, choose Checks, then type the branch and return to the editor."
    )
    focus(shell)
    close_checks = {
        "method": "session.close_window",
        "args": {"session_id": sid, "window_id": checks["window_id"]},
    }
    reject("changed", label, {"title": "Checks", "event": close_checks})
    assert active()["focused_block_id"] == shell and len(view()["windows"]) == 3
    result, prompts = pick(sid, label)
    assert result["block_id"] == edit and len(prompts) == 1
    print(
        "PASS  Closing the selected tab refuses the stale choice. The sole remaining tab resumes directly."
    )
    result, _ = pick(sid, "clutch.rex / fix/checksum")
    assert not result["created"] and result["block_id"] == shell
    result, _ = pick(sid, "clutch.rex / fix/digest")
    assert (
        result["created"]
        and result["session_id"] == sid
        and len(view()["windows"]) == 4
    )
    result, _ = pick(sid, "clutch.rex / fix/digest")
    assert not result["created"] and len(view()["windows"]) == 4
    old_tab = result["window_id"]
    s.api("session.close_window", session_id=sid, window_id=old_tab)
    result, _ = pick(sid, "clutch.rex / fix/digest")
    assert result["created"] and result["window_id"] != old_tab
    assert len(view()["windows"]) == 4
    print(
        "PASS  An immediate repeat reuses the tab. Close and reopen creates a fresh one."
    )

    result, _ = pick(sid, "session-names.rex / main")
    other_id = result["session_id"]
    assert result["created"] and other_id != sid and len(view(other_id)["windows"]) == 1
    assert (
        view(other_id)["label"] == "session-names.rex"
        and active(other_id)["label"] == "main"
    )
    s.api("session.set_label", session_id=other_id, label="Renamed project")
    result, _ = pick(sid, "session-names.rex / feat/names")
    assert result["created"] and result["session_id"] == other_id
    assert len(view(other_id)["windows"]) == 2 and len(view()["windows"]) == 4
    assert len(s.api("session.list")["sessions"]) == 2
    result, _ = pick(other_id, "clutch.rex / feat/preview")
    assert result["session_id"] == sid and result["block_id"] == edit
    print(
        "PASS  Unopened repository, renamed session, cross-project tabs and return by ID."
    )

    s.api("session.destroy", session_id=other_id)
    result, _ = pick(sid, "session-names.rex / main")
    assert result["created"] and result["session_id"] != other_id
    assert len(s.api("session.list")["sessions"]) == 2
    print("PASS  Reopen a recently closed project without reusing the old session ID.")

    outside = s.api(
        "session.create",
        label="Outside Git",
        initial_windows=[{"layout": block(src, "Unrelated", "/bin/sleep", "120")}],
    )["session_id"]
    branch = {"text": "feat/explicit"}
    assert not pick(outside, branch, {"cancel": True})[0]
    project_choice = {"id": "repo-2"}
    cancelled, questions = pick(outside, branch, project_choice, {"id": "cancel"})
    assert not cancelled and "session-names.rex" in questions[-1]["title"]
    assert not git(other, "branch", "--list", "feat/explicit")
    made, _ = pick(outside, branch, project_choice, {"id": "create"})
    assert made["session_id"] == result["session_id"]
    assert len(view(outside)["windows"]) == 1
    assert (
        git(src / "session-names.rex.feat-explicit", "branch", "--show-current")
        == "feat/explicit"
    )
    assert not git(project, "branch", "--list", "feat/explicit")
    print(
        "PASS  Outside Git, ask which project and create only there after confirmation."
    )

    # The same worktree can span sessions. Identical tab labels must
    # still select the real client target, in either direction.
    twin = s.api(
        "session.new_window",
        session_id=outside,
        window_label="feat/preview",
        focus=False,
        layout=block(preview, "Shell", "/bin/sleep", "120"),
    )
    twin_id = twin["block_ids"][0]
    wait_until(
        lambda: s.api(
            "com.superlogical.terminal.process", session_id=outside, block_id=twin_id
        ).get("child", {}),
        lambda p: p.get("cwd") == str(preview),
    )
    _, questions = pick(sid, label, {"cancel": True})
    tabs = questions[1]["items"]
    assert [tab["title"] for tab in tabs] == ["feat/preview", "feat/preview"]
    (here,) = [tab for tab in tabs if "Outside Git" not in tab["subtitle"]]
    (there,) = [tab for tab in tabs if "Outside Git" in tab["subtitle"]]
    result, _ = pick(sid, label, {"subtitle": there["subtitle"]})
    assert result["session_id"] == outside and result["block_id"] == twin_id
    result, _ = pick(outside, label, {"subtitle": here["subtitle"]})
    assert result["session_id"] == sid and result["block_id"] == edit
    assert proc(edit)["pid"] == pid
    s.api("session.close_window", session_id=outside, window_id=twin["window_id"])
    print("PASS  Identical tab labels across sessions route back to the exact pane.")

    change = {
        "method": "session.focus_block",
        "args": {"session_id": sid, "block_id": first},
    }
    reject(
        "original terminal changed",
        {"text": "must-not-exist"},
        {"id": "create", "event": change},
    )
    assert not git(project, "branch", "--list", "must-not-exist")
    assert (
        active()["focused_block_id"] == first
        and not (src / "clutch.rex.must-not-exist").exists()
    )
    close = {"method": "block.close", "args": {"session_id": sid, "block_id": edit}}
    reject("changed", {"title": "clutch.rex / feat/preview", "event": close})
    assert active()["focused_block_id"] == first and len(view()["windows"]) == 4
    print(
        "PASS  Focus change before Git write and editor closed during selection both fail safely."
    )
    if save:
        target = Path(save)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(json.dumps(story, ensure_ascii=False, indent=2) + "\n")


def run():
    s = Server(config(os.environ.get("CLUTCH", "")))
    s.env["TEST_PICKER"] = str(s.root)
    s.env["HOME"] = str((s.root / "home").resolve())
    with s:
        report = json.loads(s.call("config", "check", str(s.config), "--json"))
        assert not report["diagnostics"], report["diagnostics"]
        actions = [
            a["name"] for a in report["actions"] if a["name"].startswith("worktrees")
        ]
        assert actions == ["worktrees_pick"], actions
        exercise(s, os.environ.get("PICKER_CAPTURE"))


if __name__ == "__main__":
    run()
