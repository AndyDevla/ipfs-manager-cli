#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/mfs-ui.sh"
header() { :; }
pause() { :; }
answers=(1 A 1 0)
index=0
ask() { printf -v "$2" '%s' "${answers[$index]}"; index=$((index+1)); }
visited=false
ipfs_run() {
  case "$1 $2" in
    'files ls')
      [[ "$5" == / ]] || { [[ "$5" == '/dir with spaces' ]]; visited=true; }
      printf '{"Entries":[{"Name":"dir with spaces","Type":1,"Size":0}]}' ;;
    'files stat')
      [[ "$3" == '/dir with spaces' ]]
      printf 'CID: test\n' ;;
    *) echo "Operación inesperada" >&2; return 1 ;;
  esac
}
navegar_mfs >/dev/null
[[ "$index" == 4 ]]
echo "OK: navegación JSON, rutas con espacios y acción de información."
