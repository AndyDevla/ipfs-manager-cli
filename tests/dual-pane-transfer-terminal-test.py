"""Exercise dual-pane copy/move interactions using only a fake IPFS API."""
import fcntl
import json
import os
from pathlib import Path
import pty
import re
import select
import struct
import subprocess
import tempfile
import termios
import time

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='dual-transfer-', dir='/tmp/opencode') as work:
    local = Path(work) / 'local'
    local.mkdir()
    (local / 'copy.txt').write_text('copy source')
    (local / 'move.txt').write_text('move source')
    operations = Path(work) / 'fake-ipfs.log'
    add_progress_seen = Path(work) / 'add-progress-seen'
    get_progress_seen = Path(work) / 'get-progress-seen'
    get_resumed_seen = Path(work) / 'get-resumed-seen'
    removal_seen = Path(work) / 'removal-seen'
    listing = Path(work) / 'mfs-listing.json'
    listing.write_text(json.dumps({'Entries': [
        {'Name': 'mfs-file.txt', 'Type': 0, 'Size': 12},
        {'Name': 'mfs-dir', 'Type': 1, 'Size': 0},
    ]}, separators=(',', ':')))
    script = Path(work) / 'run.sh'
    script.write_text(r'''
set -euo pipefail
source "$ROOT/lib/mfs-ui.sh"
source "$ROOT/lib/dual-pane-ui.sh"
# Advance the presentation clock faster in this test, not the transfer itself.
download_progress_clock() { printf -v "$1" '%s' "$((SECONDS * 30))"; }
await_progress_seen() {
  local marker="$1" tries
  # Keep the simulated transfer in flight until its intermediate progress
  # was observed. A short fixed sleep is unreliable under CI/CPU load.
  for ((tries=0; tries<500; tries++)); do
    [[ ! -f "$marker" ]] || return 0
    sleep 0.02
  done
  return 98
}
ipfs_run() {
  printf '%q ' "$@" >> "$OPERATIONS"
  printf '\n' >> "$OPERATIONS"
  case "$1 $2" in
    'files ls') cat "$MFS_LISTING" ;;
    add\ *)
      printf ' 36.36%% 4 B / 11 B\r' >&2
      sleep 0.15
      printf ' 72.72%% 8 B / 11 B\r' >&2
      await_progress_seen "$ADD_PROGRESS_SEEN" || return $?
      printf 'bafyLocalCID\n'
      ;;
    'files cp') ;;
    'files stat')
      [[ "${@: -1}" == /mfs-dir ]] && printf 'bafyDirCID' || printf 'bafyFileCID'
      ;;
    get\ *)
      local cid="$2" output='' arg
      shift 2
      while (( $# )); do
        arg="$1"; shift
        if [[ "$arg" == -o && $# -gt 0 ]]; then output="$1"; shift; fi
      done
      [[ -n "$output" ]] || return 1
      if [[ "$cid" == bafyDirCID ]]; then
        mkdir -p -- "$output"
        printf 'directory content' > "$output/child.txt"
      else
        # Match real Kubo: payload is a numeric temporary until get finishes.
        local temporary="$(dirname -- "$output")/138139286"
        printf 'file ' > "$temporary"
        await_progress_seen "$GET_PROGRESS_SEEN" || return $?
        printf 'con' >> "$temporary"
        await_progress_seen "$GET_RESUMED_SEEN" || return $?
        printf 'tent' >> "$temporary"
        mv -- "$temporary" "$output"
      fi
      ;;
    'files rm') await_progress_seen "$REMOVAL_SEEN" ;;
    *) return 90 ;;
  esac
}
navegar_dos_pane_terminal "$HOME" /
''')
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 24, 100, 0, 0))
    original_termios = termios.tcgetattr(slave)
    process = subprocess.Popen(['bash', str(script)], stdin=slave, stdout=slave,
        stderr=slave, env=dict(os.environ, ROOT=str(root), HOME=str(local),
        OPERATIONS=str(operations), MFS_LISTING=str(listing),
        ADD_PROGRESS_SEEN=str(add_progress_seen), GET_PROGRESS_SEEN=str(get_progress_seen),
        GET_RESUMED_SEEN=str(get_resumed_seen),
        REMOVAL_SEEN=str(removal_seen),
        TERM='xterm'))
    output = bytearray()

    def wait_for(marker, timeout=6, start=0):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if marker in output[start:]:
                return
            if select.select([master], [], [], 0.1)[0]:
                try:
                    output.extend(os.read(master, 65536))
                except OSError:
                    break
        raise AssertionError(f'Missing {marker!r}: {bytes(output[start:])[-1200:]!r}')

    def wait_for_match(pattern, timeout=6, start=0):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if re.search(pattern, output[start:]):
                return
            if select.select([master], [], [], 0.1)[0]:
                output.extend(os.read(master, 65536))
        raise AssertionError(f'Missing pattern {pattern!r}: {bytes(output[start:])[-1200:]!r}')

    def move_answer():
        wait_for(b'Move the selected')
        os.write(master, b'y\n')

    def send_delayed(sequence, interval=0.08):
        for byte in sequence:
            os.write(master, bytes([byte]))
            time.sleep(interval)

    try:
        wait_for(b'copy.txt')
        initial_mfs_start = len(output)
        wait_for(b'mfs-file.txt')
        wait_for(b'\x1b[24;1H\x1b[90mLocal | Parent |', start=initial_mfs_start)

        # Search filters the active panel's already-loaded names, without
        # asking Kubo for another MFS listing.
        listings_before_search = operations.read_text().count('files ls')
        search_start = len(output)
        os.write(master, b'f')
        wait_for(b'Filter Local (partial, case-insensitive', start=search_start)
        os.write(master, b'CoPy\n')
        wait_for(b'Local filter: CoPy (1 matches).', start=search_start)
        wait_for(b'> LOCAL [F]:', start=search_start)
        assert operations.read_text().count('files ls') == listings_before_search
        os.write(master, b'n')
        wait_for(b'[Name asc]', start=search_start)
        wait_for(b'Filter: CoPy (1 matches)', start=search_start)
        assert operations.read_text().count('files ls') == listings_before_search
        os.write(master, b'\x1b')
        wait_for(b'Local filter cleared.', start=search_start)

        # Copy Local -> MFS without replacing the local original.
        home_start = len(output)
        os.write(master, b'\x1b[H')
        wait_for_match(rb'\x1b\[1;30;46m\s*DIR', start=home_start)
        local_select_start = len(output)
        send_delayed(b'\x1b[B')
        wait_for_match(rb'\x1b\[1;30;46m\s*FILE', start=local_select_start)
        os.write(master, b'c')
        wait_for(b'COPY 72%')
        add_progress_seen.touch()
        wait_for(b'Copied copy.txt from Local to MFS.')
        wait_for(b'COPY 100%')
        assert process.poll() is None, 'completed percentage should remain while the pane awaits input'
        assert (local / 'copy.txt').read_text() == 'copy source'
        assert 'files cp /ipfs/bafyLocalCID /copy.txt' in operations.read_text()

        # Move Local -> MFS asks for confirmation and removes the source only
        # after Kubo accepted the new MFS reference.
        local_select_start = len(output)
        send_delayed(b'\x1b[B')
        wait_for_match(rb'\x1b\[1;30;46m\s*FILE', start=local_select_start)
        os.write(master, b'm')
        move_answer()
        wait_for(b'Moved move.txt from Local to MFS.')
        assert not (local / 'move.txt').exists()

        # Declining a move must leave the selected source untouched and must
        # not start a second transfer.
        os.write(master, b'\x1b[H\x1b[Bm')
        wait_for(b'Move the selected')
        calls_before_cancel = operations.read_text().count('files cp')
        os.write(master, b'n\n')
        wait_for(b'Move cancelled.')
        assert (local / 'copy.txt').exists()
        assert operations.read_text().count('files cp') == calls_before_cancel

        # Copy and move MFS entries back to the Local panel.
        os.write(master, b'\t')
        wait_for(b'> MFS:')
        mfs_search_start = len(output)
        listings_before_search = operations.read_text().count('files ls')
        os.write(master, b'F')
        wait_for(b'Filter MFS (partial, case-insensitive', start=mfs_search_start)
        os.write(master, b'FILE\n')
        wait_for(b'MFS filter: FILE (1 matches).', start=mfs_search_start)
        wait_for(b'> MFS [F]:', start=mfs_search_start)
        assert operations.read_text().count('files ls') == listings_before_search
        os.write(master, b'\x1b')
        wait_for(b'MFS filter cleared.', start=mfs_search_start)
        os.write(master, b'c')
        wait_for(b'COPY 41%')
        wait_for(b'COPY 41% (5 B/12 B)')
        wait_for(b'No advance:')
        assert not (local / 'mfs-file.txt').exists(), 'partial payload must not appear as final destination'
        get_progress_seen.touch()
        wait_for(b'COPY 66% (8 B/12 B)')
        get_resumed_seen.touch()
        wait_for(b'Copied mfs-file.txt from MFS to Local.')
        assert (local / 'mfs-file.txt').read_text() == 'file content'
        os.write(master, b'\x1b[B')
        os.write(master, b'm')
        move_answer()
        wait_for(b'Removing source...')
        removal_seen.touch()
        wait_for(b'Moved mfs-dir from MFS to Local.')
        assert (local / 'mfs-dir/child.txt').read_text() == 'directory content'

        # D deletes one entry only after an explicit confirmation on either panel.
        os.write(master, b'\x1b[H')
        os.write(master, b'd')
        wait_for(b'Remove MFS file')
        wait_for(b'no immediate space release or GC')
        os.write(master, b'y\n')
        wait_for(b'Removed mfs-file.txt from MFS')
        os.write(master, b'\x1b[B')
        os.write(master, b'd')
        wait_for(b'Recursively remove MFS folder')
        wait_for(b'no immediate space release or GC')
        os.write(master, b'y\n')
        wait_for(b'Removed mfs-dir from MFS')

        os.write(master, b'\t')
        wait_for(b'> LOCAL:')
        os.write(master, b'\x1b[H\x1b[B')
        os.write(master, b'd')
        wait_for(b'Delete Local file')
        os.write(master, b'n\n')
        wait_for(b'Deletion cancelled.')
        assert (local / 'copy.txt').exists()
        os.write(master, b'd')
        wait_for(b'Delete Local file')
        os.write(master, b'y\n')
        wait_for(b'Deleted copy.txt from Local.')
        assert not (local / 'copy.txt').exists()

        recursive_dir = local / 'recursive-delete'
        (recursive_dir / 'nested').mkdir(parents=True)
        (recursive_dir / 'nested' / 'child.txt').write_text('temporary')
        os.write(master, b'r')
        wait_for(b'recursive-delete')
        os.write(master, b'\x1b[H\x1b[B\x1b[B\x1b[B')
        os.write(master, b'd')
        wait_for(b'Recursively delete Local folder')
        os.write(master, b'n\n')
        wait_for(b'Deletion cancelled.')
        assert (recursive_dir / 'nested' / 'child.txt').exists()
        os.write(master, b'd')
        wait_for(b'Recursively delete Local folder')
        os.write(master, b'y\n')
        wait_for(b'Deleted recursive-delete from Local.')
        assert not recursive_dir.exists()

        calls = operations.read_text()
        assert 'add --quieter --pin=false --progress -- ' in calls
        assert 'get bafyFileCID -o ' in calls and '--progress=false' in calls
        assert 'files stat' in calls and '/mfs-file.txt' in calls
        assert 'files stat' in calls and '/mfs-dir' in calls
        assert 'files rm -r /mfs-dir' in calls
        assert 'files rm /mfs-file.txt' in calls
        os.write(master, b'\x1b')
        wait_for(b'\x1b[?1049l')
        process.wait(timeout=5)
        assert process.returncode == 0
        assert termios.tcgetattr(slave) == original_termios
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
        os.close(slave)

print('OK: dual-pane search, copy/move, confirmations and both directions use fake IPFS only.')
