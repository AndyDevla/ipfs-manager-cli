#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/theme.sh"
NO_COLOR=""
ui_theme_init
[[ -n "$UI_TITLE" && "$UI_FILE_SIZE" == $'\033[33m' && "$UI_SUCCESS" != "$UI_ERROR" && "$UI_WARNING" != "$UI_SUCCESS" ]]
NO_COLOR=1
ui_theme_init
[[ -z "$UI_TITLE$UI_ACCENT$UI_FILE_SIZE$UI_WARNING$UI_ERROR$UI_SUCCESS" ]]
[[ -n "$UI_SELECTED" ]]
ui_is_yes y
ui_is_yes Y
for answer in '' n N s S yes no $'\e'; do
  if ui_is_yes "$answer"; then exit 1; fi
done
echo 'OK: shared palette, NO_COLOR, affirmative Y/N and safe defaults.'
