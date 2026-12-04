"""File-backed result view: paging, resize, errors and temporary cleanup."""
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
with tempfile.TemporaryDirectory(prefix='results-test-', dir='/tmp/opencode') as work:
    script = Path(work) / 'result.sh'
    log = Path(work) / 'calls'
    script.write_text('''
source "$ROOT/lib/results.sh"
query() {
  printf 'called\\n' >> "$LOG"
  for ((i=1; i<=60; i++)); do printf 'ROW-%02d\\n' "$i"; done
  return 7
}
ui_show_result 'Test Result' query
''')
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 12, 80, 0, 0))
    process = subprocess.Popen(['bash', str(script)], stdin=slave, stdout=slave,
        stderr=slave, env=dict(os.environ, ROOT=str(root), LOG=str(log), TMPDIR=work,
                              TERM='xterm', NO_COLOR=''))
    os.close(slave)

    def wait_for(marker):
        data = bytearray()
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            if select.select([master], [], [], 0.1)[0]:
                data.extend(os.read(master, 65536))
            if marker in data:
                while select.select([master], [], [], 0.15)[0]:
                    data.extend(os.read(master, 65536))
                return data
        raise AssertionError((marker, data))

    try:
        first = wait_for(b'[ERROR] Exit code: 7')
        assert b'ROW-01' in first and b'ROW-60' not in first
        assert not select.select([master], [], [], 1.3)[0]
        os.write(master, b'\x1b[F')
        wait_for(b'ROW-60')
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack('HHHH', 24, 90, 0, 0))
        wait_for(b'\x1b[2J')
        os.write(master, b'\x1b[H')
        wait_for(b'ROW-01')
        os.write(master, b'q')
        process.wait(timeout=4)
        assert process.returncode == 7
        assert log.read_text().splitlines() == ['called']
        assert not list(Path(work).glob('ipfs-result.*'))
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
print('OK: persistent errors, paging, resize, single execution and temp cleanup.')
