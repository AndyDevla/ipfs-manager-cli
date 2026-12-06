#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/lib/local-uninstall.sh"
NO_COLOR=1
ui_module_init 'Uninstaller Test'
umask 077
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
LOCAL_INSTALL_STATE="$fixture/install"
mkdir "$LOCAL_INSTALL_STATE"
REMOVE_BACKEND=dnf REMOVE_ID=caddy REMOVE_UNIT=caddy.service REMOVE_FRAGMENT=''
REMOVE_CONFIG="$fixture/Caddyfile" REMOVE_BINARY="$fixture/caddy"
printf 'Caddyfile to preserve\n' > "$REMOVE_CONFIG"
printf 'local certificate material\n' > "$fixture/certificate"
touch "$REMOVE_BINARY"
local_install_record caddy dnf caddy
service_query_state() { printf Stopped; }
systemctl() {
  [[ "$*" == '--system is-enabled caddy.service' ]] || return 1
  printf disabled
}
local_system_directory() { [[ "$1" == "$fixture" ]]; }
local_restore_label() { :; }
uninstall_no_processes() { [[ "$1" == caddy ]]; }
local_caddy_package_action() {
  [[ "$1" == remove ]] || return 1
  rm -- "$REMOVE_BINARY" "$REMOVE_CONFIG"
}
local_package_owner() { if [[ -f "$1" ]]; then printf caddy; else return 1; fi; }

uninstall_component caddy
[[ ! -e "$REMOVE_BINARY" && ! -e "$LOCAL_INSTALL_STATE/caddy.install" ]]
[[ $(<"$REMOVE_CONFIG") == 'Caddyfile to preserve' ]]
[[ $(<"$fixture/certificate") == 'local certificate material' ]]
REMOVE_BACKEND=official REMOVE_UNIT='' REMOVE_LINK="$fixture/caddy" REMOVE_BINARY="$fixture/ipfs-manager-caddy"
printf 'fixture executable\n' > "$REMOVE_BINARY"
ln -s -- "$REMOVE_BINARY" "$REMOVE_LINK"
REMOVE_ID=$(local_digest "$REMOVE_BINARY")
local_install_record caddy official "$REMOVE_ID"
uninstall_no_processes() { [[ "$1" == 'caddy|ipfs-manager-ca' ]]; }
uninstall_component caddy
[[ ! -L "$REMOVE_LINK" && ! -e "$REMOVE_BINARY" && -f "$REMOVE_CONFIG" ]]
if uninstall_confirm 'Purge?' <<< 'yes'; then exit 1; fi
uninstall_confirm 'Purge?' <<< 'YES'
echo 'OK: native package removal preserves configuration and certificates, with strict purge confirmation.'
