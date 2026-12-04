#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work=$(mktemp -d /tmp/opencode/content-routing.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
source "$BASE_DIR/cli/ipfs-cli.sh"
log="$work/calls"
: > "$work/local file"
mkdir "$work/local folder"
export API='/dns/example.test/tcp/443/https' AUTH='basic:fake:secret'
route_path="$work/local file"
source_path='/source entry'
mfs_destination='/dest/local file'
browser_dest=/destination
fake_type=directory
choices=(); answers=(); choice_index=0; answer_index=0
record() { printf '%q ' "$@" >> "$log"; printf '\n' >> "$log"; }
ipfs_run() {
  record "$@"
  case "$1 $2" in
    'add '*) printf 'bafyFakeCID' ;;
    'files stat')
      if [[ "${3:-}" == '--format=<type>' ]]; then printf '%s' "$fake_type"
      else printf 'bafyFakeCID'; fi ;;
  esac
  return 0
}
download_safe() { record download "$@"; }
export_car_safe() { record export-car "$@"; }
mfs_transfer() { record transfer "$@"; }
navegar_mfs() { record browse; }
ui_show_result() { shift; "$@"; }
seleccionar_ruta() { RUTA_SELECCIONADA="$route_path"; }
seleccionar_mfs_origen() { MFS_ORIGEN="$source_path"; }
seleccionar_mfs() { MFS_SELECCIONADO="$mfs_destination"; }
browser_select() { BROWSER_SELECTED="$browser_dest"; return 0; }
ask() {
  printf -v "$2" '%s' "${answers[$answer_index]:?missing test answer}"
  answer_index=$((answer_index+1))
}
ui_confirm_inline() {
  local confirmation
  ask "$1" confirmation
  ui_is_yes "$confirmation"
}
ui_menu_select() {
  local title="$1" default="$2" key label valid=false keys=''
  shift 3
  MENU_SELECTED="${choices[$choice_index]:?missing test choice}"
  choice_index=$((choice_index+1))
  while (( $# )); do
    key="${1#!}"; label="$2"; keys+="$key "
    [[ "$key" != "$MENU_SELECTED" ]] || valid=true
    if [[ "$title" == 'Files / CID' ]]; then
      [[ "$label" != *'MFS'* ]]
    elif [[ "$title" == 'MFS - Mutable File System' && "$key" == 8 ]]; then
      [[ "$label" == 'Move MFS entry' ]]
    fi
    shift 2
  done
  case "$title" in
    'Files / CID') [[ "$keys" == '1 2 3 4 5 6 7 8 0 ' ]] ;;
    'MFS - Mutable File System') [[ "$keys" == '1 2 3 4 5 6 7 8 9 10 0 ' ]] ;;
    'Add to MFS') [[ "$keys" == '1 2 0 ' && "$default" == 0 ]] ;;
  esac
  [[ "$valid" == true ]]
}
run() {
  local callback="$1"
  shift
  choices=("$@"); choice_index=0; answer_index=0
  : > "$log"
  "$callback" > "$work/output"
  [[ "$choice_index" -eq "${#choices[@]}" && "$answer_index" -eq "${#answers[@]}" ]]
}
expect_call() {
  local expected
  expected=$(printf '%q ' "$@")
  grep -Fx -- "$expected" "$log" >/dev/null
}

# Every Files / CID action keeps its original arguments and pinning behavior.
answers=(); run menu_archivos 1 0
expect_call add -Q -p --preserve-mode --preserve-mtime "$route_path"
route_path="$work/local folder"
answers=(n); run menu_archivos 2 0
expect_call add -r -Q -p --preserve-mode --preserve-mtime "$route_path"
answers=(y); run menu_archivos 2 0
expect_call add -r -Q -p --preserve-mode --preserve-mtime --pin=false "$route_path"
answers=(bafyTest 'download name'); run menu_archivos 3 0
expect_call download bafyTest "$route_path/download name"
answers=(bafyTest); run menu_archivos 4 0
expect_call cat bafyTest
answers=(bafyTest); run menu_archivos 5 0
expect_call ls -v -l bafyTest
answers=(bafyTest); run menu_archivos 6 0
expect_call dag stat bafyTest
answers=(bafyTest archive.car); run menu_archivos 7 0
expect_call export-car bafyTest "$route_path/archive.car"
route_path="$work/local file"
answers=(); run menu_archivos 8 0
expect_call dag import "$route_path"

# Every MFS entry points to the intended existing action/form.
answers=(); run menu_mfs 1 0
expect_call browse
answers=('new folder'); run menu_mfs 2 0
expect_call files mkdir -p '/destination/new folder'
answers=(); run menu_mfs 3 1 0
expect_call add -Q -p '--to-files=/dest/local file' --preserve-mode --preserve-mtime "$route_path"
route_path="$work/local folder"
answers=(); run menu_mfs 3 2 0
expect_call add -Q -p '--to-files=/dest/local file' --preserve-mode --preserve-mtime -r "$route_path"
answers=(/ipfs/bafyTest 'copied file'); run menu_mfs 4 1 0
expect_call files cp /ipfs/bafyTest '/destination/copied file'
answers=(); run menu_mfs 5 0
expect_call files stat '--format=<hash>' '/source entry'
expect_call download /ipfs/bafyFakeCID "$route_path/source entry"
answers=(); run menu_mfs 6 0
expect_call files stat '/source entry'
answers=(); run menu_mfs 7 0
expect_call files read /destination
answers=(y); run menu_mfs 8 0
expect_call transfer mv '/source entry' '/destination/source entry' 1
answers=(y); run menu_mfs 9 0
expect_call files rm -r '/source entry'
fake_type=file
answers=(y); run menu_mfs 9 0
expect_call files rm '/source entry'
answers=(); run menu_mfs 10 0
expect_call files flush '/source entry'

# Cancelling the moved forms must not fall through to another action.
answers=(); run menu_mfs 3 0 0
[[ ! -s "$log" ]]
route_path=''
answers=(); run menu_mfs 3 1 0
[[ ! -s "$log" ]]
source_path=''
answers=(); run menu_mfs 5 0
[[ ! -s "$log" ]]
source_path='/source entry'
answers=(n); run menu_mfs 9 0
[[ ! -s "$log" ]]
answers=(n); run menu_mfs 8 0
[[ $(wc -l < "$log") -eq 1 ]]
expect_call files stat '--format=<type>' '/source entry'
answers=(/ipfs/bafyTest); run menu_mfs 4 0 0
[[ ! -s "$log" ]]
[[ "$API" == '/dns/example.test/tcp/443/https' && "$AUTH" == 'basic:fake:secret' ]]
echo 'OK: all Files/CID and MFS routes, preserved pin/import/transfer arguments, cancellations and new numeric keys.'
