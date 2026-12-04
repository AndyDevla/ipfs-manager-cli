#!/bin/bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/selectors.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/keys.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/screen.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/theme.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/results.sh"

# Escala decimal: 1 KB = 1000 bytes. También soporta unidades superiores.
mfs_human_size() {
  jq -nr --arg size "${1:-0}" '
    ($size | tonumber) as $bytes
    | ["B", "KB", "MB", "GB", "TB", "PB", "EB"] as $units
    | {value: $bytes, unit: 0}
    | until(.value < 1000 or .unit == 6; .value /= 1000 | .unit += 1)
    | if .unit == 0 then "\(.value) B"
      else "\((.value * 10 | round) / 10) \($units[.unit])" end
  '
}

navegar_mfs_numerico() {
  if ! command -v jq >/dev/null; then
    echo "[ERROR] The browser requires jq." >&2
    return 1
  fi
  local dir=/ listing sel entry name tipo target action dest cid answer i size
  local -a entries
  while true; do
    header
    printf 'MFS: %s\n' "$dir"
    if ! listing=$(ipfs_run files ls -l --enc=json "$dir"); then
      pause; return 1
    fi
    if ! jq -e '(.Entries == null) or (.Entries | type == "array")' <<< "$listing" >/dev/null; then
      echo "[ERROR] Invalid MFS response." >&2
      pause; return 1
    fi
    mapfile -t entries < <(jq -c '.Entries[]?' <<< "$listing")
    for i in "${!entries[@]}"; do
      name=$(jq -r '.Name' <<< "${entries[$i]}")
      tipo=$(jq -r 'if .Type == 1 then "DIR" else "FILE" end' <<< "${entries[$i]}")
      size=$(jq -r '.Size // 0' <<< "${entries[$i]}")
      if [[ "$tipo" == DIR ]]; then size="-"; else size=$(mfs_human_size "$size"); fi
      printf ' %3d) %-4s %10s  %q\n' "$((i+1))" "$tipo" "$size" "$name"
    done
    echo " ..) Parent   A) Current directory actions   0) Back"
    ask "Entry: " sel
    case "$sel" in
      0) return 0 ;;
      ..) dir=$(dirname -- "$dir"); continue ;;
      a|A) target="$dir"; tipo=DIR ;;
      *)
        [[ "$sel" =~ ^[0-9]{1,6}$ ]] || continue
        sel=$((10#$sel))
        (( sel >= 1 && sel <= ${#entries[@]} )) || continue
        entry="${entries[$((sel-1))]}"
        name=$(jq -r '.Name' <<< "$entry")
        target="${dir%/}/$name"
        if [[ $(jq -r '.Type' <<< "$entry") == 1 ]]; then
          dir="$target"; continue
        fi
        tipo=FILE ;;
    esac
    printf 'Selected: %s\n' "$target"
    echo " 1) Information/CID  2) Copy  3) Move  4) Download  5) Delete  0) Back"
    ask "Action: " action
    case "$action" in
      1) ui_show_result 'MFS Path Information' ipfs_run files stat "$target" ;;
      2|3)
        if browser_select mfs dir /; then
          dest="${BROWSER_SELECTED%/}/${target##*/}"
          printf 'Source: %q\nDestination: %q\n' "$target" "$dest"
          ask "Confirm operation? [y/N]: " answer
          if ui_is_yes "$answer"; then
            local transfer_action=cp is_dir=0
            [[ "$action" == 3 ]] && transfer_action=mv
            [[ "$tipo" == DIR ]] && is_dir=1
            if mfs_transfer "$transfer_action" "$target" "$dest" "$is_dir" && [[ "$action" == 3 && "$target" == "$dir" ]]; then
              dir=$(dirname -- "$dir")
            fi
          fi
        fi ;;
      4)
        if UI_PICKER_NESTED=1 browser_select local dir "${HOME:-/}"; then
          dest="${BROWSER_SELECTED%/}/${target##*/}"
          if cid=$(ipfs_run files stat --format='<hash>' "$target"); then
            download_safe "/ipfs/$cid" "$dest"
          fi
        fi ;;
      5)
        if [[ "$target" == / ]]; then
          echo "[ERROR] Deleting the MFS root is not allowed."
        else
          echo "[WARN] Removing MFS references does not remove pins or free blocks immediately."
          ask "Delete $target? [y/N]: " answer
          if ui_is_yes "$answer"; then
            if [[ "$tipo" == DIR ]]; then
              if ipfs_run files rm -r "$target" && [[ "$target" == "$dir" ]]; then
                dir=$(dirname -- "$dir")
              fi
            else
              ipfs_run files rm "$target"
            fi
          fi
        fi ;;
      0) continue ;;
    esac
    pause
  done
}

# read desactiva el eco solo mientras espera: no dejamos stty en modo raw.
mfs_read_key() {
  MFS_KEY=""
  ui_read_key "${1:-1}" || return "$?"
  MFS_KEY="$UI_KEY"
}

navegar_mfs_terminal() (
  local mode="${1:-explore}" backend="${2:-mfs}" dir="${3:-/}"
  local listing selected=0 offset=0 refresh=true key rows cols height
  local i name tipo size target action dest cid answer message="" status
  local frame UI_SCREEN_GEOMETRY="" display_title
  local -a UI_SCREEN_LINES=()
  local title='IPFS Manager - MFS' padding width
  if [[ "$mode" != explore ]]; then
    exec 3>&1
    exec 1>&2
    title="Select $backend ($mode)"
  fi
  ui_theme_init
  local reset="$UI_RESET" title_color="$UI_TITLE"
  local folder_color="$UI_ACCENT" muted_color="$UI_MUTED"
  local path_color="$UI_ACCENT" selected_color="$UI_SELECTED"
  local warning_color="$UI_WARNING"
  local -a entries labels names types
  trap 'printf "\033[0m\033[?25h\033[?1049l"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  printf '\033[?1049h\033[?25l'
  while true; do
    if [[ "$refresh" == true ]]; then
      if ! listing=$(browser_list "$backend" "$dir" 2>/dev/null); then
        printf '\033[2J\033[H\033[?25h[ERROR] Could not list directory: %q\n' "$dir"
        pause; return 1
      fi
      if ! jq -e 'type == "object" and ((.Entries == null) or
        (.Entries | type == "array" and all(.[];
          (.Name | type == "string" and length > 0 and . != "." and . != ".." and (contains("/") | not))
          and (.Type | type == "number") and ((.Size // 0) | type == "number"))))' <<< "$listing" >/dev/null; then
        printf '\033[2J\033[H\033[?25h[ERROR] Invalid MFS response.\n'
        pause; return 1
      fi
      mapfile -t entries < <(jq -c '.Entries[]?' <<< "$listing")
      names=(); types=(); labels=()
      for i in "${!entries[@]}"; do
        name=$(jq -r '.Name + "\u0001"' <<< "${entries[$i]}")
        name="${name%$'\001'}"
        tipo=$(jq -r '.Type' <<< "${entries[$i]}")
        size=$(jq -r '.Size // 0' <<< "${entries[$i]}")
        names+=("$name"); types+=("$tipo")
        if [[ "$tipo" == 1 ]]; then
          printf -v name 'DIR   %10s  %q' '-' "$name"
        else
          size=$(mfs_human_size "$size")
          printf -v name 'FILE  %10s  %q' "$size" "$name"
        fi
        labels+=("$name")
      done
      (( selected < ${#entries[@]} )) || selected=$((${#entries[@]}-1))
      (( selected >= 0 )) || selected=0
      refresh=false
    fi
    rows=24; cols=80
    read -r rows cols < <(stty size 2>/dev/null) || { rows=24; cols=80; }
    (( rows > 0 )) || rows=24
    (( cols > 0 )) || cols=80
    (( rows >= 10 )) || rows=10
    (( cols >= 20 )) || cols=20
    height=$((rows-7))
    (( selected >= offset )) || offset=$selected
    (( selected < offset+height )) || offset=$((selected-height+1))
    width=$((cols-1))
    display_title="${title:0:width}"
    padding=$(((width-${#display_title})/2))
    (( padding >= 0 )) || padding=0
    frame=$(
    printf '%s%*s%s%*s%s\n' "$title_color" "$padding" '' "$display_title" "$((width-padding-${#display_title}))" '' "$reset"
    printf -v name '%q' "$dir"
    printf '%s%.*s%s\n' "$path_color" "$width" "Path: $name" "$reset"
    printf '%s%-*.*s%s\n' "$muted_color" "$width" "$width" 'Type        Size  Name' "$reset"
    for ((i=offset; i<offset+height && i<${#entries[@]}; i++)); do
      if (( i == selected )); then
        printf '%s' "$selected_color"
      elif [[ "${types[$i]}" == 1 ]]; then
        printf '%s' "$folder_color"
      fi
      printf '%-*.*s%s\n' "$width" "$width" "${labels[$i]}" "$reset"
    done
    for ((; i<offset+height; i++)); do printf '\n'; done
    printf '%s%.*s%s\n' "$path_color" "$width" '↑↓/J K select | Enter open | Backspace parent | Q exit' "$reset"
    if [[ "$mode" == explore ]]; then
      printf '%s%.*s%s\n' "$muted_color" "$width" 'I info | C copy | M move | R rename | D delete | G get | L reload' "$reset"
    else
      printf '%s%.*s%s\n' "$muted_color" "$width" 'Enter open/select file | S select current folder | Q/Esc cancel' "$reset"
    fi
    printf '%s%.*s%s\n' "$warning_color" "$width" "$message" "$reset"
    )
    ui_render_frame "$frame" "$rows:$cols"
    if mfs_read_key; then
      :
    else
      status=$?
      # read -t permite redibujar al cambiar el tamaño; EOF no produce bucle.
      (( status > 128 )) || return 0
      continue
    fi
    key="$MFS_KEY"
    case "$key" in
      q|escape) return 0 ;;
      up|k) (( selected > 0 )) && selected=$((selected-1)); continue ;;
      down|j) (( selected+1 < ${#entries[@]} )) && selected=$((selected+1)); continue ;;
      pageup) selected=$((selected-height)); (( selected >= 0 )) || selected=0; continue ;;
      pagedown) selected=$((selected+height)); (( selected < ${#entries[@]} )) || selected=$((${#entries[@]}-1)); (( selected >= 0 )) || selected=0; continue ;;
      home) selected=0; continue ;;
      end) selected=$((${#entries[@]}-1)); (( selected >= 0 )) || selected=0; continue ;;
      parent) dir=$(dirname -- "$dir"); selected=0; offset=0; refresh=true; continue ;;
      l) refresh=true; continue ;;
      s)
        if [[ "$mode" == dir || "$mode" == any ]]; then printf '%s\001' "$dir" >&3; return 0; fi
        continue ;;
    esac
    (( ${#entries[@]} > 0 )) || { message="Empty directory."; continue; }
    target="${dir%/}/${names[$selected]}"
    tipo="${types[$selected]}"
    if [[ "$key" == enter && "$tipo" == 1 ]]; then
      dir="$target"; selected=0; offset=0; refresh=true; continue
    fi
    if [[ "$mode" != explore ]]; then
      if [[ "$key" == enter && "$mode" != dir ]]; then printf '%s\001' "$target" >&3; return 0; fi
      continue
    fi
    case "$key" in enter|i|c|m|r|d|g) ;; *) continue ;; esac
    UI_SCREEN_GEOMETRY=""
    printf '\033[2J\033[H\033[?25hSelected: %q\n\n' "$target"
    status=0
    case "$key" in
      enter|i) UI_RESULT_NESTED=1 ui_show_result 'MFS Path Information' ipfs_run files stat "$target" || status=$? ;;
      c|m|r)
        if [[ "$key" == r ]]; then
          ask "New name (no /): " dest
          if [[ -z "$dest" || "$dest" == */* || "$dest" == . || "$dest" == .. ]]; then
            echo "[ERROR] Invalid name."; status=1
          else dest="${dir%/}/$dest"; fi
        else
          if UI_PICKER_NESTED=1 browser_select mfs dir "$dir"; then
            dest="${BROWSER_SELECTED%/}/${names[$selected]}"
            printf '\033[2J\033[H\033[?25hSource: %q\nDestination: %q\n' "$target" "$dest"
            ask "Confirm operation? [y/N]: " answer
            ui_is_yes "$answer" || status=1
          else status=1; echo 'Cancelled.'; fi
        fi
        if (( status == 0 )); then
          action=mv; [[ "$key" == c ]] && action=cp
          mfs_transfer "$action" "$target" "$dest" "$tipo" || status=$?
        fi ;;
      d)
        [[ "$tipo" == 1 ]] && echo "[WARN] The entire directory and its MFS references will be removed."
        echo "This does not remove pins or free blocks immediately."
        ask "Confirm deletion of the selection? [y/N]: " answer
        if ui_is_yes "$answer"; then
          if [[ "$tipo" == 1 ]]; then
            ipfs_run files rm -r "$target" || status=$?
          else ipfs_run files rm "$target" || status=$?; fi
        else echo "Cancelled."; fi ;;
      g)
        if UI_PICKER_NESTED=1 browser_select local dir "${HOME:-/}"; then
          dest="${BROWSER_SELECTED%/}/${names[$selected]}"
        else status=1; fi
        if (( status == 0 )) && cid=$(ipfs_run files stat --format='<hash>' "$target"); then
          download_safe "/ipfs/$cid" "$dest" || status=$?
        else status=1; fi ;;
    esac
    pause
    printf '\033[?25l'
    message=""; (( status == 0 )) || message="[WARN] Operation failed or was cancelled; see the reported details."
    refresh=true
  done
)

navegar_mfs() {
  if [[ -t 0 && -t 1 && -n "${TERM:-}" && "$TERM" != dumb && "${MFS_BROWSER_MODE:-}" != numeric ]]; then
    if ! command -v jq >/dev/null; then
      echo "[ERROR] The browser requires jq." >&2
      return 1
    fi
    navegar_mfs_terminal
  else
    navegar_mfs_numerico
  fi
}
