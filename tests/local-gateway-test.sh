#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/lib/local-gateway.sh"
NO_COLOR=1
umask 077
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
mkdir "$fixture/repo"
ACTUAL_USER="$(id -un)"
KUBO_CONFIG="$fixture/repo/config"
CADDYFILE="$fixture/Caddyfile"
CADDY_BIN="$fixture/caddy"
CADDY_USER="$ACTUAL_USER"
CADDY_AUTOSAVE="$fixture/autosave.json"
KUBO_UNIT=kubo.service CADDY_UNIT=caddy.service
state_file="$fixture/state"
cat > "$fixture/ipfs.old" <<'JSON'
{
  "Identity": {"PeerID": "fixture", "PrivKey": "not-a-real-key"},
  "Addresses": {"Gateway": "/ip4/127.0.0.1/tcp/9000", "Swarm": ["/ip4/0.0.0.0/tcp/4001"]},
  "API": {"HTTPHeaders": {"Existing-Header": ["value"]}}
}
JSON
printf 'fixture default Caddyfile\n' > "$fixture/caddy.old"
jq -e --arg mode combined --arg domain https://example.test --arg user test-user --arg pass test-only \
  -f "$ROOT/lib/gateway-config.jq" "$fixture/ipfs.old" > "$fixture/ipfs.new"
gateway_render_caddy combined example.test '[::1]:5100' > "$fixture/caddy.new"
grep -Fq 'reverse_proxy [::1]:5100' "$fixture/caddy.new"
gateway_render_caddy combined example.test '[::1]:5100' true > "$fixture/confined.caddy"
grep -Fq 'protocols h1 h2' "$fixture/confined.caddy"
gateway_render_caddy combined example.test '[::1]:5100' true "$CADDY_AUTOSAVE" > "$fixture/confined.caddy"
grep -Fq 'persist_config off' "$fixture/confined.caddy"
[[ "$(CADDYFILE="$fixture/caddy.new" service_proxy_mode)" == 'Gateway + RPC' ]]
[[ "$(service_loopback_api '/ip4/0.0.0.0/tcp/5001')" == '127.0.0.1:5001' ]]
[[ "$(service_loopback_api '/ip6/::1/tcp/5100')" == '[::1]:5100' ]]
if service_loopback_api '/dns/not-a-local-endpoint/tcp/5100'; then exit 1; fi
old_digest=$(local_digest "$fixture/caddy.old")
gateway_state_prepare combined "$fixture" "$state_file" "$old_digest"
printf '{"apps":{"http":{}}}\n' > "$CADDY_AUTOSAVE"
gateway_prepare_autosave combined "$fixture"
gateway_config_fields "$fixture/ipfs.new" > "$fixture/applied.json"
new_digest=$(local_digest "$fixture/caddy.new")
jq --arg digest "$new_digest" --slurpfile applied "$fixture/applied.json" '
  .caddy_digest = $digest | .applied = $applied[0]
' "$fixture/state.old" > "$fixture/state.new"
if grep -q 'PrivKey' "$fixture/state.new"; then exit 1; fi

# A failed Caddy start, after both files were installed and Kubo restarted.
cp -p "$fixture/ipfs.old" "$KUBO_CONFIG"
cp -p "$fixture/caddy.old" "$CADDYFILE"
printf active > "$fixture/kubo.service"
printf inactive > "$fixture/caddy.service"
fail_caddy=true
systemctl() {
  [[ "$1" == --system ]] || return 94
  shift
  local action="$1" unit
  shift
  case "$action" in
    show) cat "$fixture/$1" ;;
    start)
      if [[ "$1" == "$CADDY_UNIT" && "$fail_caddy" == true ]]; then return 1; fi
      printf active > "$fixture/$1" ;;
    stop) for unit in "$@"; do printf inactive > "$fixture/$unit"; done ;;
    *) return 94 ;;
  esac
}
local_restore_label() { :; }
local_selinux_enforcing() { return 0; }
stat() {
  if [[ "$*" == "-c %C -- $CADDY_BIN" ]]; then printf 'system_u:object_r:httpd_exec_t:s0\n'
  else command stat "$@"; fi
}
semanage() {
  [[ "$1" == port ]] || return 1
  case "$2" in
    --list)
      printf 'http_port_t tcp 80, 443, 8008-8009'
      if [[ -f "$fixture/selinux-port" ]]; then printf ', 4002'; fi
      printf '\n' ;;
    --add) touch "$fixture/selinux-port" ;;
    --delete) rm -- "$fixture/selinux-port" ;;
  esac
}
gateway_wait_kubo() { [[ "$(gateway_service_state "$KUBO_UNIT")" == active ]]; }
service_caddy_stable() { [[ "$(gateway_service_state "$CADDY_UNIT")" == active ]]; }
if gateway_apply_transaction combined "$fixture" "$state_file"; then exit 1; fi
cmp "$KUBO_CONFIG" "$fixture/ipfs.old"
cmp "$CADDYFILE" "$fixture/caddy.old"
[[ "$(gateway_service_state "$KUBO_UNIT")" == active ]]
[[ "$(gateway_service_state "$CADDY_UNIT")" == inactive && ! -e "$state_file" ]]
[[ ! -e "$fixture/selinux-port" ]]
cmp "$CADDY_AUTOSAVE" "$fixture/autosave.old"
fail_caddy=false
gateway_apply_transaction combined "$fixture" "$state_file"
[[ -f "$state_file" ]]
jq -e '.selinux_ws_port == true' "$state_file" >/dev/null
[[ -f "$fixture/selinux-port" ]]
[[ ! -e "$CADDY_AUTOSAVE" ]]
cmp "$KUBO_CONFIG" "$fixture/ipfs.new"
cmp "$CADDYFILE" "$fixture/caddy.new"

# Undo only managed fields; concurrent unrelated user settings survive.
jq '.API.HTTPHeaders["User-Added"] = ["after setup"]' "$KUBO_CONFIG" > "$fixture/ipfs.modified"
gateway_restore_repo_fields "$state_file" "$fixture/ipfs.modified" > "$fixture/ipfs.restored"
jq -e '
  .Addresses.Gateway == "/ip4/127.0.0.1/tcp/9000" and
  (.Addresses.Swarm | length == 1) and
  .API.HTTPHeaders["User-Added"] == ["after setup"] and
  .API.Authorizations.api == null
' "$fixture/ipfs.restored" >/dev/null
jq '.Addresses.Gateway = "/ip4/127.0.0.1/tcp/9888"' "$KUBO_CONFIG" > "$fixture/ipfs.modified"
if gateway_restore_repo_fields "$state_file" "$fixture/ipfs.modified" >/dev/null 2>&1; then exit 1; fi
cp -- "$state_file" "$fixture/state.old"
gateway_prepare_autosave disable "$fixture"
cmp "$fixture/autosave.new" "$fixture/autosave.old"
echo 'OK: Gateway transaction, failed service recovery, SELinux port, Caddy autosave, and selective disable.'
