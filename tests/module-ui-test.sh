#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/module-ui.sh"
COLUMNS=40
ui_module_init 'Kubo Installer'
[[ "$UI_MODULE_TTY" == false && -z "$UI_MODULE_TITLE$UI_MODULE_INFO$UI_MODULE_OK" ]]
[[ $(ui_module_width) == 39 ]]
output=$(ui_module_header; ui_module_section 'Checking Dependencies';
  ui_module_info 'Checking tools'; ui_module_ok 'curl available';
  ui_module_warn 'Sample warning'; ui_module_error 'Sample error';
  ui_module_summary 'Summary' Version 0.43.1 Log /example/install.log)
[[ "$output" == *'Kubo Installer'* && "$output" == *'Checking Dependencies'* ]]
[[ "$output" == *'[INFO]'* && "$output" == *'[OK]'* && "$output" == *'[WARN]'* && "$output" == *'[ERROR]'* ]]
[[ "$output" == *'0.43.1'* && "$output" == *'/example/install.log'* ]]
[[ "$output" != *$'\033'* && "$output" != *'╔'* ]]
COLUMNS=20
output=$(ui_module_header; ui_module_section 'A long section title that must remain complete')
while IFS= read -r line; do (( ${#line} <= 19 )); done <<< "$output"
COLUMNS=invalid
[[ $(ui_module_width) == 79 ]]
NO_COLOR=1
ui_module_init 'Kubo Installer'
[[ -z "$UI_MODULE_TITLE$UI_MODULE_INFO$UI_MODULE_OK$UI_MODULE_WARN$UI_MODULE_ERROR" ]]
echo 'OK: stream-oriented headings, status badges, summary, narrow width and plain output.'
