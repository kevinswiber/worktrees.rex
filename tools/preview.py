"""Build the offline sample from the same Lua model, renderer and key handlers as Rex."""

import sys
from base64 import b64encode
from hashlib import sha512
from io import BytesIO
from pathlib import Path
from tarfile import open as open_tar
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
URL = "https://registry.npmjs.org/fengari-web/-/fengari-web-0.1.4.tgz"
HASH = "f+W/Csx9VNyKttxYjZnk6290+Pcs7w7noDVhkuPEt0e51GWoD32vSNHFXhZYzTe8Ni/bhbk5VocNV1RBIgO5iA=="
archive = (
    Path(sys.argv[1]).read_bytes()
    if len(sys.argv) > 1
    else urlopen(URL, timeout=15).read()
)
if b64encode(sha512(archive).digest()).decode() != HASH:
    raise SystemExit("Unexpected Fengari archive")
with open_tar(fileobj=BytesIO(archive), mode="r:gz") as tar:
    license = tar.extractfile("package/LICENSE").read().decode()
    js = (
        tar.extractfile("package/dist/fengari-web.js")
        .read()
        .decode()
        .split("//# sourceMappingURL=")[0]
    )
# The interop shim constructs this constant function at load time. Keep
# the demo compatible with a policy that disallows dynamic JavaScript.
js = js.replace('Function("return ()=>void 0;")', "(function(){return ()=>void 0})")
engine = "/* fengari-web 0.1.4 (static function shim)\n" + license + "*/\n" + js
lua = 'package.loaded["worktrees.host"]={}\n'
for name in ["text", "model", "route", "screen", "git", "demo", "app", "view"]:
    src = (ROOT / "lua" / "worktrees" / (name + ".lua")).read_text()
    lua += 'package.preload["worktrees.' + name + '"]=function()\n' + src + "\nend\n"
lua += (ROOT / "tools/preview.lua").read_text()
template = (ROOT / "tools/preview.html.in").read_text()
if "</script" in lua.lower() or "</script" in engine.lower():
    raise SystemExit("Unexpected closing script tag")
(ROOT / "docs/preview.html").write_text(
    template.replace("/*ENGINE*/", engine).replace("--MODULES", lua)
)
