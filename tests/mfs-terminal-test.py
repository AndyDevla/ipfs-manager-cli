"""Prueba de terminal ficticia: no se accede a ningún nodo Kubo."""
import os
from pathlib import Path
import pty
import select
import signal
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[1]

with tempfile.TemporaryDirectory(prefix="mfs-terminal-", dir="/tmp/opencode") as work:
    script = Path(work) / "ui.sh"
    log = Path(work) / "operations"
    script.write_text(r'''
source "$ROOT/lib/mfs-ui.sh"
trap 'exit 130' INT
header() { :; }
pause() { read -r -p 'CONTINUE' answer; }
ask() { read -r -p "$1" "$2"; }
ipfs_run() {
  if [[ "$1 $2" == 'files ls' ]]; then
    if [[ "$5" == /folder ]]; then printf '{"Entries":[]}'
    else printf '{"Entries":[{"Name":"folder","Type":1,"Size":0},{"Name":"file with spaces","Type":0,"Size":12}]}'; fi
  elif [[ "$1 $2" == 'files rm' || "$1 $2" == 'files mv' || "$1 $2" == 'files cp' ]]; then
    printf '%s\n' "$@" >> "$LOG"
  elif [[ "$1 $2" == 'files stat' ]]; then
    printf '%s\n' "$@" >> "$LOG"
    printf 'Hash: TEST-MFS-CID\n'
  else return 1; fi
}
navegar_mfs
''')

    def run(interrupt=False, operation='d', cancel=False):
        master, slave = pty.openpty()
        env = dict(os.environ, ROOT=str(root), LOG=str(log), TERM="xterm", MFS_BROWSER_MODE="")
        process = subprocess.Popen(["bash", str(script)], stdin=slave, stdout=slave,
                                   stderr=slave, env=env, start_new_session=True)
        os.close(slave)
        output = bytearray()

        def wait_for(marker):
            start = len(output)
            deadline = time.monotonic() + 8
            while time.monotonic() < deadline:
                if marker in output[start:]:
                    return
                if select.select([master], [], [], 0.2)[0]:
                    output.extend(os.read(master, 65536))
            raise AssertionError(f"No apareció {marker!r}: {output!r}")

        try:
            wait_for(b'file\\ with\\ spaces')
            if interrupt:
                os.killpg(process.pid, signal.SIGINT)
            else:
                os.write(master, b'\x1b[B' + operation.encode())
                if operation in ('m', 'c'):
                    wait_for(b'Select mfs (dir)')
                    if cancel:
                        os.write(master, b'q')
                    else:
                        os.write(master, b'\n')
                        wait_for(b'Path: /folder')
                        os.write(master, b's')
                        wait_for(b'[y/N]:')
                        os.write(master, b'y\n')
                elif operation == 'i':
                    wait_for(b'Q / Esc back')
                    assert b'TEST-MFS-CID' in output
                    os.write(master, b'q')
                else:
                    wait_for(b'[y/N]:')
                    os.write(master, b'y\n')
                wait_for(b'CONTINUE')
                os.write(master, b'\n')
                wait_for(b'file\\ with\\ spaces')
                os.write(master, b'q')
            wait_for(b'\x1b[?1049l')
            process.wait(timeout=5)
            assert b'\x1b[?25h' in output
            assert process.returncode == (130 if interrupt else 0)
            if operation == 'i':
                assert output.count(b'\x1b[?1049h') == 1
                assert output.count(b'\x1b[?1049l') == 1
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            os.close(master)

    run()
    assert log.read_text().splitlines() == ['files', 'rm', '/file with spaces']
    run(interrupt=True)
    assert log.read_text().splitlines() == ['files', 'rm', '/file with spaces']
    for key, action in [('m', 'mv'), ('c', 'cp')]:
        log.unlink()
        run(operation=key)
        assert log.read_text().splitlines() == ['files', action, '/file with spaces', '/folder/file with spaces']
    log.unlink()
    run(operation='m', cancel=True)
    assert not log.exists()
    run(operation='i')
    assert log.read_text().splitlines() == ['files', 'stat', '/file with spaces']
    print('OK: eliminación, copiar/mover con selector, cancelación y restauración de terminal.')
