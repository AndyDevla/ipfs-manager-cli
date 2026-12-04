#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/menu.sh"
ui_is_yes y
ui_is_yes Y
for answer in '' n N s S $'\e'; do
  if ui_is_yes "$answer"; then exit 1; fi
done
MENU_MODE=numeric
ui_menu_select Test 1 context 1 Uno 2 Dos 0 Volver <<< '2' >/dev/null
[[ "$MENU_SELECTED" == 2 ]]
ui_menu_select Test 1 context 1 Uno 2 Dos 0 Volver <<< '' >/dev/null
[[ "$MENU_SELECTED" == 1 ]]
ui_menu_select Test 1 context 1 Uno 2 Dos 0 Volver <<< $'invalid\n0' >/dev/null
[[ "$MENU_SELECTED" == 0 ]]
if ui_menu_select Test 1 context 1 Uno 0 Volver </dev/null >/dev/null; then exit 1; fi
[[ -z "$MENU_SELECTED" ]]
ui_menu_select Test 0 context '!7' 'Uninstall' 0 Back <<< '7' >/dev/null
[[ "$MENU_SELECTED" == 7 ]]
output=$(ui_menu_select Test 0 context '!7' 'Neutral label' 8 'Delete label not tagged' 0 Back <<< '0')
[[ "$output" == *'[!] Neutral label'* && "$output" != *'[!] Delete label not tagged'* ]]
UI_MENU_CONFIRM_PROMPT=test_confirm_prompt
test_confirm_prompt() { [[ "$1" != 7 ]] || printf 'Confirm test action?'; return 0; }
for input in $'7\n\n0' $'7\nn\n0' $'7\n\e\n0'; do
  ui_menu_select Test 0 context '!7' Action 0 Back <<< "$input" >/dev/null
  [[ "$MENU_SELECTED" == 0 ]]
done
ui_menu_select Test 0 context '!7' Action 0 Back <<< $'7\nY' >/dev/null
[[ "$MENU_SELECTED" == 7 ]]
if ui_menu_select Test 0 context '!7' Action 0 Back <<< '7' >/dev/null; then exit 1; fi
[[ -z "$MENU_SELECTED" ]]
output=$(ui_menu_select Test 0 context '!7' Action 0 Back <<< $'7\nn\n0')
[[ "$output" == *'Confirm test action?'* && "$output" != *'Invalid option.'* ]]
unset UI_MENU_CONFIRM_PROMPT
echo 'OK: menú numérico, opción predeterminada, validación y EOF.'
