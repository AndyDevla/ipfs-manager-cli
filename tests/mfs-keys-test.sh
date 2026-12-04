#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/mfs-ui.sh"
check_key() {
  local result
  result=$(printf '%s' "$1" | { mfs_read_key; printf '%s' "$MFS_KEY"; })
  [[ "$result" == "$2" ]]
}
check_key $'\e[A' up
check_key $'\eOB' down
check_key $'\e[5~' pageup
check_key $'\e[6~' pagedown
check_key $'\e[5;2~' pageup
check_key $'\e[6;2~' pagedown
check_key $'\177' parent
check_key $'\n' enter
check_key D d
check_key $'\e' escape
if mfs_read_key < /dev/null; then exit 1; fi
echo "OK: flechas, páginas, teclas de acción, Enter, Escape y EOF."
