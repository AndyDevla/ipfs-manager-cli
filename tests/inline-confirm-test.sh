#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/lib/confirm.sh"
source "$ROOT/cli/ipfs-cli.sh"
work=$(mktemp -d /tmp/opencode/inline-confirm.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
MENU_MODE=numeric
NO_COLOR=1
log="$work/actions"
ipfs_run() { printf '%q ' "$@" >> "$log"; printf '\n' >> "$log"; }
for answer in '' n N yes YES $'\e'; do
  if ui_confirm_inline Question <<< "$answer" >/dev/null; then exit 1; fi
done
ui_confirm_inline Question <<< Y >/dev/null
if ui_confirm_inline Question </dev/null >/dev/null; then exit 1; fi
target='Case-Sensitive Key $literal'
menu_pins <<< $'3\nCase-Sensitive Key $literal\n\n0' >/dev/null
[[ ! -e "$log" ]]
menu_ipns <<< $'5\nCase-Sensitive Key $literal\nn\n0' >/dev/null
[[ ! -e "$log" ]]
menu_pins <<< $'3\nCase-Sensitive Key $literal' >/dev/null
[[ ! -e "$log" ]]
menu_ipns <<< $'5\n\n0' >/dev/null
[[ ! -e "$log" ]]
menu_pins <<< $'3\nCase-Sensitive Key $literal\ny\n0' >/dev/null
printf -v expected '%q ' pin rm "$target"
[[ $(<"$log") == "$expected" ]]
: > "$log"
menu_ipns <<< $'5\nCase-Sensitive Key $literal\nY\n0' >/dev/null
printf -v expected '%q ' key rm "$target"
[[ $(<"$log") == "$expected" ]]
# The existing whole-file replacement guard still requests its own separate
# authorisation, now inline, and never touches the fixture on cancellation.
source "$ROOT/lib/caddy-guard.sh"
warn() { printf '%s\n' "$1"; }
confirm() { ui_confirm_inline "$1"; }
printf 'foreign site\n' > "$work/Caddyfile"
if output=$(check_caddy_replacement "$work/Caddyfile" <<< n); then exit 1; fi
[[ "$output" == *'remove other sites'* && "$output" == *'ENTIRE Caddyfile'* ]]
[[ $(<"$work/Caddyfile") == 'foreign site' ]]
check_caddy_replacement "$work/Caddyfile" <<< y >/dev/null
echo 'OK: inline numeric defaults/EOF, exact pin/key arguments and preserved whole-Caddyfile authorisation; no real operations.'
