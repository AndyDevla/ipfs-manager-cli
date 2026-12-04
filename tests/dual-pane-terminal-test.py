"""Exercise the dual-pane browser with a fake IPFS API and a PTY only."""
import fcntl
import json
import os
from pathlib import Path
import pty
import re
import select
import subprocess
import struct
import tempfile
import termios
import time

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='dual-pane-', dir='/tmp/opencode') as work:
    local = Path(work) / 'local'
    (local / 'local folder').mkdir(parents=True)
    (local / 'local file.txt').write_text('untouched')
    operations = Path(work) / 'fake-ipfs.log'
    slow_marker = Path(work) / 'slow-listing-done'
    slow_done_marker = Path(work) / 'slow-listing-finished'
    large_listing = Path(work) / 'large-mfs-listing.json'
    entries = [
        {'Name': '..', 'Type': 1, 'Size': 0},
        {'Name': 'mfs folder', 'Type': 1, 'Size': 0},
        {'Name': '..', 'Type': 3, 'Size': 0},
        {'Name': 'mfs file.txt', 'Type': 0, 'Size': 12},
    ]
    entries.extend(
        {'Name': f'bulk-{index:05}.bin', 'Type': 0, 'Size': index + 1}
        for index in range(5000)
    )
    large_listing.write_text(json.dumps({'Entries': entries}, separators=(',', ':')))
    script = Path(work) / 'run.sh'
    script.write_text(r'''
set -euo pipefail
source "$ROOT/lib/mfs-ui.sh"
source "$ROOT/lib/dual-pane-ui.sh"
ipfs_run() {
  printf '%s\n' "$*" >> "$OPERATIONS"
  [[ "$1 $2" == 'files ls' ]] || return 90
  if [[ ! -e "$SLOW_MARKER" ]]; then
    : > "$SLOW_MARKER"
    sleep 1.5
    : > "$SLOW_DONE_MARKER"
  fi
  case "$5" in
    /) cat "$LARGE_LISTING" ;;
    /mfs\ folder) printf '%s' '{"Entries":[{"Name":"..","Type":1,"Size":0},{"Name":"..","Type":0,"Size":12}]}' ;;
    *) return 91 ;;
  esac
}
navegar_dos_pane_terminal
''')
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 24, 100, 0, 0))
    original_termios = termios.tcgetattr(slave)
    process = subprocess.Popen(['bash', str(script)], stdin=slave, stdout=slave,
        stderr=slave, env=dict(os.environ, ROOT=str(root), LOCAL=str(local),
            HOME=str(local), OPERATIONS=str(operations), SLOW_MARKER=str(slow_marker),
            SLOW_DONE_MARKER=str(slow_done_marker),
            LARGE_LISTING=str(large_listing), TMPDIR=str(work), TERM='xterm',
            MFS_DEBUG_TIMING='1'))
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
        raise AssertionError(f'Missing {marker!r}: {bytes(output[start:])[-1800:]!r}')

    def send_delayed(sequence, interval=0.18):
        for byte in sequence:
            os.write(master, bytes([byte]))
            time.sleep(interval)

    def wait_frame_after(start):
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            if re.search(rb'\x1b\[(?:21|23|24);1H', output[start:]):
                return
            if select.select([master], [], [], 0.1)[0]:
                output.extend(os.read(master, 65536))
        raise AssertionError(f'Frame did not finish: {bytes(output[start:])[-1800:]!r}')

    try:
        # Local should render while the first MFS request is deliberately slow.
        # Queued arrows must not echo while the request is in progress.
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline and not slow_marker.exists():
            if select.select([master], [], [], 0.05)[0]:
                output.extend(os.read(master, 65536))
        assert slow_marker.exists(), 'fake MFS query did not start'
        assert not slow_done_marker.exists(), 'loading frame appeared only after MFS returned'
        assert b'Loading Local and MFS...' not in output
        wait_for(b'IPFS Manager - Local + MFS', timeout=1)
        wait_for(b'local\\ folder', timeout=1)
        wait_for(b'Waiting for MFS response...', timeout=1)
        assert not slow_done_marker.exists(), 'Local panel appeared only after MFS returned'
        # Tab must remain responsive while the MFS query is still in flight.
        mfs_tab_start = len(output)
        os.write(master, b'\t')
        wait_for(b'> MFS:', timeout=2, start=mfs_tab_start)
        assert not slow_done_marker.exists(), 'Tab waited for the MFS query to finish'
        local_tab_start = len(output)
        os.write(master, b'\t')
        wait_for(b'> LOCAL:', timeout=2, start=local_tab_start)
        assert not slow_done_marker.exists(), 'Tab back to Local waited for MFS'
        # One delayed arrow during the slow response is queued and applied
        # once the local list is ready.
        send_delayed(b'\x1b[B')
        wait_for(b'Loading MFS: 25/5002')
        wait_for(b'bulk-00000.bin')
        wait_for(b'mfs\\ folder')
        wait_for(b'-  ..')
        assert slow_done_marker.exists(), 'panel rendered before the fake listing completed'
        assert b'LOCAL:' in output and b'MFS:' in output

        # The in-flight Down is applied after the listing is available.
        wait_for(b'\x1b[1;30;46m DIR         -  local\\ folder')
        wait_for(b'Local | Entry 1/2 | 0 marked (0 hidden)')
        home_start = len(output)
        os.write(master, b'\x1b[H')
        wait_for(b'\x1b[1;30;46m DIR', start=home_start)

        # Parent is the first local entry; delayed arrows must still navigate.
        down_start = len(output)
        send_delayed(b'\x1b[B')
        wait_for(b'\x1b[1;30;46m DIR', start=down_start)
        wait_for(b'-  local\\ folder', start=down_start)
        assert process.poll() is None
        down_start = len(output)
        send_delayed(b'\x1b[B')
        wait_for(b'\x1b[1;30;46m FILE', start=down_start)
        up_start = len(output)
        send_delayed(b'\x1b[A')
        wait_for(b'\x1b[1;30;46m DIR', start=up_start)
        wait_for(b'-  local\\ folder', start=up_start)
        assert process.poll() is None
        assert b'^[[A' not in output and b'^[[B' not in output

        # Sort only the focused local panel and keep the same selection.
        sort_start = len(output)
        os.write(master, b'n')
        wait_for(b'[Name asc]', start=sort_start)
        wait_for(b'\x1b[1;30;46m DIR', start=sort_start)
        wait_for(b'-  local\\ folder', start=sort_start)
        wait_frame_after(sort_start)
        sorted_output = bytes(output[sort_start:])
        assert sorted_output.index(b'local\\ file.txt') < sorted_output.index(b'local\\ folder')
        reverse_start = len(output)
        os.write(master, b's')
        wait_for(b'[Name desc]', start=reverse_start)
        wait_for(b'\x1b[1;30;46m DIR', start=reverse_start)
        wait_for(b'-  local\\ folder', start=reverse_start)
        wait_frame_after(reverse_start)

        # Page keys move the selection by the visible page height and clamp
        # at the first/last entry in the active local panel.
        local_page_start = len(output)
        os.write(master, b'\x1b[6~')
        wait_for(b'\x1b[1;30;46m FILE', start=local_page_start)
        wait_for(b'local\\ file.txt', start=local_page_start)
        local_top_start = len(output)
        os.write(master, b'\x1b[5~')
        wait_for(b'\x1b[1;30;46m DIR', start=local_top_start)
        wait_for(b'-  ..', start=local_top_start)
        local_folder_start = len(output)
        os.write(master, b'\x1b[B')
        wait_for(b'\x1b[1;30;46m DIR', start=local_folder_start)
        wait_for(b'-  local\\ folder', start=local_folder_start)

        # Resize to the stacked two-panel layout; neither side should disappear.
        resize_start = len(output)
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack('HHHH', 24, 60, 0, 0))
        wait_for(b'\x1b[2J', start=resize_start)
        wait_for(b'LOCAL:')
        assert b'MFS:' in output and b'mfs\\ folder' in output

        # Sort MFS independently by name. The selected folder stays selected
        # even though the file moves above it.
        mfs_open_start = len(output)
        os.write(master, b'\tn')
        wait_for(b'[Name asc]', start=mfs_open_start)
        wait_frame_after(mfs_open_start)
        home_start = len(output)
        os.write(master, b'\x1b[H')
        wait_for(b'\x1b[1;30;46mFILE', start=home_start)
        wait_for(b'bulk-00000.bin', start=home_start)
        wait_for(b'MFS | Entry 1/5002 | 0 marked (0 hidden)', start=home_start)
        wait_frame_after(home_start)
        # PgUp at the first entry stays put; PgDn advances seven visible rows
        # in the stacked layout, and PgUp returns to the first entry.
        mfs_page_start = len(output)
        os.write(master, b'\x1b[5~\x1b[6;2~')
        wait_for(b'\x1b[1;30;46mFILE', start=mfs_page_start)
        wait_for(b'bulk-00007.bin', start=mfs_page_start)
        mfs_top_start = len(output)
        os.write(master, b'\x1b[5;2~')
        wait_for(b'bulk-00000.bin', start=mfs_top_start)
        wait_frame_after(mfs_top_start)
        end_start = len(output)
        os.write(master, b'\x1b[F')
        wait_for(b'\x1b[1;30;46mDIR', start=end_start)
        wait_for(b'-  mfs\\ folder', start=end_start)
        wait_frame_after(end_start)
        # PgDn at the last entry clamps there, so Enter still opens the folder.
        os.write(master, b'\x1b[6~\r')
        wait_for(b'MFS: /mfs\\ folder', start=mfs_open_start)
        wait_for(b'-  ..', start=mfs_open_start)
        wait_for(b'MFS | Parent | 0 entries | 0 marked (0 hidden)', start=mfs_open_start)
        # Filtering after Enter must restore this folder, not the parent's
        # cached entries. Clearing it must leave .. usable.
        search_start = len(output)
        os.write(master, b'f')
        wait_for(b'Filter MFS (partial', start=search_start)
        os.write(master, b'no-such-child\n')
        wait_for(b'No MFS entries match the filter.', start=search_start)
        clear_start = len(output)
        os.write(master, b'F')
        wait_for(b'Filter MFS (partial', start=clear_start)
        os.write(master, b'\n')
        wait_for(b'MFS filter cleared.', start=clear_start)
        wait_frame_after(clear_start)
        assert b'bulk-00000.bin' not in output[clear_start:], 'restored entries from parent folder'
        # The visible .. entry opens the parent; selection returns to its child.
        parent_start = len(output)
        os.write(master, b'\r')
        wait_for(b'> MFS: /', start=parent_start)
        wait_for(b'\x1b[1;30;46mDIR', start=parent_start)
        wait_for(b'-  mfs\\ folder', start=parent_start)
        wait_frame_after(parent_start)
        reenter_start = len(output)
        os.write(master, b'\r')
        wait_for(b'MFS: /mfs\\ folder', start=reenter_start)
        wait_frame_after(reenter_start)
        local_enter_start = len(output)
        os.write(master, b'\t\r')
        wait_for(b'/local/local\\ folder', start=local_enter_start)
        wait_for(b'Local | Parent | 0 entries | 0 marked (0 hidden)', start=local_enter_start)
        search_start = len(output)
        os.write(master, b'f')
        wait_for(b'Filter Local (partial', start=search_start)
        os.write(master, b'no-such-child\n')
        wait_for(b'No Local entries match the filter.', start=search_start)
        clear_start = len(output)
        os.write(master, b'F')
        wait_for(b'Filter Local (partial', start=clear_start)
        os.write(master, b'\n')
        wait_for(b'Local filter cleared.', start=clear_start)
        wait_frame_after(clear_start)
        assert b'local\\ file.txt' not in output[clear_start:], 'restored Local parent entries'
        # Backspace returns to the parent and restores the directory selection.
        backspace_start = len(output)
        os.write(master, b'\x08')
        wait_for(f'> LOCAL: {local}'.encode(), start=backspace_start)
        wait_for(b'\x1b[1;30;46m DIR', start=backspace_start)
        wait_for(b'-  local\\ folder', start=backspace_start)
        wait_frame_after(backspace_start)
        # A standalone Escape still exits after the ambiguity timeout.
        os.write(master, b'\x1b')
        wait_for(b'[INFO] An MFS folder with 1,000+ entries was listed.')
        wait_for(b'Press Enter to continue...')
        assert process.poll() is None, 'large-folder notice should wait for acknowledgement'
        os.write(master, b'\r')
        process.wait(timeout=5)
        while select.select([master], [], [], 0.1)[0]:
            try:
                output.extend(os.read(master, 65536))
            except OSError:
                break
        assert process.returncode == 0
        assert b'\x1b[?25h' in output
        assert b'Loading Local and MFS...' not in output
        assert b'[INFO] An MFS folder with 1,000+ entries was listed.' in output
        assert re.search(rb'MFS timing: API \d+ms; jq \d+ms; decode \d+ms; render \d+ms', output)
        assert b'^[[A' not in output and b'^[[B' not in output
        assert termios.tcgetattr(slave) == original_termios, 'terminal settings were not restored'
        calls = operations.read_text().splitlines()
        assert calls == [
            'files ls -l --enc=json /',
            'files ls -l --enc=json /mfs folder',
            'files ls -l --enc=json /',
            'files ls -l --enc=json /mfs folder',
        ], calls
        assert (local / 'local file.txt').read_text() == 'untouched'
        assert not any(token in '\n'.join(calls) for token in (' cp ', ' mv ', ' rm ', ' mkdir '))
        assert not list(Path(work).glob('ipfs-manager-dual-*')), 'temporary dual-pane listing leaked'
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
        os.close(slave)

print('OK: both panels navigate independently, display MFS listings and issue only read-only listings.')
