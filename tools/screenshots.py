"""Take the documentation screenshots from the real browser.

The browser runs its demo data in a terminal on a disposable Rex server. Rex
captures the screen as HTML and headless Chrome turns that into a PNG. Nothing
here selects the user's server or reads a real session.
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tests"))
from integration import wait_until  # noqa: E402
from scratch import Server  # noqa: E402

CHROME = os.environ.get(
    "CHROME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
)

# Rex's HTML capture names palette entries and leaves the colors to the page.
# In Rex the client supplies them. These are the sample colors of preview.html.
THEMES = {
    "dark": {
        "fg": "#e2ebf3",
        "bg": "#10151d",
        "red": "#ff928f",
        "green": "#81e6bc",
        "yellow": "#ffca79",
        "magenta": "#c5b6ff",
        "cyan": "#86c8fa",
    },
    "light": {
        "fg": "#22314a",
        "bg": "#faf7f1",
        "red": "#a02332",
        "green": "#087451",
        "yellow": "#855504",
        "magenta": "#7046a5",
        "cyan": "#076986",
    },
}

PAGE = """<!doctype html><meta charset="utf-8"><style>
html,body{{margin:0;background:{bg}}}
#screen{{display:inline-block;padding:22px 26px;color:{fg};background:{bg};
font:14px/1.45 "SF Mono",SFMono-Regular,Menlo,monospace;
--vt-palette-1:{red};--vt-palette-2:{green};--vt-palette-3:{yellow};
--vt-palette-5:{magenta};--vt-palette-6:{cyan}}}
#screen>div{{font-family:inherit!important}}
.cell{{display:inline-block;width:1ch;text-align:center}}
</style><div id="screen">{body}</div><script>
const box=document.getElementById("screen").getBoundingClientRect();
document.title=Math.ceil(box.width)+"x"+Math.ceil(box.height);
</script>"""

# name, columns, rows, keys to type, text to wait for, theme
SHOTS = [
    ("browser", 112, 24, [], "Approve the updated hook?", "dark"),
    ("done", 112, 24, ["d"], "D Dismiss", "dark"),
    ("links", 112, 24, ["j"] * 7 + ["l", "j"], "codex works from", "light"),
]


def cell(match):
    # Keep every symbol on the grid even when it comes from a fallback font.
    if int(match.group(1)) < 128:
        return match.group(0)
    return '<span class="cell">' + match.group(0) + "</span>"


def page(capture, theme):
    # Reverse video arrives as a filter, which leaves the background alone.
    swap = "color: {bg};background: {fg};".format(**theme)
    body = capture.replace("filter: invert(100%);", swap)
    body = re.sub(r"&#(\d+);", cell, body)
    return PAGE.format(body=body.rstrip("\n"), **theme)


def chrome(*args):
    return subprocess.run(
        [CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", *args],
        capture_output=True,
        text=True,
        timeout=60,
        check=True,
    ).stdout


def render(capture, theme, out):
    with tempfile.TemporaryDirectory() as tmp:
        source = Path(tmp) / "screen.html"
        source.write_text(page(capture, THEMES[theme]))
        dom = chrome("--dump-dom", source.as_uri())
        width, height = re.search(r"<title>(\d+)x(\d+)</title>", dom).groups()
        chrome(
            "--force-device-scale-factor=2",
            f"--window-size={width},{height}",
            f"--screenshot={out}",
            source.as_uri(),
        )


def shoot(outdir, only=()):
    with Server() as s:
        for name, columns, rows, keys, expect, theme in SHOTS:
            if only and name not in only:
                continue
            made = json.loads(
                s.call(
                    "new",
                    name,
                    "-c",
                    str(s.root),
                    "--json",
                    "--shell=none",
                    "--",
                    "/bin/bash",
                    str(ROOT / "bin/worktrees"),
                    "--demo",
                )
            )
            sid = made["session_id"]
            bid = made["initial_windows"][0]["block_ids"][0]

            def term(method, **args):
                return s.api(
                    "com.superlogical.terminal." + method,
                    session_id=sid,
                    block_id=bid,
                    args=args,
                )

            def screen(fmt="text"):
                return s.call(
                    "capture", "-s", sid, "-b", bid, "--trim", "--format=" + fmt
                )

            term("resize", columns=columns, rows=rows)
            wait_until(screen, lambda v: "Worktrees" in v and "repos" in v)
            for key in keys:
                term("write", data=key)
                time.sleep(0.15)
            wait_until(screen, lambda v: expect in v)
            time.sleep(0.3)
            render(screen("html"), theme, outdir / (name + ".png"))
            print("wrote", (outdir / (name + ".png")).relative_to(ROOT))


if __name__ == "__main__":
    shoot(ROOT / "docs", sys.argv[1:])
