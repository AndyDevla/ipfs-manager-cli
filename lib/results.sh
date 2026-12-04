#!/bin/bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/keys.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/screen.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/theme.sh"

# Para consultas de salida finita: mantener el resultado, sin repetir el comando.
ui_show_result() (
  local title="$1" status=0 rows cols width height offset=0 line i key_status
  local frame UI_SCREEN_GEOMETRY="" heading padding work active=false last_width=0 count=1 nested="${UI_RESULT_NESTED:-0}"
  local formatter="${UI_RESULT_FORMATTER:-}" formatted=false original=false snapshot help
  local -a visible=() UI_SCREEN_LINES=()
  ui_theme_init
  local reset="$UI_RESET" accent="$UI_ACCENT" title_color="$UI_TITLE" status_color badge
  shift
  umask 077
  work=$(mktemp -d "${TMPDIR:-/tmp}/ipfs-result.XXXXXXXX") || return 1
  trap 'rm -rf -- "$work"; if [[ "$active" == true ]]; then printf "\033[0m\033[?25h"; [[ "$nested" == 1 ]] || printf "\033[?1049l"; fi' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  "$@" > "$work/output" 2>&1 || status=$?
  snapshot="$work/output"
  if (( status == 0 )) && [[ -n "$formatter" ]] && declare -F "$formatter" >/dev/null; then
    if "$formatter" "$work/output" > "$work/formatted" 2>/dev/null &&
       [[ -s "$work/formatted" ]]; then
      formatted=true
      snapshot="$work/formatted"
    fi
  fi
  if [[ ! -t 0 || ! -t 1 || -z "${TERM:-}" || "$TERM" == dumb ]]; then
    cat "$snapshot"
    return "$status"
  fi
  badge='[OK] Completed'; status_color="$UI_SUCCESS"
  (( status == 0 )) || { badge="[ERROR] Exit code: $status"; status_color="$UI_ERROR"; }
  active=true
  [[ "$nested" == 1 ]] || printf '\033[?1049h'
  printf '\033[?25l'
  while true; do
    rows=24; cols=80
    read -r rows cols < <(stty size 2>/dev/null) || { rows=24; cols=80; }
    (( rows > 0 )) || rows=24
    (( cols >= 20 )) || cols=80
    width=$((cols-1)); height=$((rows-5)); (( height > 0 )) || height=1
    if (( width != last_width )); then
      # Keep only visible lines in memory; rewrap the snapshot on width changes.
      : > "$work/wrapped"
      while IFS= read -r line || [[ -n "$line" ]]; do
        while (( ${#line} > width )); do
          printf '%s\n' "${line:0:width}" >> "$work/wrapped"
          line="${line:width}"
        done
        printf '%s\n' "$line" >> "$work/wrapped"
      done < "$snapshot"
      [[ -s "$work/wrapped" ]] || printf '(No output)\n' > "$work/wrapped"
      count=$(wc -l < "$work/wrapped")
      last_width=$width
    fi
    (( offset < count )) || offset=$((count-1))
    (( offset >= 0 )) || offset=0
    mapfile -t visible < <(sed -n "$((offset+1)),$((offset+height))p" "$work/wrapped")
    heading="${title:0:width}"; padding=$(((width-${#heading})/2))
    frame=$(
      printf '%s%*s%s%*s%s\n\n' "$title_color" "$padding" '' "$heading" "$((width-padding-${#heading}))" '' "$reset"
      for ((i=0; i<height; i++)); do
        printf '%s\n' "${visible[$i]:-}"
      done
      help='↑↓ / PgUp PgDn scroll | Home/End | Q / Esc back'
      if [[ "$formatted" == true ]]; then
        if [[ "$original" == true ]]; then help='R: formatted | Arrows/PgUp/PgDn | Home/End | Q / Esc back'
        else help='R: original JSON | Arrows/PgUp/PgDn | Home/End | Q / Esc back'; fi
      fi
      printf '%s%.*s%s\n' "$accent" "$width" "$help" "$reset"
      printf '%s%.*s%s' "$status_color" "$width" "Line $((offset+1))/$count | $badge" "$reset"
    )
    ui_render_frame "$frame" "$rows:$cols"
    if ui_read_key; then :; else key_status=$?; (( key_status > 128 )) && continue; return "$status"; fi
    case "$UI_KEY" in
      r)
        if [[ "$formatted" == true ]]; then
          if [[ "$original" == true ]]; then
            original=false; snapshot="$work/formatted"
          else original=true; snapshot="$work/output"; fi
          last_width=0; offset=0
        fi ;;
      q|escape) return "$status" ;;
      up|k) (( offset > 0 )) && offset=$((offset-1)) ;;
      down|j) (( offset+height < count )) && offset=$((offset+1)) ;;
      pageup) offset=$((offset-height)); (( offset >= 0 )) || offset=0 ;;
      pagedown) offset=$((offset+height)); (( offset+height <= count )) || offset=$((count-height)); (( offset >= 0 )) || offset=0 ;;
      home) offset=0 ;;
      end) offset=$((count-height)); (( offset >= 0 )) || offset=0 ;;
    esac
  done
)
