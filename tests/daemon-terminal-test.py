"""Cloud Shell-like daemon configuration with a simulated local backend."""
import os
from pathlib import Path
import pty
import select
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="daemon-terminal-", dir="/tmp/opencode") as work:
    work = Path(work)
    (work / "bin").mkdir()
    (work / "repo").mkdir()
    (work / "repo/config").write_text("{}")
    (work / "repo/api").write_text("/ip4/127.0.0.1/tcp/5001\n")
    (work / "bin/ipfs").write_text("#!/bin/bash\nexit 90\n")
    (work / "bin/ipfs").chmod(0o700)
    script = work / "fixture.sh"
    script.write_text(r'''
source "$ROOT/node/daemon.sh"
IPFS_PATH="$WORK/repo"
service_context_init() { ACTUAL_USER="$(id -un)"; SERVICE_STATE_DIR="$WORK/private"; }
service_detect_mode() { SERVICE_MODE=limited; }
service_query_state() { cat "$WORK/current"; }
service_control() {
  printf '%s %s GC=%s\n' "$1" "$2" "$SERVICE_IPFS_GC" >> "$WORK/actions"
  if [[ "$FAIL" == 1 ]]; then SERVICE_MESSAGE='simulated startup error'; return 1; fi
  printf Running > "$WORK/current"
}
daemon_as_user() {
  if [[ "$1" == test ]]; then "$@"
  elif [[ "$1" == timeout ]]; then printf fake-id
  else return 91; fi
}
systemctl() { printf UNEXPECTED >> "$WORK/actions"; return 92; }
sudo() { printf UNEXPECTED >> "$WORK/actions"; return 93; }
daemon_main
printf '\nEXIT_STATUS=%s\n' "$?"
''')
    for fail in ("0", "1"):
        (work / "current").write_text("Stopped")
        (work / "actions").write_text("")
        master, slave = pty.openpty()
        process = subprocess.Popen(
            ["bash", str(script)], stdin=slave, stdout=slave, stderr=slave,
            env=dict(os.environ, ROOT=str(root), WORK=str(work), FAIL=fail,
                     NO_COLOR="1", TERM="xterm",
                     PATH=str(work / "bin") + ":" + os.environ["PATH"]))
        os.close(slave)
        output = bytearray()

        def wait_for(marker):
            deadline = time.monotonic() + 6
            while marker not in output:
                assert time.monotonic() < deadline, (marker, bytes(output))
                if select.select([master], [], [], 0.1)[0]:
                    try:
                        output.extend(os.read(master, 65536))
                    except OSError:
                        raise AssertionError(bytes(output))

        try:
            wait_for(b'Enable Garbage Collector? [y/N]:')
            os.write(master, b'n\n')
            wait_for(b'Apply these changes to the system? [y/N]:')
            assert b'automatically at boot?' not in output
            assert b'Configuration Successful!' not in output
            os.write(master, b'y\n')
            wait_for(b'EXIT_STATUS=' + (b'0' if fail == "0" else b'1'))
            process.wait(timeout=3)
            assert (b'Configuration Successful!' in output) == (fail == "0")
            assert b'chown' not in output and b'System has not been booted' not in output
            assert (work / "actions").read_text() == "start ipfs GC=disabled\n"
            if fail == "1":
                assert b'simulated startup error' in output
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            os.close(master)
print("OK: no-systemd daemon prompts, no GC/autostart, verified success and failure without false permissions advice; simulated services only.")
