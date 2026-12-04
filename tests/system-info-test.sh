#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/results.sh"
source "$BASE_DIR/lib/system-info.sh"
work=$(mktemp -d /tmp/opencode/system-info.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
export TMPDIR="$work" TERM=dumb
cat > "$work/response" <<'JSON'
{"ipfs_version":"0.43.1","ipfs_commit":"test-commit","online":true,"runtime":{"os":"linux","arch":"amd64","version":"go1.26.5","compiler":"gc","numcpu":6,"gomaxprocs":6,"numgoroutines":2154,"future_runtime":17},"diskinfo":{"total_space":2000000000,"free_space":1000000000,"fstype":"61267","future_disk":0},"memory":{"virt":306704000,"swap":0,"future_memory":false},"net":{"interface_addresses":["/ip4/127.0.0.1","/ip6/::1"],"future_net":"test"},"environment":{"IPFS_PATH":"/test/repo","GOPATH":"","future_env":"a\u001b[2J\nb"},"future_root":{"nested":42}}
JSON
fake_status=0
response_file="$work/response"
query_log="$work/calls"
ipfs_run() {
  printf '%s\n' "$*" >> "$query_log"
  cat "$response_file"
  return "$fake_status"
}
output=$(ui_show_system_information)
[[ "$output" == *'Kubo version'*'0.43.1'* ]]
[[ "$output" == *'Online'*'Yes'* && "$output" == *'Goroutines'*'2154'* ]]
[[ "$output" == *'2 GB (2000000000 bytes)'* ]]
[[ "$output" == *'Filesystem type (reported)'*'61267'* ]]
[[ "$output" == *'virt (reported)'*'306704000'* ]]
[[ "$output" == *'future_runtime (reported)'* && "$output" == *'future_disk (reported)'* ]]
[[ "$output" == *'future_memory (reported)'* && "$output" == *'future_net (reported)'* ]]
[[ "$output" == *'future_env (reported)'* && "$output" == *'ADDITIONAL FIELDS'*'future_root'* ]]
[[ "$output" != *$'\e'* && "$output" == *'\u001b[2J\nb'* ]]
[[ $(<"$work/calls") == 'diag sys' ]]

# Unrecognised output must be preserved, including failures and plain text.
printf 'unknown response\n' > "$work/response"
output=$(ui_show_system_information)
[[ "$output" == 'unknown response' ]]
printf '{"ID":"not-a-diagnostic"}\n' > "$work/response"
output=$(ui_show_system_information)
[[ "$output" == '{"ID":"not-a-diagnostic"}' ]]
printf '{"runtime":null,"net":{"interface_addresses":[]},"online":false}\n' > "$work/response"
output=$(ui_show_system_information)
[[ "$output" == *'Online'*'No'* && "$output" == *'(None reported)'* ]]
output=$(
  command() {
    [[ "$1 ${2:-}" != '-v jq' ]] || return 1
    builtin command "$@"
  }
  ui_show_system_information
)
[[ "$output" == '{"runtime":null,"net":{"interface_addresses":[]},"online":false}' ]]
fake_status=7
if output=$(ui_show_system_information); then exit 1; else [[ $? -eq 7 ]]; fi
[[ "$output" == '{"runtime":null,"net":{"interface_addresses":[]},"online":false}' ]]
[[ $(wc -l < "$work/calls") -eq 6 ]]
[[ -z $(find "$work" -maxdepth 1 -name 'ipfs-result.*' -print) ]]
echo 'OK: diagnostic sections, reported units, unknown fields, escaped data, raw fallback, errors and single-query cleanup.'
