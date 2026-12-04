#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work=$(mktemp -d /tmp/opencode/manager-menus.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
calls="$work/calls"
ipfs() { printf 'UNEXPECTED IPFS\n' >> "$calls"; return 99; }
export API='/dns/node.example.test/tcp/443/https' AUTH='basic:test:fake secret'
export IPFS_USER='test-user'
# Importing the CLI must load functions only: no menu, exit or node query.
loaded=$(source "$BASE_DIR/cli/ipfs-cli.sh"; printf loaded)
[[ "$loaded" == loaded && ! -e "$calls" ]]
source "$BASE_DIR/cli/ipfs-cli.sh"
for callback in menu_nodo menu_archivos menu_mfs menu_pins menu_red menu_repo menu_ipns menu_libre navegar_dos_pane; do
  declare -F "$callback" >/dev/null
done
route_log="$work/routes"
menu_nodo() { printf 'node\n' >> "$route_log"; }
menu_archivos() { printf 'files\n' >> "$route_log"; }
menu_mfs() { printf 'mfs\n' >> "$route_log"; }
menu_pins() { printf 'pins\n' >> "$route_log"; }
menu_red() { printf 'swarm\n' >> "$route_log"; }
menu_repo() { printf 'repo\n' >> "$route_log"; }
menu_ipns() { printf 'ipns\n' >> "$route_log"; }
menu_libre() { printf 'custom\n' >> "$route_log"; }
navegar_dos_pane() { printf 'explorer\n' >> "$route_log"; }
manager_system_action() { printf 'system %s %s\n' "$1" "${2:-true}" >> "$route_log"; }
choices=(2 1 2 3 4 0 3 1 2 3 0 4 5 1 2 3 4 1 2 3 4 5 0 5 a 5 b 5 0 0 6 1 0 1 0)
choice_index=0
ui_menu_select() {
  local title="$1" default="$2" key valid=false
  [[ "$title" != 'IPFS Manager' || "$default" == 1 ]]
  MENU_SELECTED="${choices[$choice_index]:?missing test choice}"
  choice_index=$((choice_index+1))
  shift 3
  while (( $# )); do
    key="${1#!}"
    [[ "$MENU_SELECTED" != "$key" ]] || valid=true
    shift 2
  done
  [[ "$valid" == true ]]
}
manager_main_menu
[[ "$choice_index" -eq "${#choices[@]}" ]]
expected=$'files\nmfs\npins\nipns\nnode\nswarm\nsystem status/services.sh true\nrepo\nsystem installer/ipfs-installer.sh true\nsystem repo/init.sh false\nsystem node/daemon.sh true\nsystem gateway/caddy-installer.sh true\nsystem gateway/path.sh true\nsystem gateway/RPC.sh true\nsystem gateway/path+RPC.sh true\nsystem gateway/disable.sh true\nsystem uninstaller/uninstaller-caddy.sh true\nsystem uninstaller/uninstaller-ipfs.sh true\ncustom\nexplorer'
[[ $(<"$route_log") == "$expected" ]]
[[ "$API" == '/dns/node.example.test/tcp/443/https' && "$AUTH" == 'basic:test:fake secret' ]]
[[ "$IPFS_USER" == test-user && ! -e "$calls" ]]

# Execute only mocked launchers, never any installer/service/uninstaller.
source "$BASE_DIR/lib/manager-menus.sh"
launch_log="$work/launch"
bash() {
  printf 'bash %s|API=%s|AUTH=%s|USER=%s|CMD=%s\n' \
    "$*" "${API:-}" "${AUTH:-}" "$IPFS_USER" "$IPFS_CMD" >> "$launch_log"
}
sudo() {
  printf 'sudo %s|API=%s|AUTH=%s|USER=%s\n' \
    "$*" "${API:-}" "${AUTH:-}" "$IPFS_USER" >> "$launch_log"
}
for answer in '' n $'\e'; do
  manager_system_action installer/ipfs-installer.sh <<< "$answer" >/dev/null
  [[ ! -e "$launch_log" ]]
done
manager_system_action installer/ipfs-installer.sh <<< y > "$work/warning"
grep -F 'THIS LOCAL MACHINE' "$work/warning" >/dev/null
[[ $(wc -l < "$launch_log") -eq 1 ]]
grep -F 'sudo --preserve-env=IPFS_USER bash ' "$launch_log" >/dev/null
grep -F '/installer/ipfs-installer.sh|API=|AUTH=|USER=test-user' "$launch_log" >/dev/null
manager_system_action repo/init.sh false <<< y >/dev/null
grep -F '/repo/init.sh|API=|AUTH=|USER=test-user|CMD=sudo -u test-user ipfs' "$launch_log" >/dev/null
[[ "$API" == '/dns/node.example.test/tcp/443/https' && "$AUTH" == 'basic:test:fake secret' ]]
API=/ip4/127.0.0.1/tcp/5001
manager_system_action status/services.sh </dev/null
[[ $(wc -l < "$launch_log") -eq 3 ]]
# Explicit remote selection takes precedence even for a localhost domain.
IPFS_CONNECTION_KIND=remote
manager_system_action node/daemon.sh </dev/null >/dev/null
[[ $(wc -l < "$launch_log") -eq 3 ]]
unset IPFS_CONNECTION_KIND
# Missing Kubo must not prevent system menus; node operations explain the issue.
(
  command() {
    [[ "$1 ${2:-}" != '-v ipfs' ]] || return 1
    builtin command "$@"
  }
  ui_show_result() { printf '%s\n' "$1" > "$work/missing"; }
  manager_node_action menu_nodo
)
[[ $(<"$work/missing") == 'Kubo Client Required' ]]
echo 'OK: menu route inventory, side-effect-free import, defaults, local/remote isolation, warnings and launch privileges.'
