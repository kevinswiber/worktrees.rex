"""A disposable Rex server. Nothing in this file selects the user's server."""

import json
import os
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class Server:
    def __init__(self, config="return\n", restore=False):
        # Program resume records need a server that saves its sessions.
        self.restore = restore
        self.tmp = tempfile.TemporaryDirectory(dir="/tmp", prefix="grove.")
        self.root = root = Path(self.tmp.name)
        self.rex = os.path.abspath(os.environ.get("TEST_REX") or shutil.which("rex"))
        self.sock = "unix://" + str(root / "rex.sock")
        for sub in ("home", "config", "data", "state"):
            (root / sub).mkdir()
        self.config = root / "config/init.lua"
        self.config.write_text(config)
        self.env = {
            "HOME": str(root / "home"),
            "REX_SERVER": self.sock,
            "REX_CONFIG": str(self.config),
            "XDG_CONFIG_HOME": str(root / "config"),
            "XDG_DATA_HOME": str(root / "data"),
            "XDG_STATE_HOME": str(root / "state"),
            "REX_DATA_DIR": str(root / "data/rex"),
            "REX_BIN_DIR": os.path.dirname(self.rex),
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CONFIG_GLOBAL": "/dev/null",
            "PATH": os.path.dirname(self.rex) + ":/usr/bin:/bin:/usr/sbin:/sbin",
            "SHELL": "/bin/sh",
            "TERM": "xterm-256color",
            "LANG": "en_US.UTF-8",
        }

    def call(self, *args, check=True, timeout=8):
        p = subprocess.run(
            [self.rex, "--autostart=false", "-S", self.sock, *args],
            env=self.env,
            cwd=self.root,
            capture_output=True,
            timeout=timeout,
            check=False,
            text=True,
        )
        if check and p.returncode:
            raise RuntimeError(f"rex {args[0]} failed: {p.stderr} {p.stdout}")
        return p.stdout

    def api(self, method, **kwargs):
        scope = ("-s", kwargs["session_id"]) if kwargs.get("session_id") else ()
        return json.loads(self.call("api", "call", *scope, method, json.dumps(kwargs)))

    def launch(self):
        with self.log.open("a") as out:
            self.proc = subprocess.Popen(
                [
                    self.rex,
                    "server",
                    "run",
                    "--listen",
                    self.sock,
                    "--state-dir",
                    str(self.root / "server"),
                    "--restore=" + ("true" if self.restore else "false"),
                    "--config",
                    str(self.config),
                ],
                env=self.env,
                cwd=self.root,
                stdin=subprocess.DEVNULL,
                stdout=out,
                stderr=subprocess.STDOUT,
            )
        for _ in range(80):
            if self.proc.poll() is not None:
                break
            if self.call("api", "call", "server.status", check=False):
                return
            time.sleep(0.04)
        raise RuntimeError(self.log.read_text())

    def stop(self):
        if self.proc.poll() is None:
            try:
                self.call("api", "call", "server.stop", check=False, timeout=3)
                self.proc.wait(3)
            except subprocess.TimeoutExpired:
                self.proc.terminate()
                self.proc.wait(5)

    def restart(self):
        """The same state directory under a new server process."""
        self.stop()
        self.launch()

    def __enter__(self):
        self.log = self.root / "server.log"
        try:
            self.launch()
            return self
        except Exception:
            self.__exit__(None, None, None)
            raise

    def __exit__(self, *_):
        self.stop()
        self.tmp.cleanup()
