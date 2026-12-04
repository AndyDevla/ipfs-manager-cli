#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work=$(mktemp -d /tmp/opencode/node-routing.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
source "$BASE_DIR/cli/ipfs-cli.sh"
export API=/dns/node.example.test/tcp/443/https AUTH='basic:fake:secret with spaces'
export IPFS_USER=test-user
log="$work/calls"
choices=(); choice_index=0
ipfs_run() { printf '%q ' "$@" >> "$log"; printf '\n' >> "$log"; }
ui_show_result() { shift; "$@"; }
ask() { printf -v "$2" '%s' 'test peer or CID'; }
ui_menu_select() {
  local title="$1" default="$2" context="$3" key raw label keys='' valid=false
  [[ "$context" == "Connected node: $API" && "$default" == 1 ]]
  MENU_SELECTED="${choices[$choice_index]:?missing test choice}"
  choice_index=$((choice_index+1))
  shift 3
  while (( $# )); do
    raw="$1"; key="${raw#!}"; label="$2"; keys+="$key "
    [[ "$MENU_SELECTED" != "$key" ]] || valid=true
    if [[ "$title" == 'Node Information' ]]; then
      [[ "$label" != *Repository* ]]
      [[ "$key" != 6 || "$label" == *'Ctrl+C to stop'* ]]
    elif [[ "$title" == 'Network / Swarm' ]]; then
      [[ "$key" != 7 || "$raw" == '!7' ]]
      [[ "$key" != 8 || "$label" == *'Ctrl+C to stop'* ]]
    fi
    shift 2
  done
  case "$title" in
    'Node Information') [[ "$keys" == '1 2 3 4 5 6 0 ' ]] ;;
    'Network / Swarm') [[ "$keys" == '1 2 3 4 5 6 7 8 0 ' ]] ;;
    *) return 99 ;;
  esac
  [[ "$valid" == true ]]
}
run() {
  local callback="$1"; shift
  choices=("$@" 0); choice_index=0
  : > "$log"
  "$callback" > "$work/output"
  [[ "$choice_index" -eq "${#choices[@]}" ]]
}
expect_call() {
  local expected
  expected=$(printf '%q ' "$@")
  [[ $(<"$log") == "$expected" ]]
}
run menu_nodo 1; expect_call id
run menu_nodo 2; expect_call version
run menu_nodo 3; expect_call stats bitswap -v --human
run menu_nodo 4; expect_call diag sys
run menu_nodo 5; expect_call diag cmds
run menu_nodo 6; expect_call stats bw --poll -i 1s
grep -F 'Ctrl+C to stop' "$work/output" >/dev/null
run menu_red 1; expect_call swarm peers
run menu_red 2; expect_call swarm addrs local
run menu_red 3; expect_call routing findpeer 'test peer or CID'
run menu_red 4; expect_call routing findprovs 'test peer or CID'
run menu_red 5; expect_call bootstrap list
run menu_red 6; expect_call swarm connect 'test peer or CID'
run menu_red 7; expect_call swarm disconnect 'test peer or CID'
run menu_red 8; expect_call ping 'test peer or CID'
grep -F 'Ctrl+C to stop' "$work/output" >/dev/null
run menu_nodo; [[ ! -s "$log" ]]
run menu_red; [[ ! -s "$log" ]]
[[ "$API" == /dns/node.example.test/tcp/443/https && "$AUTH" == 'basic:fake:secret with spaces' ]]
[[ "$IPFS_USER" == test-user ]]
echo 'OK: all node/network numeric routes, unchanged command arguments, connected-node context and monitoring hints.'
