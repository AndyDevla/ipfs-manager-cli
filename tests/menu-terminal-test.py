"""Prueba de selección de menús sin ejecutar ninguna acción del gestor."""
import os
from pathlib import Path
import pty
import select
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="menu-test-", dir="/tmp/opencode") as work:
    script = Path(work) / "menu.sh"
    script.write_text('''
source "$ROOT/lib/menu.sh"
ui_menu_select 'Menu Test' 1 'Context Test' 1 One 2 Two '!6' Uninstall 10 Import 0 Back || exit 1
printf '\\nRESULT=%s\\n' "$MENU_SELECTED"
''')
    for keys, expected, no_color in [(b'\x1b[B\n', '2', False), (b'\x1b[A\n', '0', False),
                           (b'\x1b', '0', False), (b'6', '6', False), (b'\n', '1', False), (b'10', '10', False),
                           (b'1', '1', False), (b'1\x1b', '0', False), (b'\n', '1', True),
                           (b'\x1b[B\x1b[B\n', '6', False)]:
        master, slave = pty.openpty()
        process = subprocess.Popen(['bash', str(script)], stdin=slave, stdout=slave,
                                   stderr=slave, env=dict(os.environ, ROOT=str(root),
                                                         TERM='xterm', MENU_MODE='', NO_COLOR='1' if no_color else ''))
        os.close(slave)
        output = bytearray()
        sent = False
        deadline = time.monotonic() + 5
        try:
            while time.monotonic() < deadline:
                if select.select([master], [], [], 0.1)[0]:
                    try:
                        output.extend(os.read(master, 65536))
                    except OSError:
                        break
                if not sent and b'Esc back/exit' in output:
                    os.write(master, keys)
                    sent = True
                if f'RESULT={expected}'.encode() in output:
                    break
            process.wait(timeout=2)
            assert process.returncode == 0 and f'RESULT={expected}'.encode() in output, output
            assert b'[!]' in output and b'<-' in output
            assert (b'\x1b[1;37;44m' in output) == (not no_color)
            assert (b'\x1b[1;31m' in output) == (not no_color)
            assert b'\x1b[1;37;41m' not in output, 'Sensitive rows use the normal selection color'
            if not no_color:
                assert b'\x1b[1;31m[!]\x1b[0m' in output
                assert b'\x1b[1;31mUninstall' not in output
                if keys == b'\x1b[B\x1b[B\n':
                    assert b'\x1b[1;31m[!]\x1b[0m\x1b[1;30;46m Uninstall' in output
            assert output.count(b'\x1b[?1049h') == 1
            assert output.count(b'\x1b[?1049l') == 1
            assert b'\x1b[3J' not in output, 'No se debe borrar el historial'
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            os.close(master)
print('OK: flechas, Enter, Escape y acceso numérico en terminal.')
