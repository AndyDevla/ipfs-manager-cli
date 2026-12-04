#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work=$(mktemp -d /tmp/opencode/dual-pane-test.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/local folder" "$work/linked directory" "$work/mfs"
touch "$work/local folder/child.txt"
touch "$work/file with spaces.txt"
ln -s "$work/linked directory" "$work/link to directory"
source "$BASE_DIR/lib/mfs-ui.sh"
source "$BASE_DIR/lib/dual-pane-ui.sh"
home_default=$(HOME="$work" dual_panel_resolve_local_dir '')
[[ "$home_default" == "$work" ]]
explicit_local=$(HOME="$work" dual_panel_resolve_local_dir "$work/local folder")
[[ "$explicit_local" == "$work/local folder" ]]
fallback_local=$(HOME="$work/not-a-home" dual_panel_resolve_local_dir '')
[[ "$fallback_local" == "$(pwd -P)" ]]
NO_COLOR=1 ui_theme_init
declare local_listing=''
declare mfs_listing=''
declare -a local_names=() local_types=() local_sizes=()
declare -a mfs_names=() mfs_types=() mfs_sizes=()
frame=$(dual_panel_frame 24 100 local / / 0 0 0 0 '' 'Cannot list MFS path: /; R retries' '')
[[ "$frame" == *'MFS [!]:'* && "$frame" == *'Cannot list MFS path: /; R retries'* ]]
[[ "$frame" == *'PgUp/Dn'* && "$frame" == *'C copy'* && "$frame" == *'M move'* && "$frame" == *'D delete'* ]]
[[ "$frame" == *'F find'* && "$frame" != *'/ find'* ]]
compact_wide_frame=$(dual_panel_frame 24 82 local / / 0 0 0 0 '' '' '')
[[ "$compact_wide_frame" == *'PgUp/Dn'* && "$compact_wide_frame" == *'Q/Esc'* ]]
progress_frame=$(dual_panel_frame 24 100 local / / 0 0 0 0 '' '' '' \
  default asc default asc 'COPY 42%')
[[ "$progress_frame" == *'COPY 42%'* && "$progress_frame" == *'C copy'* ]]
filter_frame=$(dual_panel_frame 24 100 local / / 0 0 0 0 '' '' '' \
  default asc default asc '' 'photo' 'remote')
[[ "$filter_frame" == *'LOCAL [F]:'* && "$filter_frame" == *'MFS [F]:'* ]]
[[ "$filter_frame" == *'Filter: photo'* && "$filter_frame" == *'Esc clear'* ]]
[[ "$filter_frame" == *'F changes; Esc clears'* ]]

# Contextual status is based on the active loaded list, excludes .., and
# never changes the listing height to make room for extra footer information.
(
  local_names=('..' photo.jpg); local_types=(3 0); local_sizes=(0 5)
  mfs_names=('..' remote.txt); mfs_types=(3 0); mfs_sizes=(0 7)
  local_marks=(photo.jpg hidden.bin); local_mark_types=(0 0)
  mfs_marks=(); mfs_mark_types=()
  status_frame=$(dual_panel_frame 24 100 local /local /mfs 1 0 1 0 '' '' '' \
    default asc default asc '' photo '')
  mapfile -t status_rows <<< "${status_frame//$'\033[0m'/}"
  [[ "${status_rows[23]}" == *'Local | Entry 1/1 | 2 marked (1 hidden)'* ]]
  [[ "${status_rows[23]}" == *'Filter: photo (1 matches)'* ]]
  [[ "${#status_rows[@]}" -eq 24 ]]
  status_frame=$(dual_panel_frame 24 60 local /local /mfs 1 0 1 0 '' '' '' \
    default asc default asc '' photo '')
  mapfile -t status_rows <<< "${status_frame//$'\033[0m'/}"
  [[ "${status_rows[22]}" == *'Local | Entry 1/1 | 2 marked (1 hidden)'* ]]
  [[ "${status_rows[23]}" == *'Filter: photo (1 matches)'* ]]
  [[ "${#status_rows[@]}" -eq 24 ]]
  status_frame=$(dual_panel_frame 24 100 mfs /local /mfs 1 0 0 0 '' '' '' \
    default asc default asc '' photo '')
  mapfile -t status_rows <<< "${status_frame//$'\033[0m'/}"
  [[ "${status_rows[23]}" == *'MFS | Parent | 1 entries | 0 marked (0 hidden)'* ]]
  [[ "${status_rows[23]}" != *'Filter: photo'* ]]
  for notice in 'Waiting for MFS response...' 'Could not copy file.' 'Batch: 2 completed.'; do
    status_frame=$(dual_panel_frame 24 60 mfs /local /mfs 1 0 0 0 '' '' "$notice" \
      default asc default asc '' photo '')
    mapfile -t status_rows <<< "${status_frame//$'\033[0m'/}"
    [[ "${status_rows[22]}" == "$notice"* ]]
    [[ "${status_rows[23]// /}" == '' ]]
  done
  status_frame=$(dual_panel_frame 24 100 mfs /local /mfs 1 0 1 0 '' 'MFS unavailable' '')
  mapfile -t status_rows <<< "${status_frame//$'\033[0m'/}"
  [[ "${status_rows[23]}" == 'MFS unavailable'* ]]
  for test_rows in 12 13 24 25; do
    for test_cols in 40 60 78 82 100; do
      status_frame=$(dual_panel_frame "$test_rows" "$test_cols" local /local /mfs \
        1 0 1 0 '' '' '' default asc default asc '' $'photo\n[*]' '')
      status_frame="${status_frame//$'\033[7m'/}"
      mapfile -t status_rows <<< "${status_frame//$'\033[0m'/}"
      (( ${#status_rows[@]} <= test_rows ))
      for status_row in "${status_rows[@]}"; do
        (( ${#status_row} <= test_cols-1 ))
      done
    done
  done
  local_names=(); local_types=(); local_sizes=()
  local_marks=(); local_mark_types=()
  status_frame=$(dual_panel_frame 24 100 local / / 0 0 0 0 '' '' '')
  [[ "$status_frame" == *'Local | Entry 0/0 | 0 marked (0 hidden)'* ]]
  [[ "$status_frame" == *'Space mark | A all | U clear | V invert'* ]]
)

filtertest_names=('..' 'Photo Summer.jpg' 'notes.txt' 'photo-night.png')
filtertest_types=(3 0 0 0)
filtertest_sizes=(0 1 2 3)
filtertest_selected=2
filtertest_all_names=()
filtertest_all_types=()
filtertest_all_sizes=()
filtertest_filter_restore_name=''
dual_panel_snapshot_filter filtertest 'pHoTo'
[[ "${#filtertest_names[@]}" -eq 3 ]]
[[ "${filtertest_names[1]}" == 'Photo Summer.jpg' && "${filtertest_names[2]}" == 'photo-night.png' ]]
[[ "$filtertest_selected" -eq 1 && $(dual_panel_filter_match_count filtertest) -eq 2 ]]
dual_panel_apply_filter filtertest ''
[[ "${#filtertest_names[@]}" -eq 4 && "${filtertest_names[$filtertest_selected]}" == 'Photo Summer.jpg' ]]
dual_panel_snapshot_filter filtertest 'not found'
[[ $(dual_panel_filter_match_count filtertest) -eq 0 ]]
dual_panel_apply_filter filtertest ''
[[ "${#filtertest_names[@]}" -eq 4 ]]
filtered_listing=$(dual_panel_filter_listing \
  '{"Entries":[{"Name":"Photo Summer.jpg","Type":0,"Size":1},{"Name":"notes.txt","Type":0,"Size":2}]}' \
  'pHoTo')
[[ $(jq -r '.Entries | length' <<< "$filtered_listing") -eq 1 ]]
[[ $(jq -r '.Entries[0].Name' <<< "$filtered_listing") == 'Photo Summer.jpg' ]]

title_line="${frame%%$'\n'*}"
title_text='IPFS Manager - Local + MFS'
title_prefix="${title_line%%"$title_text"*}"
title_suffix="${title_line#*"$title_text"}"
title_suffix="${title_suffix%$'\033[0m'}"
(( ${#title_prefix} >= ${#title_suffix}-1 && ${#title_prefix} <= ${#title_suffix}+1 ))
plain_frame="${frame//$'\033[0m'/}"
mapfile -t frame_lines <<< "$plain_frame"
[[ "${title_line}" != *'|'* && "${frame_lines[1]}" == *' | '* ]]
[[ "${frame_lines[1]}" == ' > LOCAL:'* && "${frame_lines[1]}" == *'MFS [!]:'* ]]
[[ "${frame_lines[2]}" == ' Type'* && "${frame_lines[3]}" == ' (empty)'* ]]
path_separator=${frame_lines[1]%%|*}
header_separator=${frame_lines[2]%%|*}
entry_separator=${frame_lines[3]%%|*}
[[ ${#path_separator} -eq ${#header_separator} && ${#path_separator} -eq ${#entry_separator} ]]

declare testpanel_listing=''
declare -a testpanel_names=() testpanel_types=() testpanel_sizes=()
dual_panel_load local "$work/local folder" testpanel
[[ "${testpanel_names[0]}" == '..' && "${testpanel_types[0]}" == 3 && "${testpanel_sizes[0]}" == '' ]]
dual_panel_load local "$work/local folder" testpanel name desc
[[ "${testpanel_names[0]}" == '..' && "${testpanel_names[1]}" == child.txt ]]

listing=$(dual_local_list "$work")
jq -e --arg dir 'local folder' --arg file 'file with spaces.txt' \
  --arg link 'link to directory' '
  [.Entries[].Name] | index($dir) != null and index($file) != null and index($link) != null
' <<< "$listing" >/dev/null
jq -e --arg link 'link to directory' \
  '.Entries[] | select(.Name == $link) | .Type == 2' <<< "$listing" >/dev/null

ipfs_run() { return 99; }
if dual_panel_load mfs / mfs 2>/dev/null; then
  echo 'Unexpected MFS listing success without a node stub.' >&2
  exit 1
fi

newline_name=$'mfs\nname'
ipfs_run() { printf '%s' '{"Entries":[{"Name":"mfs\nname","Type":0,"Size":1}]}'; }
declare newline_mfs_listing=''
declare -a newline_mfs_names=() newline_mfs_types=() newline_mfs_sizes=()
dual_panel_load mfs / newline_mfs
[[ "${newline_mfs_names[0]}" == "$newline_name" ]]

ipfs_run() {
  printf '%s' '{"Entries":[{"Name":"bad/entry","Type":0,"Size":1}]}'
}
if dual_panel_load mfs / mfs 2>/dev/null; then
  echo 'Unexpected acceptance of an invalid MFS entry.' >&2
  exit 1
fi

ipfs_run() {
  [[ "$1 $2" == 'files ls' ]] || return 99
  case "$5" in
    /) printf '%s' '{"Entries":[{"Name":"..","Type":1,"Size":0},{"Name":"mfs folder","Type":1,"Size":0},{"Name":"zeta.bin","Type":0,"Size":10},{"Name":"alpha.bin","Type":0,"Size":2},{"Name":"mfs link","Type":2,"Size":0},{"Name":"..","Type":3,"Size":0}]}' ;;
    '/mfs folder') printf '%s' '{"Entries":[{"Name":"..","Type":1,"Size":0},{"Name":"..","Type":0,"Size":7}]}' ;;
    *) return 1 ;;
  esac
}
declare mfs_listing=''
declare -a mfs_names=() mfs_types=() mfs_sizes=()
dual_panel_load mfs / mfs
[[ "${mfs_names[0]}" == 'mfs folder' && "${mfs_types[0]}" == 1 ]]
[[ ! " ${mfs_names[*]} " =~ ' .. ' ]]
declare sorted_listing=''
declare -a sorted_names=() sorted_types=() sorted_sizes=()
dual_panel_load mfs / sorted name asc
[[ "${sorted_names[0]}" == alpha.bin && "${sorted_names[1]}" == 'mfs folder' ]]
[[ "${sorted_names[2]}" == 'mfs link' && "${sorted_names[3]}" == zeta.bin ]]
dual_panel_load mfs / sorted type asc
[[ "${sorted_types[0]}" == 1 && "${sorted_types[1]}" == 0 && "${sorted_types[3]}" == 2 ]]
dual_panel_load mfs / sorted size asc
[[ "${sorted_names[0]}" == alpha.bin && "${sorted_names[1]}" == zeta.bin ]]
[[ "${sorted_names[2]}" == 'mfs folder' && "${sorted_names[3]}" == 'mfs link' ]]
dual_panel_load mfs / sorted size desc
[[ "${sorted_names[0]}" == zeta.bin && "${sorted_names[1]}" == alpha.bin ]]
[[ "${sorted_names[2]}" == 'mfs folder' && "${sorted_names[3]}" == 'mfs link' ]]
dual_panel_load local "$work/local folder" local
dual_panel_load mfs '/mfs folder' mfs
[[ "${mfs_names[*]}" == '..' && "${mfs_types[*]}" == 3 && "${mfs_sizes[*]}" == '' ]]
frame=$(dual_panel_frame 24 100 local "$work/local folder" '/mfs folder' 0 0 0 0 '' '' '')
[[ $(grep -Eo 'DIR +-[ ]+\.\.' <<< "$frame" | wc -l) -eq 2 ]]
frame=$(dual_panel_frame 24 100 local "$work/local folder" '/mfs folder' \
  0 0 0 0 '' '' '' name desc size asc)
[[ "$frame" == *'[Name desc]'* && "$frame" == *'[Size asc]'* ]]
formatted_size=''
dual_panel_human_size formatted_size 0
[[ "$formatted_size" == '0 B' ]]
dual_panel_human_size formatted_size 999
[[ "$formatted_size" == '999 B' ]]
dual_panel_human_size formatted_size 1000
[[ "$formatted_size" == '1 KB' ]]
dual_panel_human_size formatted_size 1234
[[ "$formatted_size" == '1.2 KB' ]]
dual_panel_human_size formatted_size 1234567
[[ "$formatted_size" == '1.2 MB' ]]
dual_panel_human_size formatted_size 999950
[[ "$formatted_size" == '1000 KB' ]]

local_names=('local.txt')
local_types=(0)
local_sizes=(12)
mfs_names=('remote.bin')
mfs_types=(0)
mfs_sizes=(1000)
NO_COLOR='' ui_theme_init
frame=$(dual_panel_frame 24 100 mfs / / 0 0 0 0 '' '' '')
[[ "$frame" == *$'\033[33m12 B\033[0m'* ]]
[[ "$frame" == *$'\033[1;30;46mFILE'* && "$frame" == *'1 KB  remote.bin'* ]]
[[ "$frame" != *$'\033[33m1 KB\033[0m'* ]]
stacked_frame=$(dual_panel_frame 24 60 mfs / / 0 0 0 0 '' '' '')
[[ "$stacked_frame" == *'PgUp/PgDn'* ]]
[[ "$stacked_frame" == *$'\033[33m12 B\033[0m'* ]]
NO_COLOR=1 ui_theme_init
frame=$(dual_panel_frame 24 100 local / / 0 0 0 0 '' '' '')
[[ "$frame" != *$'\033[33m12 B\033[0m'* ]]
stacked_margin_frame=$(dual_panel_frame 24 60 local / / 0 0 0 0 '' '' '')
stacked_plain="${stacked_margin_frame//$'\033[0m'/}"
mapfile -t stacked_lines <<< "$stacked_plain"
[[ "${stacked_lines[1]}" == ' > LOCAL:'* ]]
[[ "${stacked_lines[2]}" == ' Type'* ]]
[[ "${stacked_lines[3]}" == $'\033[7m FILE'* ]]
[[ "${stacked_lines[11]}" == '  MFS:'* ]]
mfs_frame=$(DUAL_PANEL_MODE=mfs dual_panel_frame 24 100 local /left /right 0 0 0 0 '' '' '')
mapfile -t mfs_frame_lines <<< "${mfs_frame//$'\033[0m'/}"
[[ "${mfs_frame_lines[1]}" == ' > MFS LEFT: /left'*' |   MFS RIGHT: /right'* ]]
mfs_stacked_frame=$(DUAL_PANEL_MODE=mfs dual_panel_frame 24 60 mfs /left /right 0 0 0 0 '' '' '')
mapfile -t mfs_stacked_lines <<< "${mfs_stacked_frame//$'\033[0m'/}"
[[ "${mfs_stacked_lines[1]}" == '   MFS LEFT: /left'* ]]
[[ "${mfs_stacked_lines[11]}" == '> MFS RIGHT: /right'* ]]
numeric_output=$(dual_panel_numeric "$work" / <<'EOF'
M 1
L 2
Q
EOF
)
[[ "$numeric_output" == *'MFS: /mfs\ folder'* ]]
[[ "$numeric_output" == *"LOCAL: $(printf '%q' "$work/local folder")"* ]]
home_numeric_output=$(HOME="$work" navegar_dos_pane '' / <<'EOF'
Q
EOF
)
[[ "$home_numeric_output" == *"LOCAL: $work"* ]]
explicit_numeric_output=$(HOME="$work" navegar_dos_pane "$work/local folder" / <<'EOF'
Q
EOF
)
[[ "$explicit_numeric_output" == *"LOCAL: $(printf '%q' "$work/local folder")"* ]]

large_local="$work/local-large"
mkdir -p "$large_local"
for ((i=0; i<1500; i++)); do : > "$large_local/file-$i"; done
newline_name=$'line\nbreak'
: > "$large_local/$newline_name"
declare large_local_listing=''
declare -a large_local_names=() large_local_types=() large_local_sizes=()
dual_panel_load local "$large_local" large_local
[[ ${#large_local_names[@]} -eq 1502 ]]
[[ "${large_local_names[0]}" == '..' && "${large_local_sizes[1]}" == 0 ]]
found_newline_name=false
for name in "${large_local_names[@]}"; do
  [[ "$name" == "$newline_name" ]] && found_newline_name=true
done
[[ "$found_newline_name" == true ]]
declare progressive_listing=''
declare -a progressive_names=() progressive_types=() progressive_sizes=() progress_batches=()
capture_progress() { progress_batches+=("$2/$3"); }
dual_panel_load local "$large_local" progressive default asc capture_progress
[[ ${#progressive_names[@]} -eq 1502 ]]
[[ ${#progress_batches[@]} -eq 3 ]]
[[ "${progress_batches[0]}" == '25/1502' && "${progress_batches[2]}" == '1502/1502' ]]
saved_progressive_names="${progressive_names[*]}"
if dual_panel_load local "$work/not-a-directory" progressive; then
  echo 'Unexpected local listing success for a missing directory.' >&2
  exit 1
fi
[[ "${progressive_names[*]}" == "$saved_progressive_names" ]]

saved_mfs_names="${mfs_names[*]}"
saved_mfs_listing="$mfs_listing"
ipfs_run() { return 99; }
if dual_panel_load mfs / mfs 2>/dev/null; then
  echo 'Unexpected MFS listing success during failure-preservation test.' >&2
  exit 1
fi
[[ "${mfs_names[*]}" == "$saved_mfs_names" ]]
[[ "$mfs_listing" == "$saved_mfs_listing" ]]

ipfs_run() { printf '%s' '{"Entries":[{"Name":"replacement","Type":0,"Size":1}]}'; }
fail_progress() { return 1; }
if dual_panel_load mfs / mfs default asc fail_progress 2>/dev/null; then
  echo 'Unexpected success after the progressive renderer failed.' >&2
  exit 1
fi
[[ "${mfs_names[*]}" == "$saved_mfs_names" ]]
[[ "$mfs_listing" == "$saved_mfs_listing" ]]

transfer_local="$work/transfer-local"
mkdir -p "$transfer_local"
printf 'copy me' > "$transfer_local/copy file.txt"
printf 'move me' > "$transfer_local/move file.txt"
mkdir "$transfer_local/folder to copy"
printf 'hidden' > "$transfer_local/folder to copy/.hidden"
newline_name=$'new\nline.txt'
printf 'newline' > "$transfer_local/$newline_name"
transfer_log="$work/transfer-ipfs.log"
transfer_listing='{"Entries":[]}'
fake_get_directory=false
fake_rm_failure=false
ipfs_run() {
  printf '%q ' "$@" >> "$transfer_log"
  printf '\n' >> "$transfer_log"
  case "$1 $2" in
    'files ls') printf '%s' "$transfer_listing" ;;
    'add '*)
      [[ "${FAKE_ADD_FAILURE:-false}" != true ]] || return 1
      printf 'bafyFakeCID'
      ;;
    'files cp') return 0 ;;
    'files stat') printf 'bafyFakeCID' ;;
    'get '*)
      local output='' arg
      shift
      while (( $# )); do
        arg="$1"; shift
        if [[ "$arg" == -o && $# -gt 0 ]]; then output="$1"; shift; fi
      done
      [[ -n "$output" ]] || return 1
      if [[ "$fake_get_directory" == true ]]; then
        mkdir -p -- "$output"
        printf 'downloaded' > "$output/child.txt"
      else
        printf 'downloaded' > "$output"
      fi
      ;;
    'files rm')
      [[ "$fake_rm_failure" != true ]] || return 1
      ;;
    *) return 99 ;;
  esac
}
dual_panel_transfer_entry cp local 'copy file.txt' 0 "$transfer_local" /mfs
[[ "$DUAL_PANEL_TRANSFER_CHANGED" == true ]]
[[ -f "$transfer_local/copy file.txt" ]]
grep -F -- "add --quieter --pin=false -- $transfer_local/copy\\ file.txt" "$transfer_log" >/dev/null
grep -F -- "files cp /ipfs/bafyFakeCID /mfs/copy\\ file.txt" "$transfer_log" >/dev/null
if grep -F -- 'add --quieter --pin=false --progress' "$transfer_log" >/dev/null; then
  echo 'Unexpected Kubo progress option outside an interactive terminal.' >&2
  exit 1
fi
dual_panel_transfer_entry cp local "$newline_name" 0 "$transfer_local" /mfs
grep -F -- "$(printf '%q' "$transfer_local/$newline_name")" "$transfer_log" >/dev/null
dual_panel_transfer_entry cp local 'folder to copy' 1 "$transfer_local" /mfs
grep -F -- '--recursive --hidden --' "$transfer_log" >/dev/null
dual_panel_transfer_entry mv local 'move file.txt' 0 "$transfer_local" /mfs
[[ ! -e "$transfer_local/move file.txt" && "$DUAL_PANEL_TRANSFER_CHANGED" == true ]]
printf 'keep source' > "$transfer_local/fail add.txt"
FAKE_ADD_FAILURE=true
if dual_panel_transfer_entry mv local 'fail add.txt' 0 "$transfer_local" /mfs; then
  echo 'Unexpected success after simulated local import failure.' >&2
  exit 1
fi
unset FAKE_ADD_FAILURE
[[ -f "$transfer_local/fail add.txt" ]]
transfer_listing='{"Entries":[{"Name":"copy file.txt","Type":0,"Size":0}]}'
before_collision_adds=$(grep -c '^add ' "$transfer_log" || :)
if dual_panel_transfer_entry cp local 'copy file.txt' 0 "$transfer_local" /mfs; then
  echo 'Unexpected overwrite of an existing MFS destination.' >&2
  exit 1
fi
[[ $(grep -c '^add ' "$transfer_log" || :) -eq "$before_collision_adds" ]]
transfer_listing='{"Entries":[]}'

dual_panel_transfer_entry cp mfs 'downloaded file.txt' 0 "$transfer_local" /mfs
[[ -f "$transfer_local/downloaded file.txt" ]]
[[ $(<"$transfer_local/downloaded file.txt") == downloaded ]]
if grep -F -- '--progress' "$transfer_log" | grep -F -- 'get ' >/dev/null; then
  echo 'Unexpected get progress option outside an interactive terminal.' >&2
  exit 1
fi
before_gets=$(grep -c '^get ' "$transfer_log" || :)
if dual_panel_transfer_entry cp mfs 'downloaded file.txt' 0 "$transfer_local" /mfs; then
  echo 'Unexpected overwrite of an existing local destination.' >&2
  exit 1
fi
[[ $(grep -c '^get ' "$transfer_log" || :) -eq "$before_gets" ]]
fake_get_directory=true
dual_panel_transfer_entry mv mfs 'downloaded directory' 1 "$transfer_local" /mfs
[[ -f "$transfer_local/downloaded directory/child.txt" ]]
grep -F -- 'files rm -r ' "$transfer_log" >/dev/null
fake_get_directory=false
fake_rm_failure=true
if dual_panel_transfer_entry mv mfs 'kept on failure.txt' 0 "$transfer_local" /mfs; then
  echo 'Unexpected success after simulated MFS removal failure.' >&2
  exit 1
else
  [[ $? -eq 2 ]]
fi
[[ -f "$transfer_local/kept on failure.txt" ]]
[[ "$DUAL_PANEL_TRANSFER_CHANGED" == true ]]

fake_rm_failure=false
delete_local="$work/delete-safe"
mkdir -p "$delete_local/folder with contents"
printf 'remove me' > "$delete_local/file to delete.txt"
printf 'keep me' > "$delete_local/folder with contents/child.txt"
ln -s "$work/linked directory" "$delete_local/folder with contents/linked directory"
ln -s "$work/linked directory" "$delete_local/link to delete"
if dual_panel_delete_entry local '..' 3 "$delete_local" /mfs; then
  echo 'Unexpected deletion of a parent entry.' >&2
  exit 1
fi
[[ -d "$delete_local" && -f "$delete_local/file to delete.txt" ]]
if dual_panel_delete_entry local 'folder with contents' 1 "$delete_local" /mfs false; then
  echo 'Unexpected recursive deletion without explicit authorization.' >&2
  exit 1
fi
[[ -f "$delete_local/folder with contents/child.txt" ]]
dual_panel_delete_entry local 'file to delete.txt' 0 "$delete_local" /mfs false
[[ "$DUAL_PANEL_DELETE_CHANGED" == true && ! -e "$delete_local/file to delete.txt" ]]
dual_panel_delete_entry local 'link to delete' 2 "$delete_local" /mfs false
[[ "$DUAL_PANEL_DELETE_CHANGED" == true && ! -L "$delete_local/link to delete" ]]
[[ -d "$work/linked directory" ]]
dual_panel_delete_entry local 'folder with contents' 1 "$delete_local" /mfs true
[[ "$DUAL_PANEL_DELETE_CHANGED" == true && ! -e "$delete_local/folder with contents" ]]
[[ -d "$work/linked directory" ]]

delete_log="$work/delete-ipfs.log"
transfer_log="$delete_log"
transfer_listing='{"Entries":[{"Name":"mfs-file","Type":0,"Size":4},{"Name":"mfs-dir","Type":1,"Size":0}]}'
if dual_panel_delete_entry mfs mfs-dir 1 "$delete_local" /mfs false; then
  echo 'Unexpected MFS directory deletion without recursive authorization.' >&2
  exit 1
fi
if dual_panel_delete_entry mfs .. 0 "$delete_local" /mfs true; then
  echo 'Unexpected deletion of the MFS parent entry.' >&2
  exit 1
fi
if dual_panel_delete_entry mfs / 1 "$delete_local" / true; then
  echo 'Unexpected deletion of the MFS root.' >&2
  exit 1
fi
dual_panel_delete_entry mfs mfs-file 0 "$delete_local" /mfs false
[[ "$DUAL_PANEL_DELETE_CHANGED" == true ]]
grep -F -- 'files rm /mfs/mfs-file' "$delete_log" >/dev/null
dual_panel_delete_entry mfs mfs-dir 1 "$delete_local" /mfs true
[[ "$DUAL_PANEL_DELETE_CHANGED" == true ]]
grep -F -- 'files rm -r /mfs/mfs-dir' "$delete_log" >/dev/null
before_stale_rm=$(grep -c '^files rm ' "$delete_log" || :)
transfer_listing='{"Entries":[{"Name":"changed-type","Type":1,"Size":0}]}'
if dual_panel_delete_entry mfs changed-type 0 "$delete_local" /mfs false; then
  echo 'Unexpected deletion after an MFS entry changed type.' >&2
  exit 1
fi
[[ $(grep -c '^files rm ' "$delete_log" || :) -eq "$before_stale_rm" ]]

numeric_delete_local="$work/numeric-delete"
mkdir -p "$numeric_delete_local"
printf 'numeric' > "$numeric_delete_local/numeric.txt"
transfer_listing='{"Entries":[{"Name":"numeric-mfs.txt","Type":0,"Size":4}]}'
numeric_delete_output=$(dual_panel_numeric "$numeric_delete_local" / <<'EOF'
D L 1
y
D M 1
n
Q
EOF
)
[[ ! -e "$numeric_delete_local/numeric.txt" ]]
[[ "$numeric_delete_output" == *'Deleted numeric.txt from Local.'* ]]
[[ "$numeric_delete_output" == *'Deletion cancelled.'* ]]
[[ $(grep -c '^files rm ' "$delete_log" || :) -eq "$before_stale_rm" ]]

numeric_search_local="$work/numeric-search"
mkdir -p "$numeric_search_local"
: > "$numeric_search_local/Photo Summer.txt"
: > "$numeric_search_local/other.txt"
transfer_listing='{"Entries":[{"Name":"MFS Photo.png","Type":0,"Size":4},{"Name":"unrelated.bin","Type":0,"Size":3}]}'
numeric_search_output=$(dual_panel_numeric "$numeric_search_local" / <<'EOF'
F L PHOTO SUMMER
F M photo
F L
Q
EOF
)
[[ "$numeric_search_output" == *'Local filter: PHOTO\ SUMMER (1 matches).'* ]]
[[ "$numeric_search_output" == *'MFS filter: photo (1 matches).'* ]]
[[ "$numeric_search_output" == *'Local filter cleared.'* ]]
numeric_search_transfer_output=$(dual_panel_numeric "$numeric_search_local" / <<'EOF'
F L PHOTO SUMMER
C L 1
Q
EOF
)
[[ "$numeric_search_transfer_output" == *'Copied Photo\ Summer.txt from Local to MFS.'* ]]
[[ -f "$numeric_search_local/Photo Summer.txt" ]]
grep -F -- 'files cp /ipfs/bafyFakeCID /Photo\ Summer.txt' "$delete_log" >/dev/null

numeric_transfer_output=$(dual_panel_numeric "$transfer_local" / <<'EOF'
C L 2
Q
EOF
)
[[ "$numeric_transfer_output" == *'Copied folder\ to\ copy from Local to MFS.'* ]]

echo 'OK: filtering, local listing, simulated transfers and safe Local/MFS deletion pass.'
