"""Recorrer todos los submenús y cancelar, sin llamar al nodo real."""
import os
from pathlib import Path
import pty
import select
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="cli-menus-", dir="/tmp/opencode") as work:
    binary = Path(work) / 'ipfs'
    log = Path(work) / 'calls'
    binary.write_text('#!/bin/bash\nprintf "%s\\n" "$*" >> "$MOCK_LOG"\nexit 99\n')
    binary.chmod(0o700)
    master, slave = pty.openpty()
    process = subprocess.Popen(['bash', str(root / 'cli/ipfs-cli.sh')], stdin=slave,
        stdout=slave, stderr=slave, env=dict(os.environ, TERM='xterm', MENU_MODE='',
        MOCK_LOG=str(log), PATH=work + ':' + os.environ['PATH']))
    os.close(slave)

    def wait_for(text, footer=b'Esc back/exit'):
        marker = text.encode()
        output = bytearray()
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            if select.select([master], [], [], 0.1)[0]:
                output.extend(os.read(master, 65536))
            assert 'IPFS Node Manager'.encode() not in output, 'Encabezado antiguo visible'
            assert '╔'.encode() not in output, 'Interfaz antigua visible'
            if marker in output and footer in output:
                return
        raise AssertionError((text, output))

    def wait_for_browser():
        output = bytearray()
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            if select.select([master], [], [], 0.1)[0]:
                output.extend(os.read(master, 65536))
            if b'IPFS Manager - Local + MFS' in output and b'MFS [!]:' in output:
                return
        raise AssertionError(('dual-pane browser', output))

    try:
        wait_for('IPFS Manager')
        os.write(master, b'1')
        wait_for_browser()
        os.write(master, b'q')
        wait_for('IPFS Manager')
        os.write(master, b'2')
        wait_for('Content Management')
        for key, title in [('1', 'Files / CID'), ('2', 'MFS - Mutable File System'),
                           ('3', 'Pins'), ('4', 'IPNS / Keys')]:
            os.write(master, key.encode())
            wait_for(title)
            if title == 'MFS - Mutable File System':
                os.write(master, b'3')
                wait_for('Add to MFS')
                os.write(master, b'\x1b')
                wait_for(title)
            os.write(master, b'\x1b')
            wait_for('Content Management')
        os.write(master, b'\x1b')
        wait_for('IPFS Manager')
        os.write(master, b'3')
        wait_for('Node and Network')
        for key, title in [('1', 'Node Information'), ('2', 'Network / Swarm')]:
            os.write(master, key.encode())
            wait_for(title)
            os.write(master, b'\x1b')
            wait_for('Node and Network')
        os.write(master, b'\x1b')
        wait_for('IPFS Manager')
        os.write(master, b'4')
        wait_for('Repository')
        os.write(master, b'\x1b')
        wait_for('IPFS Manager')
        os.write(master, b'5')
        wait_for('System Setup')
        os.write(master, b'4')
        wait_for('Gateway and RPC Setup')
        os.write(master, b'\x1b')
        wait_for('System Setup')
        os.write(master, b'5')
        wait_for('Uninstall')
        os.write(master, b'\x1b')
        wait_for('System Setup')
        os.write(master, b'\x1b')
        wait_for('IPFS Manager')
        os.write(master, b'6')
        wait_for('Advanced Tools')
        for cancel in (b'\x1b', b'0\n'):
            os.write(master, b'1')
            wait_for('Custom IPFS Command', b'ipfs >')
            os.write(master, cancel)
            wait_for('Advanced Tools')
        os.write(master, b'\x1b')
        wait_for('IPFS Manager')
        os.write(master, b'\x1b')
        process.wait(timeout=5)
        assert process.returncode == 0
        calls = log.read_text().splitlines() if log.exists() else []
        assert calls == ['files ls -l --enc=json /'], calls
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
print('OK: new hierarchy, standalone CLI, direct explorer, nested Back/Escape and no accidental IPFS operations.')
