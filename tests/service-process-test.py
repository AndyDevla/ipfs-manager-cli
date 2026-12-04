"""Run only a temporary dummy executable; never inspect/control real services."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
compiler = shutil.which("cc")
if not compiler:
    print("SKIP: dummy-process service test requires cc (simulated backend tests still apply).")
else:
    with tempfile.TemporaryDirectory(prefix="service-process-", dir="/tmp/opencode") as work:
        work = Path(work)
        source = work / "dummy.c"
        source.write_text(
            '#include <unistd.h>\n#include <stdio.h>\n#include <stdlib.h>\n'
            'int main(int argc, char **argv) {\n'
            'for (int i=1; i<argc; i++) printf("ARG:%s\\n", argv[i]);\n'
            'const char *repo=getenv("IPFS_PATH"); if(repo) printf("REPO:%s\\n", repo);\n'
            'fflush(stdout); for (;;) pause(); }\n')
        subprocess.run([compiler, str(source), "-o", str(work / "caddy")], check=True)
        shutil.copy2(work / "caddy", work / "ipfs")
        script = r'''
set -euo pipefail
trap 'printf "Failure at line %s: %s; %s\n" "$LINENO" "$BASH_COMMAND" "${SERVICE_MESSAGE:-}" >&2' ERR
source "$ROOT/lib/service-control.sh"
SERVICE_MODE=limited
SERVICE_STATE_DIR="$WORK/private"
CADDYFILE="$WORK/Caddyfile"
ACTUAL_USER="$USER"
PATH="$WORK:$PATH"
# No discovery of real processes or service-manager calls is permitted.
pgrep() { return 1; }
systemctl() { exit 91; }
sudo() { exit 92; }
pid=''
cleanup() {
  if [[ -n "$pid" ]]; then kill -TERM "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fi
  local service candidate
  for service in ipfs caddy; do
    [[ -f "$SERVICE_STATE_DIR/$service.log" ]] || continue
    IFS= read -r candidate < "$SERVICE_STATE_DIR/$service.log" || :
    [[ "$candidate" =~ ^[1-9][0-9]*$ ]] || continue
    if [[ "$(readlink "/proc/$candidate/exe" 2>/dev/null)" == "$WORK/$service" ]]; then
      kill -TERM "$candidate" 2>/dev/null || :
      wait "$candidate" 2>/dev/null || :
    fi
  done
}
trap cleanup EXIT
service_control start caddy
pid=$(service_managed_identity caddy)
[[ "$(service_query_state caddy)" == Running ]]
# A concurrent invocation cannot acquire the same action lock.
exec {held}> "$SERVICE_STATE_DIR/control.lock"
flock -n "$held"
if service_control restart caddy; then exit 1; fi
[[ "$SERVICE_MESSAGE" == *'in progress'* ]]
exec {held}>&-
service_control restart caddy
next=$(service_managed_identity caddy)
[[ "$next" != "$pid" ]]
wait "$pid" 2>/dev/null || :
pid="$next"
service_control stop caddy
wait "$pid" 2>/dev/null || :
pid=''
[[ ! -f "$SERVICE_STATE_DIR/caddy.pid" ]]
[[ "$(service_query_state caddy)" == Stopped ]]
# A stale identity blocks new launches; it is not blindly removed.
printf '99999999\n1\n0\n/fake\ninvalid\n' > "$SERVICE_STATE_DIR/caddy.pid"
if service_control start caddy; then exit 1; fi
[[ "$SERVICE_MESSAGE" == *'Identity unavailable'* ]]
# The daemon configurator and Services menu share saved GC/repository choices.
IPFS_PATH="$WORK/custom repo"
SERVICE_IPFS_GC=enabled
service_control start ipfs
pid=$(service_managed_identity ipfs)
grep -qx 'ARG:daemon' "$SERVICE_STATE_DIR/ipfs.log"
grep -qx 'ARG:--enable-gc' "$SERVICE_STATE_DIR/ipfs.log"
grep -qx "REPO:$IPFS_PATH" "$SERVICE_STATE_DIR/ipfs.log"
[[ $(<"$SERVICE_STATE_DIR/ipfs.gc") == enabled ]]
unset IPFS_PATH SERVICE_IPFS_GC
service_control restart ipfs
next=$(service_managed_identity ipfs)
wait "$pid" 2>/dev/null || :
pid="$next"
grep -qx 'ARG:--enable-gc' "$SERVICE_STATE_DIR/ipfs.log"
grep -qx "REPO:$WORK/custom repo" "$SERVICE_STATE_DIR/ipfs.log"
SERVICE_IPFS_GC=disabled
service_control restart ipfs
next=$(service_managed_identity ipfs)
wait "$pid" 2>/dev/null || :
pid="$next"
if grep -q 'ARG:--enable-gc' "$SERVICE_STATE_DIR/ipfs.log"; then exit 1; fi
[[ $(<"$SERVICE_STATE_DIR/ipfs.gc") == disabled ]]
service_control stop ipfs
wait "$pid" 2>/dev/null || :
pid=''
'''
        subprocess.run(["bash", "-c", script],
                       env=dict(os.environ, ROOT=str(root), WORK=str(work)),
                       check=True, timeout=15)
    print("OK: temporary dummy process start/restart/stop, identity verification, locks, stale identity refusal and persisted GC/repository choices; no real services.")
