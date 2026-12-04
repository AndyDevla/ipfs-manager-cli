"""Failure/retry invariants: real PTY, temporary Local, read-only fake MFS."""
import fcntl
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
with tempfile.TemporaryDirectory(prefix="dual-state-", dir="/tmp/opencode") as work:
    work = Path(work)
    local = work / "local"
    (local / "child").mkdir(parents=True)
    (local / "keep.txt").write_text("untouched")
    (work / "link-target").mkdir()
    (work / "link-target" / "unexpected.txt").write_text("untouched")
    log = work / "calls"
    root_failure = work / "root-failure"
    invalid_child = work / "invalid-child"
    script = work / "run.sh"
    script.write_text(r'''
set -euo pipefail
source "$ROOT/lib/dual-pane-ui.sh"
ipfs_run() {
  printf '%s\n' "$*" >> "$CALLS"
  [[ "$1 $2" == 'files ls' ]] || return 90
  case "${@: -1}" in
    /)
      if [[ -f "$WORK/root-failure" ]]; then sleep 0.2; return 1; fi
      printf '%s' '{"Entries":[{"Name":"child","Type":1,"Size":0},{"Name":"root-only","Type":1,"Size":0}]}' ;;
    /child)
      if [[ -f "$WORK/invalid-child" ]]; then printf 'not-json'; return 0; fi
      printf '%s' '{"Entries":[{"Name":"nested","Type":1,"Size":0},{"Name":"keep.txt","Type":0,"Size":9}]}' ;;
    /child/nested) printf '%s' '{"Entries":[]}' ;;
    *) return 91 ;;
  esac
}
navegar_dos_pane_terminal "$HOME" /child
''')
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 160, 0, 0))
    original = termios.tcgetattr(slave)
    process = subprocess.Popen(["bash", str(script)], stdin=slave, stdout=slave,
                               stderr=slave, env=dict(os.environ, ROOT=str(root),
                               HOME=str(local), WORK=str(work), CALLS=str(log),
                               TMPDIR=str(work), TERM="xterm"))
    output = bytearray()

    def wait(marker, start=0, timeout=8):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if marker in output[start:]:
                return
            if select.select([master], [], [], .05)[0]:
                try:
                    output.extend(os.read(master, 65536))
                except OSError:
                    break
        raise AssertionError(f"Missing {marker!r}: {output[start:][-2500:]!r}")

    def send(keys, marker):
        start = len(output)
        os.write(master, keys)
        wait(marker, start)
        return start

    try:
        wait(b"Local | Parent | 2 entries")
        send(b"\t", b"> MFS: /child")
        send(b"f", b"Filter MFS (partial")
        send(b"keep\n", b"MFS filter: keep (1 matches).")
        send(b" ", b"> MFS [F] [1 marked (0 hidden)]: /child")
        send(b"n", b"[Name asc]")
        # Failed refresh must keep the same path, filtered listing and marks.
        invalid_child.touch()
        send(b"r", b"Cannot list MFS path: /child")
        invalid_child.unlink()
        send(b"r", b"MFS | Entry 1/1 | 1 marked (0 hidden)")
        # Changing layout is presentation only; hidden/visible marks survive.
        start = len(output)
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 60, 0, 0))
        wait(b"\x1b[H\x1b[2J", start)
        wait(b"MFS | Entry 1/1 | 1 marked (0 hidden)", start)
        start = len(output)
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 160, 0, 0))
        wait(b"> MFS [F] [1 marked (0 hidden)]: /child", start)
        # A failed Backspace must not adopt the parent's path or lose marks.
        root_failure.touch()
        start = send(b"\x08", b"Cannot open directory: /")
        wait(b"> MFS [F] [1 marked (0 hidden)]: /child", start)
        send(b"r", b"MFS | Entry 1/1 | 1 marked (0 hidden)")
        send(b"f", b"Filter MFS (partial")
        start = send(b"\n", b"MFS filter cleared.")
        wait(b"> MFS [1 marked (0 hidden)]: /child", start)
        assert b"root-only" not in output[start:]
        start = send(b"\x1b[H\r", b"Cannot open directory: /")
        wait(b"> MFS [1 marked (0 hidden)]: /child", start)
        # Retrying parent navigation succeeds, clearing only that panel's marks.
        root_failure.unlink()
        send(b"\x08", b"> MFS: / ")
        send(b"\r", b"> MFS: /child")
        send(b"\x1b[H\r", b"> MFS: / ")
        send(b"\x1b[B ", b"> MFS [1 marked (0 hidden)]: / ")
        start = send(b"\r", b"Cannot open directory: /root-only")
        wait(b"> MFS [1 marked (0 hidden)]: / ", start)
        send(b"r", b"MFS | Entry 2/2 | 1 marked (0 hidden)")
        send(b"u", b"> MFS: / ")
        # A directory replaced by a symlink must not be opened from cached rows.
        (local / "child").rename(local / "saved")
        (local / "child").symlink_to(work / "link-target", target_is_directory=True)
        send(b"\t", b"> LOCAL:")
        start = send(b"\x1b[H\x1b[B\r", b"Cannot open directory:")
        assert b"unexpected.txt" not in output[start:]
        send(b"r", b"LINK")
        send(b"\r", b"Read-only preview: files and links are not opened.")
        send(b" ", b"> LOCAL [1 marked (0 hidden)]")
        send(b"f", b"Filter Local (partial")
        send(b"keep\n", b"Local filter: keep (1 matches).")
        wait(b"1 marked (1 hidden)")
        send(b"\x1b", b"Local filter cleared.")
        os.write(master, b"q")
        process.wait(timeout=5)
        assert process.returncode == 0
        assert termios.tcgetattr(slave) == original
        calls = log.read_text().splitlines()
        assert all(call.startswith("files ls -l --enc=json ") for call in calls), calls
        assert (local / "keep.txt").read_text() == "untouched"
        assert (work / "link-target" / "unexpected.txt").read_text() == "untouched"
        assert not list(work.glob("ipfs-manager-dual-*"))
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
        os.close(slave)
print("OK: failed refresh/navigation, retries, filter/marks across resize, symlink swap and terminal cleanup.")
