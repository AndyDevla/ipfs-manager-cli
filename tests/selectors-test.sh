#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/selectors.sh"
work=$(mktemp -d /tmp/opencode/selectors-test.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/folder"
printf x > "$work/file with spaces"
browser_list local "$work" | jq -e '.Entries | length == 2' >/dev/null
result=$(browser_select_numeric local dir "$work" <<< 's' 2>/dev/null)
[[ "$result" == "$work"$'\001' ]]
result=$(browser_select_numeric local file "$work" <<< '2' 2>/dev/null)
[[ "$result" == "$work/file with spaces"$'\001' ]]
if browser_select_numeric local dir "$work" <<< '0' 2>/dev/null; then exit 1; fi
[[ $(mfs_normalize /a/./b/../c) == /a/c ]]
captured=""
collision=false
ipfs_run() {
  if [[ "$1 $2" == 'files ls' ]]; then
    if [[ "$collision" == true ]]; then printf '{"Entries":[{"Name":"file","Type":0}]}'
    else printf '{"Entries":[]}'; fi
  else captured="$*"; fi
}
mfs_transfer mv /source/file /dest/file 0
[[ "$captured" == 'files mv /source/file /dest/file' ]]
captured=""
if mfs_transfer mv /source /source/child/source 1 2>/dev/null; then exit 1; fi
if mfs_transfer cp /source /other/../source/copy 1 2>/dev/null; then exit 1; fi
if mfs_transfer mv / /dest/root 1 2>/dev/null; then exit 1; fi
collision=true
if mfs_transfer cp /source/file /dest/file 0 2>/dev/null; then exit 1; fi
[[ -z "$captured" ]]
echo 'OK: proveedores, selección numérica, cancelación y destinos protegidos.'
