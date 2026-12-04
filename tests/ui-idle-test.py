"""Verifica que menús y MFS no parpadeen en reposo ni borren al seleccionar."""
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
scripts = {
    'menu': '''
source "$ROOT/lib/menu.sh"
ui_menu_select 'Idle Menu' 1 Context 1 One 2 Two 0 Back
''',
    'mfs': '''
source "$ROOT/lib/mfs-ui.sh"
pause() { :; }
ipfs_run() { printf '{"Entries":[{"Name":"one","Type":0,"Size":1},{"Name":"two","Type":0,"Size":2}]}'; }
navegar_mfs
''',
}
with tempfile.TemporaryDirectory(prefix='ui-idle-', dir='/tmp/opencode') as work:
    for name, script in scripts.items():
        path = Path(work) / (name + '.sh')
        path.write_text(script)
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 24, 80, 0, 0))
        process = subprocess.Popen(['bash', str(path)], stdin=slave, stdout=slave,
            stderr=slave, env=dict(os.environ, ROOT=str(root), TERM='xterm',
                                  MENU_MODE='', MFS_BROWSER_MODE=''))
        os.close(slave)

        def collect_until(marker, timeout=4):
            output = bytearray()
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                if select.select([master], [], [], 0.1)[0]:
                    output.extend(os.read(master, 65536))
                if marker in output:
                    # Consumir la cola del mismo redibujado antes de comprobar reposo.
                    while select.select([master], [], [], 0.2)[0]:
                        output.extend(os.read(master, 65536))
                    return output
            raise AssertionError((name, marker, output))

        try:
            collect_until(b'Esc back/exit' if name == 'menu' else b'L reload')
            assert not select.select([master], [], [], 1.5)[0], f'{name}: repintado en reposo'
            os.write(master, b'\x1b[B')
            changed = collect_until(b'Two' if name == 'menu' else b'two')
            assert b'\x1b[2J' not in changed, f'{name}: borrado al seleccionar'
            assert b'Idle Menu' not in changed and b'IPFS Manager' not in changed
            fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack('HHHH', 24, 90, 0, 0))
            collect_until(b'\x1b[2J')
            os.write(master, b'\x1b' if name == 'menu' else b'q')
            process.wait(timeout=4)
            assert process.returncode == 0
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            os.close(master)
print('OK: menús y MFS estables en reposo, actualización parcial y resize funcional.')
