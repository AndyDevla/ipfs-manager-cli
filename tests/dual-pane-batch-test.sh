#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work=$(mktemp -d /tmp/opencode/dual-batch-test.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
source "$BASE_DIR/lib/dual-pane-ui.sh"
local_dir="$work/local"
mfs_dir=/dest
mkdir "$local_dir"
printf a > "$local_dir/a.txt"
printf b > "$local_dir/b.txt"
newline_name=$'odd\nname[$(touch SHOULD-NOT-EXIST)].txt'
printf odd > "$local_dir/$newline_name"
mkdir "$local_dir/folder"
printf nested > "$local_dir/folder/child"
ln -s "$local_dir/a.txt" "$local_dir/link"
declare -a local_names=() local_types=() local_sizes=()
declare -a local_all_names=() local_all_types=() local_all_sizes=()
declare -a local_marks=() local_mark_types=() mfs_marks=() mfs_mark_types=()
declare -a pending_keys=()
pending_key_index=0
local_listing='' local_selected=0 local_filter_restore_name='' active=local
message='' local_refresh=false mfs_refresh=false
dual_panel_load local "$local_dir" local
dual_panel_snapshot_filter local ''
if dual_panel_mark_entry local .. 3; then exit 1; fi
dual_panel_mark_entry local a.txt 0
dual_panel_mark_entry local "$newline_name" 0
dual_panel_apply_filter local b.txt
[[ $(dual_panel_mark_counts local) == '2 marked (2 hidden)' ]]
dual_panel_mark_visible local add
[[ ${#local_marks[@]} -eq 3 ]]
dual_panel_apply_filter local ''
[[ ${#local_marks[@]} -eq 3 ]]
dual_panel_apply_sort local "$local_dir" name desc
dual_panel_snapshot_filter local ''
[[ ${#local_marks[@]} -eq 3 ]]
dual_panel_mark_visible local toggle
# Inversion marked the two formerly unmarked visible entries: folder and link.
[[ ${#local_marks[@]} -eq 2 ]]
dual_panel_mark_index local folder >/dev/null
dual_panel_mark_index local link >/dev/null
dual_panel_mark_visible local toggle
[[ ${#local_marks[@]} -eq 3 ]]

log="$work/ipfs.log"
conflicts='{"Entries":[{"Name":"a.txt","Type":0,"Size":1},{"Name":"b.txt","Type":0,"Size":1}]}'
ipfs_run() {
  printf '%q ' "$@" >> "$log"; printf '\n' >> "$log"
  case "$1 $2" in
    'files ls') printf '%s' "$conflicts" ;;
    'add '*) printf 'bafyFakeCID\n' ;;
    'files cp') return 0 ;;
    *) return 99 ;;
  esac
}
reviewed='' results=''
dual_panel_batch_view() {
  if [[ "$1" == 'Batch Review' ]]; then reviewed="$2"; else results="$2"; fi
}
declare -a answers=('a')
ask_index=0
dual_panel_batch_ask() {
  DUAL_PANEL_BATCH_ANSWER="${answers[$ask_index]:-}"
  ask_index=$((ask_index+1))
}
dual_panel_run_batch cp local
[[ "$results" == *'1 completed; 0 failed; 2 skipped; 0 not processed.'* ]]
[[ -z "$reviewed" ]]
[[ "$ask_index" -eq 1 ]]
[[ ${#local_marks[@]} -eq 2 ]]
[[ -f "$local_dir/a.txt" && -f "$local_dir/$newline_name" ]]
[[ ! -e SHOULD-NOT-EXIST ]]

# Failures continue; success is unmarked, failure remains marked.
conflicts='{"Entries":[]}'
dual_panel_transfer_entry() {
  DUAL_PANEL_TRANSFER_MESSAGE="test $3"
  [[ "$3" != a.txt ]]
}
answers=('y'); ask_index=0
dual_panel_run_batch cp local
[[ "$results" == *'1 completed; 1 failed; 0 skipped; 0 not processed.'* ]]
[[ "$ask_index" -eq 0 ]]
[[ "${local_marks[*]}" == a.txt ]]

# Cancellation at a conflict keeps all unprocessed entries.
local_marks=(); local_mark_types=()
dual_panel_mark_entry local a.txt 0
dual_panel_mark_entry local b.txt 0
conflicts='{"Entries":[{"Name":"a.txt","Type":0,"Size":1}]}'
answers=('y' 'c'); ask_index=0
dual_panel_run_batch mv local
[[ "$results" == *'0 completed; 0 failed; 0 skipped; 2 not processed.'* ]]
[[ ${#local_marks[@]} -eq 2 ]]

# Restore real helpers. Local recursion is authorized only by batch confirmation.
source "$BASE_DIR/lib/dual-pane-ui.sh"
dual_panel_batch_view() {
  if [[ "$1" == 'Batch Review' ]]; then reviewed="$2"; else results="$2"; fi
}
dual_panel_batch_ask() {
  DUAL_PANEL_BATCH_ANSWER="${answers[$ask_index]:-}"
  ask_index=$((ask_index+1))
}
local_marks=(); local_mark_types=()
dual_panel_mark_entry local folder 1
dual_panel_mark_entry local link 2
answers=('n'); ask_index=0
dual_panel_run_batch rm local
[[ -f "$local_dir/folder/child" && -L "$local_dir/link" ]]
answers=('v' 'y'); ask_index=0; results=''; reviewed=''
dual_panel_run_batch rm local
[[ "$reviewed" == *'folder'* && "$reviewed" == *'link'* ]]
[[ -z "$results" && "$message" == *'2 completed; 0 failed'* ]]
[[ ! -e "$local_dir/folder" && ! -L "$local_dir/link" && -f "$local_dir/a.txt" ]]
[[ ${#local_marks[@]} -eq 0 ]]

# Excluding a link from a copy retains its mark.
ln -s "$local_dir/a.txt" "$local_dir/link"
dual_panel_mark_entry local link 2
answers=('e'); ask_index=0
dual_panel_run_batch cp local
[[ "$results" == *'0 completed; 0 failed; 1 skipped; 0 not processed.'* ]]
[[ "${local_marks[*]}" == link ]]

# MFS batch removals use only the fake API and reject changed types.
mfs_names=(remote folder stale)
mfs_types=(0 1 0)
mfs_sizes=(1 0 0)
dual_panel_mark_entry mfs remote 0
dual_panel_mark_entry mfs folder 1
dual_panel_mark_entry mfs stale 0
ipfs_run() {
  printf '%q ' "$@" >> "$log"; printf '\n' >> "$log"
  case "$1 $2" in
    'files ls') printf '%s' '{"Entries":[{"Name":"remote","Type":0,"Size":1},{"Name":"folder","Type":1,"Size":0},{"Name":"stale","Type":1,"Size":0}]}' ;;
    'files rm') return 0 ;;
    *) return 99 ;;
  esac
}
answers=('y'); ask_index=0
dual_panel_run_batch rm mfs
[[ "$results" == *'2 completed; 1 failed; 0 skipped; 0 not processed.'* ]]
[[ "${mfs_marks[*]}" == stale ]]
grep -F 'files rm /dest/remote' "$log" >/dev/null
grep -F 'files rm -r /dest/folder' "$log" >/dev/null
if grep -F 'files rm /dest/stale' "$log" >/dev/null; then exit 1; fi

# Real move helpers, simulated IPFS: originals are removed only after copying.
local_marks=(); local_mark_types=(); mfs_marks=(); mfs_mark_types=()
printf move > "$local_dir/move-a"
printf move > "$local_dir/move-b"
dual_panel_mark_entry local move-a 0
dual_panel_mark_entry local move-b 0
remote_listing='{"Entries":[]}'
ipfs_run() {
  printf '%q ' "$@" >> "$log"; printf '\n' >> "$log"
  case "$1 $2" in
    'files ls') printf '%s' "$remote_listing" ;;
    'add '*) printf 'bafyFakeCID\n' ;;
    'files cp') return 0 ;;
    'files stat') printf 'bafyFakeCID' ;;
    'get '*)
      local output=''
      shift 2
      while (( $# )); do
        if [[ "$1" == -o ]]; then output="$2"; shift; fi
        shift
      done
      printf download > "$output"
      ;;
    'files rm') [[ "${@: -1}" != /dest/remote-fail ]] ;;
    *) return 99 ;;
  esac
}
answers=('y'); ask_index=0; results=''
dual_panel_run_batch mv local
[[ "$message" == *'2 completed; 0 failed'* && -z "$results" ]]
[[ "$ask_index" -eq 1 ]]
[[ ! -e "$local_dir/move-a" && ! -e "$local_dir/move-b" ]]
[[ ${#local_marks[@]} -eq 0 ]]
dual_panel_mark_entry local a.txt 0
answers=('n'); ask_index=0; results=''
dual_panel_run_batch cp local
[[ "$ask_index" -eq 0 && -z "$results" ]]
[[ "$message" == *'1 completed; 0 failed; 0 skipped; 0 not processed.'* ]]
[[ "$DUAL_PANEL_BATCH_SUMMARY" == "$message" ]]
[[ -f "$local_dir/a.txt" && ${#local_marks[@]} -eq 0 ]]
remote_listing='{"Entries":[{"Name":"remote-fail","Type":0,"Size":1},{"Name":"remote-ok","Type":0,"Size":1}]}'
dual_panel_mark_entry mfs remote-fail 0
dual_panel_mark_entry mfs remote-ok 0
answers=('y'); ask_index=0
dual_panel_run_batch mv mfs
[[ "$results" == *'1 completed; 1 failed'* ]]
[[ -f "$local_dir/remote-fail" && -f "$local_dir/remote-ok" ]]
[[ "${mfs_marks[*]}" == remote-fail ]]

# If the source cannot be queried, none of the marked operations may start.
(
  mfs_marks=(); mfs_mark_types=()
  dual_panel_mark_entry mfs unavailable 0
  unavailable_log="$work/unavailable.log"
  ipfs_run() { printf '%s\n' "$*" >> "$unavailable_log"; return 1; }
  for unavailable_action in cp mv rm; do
    : > "$unavailable_log"
    answers=('y'); ask_index=0
    dual_panel_run_batch "$unavailable_action" mfs
    [[ "$message" == *'Could not verify the batch source; nothing was changed.'* ]]
    [[ "${mfs_marks[*]}" == unavailable ]]
    [[ $(<"$unavailable_log") == 'files ls -l --enc=json /dest' ]]
    [[ ! -e "$local_dir/unavailable" ]]
  done
)

# Large selections are in-memory only, with linear bulk mark/count/prune work.
(
  local_names=('..'); local_types=(3); local_sizes=(0)
  local_marks=(); local_mark_types=()
  for ((i=0; i<2000; i++)); do
    local_names+=("file-$i"); local_types+=(0); local_sizes+=(1)
  done
  dual_panel_mark_visible local add
  [[ ${#local_marks[@]} -eq 2000 ]]
  local_all_names=("${local_names[@]}")
  local_names=('..' file-1999); local_types=(3 0)
  [[ $(dual_panel_mark_counts local) == '2000 marked (1999 hidden)' ]]
  dual_panel_mark_visible local toggle
  [[ ${#local_marks[@]} -eq 1999 ]]
  local_all_names=(file-0)
  dual_panel_prune_marks local
  [[ "${local_marks[*]}" == file-0 ]]
)
echo 'OK: marks survive filtering/sorting; safe batch conflicts, failures, cancellation, links and recursive deletion.'
