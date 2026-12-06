#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/status/services.sh"
work=$(mktemp -d /tmp/opencode/service-control.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
SERVICE_STATE_DIR="$work/state"
CADDYFILE="$work/Caddyfile"
log="$work/actions"
: > "$log"
printf active > "$work/ipfs"
printf inactive > "$work/caddy"
# Every service/process operation is simulated. No systemctl, sudo or signal
# reaches the machine, including if a backend test fails.
systemctl() {
  [[ "$1" == --system ]] && shift
  case "$1" in
    show)
      if [[ "$*" == *--property=MainPID* ]]; then
        printf 'MainPID=1234\nActiveState=%s\n' "$(cat "$work/${2%.service}")"
        return 0
      fi
      case "${*: -1}" in
        --property=SystemState*) printf running ;;
        --value)
          case "$3" in
            --property=LoadState)
              if [[ "$2" == kubo.service ]]; then printf '%s' "${kubo_load_state:-not-found}"
              elif [[ -f "$work/${2%.service}" ]]; then printf '%s' "${load_state:-loaded}"
              else printf not-found; fi ;;
            --property=Id)
              if [[ "$2" == ipfs.service || "$2" == kubo.service ]]; then printf '%s' "${kubo_id:-$2}"
              else printf '%s' "$2"; fi ;;
            --property=Environment) printf '%s' "${unit_environment:-}" ;;
            --property=EnvironmentFiles) printf '%s' "${unit_environment_files:-}" ;;
            --property=ExecStart) printf '%s' "$unit_start" ;;
            *) cat "$work/${2%.service}" ;;
          esac ;;
      esac ;;
    *) printf '%s\n' "$*" >> "$log"
      [[ "${command_failure:-false}" == false ]] || return 1
      case "$1" in
        start|restart) printf active > "$work/${2%.service}" ;;
        stop) printf inactive > "$work/${2%.service}" ;;
      esac ;;
  esac
}
sudo() { "$@"; }
kill() { printf 'signal %s\n' "$*" >> "$log"; }
pgrep() { return "${process_present:-1}"; }
sleep() {
  if [[ "${caddy_crash:-false}" == true ]]; then printf failed > "$work/caddy"; fi
}
SERVICE_MODE=systemd
[[ "$(service_query_state ipfs)" == Running ]]
[[ "$(service_query_state caddy)" == Stopped ]]
kubo_load_state=loaded
[[ "$(service_query_state ipfs)" == 'Ambiguous units' ]]
kubo_id=kubo.service
[[ "$(service_unit ipfs)" == kubo.service ]]
unset kubo_load_state kubo_id
unit_environment='"IPFS_PATH=/srv/kubo data" SOME_SETTING=value'
[[ "$(IPFS_PATH='' service_ipfs_repo_path)" == '/srv/kubo data' ]]
if IPFS_PATH=/srv/wrong service_ipfs_repo_path >/dev/null 2>&1; then exit 1; fi
unit_environment_files=/etc/default/kubo
if IPFS_PATH='' service_ipfs_repo_path >/dev/null 2>&1; then exit 1; fi
[[ "$(IPFS_PATH=/srv/custom service_ipfs_repo_path)" == /srv/custom ]]
unset unit_environment unit_environment_files
unit_start='{ path=/usr/bin/env ; argv[]=/usr/bin/env --config /etc/caddy/CustomCaddyfile ; }'
[[ "$(service_unit_executable caddy.service)" == "$(readlink -e /usr/bin/env)" ]]
[[ "$(service_caddy_config_path caddy.service)" == /etc/caddy/CustomCaddyfile ]]
if service_control restart caddy; then exit 1; fi
[[ ! -s "$log" && "$SERVICE_MESSAGE" == *'Use Start'* ]]
service_control restart ipfs
grep -qx 'restart ipfs.service' "$log"
service_control start caddy
[[ "$(service_query_state caddy)" == Running ]]
service_caddy_stable caddy.service
curl() { return "${caddy_admin_status:-0}"; }
service_caddy_stable caddy.service true
caddy_admin_status=1
if service_caddy_stable caddy.service true; then exit 1; fi
unset caddy_admin_status
caddy_crash=true
if service_caddy_stable caddy.service; then exit 1; fi
caddy_crash=false
printf active > "$work/caddy"
service_control stop ipfs
[[ "$(service_query_state ipfs)" == Stopped ]]
command_failure=true
if service_control start ipfs; then exit 1; fi
[[ "$SERVICE_MESSAGE" == *'Could not'* ]]
command_failure=false
service_control_both start
grep -qx 'enable ipfs.service' "$log"
grep -qx 'enable caddy.service' "$log"
service_control_both stop
grep -qx 'disable caddy.service' "$log"
load_state=not-found
: > "$log"
if service_control_both start; then exit 1; fi
[[ ! -s "$log" ]]
load_state=loaded
SERVICE_MODE=limited
if service_control_both start; then exit 1; fi
[[ ! -s "$log" ]]
process_present=0
[[ "$(service_query_state ipfs)" == Unmanaged ]]
for action in start stop restart; do
  if service_control "$action" ipfs; then exit 1; fi
done
[[ ! -s "$log" ]]
process_present=1
service_state_directory
chmod 700 "$SERVICE_STATE_DIR"
umask 077
printf '99999999\n123\n%s\n/fake/ipfs\nhash\n' "$EUID" > "$SERVICE_STATE_DIR/ipfs.pid"
service_process_identity() { printf '123\n%s\n/fake/ipfs\nhash\n' "$EUID"; }
[[ "$(service_managed_identity ipfs)" == 99999999 ]]
[[ "$(service_query_state ipfs)" == Running ]]
service_control stop ipfs
grep -qx 'signal -TERM 99999999' "$log"
[[ ! -e "$SERVICE_STATE_DIR/ipfs.pid" ]]
printf '99999999\n124\n%s\n/fake/ipfs\nhash\n' "$EUID" > "$SERVICE_STATE_DIR/ipfs.pid"
: > "$log"
if service_control restart ipfs; then exit 1; fi
[[ ! -s "$log" && "$(service_query_state ipfs)" == 'Identity unavailable' ]]
rm "$SERVICE_STATE_DIR/ipfs.pid"
ln -s "$work/elsewhere" "$SERVICE_STATE_DIR/ipfs.pid"
if service_managed_identity ipfs; then exit 1; fi
rm "$SERVICE_STATE_DIR/ipfs.pid"
# A failed stop must never proceed to start in the restart fallback.
service_query_state() { printf Running; }
service_limited_stop() { printf 'limited-stop\n' >> "$log"; return 1; }
service_limited_start() { printf 'limited-start\n' >> "$log"; }
: > "$log"
if service_control restart ipfs; then exit 1; fi
[[ $(<"$log") == limited-stop ]]
# Configuration detection must ignore commented-out proxy declarations.
printf '# reverse_proxy localhost:5001\nreverse_proxy localhost:8080\n' > "$CADDYFILE"
[[ "$(service_proxy_mode)" == 'Gateway only' ]]
printf ' reverse_proxy 127.0.0.1:5001\n' >> "$CADDYFILE"
[[ "$(service_proxy_mode)" == 'Gateway + RPC' ]]
printf 'custom configuration\n' > "$CADDYFILE"
[[ "$(service_proxy_mode)" == Disabled ]]
rm "$CADDYFILE"
[[ "$(service_proxy_mode)" == Unknown ]]
for answer in '' n N $'\e' yes; do
  if service_confirm Test <<< "$answer"; then exit 1; fi
done
service_confirm Test <<< Y
SERVICE_IPFS_STATE=Running
SERVICE_CADDY_STATE=Stopped
NO_COLOR=''
ui_theme_init
colored=$(service_context_format 'Kubo: Running | Caddy: Stopped')
[[ "$colored" == *"$UI_SUCCESS"Running* && "$colored" == *"$UI_WARNING"Stopped* ]]
SERVICE_CADDY_STATE=Failed
[[ "$(service_context_format 'Kubo: Running | Caddy: Failed')" == *"$UI_ERROR"Failed* ]]
SERVICE_PROXY=Disabled
[[ "$(service_context_format 'Proxy (configured): Disabled')" == *"$UI_MUTED"Disabled* ]]
NO_COLOR=1
[[ "$(service_context_format 'Kubo: Running | Caddy: Failed')" == ' Kubo: Running | Caddy: Failed' ]]
# Success is silent, failures retain both output streams and the exit status.
success_action() { printf 'success stdout\n'; printf 'success stderr\n' >&2; }
failure_action() { printf 'failure stdout\n'; printf 'failure stderr\n' >&2; return 7; }
[[ -z "$(service_run_quietly success_action 2>&1)" ]]
status=0
captured=$(service_run_quietly failure_action 2>&1) || status=$?
[[ "$status" == 7 && "$captured" == *'failure stdout'* && "$captured" == *'failure stderr'* ]]
echo 'OK: simulated systemd operations, restart guards, unmanaged/stale PID refusal, safe identity, combined actions and proxy detection.'
