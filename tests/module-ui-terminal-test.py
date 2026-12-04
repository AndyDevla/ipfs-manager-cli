"""Test only the installer presentation helpers, never the installer itself."""
import fcntl
import os
from pathlib import Path
import pty
import select
import subprocess
import tempfile
import termios
import struct
import time

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='module-ui-', dir='/tmp/opencode') as work:
    script = Path(work) / 'demo.sh'
    script.write_text('''
set -euo pipefail
source "$ROOT/lib/module-ui.sh"
ui_module_init 'Kubo Installer'
ui_module_header
ui_module_section 'Checking Dependencies'
ui_module_ok 'curl available'
ui_module_info 'Waiting for simulated external output'
read -r token
printf 'EXTERNAL_OUTPUT_LIVE\\n'
ui_module_section 'Detecting System Architecture'
ui_module_summary 'Installation Summary' Version 0.43.1 Log /example/install.log
ui_module_warn 'Sample warning'
ui_module_error 'Sample error'
''')
    for no_color in (False, True):
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 24, 80, 0, 0))
        process = subprocess.Popen(['bash', str(script)], stdin=slave, stdout=slave,
            stderr=slave, env=dict(os.environ, ROOT=str(root), TERM='xterm',
                                  NO_COLOR='1' if no_color else ''))
        os.close(slave)
        data = bytearray()

        def wait_for(marker):
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                if marker in data:
                    return
                if select.select([master], [], [], 0.1)[0]:
                    try:
                        data.extend(os.read(master, 65536))
                    except OSError:
                        break
            raise AssertionError((marker, data))

        try:
            wait_for(b'Waiting for simulated external output')
            # Already visible while the fake operation is still waiting.
            assert process.poll() is None
            assert b'Checking Dependencies' in data
            assert (b'\x1b[1;37;44m' in data) == (not no_color)
            assert (b'\x1b[1;32m' in data) == (not no_color)
            fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack('HHHH', 24, 40, 0, 0))
            os.write(master, b'continue\n')
            wait_for(b'Sample error')
            process.wait(timeout=4)
            assert process.returncode == 0
            assert b'EXTERNAL_OUTPUT_LIVE' in data and b'Installation Summary' in data
            assert b'\x1b[2J' not in data and b'\x1b[?1049h' not in data
            assert '─'.encode() * 39 in data
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            os.close(master)
print('OK: module palette, NO_COLOR, live output and responsive headings without clearing the screen.')
