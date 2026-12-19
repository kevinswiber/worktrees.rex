"""Build one offline playback from the isolated tests/picker.py capture."""

import json
import sys
from html.parser import HTMLParser
from pathlib import Path


class Terminal(HTMLParser):
    def __init__(self):
        super().__init__()
        self.parts = []

    def handle_data(self, data):
        self.parts.append(data)


def render(raw):
    story = json.loads(raw)
    for key in ("editor", "review", "shell", "checks"):
        parser = Terminal()
        parser.feed(story[key])
        parser.close()
        story[key] = [
            line.rstrip() for line in "".join(parser.parts).rstrip().splitlines()
        ]
    for key in ("choose", "type", "confirm", "return", "tasks"):
        # Carry only the fields shown on screen. All dynamic text uses textContent.
        prompt = story[key]
        story[key] = {
            "title": prompt["title"],
            "placeholder": prompt.get("placeholder"),
            "items": [
                {k: r.get(k, "") for k in ("title", "subtitle", "detail")}
                for r in prompt["items"]
            ],
        }
    data = json.dumps(story, ensure_ascii=False, separators=(",", ":")).replace(
        "<", "\\u003c"
    )
    if any(path in data for path in ("/Users/", "/private/", "/tmp/", "/home/")):
        raise ValueError("Review the capture for host-specific paths.")
    template = Path(__file__).with_name("picker.html.in").read_text()
    return template.replace("__RECORDING__", data)


if __name__ == "__main__":
    source = Path(sys.argv[1] if len(sys.argv) > 1 else "output/picker/story.json")
    target = Path(__file__).resolve().parents[1] / "docs/picker.html"
    target.write_text(render(source.read_text()))
