"""Stale records/external Kubo compatibility using only temporary dummy processes."""
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[1]
compiler = shutil.which("cc")
if not compiler:
    print("SKIP: external-process compatibility test requires cc.")
else:
    with tempfile.TemporaryDirectory(prefix="service-adoption-", dir="/tmp/opencode") as directory:
        work = Path(directory)
        (work / "repo").mkdir()
        (work / "other-repo").mkdir()
        (work / "state").mkdir(mode=0o700)
        source = work / "dummy.c"
        source.write_text(r'''
#include <unistd.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
static volatile sig_atomic_t stopped;
static void term(int s) { (void)s; write(1, "TERM\n", 5); stopped=1; }
int main(void) {
  signal(SIGTERM, term);
  write(1, "READY\n", 6);
  const char *mode=getenv("FAKE_MODE");
  for (;;) {
    if (stopped && (!mode || strcmp(mode, "ignore") != 0)) break;
    usleep(10000);
  }
  if (mode && strcmp(mode, "slow") == 0) sleep(6);
  return 0;
}
''')
        subprocess.run([compiler, str(source), "-o", str(work / "ipfs")], check=True)
        (work / "other-bin").mkdir()
        shutil.copy2(work / "ipfs", work / "other-bin/ipfs")
        script = r'''
set -euo pipefail
source "$ROOT/lib/service-control.sh"
SERVICE_MODE=limited
SERVICE_STATE_DIR="$WORK/state"
IPFS_PATH="$WORK/repo"
ACTUAL_USER="$(id -un)"
PATH="$WORK:$PATH"
pgrep() { [[ -n "$PIDS" ]] || return 1; printf '%s\n' $PIDS; }
systemctl() { exit 91; }
sudo() { exit 92; }
if [[ "${WRONG_UID:-}" == 1 ]]; then
  id() { if [[ "$1" == -u ]]; then printf '%s' "$((EUID+1))"; else command id "$@"; fi; }
fi
case "$CASE" in
  discover)
    [[ "$(service_query_state ipfs)" == Running ]]
    [[ "$(head -n1 "$SERVICE_STATE_DIR/ipfs.pid")" == 99999999 ]]
    ;;
  stop)
    service_control stop ipfs
    [[ ! -e "$SERVICE_STATE_DIR/ipfs.pid" ]]
    ;;
  restart)
    replacement=''
    trap 'if [[ -n "$replacement" && "$(readlink "/proc/$replacement/exe" 2>/dev/null)" == "$WORK/ipfs" ]]; then kill -TERM "$replacement" 2>/dev/null || :; fi' EXIT
    service_control restart ipfs
    replacement=$(service_managed_identity ipfs)
    [[ "$replacement" != "$PIDS" ]]
    grep -qx enabled "$SERVICE_STATE_DIR/ipfs.gc"
    tr '\0' '\n' < "/proc/$replacement/cmdline" | grep -qx -- --enable-gc
    service_control stop ipfs
    wait "$replacement" 2>/dev/null || :
    replacement=''
    ;;
  refuse)
    [[ "$(service_query_state ipfs)" != Running ]]
    if service_control stop ipfs; then exit 1; fi
    ;;
  stale)
    [[ "$(service_query_state ipfs)" == Stopped ]]
    service_ipfs_reconcile
    [[ ! -e "$SERVICE_STATE_DIR/ipfs.pid" ]]
    ;;
  reuse)
    service_record_gone ipfs
    service_ipfs_reconcile
    [[ ! -e "$SERVICE_STATE_DIR/ipfs.pid" ]]
    ;;
  timeout)
    # Advance only the presentation clock; do not wait 30 real seconds.
    sleep() { SECONDS=$((SECONDS+31)); command sleep 0.02; }
    if service_control stop ipfs; then exit 1; fi
    [[ "$SERVICE_MESSAGE" == *'within 30s'* ]]
    [[ -e "$SERVICE_STATE_DIR/ipfs.pid" ]]
    ;;
  restart-refuse)
    sleep() { SECONDS=$((SECONDS+31)); command sleep 0.02; }
    service_limited_start() { printf UNEXPECTED_START; return 99; }
    if service_control restart ipfs; then exit 1; fi
    [[ "$SERVICE_MESSAGE" == *'within 30s'* ]]
    ;;
esac
'''
        processes = []
        logs = []

        def launch(mode="normal", repo=None, binary=None, flags=()):
            log = work / f"process-{len(processes)}.log"
            handle = log.open("wb")
            process = subprocess.Popen(
                [str(binary or work / "ipfs"), "daemon", *flags],
                stdout=handle, stderr=handle,
                env=dict(os.environ, IPFS_PATH=str(repo or work / "repo"), FAKE_MODE=mode))
            handle.close()
            processes.append(process)
            logs.append(log)
            deadline = time.monotonic() + 3
            while b"READY" not in log.read_bytes():
                assert time.monotonic() < deadline
                assert process.poll() is None
            return process, log

        def record(pid=99999999, start=1):
            (work / "state/ipfs.pid").write_text(
                f"{pid}\n{start}\n{os.geteuid()}\n{work / 'ipfs'}\n" + "0" * 64 + "\n")

        def run(case, pids=(), **env):
            result = subprocess.run(
                ["bash", "-c", script],
                env=dict(os.environ, ROOT=str(root), WORK=str(work), CASE=case,
                         PIDS="\n".join(str(p) for p in pids), **env),
                text=True, capture_output=True, timeout=15)
            assert result.returncode == 0, (case, result.stdout, result.stderr)
            assert "UNEXPECTED_START" not in result.stdout

        try:
            process, log = launch(flags=("--enable-gc",))
            record()
            run("discover", [process.pid])
            assert log.read_bytes() == b"READY\n", "Discovery must not send signals"
            run("stop", [process.pid])
            # Exited children may remain zombies until their parent reaps them.
            record(process.pid)
            run("stale", [process.pid])
            process.wait(timeout=3)
            assert log.read_bytes().count(b"TERM\n") == 1
            assert (work / "state/ipfs.gc").read_text().strip() == "enabled"
            assert (work / "state/ipfs.repo").read_text().strip() == str(work / "repo")
            external, external_log = launch(flags=("--enable-gc",))
            record()
            run("restart", [external.pid])
            external.wait(timeout=3)
            assert external_log.read_bytes().count(b"TERM\n") == 1

            # Late exit is displayed as Stopped and safely reconciled.
            record(process.pid)
            run("stale")
            # PID reuse: never signal an unrelated live process.
            other, other_log = launch(repo=work / "other-repo")
            record(other.pid, start=0)
            run("reuse")
            assert other_log.read_bytes() == b"READY\n"

            # Refuse incorrect repository, executable, UID and ambiguous matches.
            for kwargs, extra in [
                (dict(repo=work / "other-repo"), {}),
                (dict(binary=work / "other-bin/ipfs"), {}),
                ({}, {"WRONG_UID": "1"}),
                (dict(flags=("--unknown-repo-option",)), {}),
            ]:
                candidate, candidate_log = launch(**kwargs)
                record()
                run("refuse", [candidate.pid], **extra)
                assert candidate_log.read_bytes() == b"READY\n"
            first, first_log = launch()
            second, second_log = launch()
            record()
            run("refuse", [first.pid, second.pid])
            assert first_log.read_bytes() == second_log.read_bytes() == b"READY\n"
            # Malformed or linked metadata is not silently replaced.
            (work / "state/ipfs.pid").write_text("Launch pending\n")
            run("refuse", [first.pid])
            assert (work / "state/ipfs.pid").read_text() == "Launch pending\n"
            (work / "sentinel").write_text("do not overwrite")
            (work / "state/ipfs.pid").unlink()
            (work / "state/ipfs.pid").symlink_to(work / "sentinel")
            run("refuse", [first.pid])
            assert (work / "sentinel").read_text() == "do not overwrite"
            (work / "state/ipfs.pid").unlink()

            # A real graceful shutdown taking more than the old five-second limit.
            slow, slow_log = launch(mode="slow")
            record()
            started = time.monotonic()
            run("stop", [slow.pid])
            assert time.monotonic() - started >= 5
            slow.wait(timeout=3)
            assert slow_log.read_bytes().count(b"TERM\n") == 1

            # Timeout leaves the verified process alive and never starts a replacement.
            stubborn, stubborn_log = launch(mode="ignore")
            record()
            run("timeout", [stubborn.pid])
            assert stubborn.poll() is None
            assert stubborn_log.read_bytes().count(b"TERM\n") == 1
            run("restart-refuse", [stubborn.pid])
            assert stubborn.poll() is None
            assert stubborn_log.read_bytes().count(b"TERM\n") == 2
        finally:
            # Only these test-owned temporary executables may be force-cleaned.
            for process in processes:
                if process.poll() is None:
                    process.send_signal(signal.SIGKILL)
                process.wait(timeout=3)
    print("OK: stale/reused PID reconciliation, verified external adoption, ambiguity/UID/repo/executable refusal, slow stop and safe timeout; dummy processes only.")
