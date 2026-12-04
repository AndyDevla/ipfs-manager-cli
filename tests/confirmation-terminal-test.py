"""English destructive confirmations: default/N/Escape never invoke IPFS."""
import os
from pathlib import Path
import pty
import select
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='confirm-test-', dir='/tmp/opencode') as work:
    binary = Path(work) / 'ipfs'
    log = Path(work) / 'calls'
    binary.write_text('#!/bin/bash\nprintf "%s\\n" "$*" >> "$MOCK_LOG"\nexit 99\n')
    binary.chmod(0o700)
    master, slave = pty.openpty()
    process = subprocess.Popen(['bash', str(root / 'cli/ipfs-cli.sh')], stdin=slave,
        stdout=slave, stderr=slave, env=dict(os.environ, TERM='xterm', MENU_MODE='',
        MOCK_LOG=str(log), PATH=work + ':' + os.environ['PATH']))
    os.close(slave)

    def wait_for(marker):
        data = bytearray()
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            if select.select([master], [], [], 0.1)[0]:
                data.extend(os.read(master, 65536))
            if marker in data:
                while select.select([master], [], [], 0.1)[0]:
                    data.extend(os.read(master, 65536))
                return bytes(data)
        raise AssertionError((marker, data))

    try:
        wait_for(b'IPFS Manager')
        for route, sub, title, field in [([b'4'], b'2', b'Repository', None),
                                       ([b'2', b'3'], b'3', b'Pins', b'CID to unpin:'),
                                       ([b'2', b'4'], b'5', b'IPNS / Keys', b'Key name to delete:')]:
            for key in route:
                os.write(master, key)
                wait_for(b'Esc back/exit')
            answers = (b'\n', b'n\n', b'\x1b')
            for answer in answers:
                os.write(master, sub)
                if field:
                    wait_for(field)
                    os.write(master, b'Test-Key_ABC\n')
                    confirmation = wait_for(b'Esc Cancel')
                    assert b'Test-Key_ABC' in confirmation
                    assert b'\x1b[?1049l' not in confirmation
                else:
                    wait_for(b'[ No ]')
                os.write(master, answer)
                wait_for(b'Esc back/exit')
            os.write(master, b'\x1b')
            wait_for(b'Esc back/exit')
            if len(route) > 1:
                os.write(master, b'\x1b')
                wait_for(b'Esc back/exit')
        os.write(master, b'\x1b')
        process.wait(timeout=5)
        assert process.returncode == 0 and not log.exists()
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
print('OK: GC, unpin and key deletion reject empty, N and Escape without operations.')
