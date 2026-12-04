#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/files.sh"
work=$(mktemp -d /tmp/opencode/ipfs-files-test.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
fail=false
get_args_log="$work/get-args.log"
ask() { printf -v "$2" '%s' y; }
ipfs_run() {
  if [[ "$1" == get ]]; then
    printf '%s\n' "$*" >> "$get_args_log"
    printf 'download' > "$4"
  else
    printf 'car-data'
  fi
  [[ "$fail" == false ]]
}
printf original > "$work/existing"
if download_safe test "$work/existing" 2>/dev/null; then exit 1; fi
[[ $(cat "$work/existing") == original ]]
download_safe test "$work/new file" >/dev/null
[[ $(cat "$work/new file") == download ]]
download_safe test "$work/progress" true >/dev/null
grep -F -- '--progress' "$get_args_log" >/dev/null
fail=true
if download_safe test "$work/failed" >/dev/null; then exit 1; fi
[[ ! -e "$work/failed" ]]
if export_car_safe test "$work/existing"; then exit 1; fi
[[ $(cat "$work/existing") == original ]]
fail=false
export_car_safe test "$work/existing" >/dev/null
[[ $(cat "$work/existing") == car-data ]]
mkdir "$work/directory"
if export_car_safe test "$work/directory" 2>/dev/null; then exit 1; fi
ln -s "$work/existing" "$work/link"
if export_car_safe test "$work/link" 2>/dev/null; then exit 1; fi
if download_safe test "$work/link" 2>/dev/null; then exit 1; fi

# A competing file/symlink appearing during get must not be replaced or followed.
race_dest="$work/race-file"
race_link=false
ipfs_run() {
  [[ "$1" == get ]] || return 99
  printf downloaded > "$4"
  if [[ "$race_link" == true ]]; then
    ln -s "$work/existing" "$race_dest"
  else
    printf competing > "$race_dest"
  fi
}
if download_safe test "$race_dest" >/dev/null 2>&1; then exit 1; fi
[[ $(<"$race_dest") == competing ]]
race_dest="$work/race-link"
race_link=true
if download_safe test "$race_dest" >/dev/null 2>&1; then exit 1; fi
[[ -L "$race_dest" && $(<"$work/existing") == car-data ]]
[[ -z $(find "$work" -maxdepth 1 -name '.ipfs-*' -print) ]]
echo "OK: salidas protegidas, exportación atómica y temporales eliminados."
