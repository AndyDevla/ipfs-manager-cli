"""Exercise the real service menu with a completely simulated backend."""
import fcntl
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
with tempfile.TemporaryDirectory(prefix="services-menu-", dir="/tmp/opencode") as work:
    work = Path(work)
    script = work / "fixture.sh"
    script.write_text(r'''
source "$ROOT/status/services.sh"
SERVICE_STATE_DIR="$WORK/private"
CADDYFILE="$WORK/Caddyfile"
service_detect_mode() { SERVICE_MODE="$MODE"; printf 'refresh\n' >> "$WORK/queries"; }
service_query_state() { cat "$WORK/$1"; }
service_unit() { printf '%s.service\n' "$1"; }
service_caddy_config_path() { printf '%s\n' "$CADDYFILE"; }
service_caddy_stable() { [[ "$(cat "$WORK/caddy")" == Running ]]; }
service_unit_present() { return 0; }
service_systemctl() {
  printf '%s %s\n' "$@" >> "$WORK/actions"
  if [[ -f "$WORK/fail" ]]; then
    printf 'backend failure stdout\n'
    printf 'backend failure stderr\n' >&2
    return 9
  fi
  case "$1" in
    start|restart) printf Running > "$WORK/$2" ;;
    stop) printf Stopped > "$WORK/$2" ;;
  esac
}
# Fail closed if a regression enters the real limited backend.
service_limited_start() { printf UNEXPECTED >> "$WORK/actions"; return 1; }
service_limited_stop() { printf UNEXPECTED >> "$WORK/actions"; return 1; }
systemctl() { printf UNEXPECTED >> "$WORK/actions"; return 1; }
sudo() { printf UNEXPECTED >> "$WORK/actions"; return 1; }
kill() { printf UNEXPECTED >> "$WORK/actions"; return 1; }
service_menu
printf '\nMENU_EXIT\n'
''')
    for mode, no_color in (("systemd", "1"), ("limited", "1"), ("systemd", "")):
        (work / "ipfs").write_text("Running")
        (work / "caddy").write_text("Stopped")
        (work / "actions").write_text("")
        (work / "queries").write_text("")
        (work / "Caddyfile").write_text(
            "reverse_proxy localhost:8080\nreverse_proxy localhost:5001\n")
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 28, 100, 0, 0))
        initial = termios.tcgetattr(slave)
        process = subprocess.Popen(
            ["bash", str(script)], stdin=slave, stdout=slave, stderr=slave,
            env=dict(os.environ, ROOT=str(root), WORK=str(work), MODE=mode,
                     TERM="xterm", MENU_MODE="", NO_COLOR=no_color))
        output = bytearray()

        def wait_for(marker, start=0):
            deadline = time.monotonic() + 6
            while marker not in output[start:]:
                assert time.monotonic() < deadline, (marker, bytes(output[start:])[-2000:])
                if select.select([master], [], [], 0.1)[0]:
                    try:
                        output.extend(os.read(master, 65536))
                    except OSError:
                        raise AssertionError(bytes(output))

        def send(keys):
            start = len(output)
            os.write(master, keys)
            return start

        def result_back(start, message):
            wait_for(message, start)
            wait_for(b'Q / Esc back', start)
            start = send(b'q')
            wait_for(b'Esc back/exit', start)

        try:
            wait_for(b'Esc back/exit')
            plain = re.sub(rb'\x1b\[[0-9;?]*[A-Za-z]', b'', output)
            assert b'Proxy (configured): Gateway + RPC' in plain
            assert (b'\x1b[1;32mRunning' in output) == (not no_color)
            assert (b'\x1b[1;33mStopped' in output) == (not no_color)
            assert b'Stop Kubo' in output and b'Start Caddy' in output
            assert b'>   0)' in output  # Back is the initial selection.
            # No polling while idle.
            before = (work / "queries").read_text()
            select.select([master], [], [], 0.25)
            assert (work / "queries").read_text() == before
            # Uppercase refresh works and executes no action.
            start = send(b'R')
            wait_for(b'Esc back/exit', start)
            assert len((work / "queries").read_text()) > len(before)
            assert (work / "actions").read_text() == ""
            (work / "Caddyfile").write_text("custom configuration\n")
            start = send(b'R')
            wait_for(b'Disabled', start)
            wait_for(b'Esc back/exit', start)
            assert b'Custom' not in output[start:]
            # Restart stopped Caddy does not start it or ask to do so.
            start = send(b'4')
            result_back(start, b'Use Start if it is stopped')
            assert (work / "actions").read_text() == ""
            # Arrow navigation: Back -> up Refresh -> up combined Start.
            if mode == "limited":
                start = send(b'\x1b[A\x1b[A\n')
                result_back(start, b'require systemd startup management')
                assert (work / "actions").read_text() == ""
            else:
                # Confirmed restart uses systemd's restart operation.
                before_actions = (work / "actions").read_text()
                before_queries = (work / "queries").read_text()
                start = send(b'3')
                wait_for(b'Confirm Restart Kubo', start)
                wait_for(b'[ No ]', start)
                assert b'\x1b[?1049l' not in output[start:]
                assert b'\x1b[?1049h' not in output[start:]
                assert (work / "actions").read_text() == before_actions
                assert (work / "queries").read_text() == before_queries
                # Resize while the confirmation is pending: retain No and
                # keep service/proxy context in the same alternate screen.
                resize_start = len(output)
                fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 22, 75, 0, 0))
                wait_for(b'Proxy (configured):', resize_start)
                wait_for(b'[ No ]', resize_start)
                wait_for(b'Esc Cancel', resize_start)
                assert b'\x1b[?1049l' not in output[start:]
                assert (work / "queries").read_text() == before_queries
                # Default Enter cancels; it must not leave this menu.
                start = send(b'\n')
                wait_for(b'Esc back/exit', start)
                assert b'\x1b[?1049l' not in output[start:]
                assert (work / "actions").read_text() == before_actions
                fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 28, 100, 0, 0))
                start = send(b'3')
                wait_for(b'Confirm Restart Kubo', start)
                wait_for(b'Esc Cancel', start)
                start = send(b'\x1b[C\n')
                wait_for(b'Esc back/exit', start)
                assert b'Local Service Action' not in output[start:]
                assert b'restart completed' not in output[start:]
                assert (work / "actions").read_text() == "restart ipfs\n"
                # Stop cancelled by a blank answer must not execute.
                start = send(b'1')
                wait_for(b'Confirm Stop Kubo', start)
                # Moving to Yes and back to No must also cancel.
                start = send(b'\x1b[C\x1b[D\n')
                wait_for(b'Esc back/exit', start)
                assert (work / "actions").read_text() == "restart ipfs\n"
                start = send(b'2')
                wait_for(b'Esc back/exit', start)
                assert b'Local Service Action' not in output[start:]
                assert b'start completed' not in output[start:]
                assert (work / "actions").read_text().endswith("start caddy\n")
                assert (work / "caddy").read_text() == "Running"
                (work / "fail").touch()
                start = send(b'3')
                wait_for(b'Confirm Restart Kubo', start)
                start = send(b'\x1b[C\n')
                wait_for(b'backend failure stdout', start)
                wait_for(b'backend failure stderr', start)
                wait_for(b'[ERROR]', start)
                result_back(start, b'Could not restart')
                (work / "fail").unlink()
                # Combined actions use the same inline guard; Escape never
                # exits the menu or runs a pending action.
                before_actions = (work / "actions").read_text()
                start = send(b'5')
                wait_for(b'Confirm Stop of BOTH services', start)
                wait_for(b'Esc Cancel', start)
                assert b'\x1b[?1049l' not in output[start:]
                start = send(b'\x1b')
                wait_for(b'Esc back/exit', start)
                assert b'\x1b[?1049l' not in output[start:]
                assert (work / "actions").read_text() == before_actions
                start = send(b'5')
                wait_for(b'Confirm Stop of BOTH services', start)
                start = send(b'\x1b[C\n')
                wait_for(b'Esc back/exit', start)
                assert (work / "ipfs").read_text() == "Stopped"
                assert (work / "caddy").read_text() == "Stopped"
                assert (work / "actions").read_text().endswith(
                    "stop ipfs\ndisable ipfs\nstop caddy\ndisable caddy\n")
            start = send(b'\x1b')
            wait_for(b'MENU_EXIT', start)
            process.wait(timeout=3)
            assert process.returncode == 0
            assert termios.tcgetattr(slave) == initial
            assert output.count(b'\x1b[?1049h') == output.count(b'\x1b[?1049l')
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            os.close(master)
            os.close(slave)
    # Non-interactive/numeric terminals keep a plain inline Y/N fallback.
    for keys, expected in (("1\n\n0\n", ""), ("1\ny\n0\n", "stop ipfs\n"),
                           ("5\nn\n0\n", ""), ("1\n", "")):
        (work / "ipfs").write_text("Running")
        (work / "caddy").write_text("Stopped")
        (work / "actions").write_text("")
        result = subprocess.run(
            ["bash", str(script)], input=keys, text=True, capture_output=True,
            env=dict(os.environ, ROOT=str(root), WORK=str(work), MODE="systemd",
                     TERM="dumb", MENU_MODE="numeric", NO_COLOR="1"), timeout=5)
        assert result.returncode == 0, result
        assert (work / "actions").read_text() == expected
        assert "Confirm " in result.stdout and "Invalid option" not in result.stdout
        assert "\x1b[?1049" not in result.stdout
print("OK: service menu arrows/shortcuts/refresh, proxy, confirmations, restart guards, limited mode and terminal restoration; no real service operations.")
