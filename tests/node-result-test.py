"""La identidad queda visible hasta Q/Escape y el comando se ejecuta una vez."""
import os
from pathlib import Path
import pty
import select
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='node-result-', dir='/tmp/opencode') as work:
    binary = Path(work) / 'ipfs'
    log = Path(work) / 'calls'
    binary.write_text('''#!/bin/bash
printf '%s\\n' "$*" >> "$MOCK_LOG"
printf '{"ID":"TEST-NODE-ID","Addresses":[]}\\n'
''')
    binary.chmod(0o700)
    master, slave = pty.openpty()
    process = subprocess.Popen(['bash', str(root / 'cli/ipfs-cli.sh')], stdin=slave,
        stdout=slave, stderr=slave, env=dict(os.environ, TERM='xterm', MENU_MODE='',
        MOCK_LOG=str(log), PATH=work + ':' + os.environ['PATH'], API='', AUTH='', IPFS_USER=''))
    os.close(slave)

    def wait_for(marker):
        output = bytearray()
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            if select.select([master], [], [], 0.1)[0]:
                output.extend(os.read(master, 65536))
            if marker in output:
                while select.select([master], [], [], 0.2)[0]:
                    output.extend(os.read(master, 65536))
                return output
        raise AssertionError((marker, output))

    try:
        wait_for(b'IPFS Manager')
        os.write(master, b'3')
        wait_for(b'Node and Network')
        os.write(master, b'1')
        wait_for(b'Node Information')
        os.write(master, b'\n')
        output = wait_for(b'Q / Esc back')
        assert b'TEST-NODE-ID' in output
        assert not select.select([master], [], [], 1.5)[0], 'Resultado repintado o cerrado automáticamente'
        os.write(master, b'q')
        wait_for(b'Node Information')
        for key in (b'2', b'3', b'4', b'5'):
            os.write(master, key)
            view = wait_for(b'Q / Esc back')
            assert b'TEST-NODE-ID' in view
            os.write(master, b'q')
            wait_for(b'Node Information')
        os.write(master, b'\x1b')
        wait_for(b'Node and Network')
        os.write(master, b'\x1b')
        wait_for(b'IPFS Manager')
        os.write(master, b'\x1b')
        process.wait(timeout=4)
        assert process.returncode == 0
        assert log.read_text().splitlines() == ['id', 'version',
            'stats bitswap -v --human', 'diag sys', 'diag cmds']
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
print('OK: finite node queries stay visible and each command runs exactly once.')
