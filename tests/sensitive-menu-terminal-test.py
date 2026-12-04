"""Pin/key input and confirmation stay inside their original menu screen."""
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
with tempfile.TemporaryDirectory(prefix="sensitive-menu-", dir="/tmp/opencode") as directory:
    work = Path(directory)
    fixture = work / "fixture.sh"
    fixture.write_text(r'''
source "$ROOT/cli/ipfs-cli.sh"
ipfs_run() {
  printf '%s\0' "$@" >> "$LOG"
  printf 'SIMULATED_OPERATION_RESULT\n'
  return 9
}
menu_pins
menu_ipns
printf 'DONE\n'
''')
    log = work / "calls"
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 25, 90, 0, 0))
    initial = termios.tcgetattr(slave)
    process = subprocess.Popen(
        ["bash", str(fixture)], stdin=slave, stdout=slave, stderr=slave,
        env=dict(os.environ, ROOT=str(root), LOG=str(log), TERM="xterm",
                 NO_COLOR="1", MENU_MODE=""))
    output = bytearray()

    def wait_for(marker, start=0):
        deadline = time.monotonic() + 10
        while marker not in output[start:]:
            assert time.monotonic() < deadline, (marker, bytes(output[start:])[-2000:])
            if select.select([master], [], [], 0.1)[0]:
                output.extend(os.read(master, 65536))

    def send(keys):
        start = len(output)
        os.write(master, keys)
        return start

    def enter_field(key, label, value):
        start = send(key)
        wait_for(label, start)
        wait_for(b'Enter Continue', start)
        assert b'\x1b[?1049l' not in output[start:]
        start = send(value + b'\n')
        wait_for(b'Enter Confirm | Esc Cancel', start)
        assert b'\x1b[?1049l' not in output[start:]
        return start

    try:
        wait_for(b'Esc back/exit')
        # Cancel at the field itself.
        start = send(b'3')
        wait_for(b'CID to unpin:', start)
        start = send(b'\x1b')
        wait_for(b'Esc back/exit', start)
        assert b'\x1b[?1049l' not in output[start:] and not log.exists()
        enter_field(b'3', b'CID to unpin:', b'QmAbC_123')
        start = send(b'\n')
        wait_for(b'Esc back/exit', start)
        assert b'\x1b[?1049l' not in output[start:] and not log.exists()
        # Long targets/warnings are wrapped and scrollable, not silently cut.
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 17, 44, 0, 0))
        enter_field(b'3', b'CID to unpin:', b'QmAbC' + b'X' * 140)
        wait_for(b'PgUp/PgDn')
        start = send(b'\x1b[6~' * 12)
        wait_for(b'later GC.', start)
        start = send(b'\x1b')
        wait_for(b'Option 3/5', start)
        assert not log.exists()
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 25, 90, 0, 0))
        enter_field(b'3', b'CID to unpin:', b'QmAbC_123')
        start = send(b'\x1b[C\n')
        wait_for(b'SIMULATED_OPERATION_RESULT', start)
        wait_for(b'Q / Esc back', start)
        start = send(b'q')
        wait_for(b'Esc back/exit', start)
        assert log.read_bytes() == b'pin\0rm\0QmAbC_123\0'
        start = send(b'0')
        wait_for(b'IPNS / Keys', start)
        wait_for(b'Esc back/exit', start)
        enter_field(b'5', b'Key name to delete:', b'My Key $NoEval')
        start = send(b'\x1b[C\n')
        wait_for(b'SIMULATED_OPERATION_RESULT', start)
        wait_for(b'Q / Esc back', start)
        start = send(b'q')
        wait_for(b'Esc back/exit', start)
        assert log.read_bytes() == b'pin\0rm\0QmAbC_123\0key\0rm\0My Key $NoEval\0'
        start = send(b'0')
        wait_for(b'DONE', start)
        process.wait(timeout=3)
        assert process.returncode == 0
        assert termios.tcgetattr(slave) == initial
        assert output.count(b'\x1b[?1049h') == output.count(b'\x1b[?1049l')
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
        os.close(slave)
print("OK: inline pin/key input, preserved case/spaces, default No, field cancellation, scrollable warnings and exactly-once mocked commands.")
