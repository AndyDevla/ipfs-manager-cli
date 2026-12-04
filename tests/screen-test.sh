#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/screen.sh"
work=$(mktemp -d /tmp/opencode/screen-test.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
UI_SCREEN_GEOMETRY=""
UI_SCREEN_LINES=()
ui_render_frame $'Title\n> One\n  Two' 24:80 > "$work/initial"
grep -Fq $'\033[2J' "$work/initial"
ui_render_frame $'Title\n> One\n  Two' 24:80 > "$work/idle"
[[ ! -s "$work/idle" ]]
ui_render_frame $'Title\n  One\n> Two' 24:80 > "$work/selection"
if grep -Fq $'\033[2J' "$work/selection"; then exit 1; fi
if grep -Fq Title "$work/selection"; then exit 1; fi
grep -Fq $'\033[2;1H' "$work/selection"
grep -Fq $'\033[3;1H' "$work/selection"
ui_render_frame Title 24:80 > "$work/shrink"
grep -Fq $'\033[3;1H\033[0m\033[K' "$work/shrink"
ui_render_frame Title 24:90 > "$work/resize"
grep -Fq $'\033[2J' "$work/resize"
echo 'OK: reposo sin salida, redibujado por líneas, limpieza y redimensionamiento.'
