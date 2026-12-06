#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/node/daemon.sh"
work=$(mktemp -d /tmp/opencode/daemon-config.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/bin" "$work/repo" "$work/state"
printf '{}\n' > "$work/repo/config"
printf '/ip4/127.0.0.1/tcp/5001\n' > "$work/repo/api"
printf '#!/bin/bash\nexit 92\n' > "$work/bin/ipfs"
chmod +x "$work/bin/ipfs"
PATH="$work/bin:$PATH"
IPFS_PATH="$work/repo"
NO_COLOR=1
TEST_MODE=limited
TEST_FAILURE=false
TEST_READY=true
service_context_init() {
  ACTUAL_USER="$(id -un)"
  SERVICE_STATE_DIR="$work/state"
}
service_detect_mode() { SERVICE_MODE="$TEST_MODE"; }
service_query_state() { cat "$work/current"; }
service_control() {
  printf '%s %s GC=%s\n' "$1" "$2" "${SERVICE_IPFS_GC:-}" >> "$work/actions"
  if [[ "$TEST_FAILURE" == true ]]; then
    SERVICE_MESSAGE='simulated launch failure'
    printf 'real launch error\n' > "$work/state/ipfs.log"
    return 1
  fi
  [[ "$1" != stop ]] && printf Running > "$work/current" || printf Stopped > "$work/current"
}
daemon_as_user() {
  case "$1" in
    test) "$@" ;;
    timeout)
      printf '%s\n' "$*" >> "$work/probes"
      [[ "$TEST_READY" == true ]] || { printf 'simulated API failure\n' >&2; return 1; }
      printf 'fake-local-peer-id' ;;
    *) return 93 ;;
  esac
}
systemctl() { printf 'UNEXPECTED systemctl %s\n' "$*" >> "$work/actions"; return 94; }
sudo() { printf 'UNEXPECTED sudo %s\n' "$*" >> "$work/actions"; return 95; }
sleep() { :; }
service_kubo_http_status() { return 1; }
reset_case() { printf Stopped > "$work/current"; : > "$work/actions"; : > "$work/probes"; }

# Cloud Shell-like case: no systemd, no GC, no autostart question.
reset_case
output=$(daemon_main <<< $'n\ny')
[[ "$output" == *'Configuration Successful!'* && "$output" == *'API is ready'* ]]
[[ "$output" != *'automatically at boot?'* && "$output" != *chown* ]]
[[ $(<"$work/actions") == 'start ipfs GC=disabled' ]]
grep -F -- '--api /ip4/127.0.0.1/tcp/5001' "$work/probes" >/dev/null

reset_case
output=$(daemon_main <<< $'y\ny')
[[ $(<"$work/actions") == 'start ipfs GC=enabled' ]]

reset_case
output=$(daemon_main <<< $'n\nn')
[[ ! -s "$work/actions" && "$output" != *'Configuration Successful!'* ]]

reset_case
TEST_FAILURE=true
if output=$(daemon_main <<< $'n\ny'); then exit 1; fi
[[ "$output" == *'real launch error'* && "$output" == *'simulated launch failure'* ]]
[[ "$output" != *'Configuration Successful!'* && "$output" != *chown* ]]
TEST_FAILURE=false

reset_case
TEST_READY=false
if output=$(daemon_main <<< $'n\ny'); then exit 1; fi
[[ "$output" == *'readiness was not confirmed'* && "$output" == *'simulated API failure'* ]]
[[ "$output" != *'Configuration Successful!'* ]]
TEST_READY=true

# Never contact an unexpected remote endpoint in repo/api.
reset_case
printf '/dns/remote.example/tcp/5001\n' > "$work/repo/api"
if output=$(daemon_main <<< $'n\ny'); then exit 1; fi
[[ ! -s "$work/probes" && "$output" == *'not recognised as local'* ]]
printf '/ip4/127.0.0.1/tcp/5001\n' > "$work/repo/api"

reset_case
printf Unmanaged > "$work/current"
if output=$(daemon_main <<< $'n\ny'); then exit 1; fi
[[ ! -s "$work/actions" && "$output" == *'Nothing was changed'* ]]

reset_case
TEST_MODE=unavailable
if output=$(daemon_main <<< $'n\ny'); then exit 1; fi
[[ ! -s "$work/actions" ]]

# Test the actual unit writer/apply/recovery using a temporary unit and a
# simulated system manager, never /etc or real systemctl.
SERVICE_MODE=systemd
SERVICE_FILE="$work/system-ipfs.service"
DAEMON_UNIT=ipfs.service
DAEMON_VENDOR_UNIT=false
DAEMON_WORK="$work"
ACTUAL_USER="$(id -un)"
IPFS_BIN="$work/bin/ipfs"
SERVICE_IPFS_GC=enabled
AUTO_START=y
daemon_root() { "$@"; }
systemctl() {
  printf '%s\n' "$*" >> "$work/actions"
  [[ "$*" != *is-enabled* ]] || printf disabled
}
service_systemctl() { printf '%s ipfs\n' "$1" >> "$work/actions"; }
daemon_validate_unit() { grep -Fxq 'Description=IPFS Kubo Daemon' "$1"; }
reset_case
daemon_apply_systemd
grep -F -- ' daemon --enable-gc' "$SERVICE_FILE" >/dev/null
grep -qx 'enable ipfs' "$work/actions"
grep -qx 'start ipfs GC=enabled' "$work/actions"
AUTO_START=n
SERVICE_IPFS_GC=disabled
reset_case
daemon_apply_systemd
grep -qx 'disable ipfs' "$work/actions"
if grep -q -- '--enable-gc' "$SERVICE_FILE"; then exit 1; fi

# Start failure restores the previous unit rather than claiming success.
printf 'previous unit\n' > "$SERVICE_FILE"
reset_case
TEST_FAILURE=true
if daemon_apply_systemd >/dev/null; then exit 1; fi
[[ $(<"$SERVICE_FILE") == 'previous unit' ]]
TEST_FAILURE=false
# A start that succeeds at systemd but fails API readiness is also rolled back.
reset_case
TEST_READY=false
if daemon_apply_systemd >/dev/null; then exit 1; fi
[[ $(<"$SERVICE_FILE") == 'previous unit' ]]
grep -qx 'stop ipfs' "$work/actions"
TEST_READY=true
# Running managed instances use the backend's single locked restart action.
reset_case
TEST_MODE=limited
printf Running > "$work/current"
output=$(daemon_main <<< $'y\nn\ny')
[[ $(<"$work/actions") == 'restart ipfs GC=disabled' ]]
[[ "$output" == *'Configuration Successful!'* ]]
echo 'OK: daemon configuration without systemd, GC choices, cancellation, real failure detail, local readiness, remote refusal and simulated unit recovery.'
