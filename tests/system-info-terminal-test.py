"""Formatted/raw toggle, scrolling and resizing from a single fake snapshot."""
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import struct
import subprocess
import tempfile
import termios
import time

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="sysinfo-pty-", dir="/tmp/opencode") as work:
    work = Path(work)
    fixture = work / "response.json"
    fixture.write_text(json.dumps({
        "ipfs_version": "0.43.1", "online": True,
        "runtime": {"os": "linux", "arch": "amd64", "numcpu": 6},
        "diskinfo": {"total_space": 2000000000, "free_space": 1000000000},
        "memory": {"virt": 306704000, "swap": 0},
        "net": {"interface_addresses": ["/ip4/127.0.0.1", "/ip6/::1"]},
        "environment": {"IPFS_PATH": "/test/repo"},
        "unknown_field": "extra-proof",
    }))
    calls = work / "calls"
    script = work / "run.sh"
    script.write_text(r'''
set -euo pipefail
source "$ROOT/lib/results.sh"
source "$ROOT/lib/system-info.sh"
ipfs_run() {
  printf '%s\n' "$*" >> "$CALLS"
  cat "$RESPONSE"
}
ui_show_system_information
''')
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    original = termios.tcgetattr(slave)
    process = subprocess.Popen(["bash", str(script)], stdin=slave, stdout=slave,
        stderr=slave, env=dict(os.environ, ROOT=str(root), RESPONSE=str(fixture),
                              CALLS=str(calls), TMPDIR=str(work), TERM="xterm"))
    output = bytearray()

    def wait(marker, start=0):
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            if marker in output[start:]:
                return
            if select.select([master], [], [], .05)[0]:
                try:
                    output.extend(os.read(master, 65536))
                except OSError:
                    break
        raise AssertionError((marker, output[start:][-2000:]))

    try:
        wait(b"System Information")
        wait(b"Kubo version")
        wait(b"R: original JSON")
        start = len(output)
        os.write(master, b"\x1b[F")
        wait(b"extra-proof", start)
        start = len(output)
        os.write(master, b"r")
        wait(b'"ipfs_version": "0.43.1"', start)
        wait(b"R: formatted", start)
        assert calls.read_text().splitlines() == ["diag sys"]
        start = len(output)
        os.write(master, b"R")
        wait(b"Kubo version", start)
        wait(b"R: original JSON", start)
        start = len(output)
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 18, 60, 0, 0))
        wait(b"\x1b[H\x1b[2J", start)
        wait(b"Kubo version", start)
        os.write(master, b"q")
        process.wait(timeout=5)
        assert process.returncode == 0
        assert calls.read_text().splitlines() == ["diag sys"]
        assert termios.tcgetattr(slave) == original
        assert not list(work.glob("ipfs-result.*"))
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
        os.close(slave)
print("OK: system information formatted/original toggle, scrolling, resize and one query only.")
