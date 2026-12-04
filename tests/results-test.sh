#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/results.sh"
output=$(ui_show_result Test printf 'resultado\n')
[[ "$output" == resultado ]]
fail() { printf 'error esperado'; return 7; }
status=0
output=$(ui_show_result Test fail) || status=$?
[[ "$status" == 7 && "$output" == 'error esperado' ]]
echo 'OK: resultado y errores preservados sin terminal.'
