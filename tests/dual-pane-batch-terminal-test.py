"""Batch selection and cancellation in a PTY; temporary Local + fake IPFS only."""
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
with tempfile.TemporaryDirectory(prefix="dual-batch-", dir="/tmp/opencode") as work:
    local = Path(work) / "local"
    local.mkdir()
    (local / "alpha.txt").write_text("alpha")
    (local / "beta.txt").write_text("beta")
    (local / "keep").mkdir()
    (local / "keep" / "child").write_text("keep")
    log = Path(work) / "calls"
    script = Path(work) / "run.sh"
    script.write_text(r'''
set -euo pipefail
source "$ROOT/lib/dual-pane-ui.sh"
ipfs_run() {
  printf '%q ' "$@" >> "$CALLS"
  printf '\n' >> "$CALLS"
  case "$1 $2" in
    'files ls') printf '%s' '{"Entries":[{"Name":"one.txt","Type":0,"Size":10},{"Name":"two.txt","Type":0,"Size":10}]}' ;;
    'files stat') printf 'bafyFakeCID' ;;
    'get '*)
      local output=''
      shift 2
      while (( $# )); do
        if [[ "$1" == -o ]]; then output="$2"; shift; fi
        shift
      done
      printf 'start' > "$output"
      sleep 1
      printf ' end' >> "$output"
      ;;
    *) return 99 ;;
  esac
}
navegar_dos_pane_terminal "$HOME" /
''')
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 120, 0, 0))
    original = termios.tcgetattr(slave)
    process = subprocess.Popen(["bash", str(script)], stdin=slave, stdout=slave,
                               stderr=slave, env=dict(os.environ, ROOT=str(root),
                               HOME=str(local), CALLS=str(log), TMPDIR=work, TERM="xterm"))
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
        raise AssertionError(f"Missing {marker!r}: {output[start:][-2000:]!r}")

    def search(query):
        start = len(output)
        os.write(master, b"f")
        wait(b"Filter Local (partial", start)
        os.write(master, query + b"\n")
        wait(b"Local filter:", start)

    try:
        wait(b"two.txt")
        wait(b"\x1b[24;1H\x1b[90mLocal | Parent |")
        # Select two different filter results, retaining the first hidden mark.
        search(b"alpha")
        start = len(output)
        os.write(master, b" ")
        wait(b"1 marked (0 hidden)", start)
        search(b"beta")
        wait(b"1 marked (1 hidden)")
        start = len(output)
        os.write(master, b" ")
        wait(b"2 marked (1 hidden)", start)
        start = len(output)
        os.write(master, b"\x1b")
        wait(b"Local filter cleared.", start)
        wait(b"2 marked (0 hidden)", start)
        # Sort, invert twice, and preserve exactly the same marks.
        start = len(output)
        os.write(master, b"n")
        wait(b"[Name asc]", start)
        start = len(output)
        os.write(master, b"v")
        wait(b"1 marked (0 hidden)", start)
        start = len(output)
        os.write(master, b"v")
        wait(b"2 marked (0 hidden)", start)
        # A declined batch must not delete anything.
        os.write(master, b"d")
        wait(b"Batch RM: 2 marked entries")
        os.write(master, b"n\n")
        wait(b"Batch cancelled; marks kept.")
        assert (local / "alpha.txt").exists() and (local / "beta.txt").exists()
        start = len(output)
        os.write(master, b"d")
        wait(b"Y: confirm batch", start)
        os.write(master, b"v\n")
        wait(b"Batch Review", start)
        wait(b"beta.txt", start)
        os.write(master, b"q")
        prompt_start = len(output)
        wait(b"Y: confirm batch", prompt_start)
        os.write(master, b"y\n")
        wait(b"2 completed; 0 failed", prompt_start)
        assert b"Batch Results" not in output[prompt_start:]
        assert not (local / "alpha.txt").exists() and not (local / "beta.txt").exists()
        assert (local / "keep" / "child").read_text() == "keep"
        wait(b"Space A/U/V", prompt_start)
        # Mark all MFS entries, copy, cancel after the first entry has started.
        start = len(output)
        os.write(master, b"\ta")
        wait(b"2 marked (0 hidden)", start)
        os.write(master, b"c")
        wait(b"COPY", start)
        assert b"Y: confirm batch" not in output[start:]
        os.write(master, b"q")
        wait(b"Batch Results", start)
        wait(b"1 completed; 0 failed; 0 skipped; 1 not processed.", start)
        assert (local / "one.txt").exists() and not (local / "two.txt").exists()
        assert log.read_text().count("get ") == 1
        os.write(master, b"q")
        wait(b"1 marked (0 hidden)", start)
        # Changing Local folders clears Local marks, not the other panel's.
        start = len(output)
        os.write(master, b"\t\x1b[H\x1b[B ")
        wait(b"> LOCAL [1 marked (0 hidden)]", start)
        os.write(master, b"\r")
        wait(b"/local/keep", start)
        back_start = len(output)
        os.write(master, b"\x08")
        wait(b"> LOCAL:", back_start)
        start = len(output)
        os.write(master, b"\t")
        wait(b"> MFS [1 marked (0 hidden)]", start)
        # U clears all marks without affecting either panel.
        start = len(output)
        os.write(master, b"u")
        wait(b"> MFS:", start)
        # A successful copy starts without a dialog and returns directly to
        # navigation, without an extra results screen.
        start = len(output)
        os.write(master, b"f")
        wait(b"Filter MFS (partial", start)
        os.write(master, b"two.txt\n")
        wait(b"MFS filter:", start)
        os.write(master, b" ")
        wait(b"1 marked (0 hidden)", start)
        copy_start = len(output)
        os.write(master, b"c")
        wait(b"1 completed; 0 failed; 0 skipped; 0 not processed.", copy_start)
        assert b"Y: confirm batch" not in output[copy_start:]
        assert b"Batch Results" not in output[copy_start:]
        assert (local / "two.txt").exists()
        os.write(master, b"q")
        process.wait(timeout=5)
        assert process.returncode == 0
        assert termios.tcgetattr(slave) == original
        assert not list(Path(work).glob("ipfs-manager-transfer.*"))
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
        os.close(slave)
print("OK: PTY hidden marks, sorting, inversion, batch review/delete, copy cancellation and terminal restoration.")
