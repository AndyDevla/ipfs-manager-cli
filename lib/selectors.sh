#!/bin/bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/picker.sh"

# Ambos proveedores entregan el mismo formato JSON al panel.
browser_list() {
  local backend="$1" dir="$2" listing
  if [[ "$backend" == mfs ]]; then
    listing=$(ipfs_run files ls -l --enc=json "$dir") || return 1
    # Validate and sanitize in one pass so large MFS directories are not parsed
    # repeatedly before the dual-pane browser can display them.
    jq -c -e '
      def valid_entry:
        (.Name | type == "string" and length > 0 and (contains("/") | not))
        and (.Type | type == "number")
        and ((.Size // 0) | type == "number");
      if type == "object" and has("Entries") and
        (.Entries == null or
          (.Entries | type == "array" and all(.[]; valid_entry)))
      then
        if (.Entries | type) == "array" then
          .Entries |= map(select(.Name != "." and .Name != ".."))
        else . end
      else empty end
    ' <<< "$listing"
  else
    (
      [[ -d "$dir" && -r "$dir" && -x "$dir" ]] || return 1
      shopt -s nullglob dotglob
      local path type size name
      for path in "${dir%/}"/*; do
        name="${path##*/}"; size=0; type=0
        if [[ -d "$path" ]]; then type=1
        elif [[ -f "$path" ]]; then size=$(stat -Lc %s -- "$path") || return 1
        else continue; fi
        jq -cn --arg name "$name" --argjson type "$type" --argjson size "$size" \
          '{Name:$name, Type:$type, Size:$size}' || return 1
      done
    ) | jq -s '{Entries:sort_by(.Type != 1, .Name)}'
    return "${PIPESTATUS[0]}"
  fi
}

ui_picker_list() { browser_list "$@"; }

browser_select_numeric() { MENU_MODE=numeric ui_picker "$@"; }

# Resultado en BROWSER_SELECTED; cancelar/fallar deja el resultado vacío.
browser_select() {
  local result
  BROWSER_SELECTED=''
  command -v jq >/dev/null || { echo '[ERROR] jq is required.' >&2; return 1; }
  result=$(ui_picker "$@") || return 1
  BROWSER_SELECTED="${result%$'\001'}"
}

# Canonicalización lexical MFS: también impide evadir las validaciones con ../.
mfs_normalize() {
  local path="$1" part output=""; local -a parts stack=()
  [[ "$path" == /* && "$path" != *$'\n'* ]] || return 1
  IFS=/ read -r -a parts <<< "$path"
  for part in "${parts[@]}"; do
    case "$part" in
      ''|.) ;;
      ..) (( ${#stack[@]} > 0 )) && unset 'stack[${#stack[@]}-1]' ;;
      *) stack+=("$part") ;;
    esac
  done
  for part in "${stack[@]}"; do output+="/$part"; done
  printf '%s' "${output:-/}"
}

mfs_transfer() {
  local action="$1" src="$2" dest="$3" directory="$4" parent listing name
  [[ "$action" == cp || "$action" == mv ]] || return 1
  src=$(mfs_normalize "$src") && dest=$(mfs_normalize "$dest") || return 1
  if [[ "$src" == / || "$src" == "$dest" || "$dest" == / ||
        ( "$directory" == 1 && "$dest" == "$src/"* ) ]]; then
    echo '[ERROR] Invalid source/destination: root, identical paths or a destination inside the source are not allowed.' >&2
    return 1
  fi
  parent=$(dirname -- "$dest"); name="${dest##*/}"
  listing=$(browser_list mfs "$parent") || return 1
  if jq -e --arg name "$name" 'any(.Entries[]?; .Name == $name)' <<< "$listing" >/dev/null; then
    echo '[ERROR] An entry with that name already exists; rename or cancel.' >&2
    return 1
  fi
  ipfs_run files "$action" "$src" "$dest"
}
