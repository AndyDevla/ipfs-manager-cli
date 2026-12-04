"""Exercise only extracted gateway confirmation wrappers, never script bodies."""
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
with tempfile.TemporaryDirectory(prefix="gateway-confirm-", dir="/tmp/opencode") as directory:
    work = Path(directory)
    for module in ("path.sh", "RPC.sh", "path+RPC.sh", "disable.sh", "caddy-installer.sh"):
        wrapper = next(line for line in (root / "gateway" / module).read_text().splitlines()
                       if line.startswith("confirm() {"))
        fixture = work / "fixture.sh"
        fixture.write_text(
            'source "$ROOT/lib/confirm.sh"\n' + wrapper + r'''
printf 'EXISTING FORM SUMMARY\nDomain: example.test\nCredentials: hidden\n'
printf 'Warning: replacing configuration can remove other sites.\n'
for choice in one two three; do
  if confirm "Apply $choice?"; then printf '%s\n' "$choice" >> "$LOG"; fi
done
printf 'DONE\n'
''')
        log = work / "actions"
        log.write_text("")
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 90, 0, 0))
        initial = termios.tcgetattr(slave)
        process = subprocess.Popen(
            ["bash", str(fixture)], stdin=slave, stdout=slave, stderr=slave,
            env=dict(os.environ, ROOT=str(root), LOG=str(log), TERM="xterm",
                     NO_COLOR="1", MENU_MODE=""))
        output = bytearray()

        def wait_for(marker, start=0):
            deadline = time.monotonic() + 6
            while marker not in output[start:]:
                assert time.monotonic() < deadline, (module, marker, bytes(output[start:]))
                if select.select([master], [], [], 0.1)[0]:
                    output.extend(os.read(master, 65536))

        try:
            wait_for(b'[ No ]')
            assert b'EXISTING FORM SUMMARY' in output and b'remove other sites' in output
            os.write(master, b'\n')
            wait_for(b'Apply two?')
            assert log.read_text() == ""
            start = len(output)
            os.write(master, b'\x1b[C')
            wait_for(b'[ Yes ]', start)
            start = len(output)
            fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 20, 40, 0, 0))
            wait_for(b'[ Yes ]', start)
            os.write(master, b'\x1b')
            wait_for(b'Apply three?')
            assert log.read_text() == ""
            start = len(output)
            os.write(master, b'\x1b[C\n')
            wait_for(b'DONE', start)
            process.wait(timeout=3)
            assert process.returncode == 0 and log.read_text() == "three\n"
            assert b'\x1b[?1049' not in output and b'\x1b[2J' not in output
            assert output.count(b'EXISTING FORM SUMMARY') == 1
            assert termios.tcgetattr(slave) == initial
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            os.close(master)
            os.close(slave)
print("OK: all Gateway/RPC confirmation wrappers preserve their current form, default No, arrows, Escape, resize and terminal state; no gateway scripts executed.")
