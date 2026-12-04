#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/dual-pane-ui.sh"
work=$(mktemp -d /tmp/opencode/download-progress.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/staging" "$work/staging/777"
printf abcdef > "$work/staging/123"
printf abcd > "$work/staging/456"
printf '%100s' '' > "$work/staging/get.stdout"
printf '%100s' '' > "$work/staging/get.stderr"
printf '%100s' '' > "$work/staging/123-not-payload"
printf '%100s' '' > "$work/external"
ln -s "$work/external" "$work/staging/888"
printf '%100s' '' > "$work/staging/777/nested"
received=0
download_progress_bytes "$work/staging" received
[[ "$received" -eq 6 ]]
mv "$work/staging/123" "$work/staging/content"
download_progress_bytes "$work/staging" received
[[ "$received" -eq 6 ]]
ln -s "$work/external" "$work/staging/999"
download_progress_bytes "$work/staging" received
[[ "$received" -eq 6 ]]
DUAL_PANEL_TRANSFER_PROGRESS_FILE="$work/progress"
dual_panel_transfer_progress_write cp 6 12 download 29
[[ $(<"$work/progress") == 'COPY 50% (6 B/12 B)' ]]
dual_panel_transfer_progress_write cp 6 12 download 30
[[ $(<"$work/progress") == *'No advance: 30s'* ]]
[[ $(<"$work/progress") != *'100%'* ]]
dual_panel_transfer_progress_write cp 12 12 download 0
[[ $(<"$work/progress") == 'COPY 99% (12 B/12 B)' ]]
dual_panel_transfer_progress_write mv 6 0 download 60
[[ $(<"$work/progress") == 'MOVE 6 B | No advance: 60s' ]]
dual_panel_transfer_progress_write cp 6 invalid download 0
[[ $(<"$work/progress") == 'COPY 6 B' ]]
echo 'OK: numeric/content payload bytes, no double-counting/logs/links/recursion, stall threshold and pre-completion cap.'
