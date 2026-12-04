#!/bin/bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/keys.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/screen.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/theme.sh"

ui_menu_wrap_message() {
  local text="$1" width="$2" line
  while IFS= read -r line || [[ -n "$line" ]]; do
    while (( ${#line} > width )); do
      printf '%s\n' "${line:0:width}"
      line="${line:width}"
    done
    printf '%s\n' "$line"
  done <<< "$text"
}

# title, default key, context, then key/label pairs. No action is executed here.
ui_menu_select_impl() {
  local title="$1" default="$2" context="$3"
  shift 3
  local -a keys=() labels=() sensitive=()
  local i selected=0 choice status width=80 rows=24 padding line prefix next
  local offset=0 height separator marker row_color help_context
  local confirmation_enabled=false confirming=false confirm_yes=false
  local confirm_message='' pending_key='' candidate='' answer='' extra_footer=0 matched=false
  local input_enabled=false editing=false input_label='' input_value='' input_complete=false displayed_value
  local detail_offset=0 detail_height=1 detail_max=1 detail_scroll=false detail_line
  local -a confirm_lines=()
  local frame UI_SCREEN_GEOMETRY=""
  local -a UI_SCREEN_LINES=() context_lines=()
  mapfile -t context_lines <<< "${context:-Select an option to continue}"
  ui_theme_init
  local reset="$UI_RESET" accent="$UI_ACCENT" highlight="$UI_SELECTED"
  local title_color="$UI_TITLE" muted="$UI_MUTED"
  local danger="$UI_ERROR"
  # Opt-in only: the callback supplies a question, never performs an action.
  if [[ -n "${UI_MENU_CONFIRM_PROMPT:-}" ]] &&
     declare -F "$UI_MENU_CONFIRM_PROMPT" >/dev/null; then
    confirmation_enabled=true
    extra_footer=1
  fi
  MENU_SELECTED=""
  MENU_INPUT_VALUE=""
  if [[ -n "${UI_MENU_INPUT_PROMPT:-}" ]] &&
     declare -F "$UI_MENU_INPUT_PROMPT" >/dev/null; then
    input_enabled=true
    extra_footer=1
  fi
  (( $# > 0 && $# % 2 == 0 )) || return 1
  # Leading ! is explicit sensitivity metadata, stripped before dispatch.
  while (( $# > 0 )); do
    if [[ "$1" == !* ]]; then sensitive+=(true); keys+=("${1#!}")
    else sensitive+=(false); keys+=("$1"); fi
    labels+=("$2"); shift 2
  done
  for i in "${!keys[@]}"; do [[ "${keys[$i]}" == "$default" ]] && selected=$i; done
  if [[ ! -t 0 || ! -t 1 || -z "${TERM:-}" || "$TERM" == dumb || "${MENU_MODE:-}" == numeric ]]; then
    printf '%s\n%s\n' "$title" "$context"
    for i in "${!keys[@]}"; do
      marker=""; [[ "${sensitive[$i]}" == true ]] && marker='[!] '
      printf ' %2s) %s%s\n' "${keys[$i]}" "$marker" "${labels[$i]}"
    done
    while read -r -p "Select an option [$default]: " choice; do
      choice="${choice:-$default}"
      matched=false
      for i in "${!keys[@]}"; do
        if [[ "${choice,,}" == "${keys[$i],,}" ]]; then
          matched=true
          MENU_INPUT_VALUE=""
          if [[ "$input_enabled" == true ]]; then
            input_label=$("$UI_MENU_INPUT_PROMPT" "${keys[$i]}") || break
            if [[ -n "$input_label" ]]; then
              printf '%s ' "$input_label"
              IFS= read -r MENU_INPUT_VALUE || return 1
              [[ -n "$MENU_INPUT_VALUE" ]] || break
            fi
          fi
          if [[ "$confirmation_enabled" == true ]]; then
            confirm_message=$("$UI_MENU_CONFIRM_PROMPT" "${keys[$i]}" "$MENU_INPUT_VALUE") || break
            if [[ -n "$confirm_message" ]]; then
              printf '%s [y/N]: ' "$confirm_message"
              IFS= read -r answer || return 1
              ui_is_yes "$answer" || break
            fi
          fi
          MENU_SELECTED="${keys[$i]}"; return 0
        fi
      done
      [[ "$matched" == true ]] || echo 'Invalid option.'
    done
    return 1
  fi
  while true; do
    read -r rows width < <(stty size 2>/dev/null) || { rows=24; width=80; }
    (( rows > 0 )) || rows=24
    (( width > 0 )) || width=80
    (( width >= 20 )) || width=20
    width=$((width-1))
    if [[ "$confirming" == true ]]; then
      mapfile -t confirm_lines < <(ui_menu_wrap_message "$confirm_message" "$width")
      detail_max=$((rows-12-(${#context_lines[@]}-1)))
      (( detail_max > 1 )) || detail_max=2
      detail_scroll=false
      detail_height=${#confirm_lines[@]}
      if (( detail_height > detail_max )); then
        detail_height=$((detail_max-1))
        detail_scroll=true
      fi
      (( detail_offset <= ${#confirm_lines[@]}-detail_height )) ||
        detail_offset=$((${#confirm_lines[@]}-detail_height))
      (( detail_offset >= 0 )) || detail_offset=0
      extra_footer=$detail_height
      [[ "$detail_scroll" != true ]] || extra_footer=$((extra_footer+1))
    elif [[ "$confirmation_enabled" == true || "$input_enabled" == true ]]; then
      extra_footer=1
    fi
    height=$((rows-11-(${#context_lines[@]}-1)-extra_footer)); (( height > 0 )) || height=1
    (( selected >= offset )) || offset=$selected
    (( selected < offset+height )) || offset=$((selected-height+1))
    printf -v separator '%*s' "$width" ''; separator="${separator// /─}"
    line="${title:0:width}"; padding=$(((width-${#line})/2))
    frame=$(
    printf '%s%*s%s%*s%s\n\n' "$title_color" "$padding" '' "$line" "$((width-padding-${#line}))" '' "$reset"
    for help_context in "${context_lines[@]}"; do
      if [[ -n "${UI_MENU_CONTEXT_FORMATTER:-}" ]] &&
         declare -F "$UI_MENU_CONTEXT_FORMATTER" >/dev/null; then
        "$UI_MENU_CONTEXT_FORMATTER" "${help_context:0:width-1}"
      else
        printf ' %s%.*s%s\n' "$accent" "$((width-1))" "$help_context" "$reset"
      fi
    done
    printf '%s%s%s\n\n' "$muted" "$separator" "$reset"
    for ((i=offset; i<offset+height && i<${#keys[@]}; i++)); do
      marker='   '; row_color=""
      if [[ "${keys[$i]}" == 0 ]]; then
        printf '%s%s%s\n' "$muted" "$separator" "$reset"
        marker='<- '; row_color="$muted"
      elif [[ "${sensitive[$i]}" == true ]]; then
        marker='[!]'
      fi
      printf -v line '   %2s) %s %s' "${keys[$i]}" "$marker" "${labels[$i]}"
      if (( i == selected )); then
        row_color="$highlight"
        line=">${line:1}"
      fi
      # Clip/pad plain text first; ANSI sequences must not affect row width.
      printf -v line '%-*.*s' "$width" "$width" "$line"
      if [[ "${sensitive[$i]}" == true && -n "$danger" ]]; then
        line="${line/'[!]'/"$danger[!]$reset$row_color"}"
      fi
      printf '%s' "$row_color"
      printf '%s%s\n' "$line" "$reset"
    done
    printf '\n%s%s%s\n' "$muted" "$separator" "$reset"
    if [[ "$editing" == true ]]; then
      printf '%s%.*s%s\n' "$accent" "$width" "$input_label" "$reset"
      printf -v displayed_value '%q' "$input_value"
      if (( ${#displayed_value} > width-2 )); then displayed_value="${displayed_value: -$((width-2))}"; fi
      printf '> %.*s\n' "$((width-2))" "$displayed_value"
      printf '%s%.*s%s\n' "$muted" "$width" 'Enter Continue | Esc Cancel | Backspace Edit' "$reset"
    elif [[ "$confirming" == true ]]; then
      for ((detail_line=detail_offset; detail_line<detail_offset+detail_height; detail_line++)); do
        printf '%s%s%s\n' "$accent" "${confirm_lines[$detail_line]}" "$reset"
      done
      if [[ "$detail_scroll" == true ]]; then
        printf '%s%.*s%s\n' "$muted" "$width" "Details $((detail_offset+1))-$((detail_offset+detail_height))/${#confirm_lines[@]} | PgUp/PgDn" "$reset"
      fi
      if [[ "$confirm_yes" == true ]]; then
        printf '  No    %s[ Yes ]%s\n' "$highlight" "$reset"
      else
        printf '%s[ No ]%s    Yes\n' "$highlight" "$reset"
      fi
      printf '%s%.*s%s\n' "$muted" "$width" '←→ Select | Enter Confirm | Esc Cancel' "$reset"
    else
      (( extra_footer == 0 )) || printf '\n'
      printf '%s%.*s%s\n' "$accent" "$width" '↑↓ select | Enter execute | Key shortcut | Esc back/exit' "$reset"
      printf '%s%.*s%s\n' "$muted" "$width" "Option $((selected+1))/${#keys[@]} · [!] sensitive action" "$reset"
    fi
    )
    ui_render_frame "$frame" "$rows:$width"
    if ui_read_key 1 "$editing"; then :; else status=$?; (( status > 128 )) && continue; return 1; fi
    candidate=''
    input_complete=false
    if [[ "$editing" == true ]]; then
      case "$UI_KEY" in
        enter)
          [[ -n "$input_value" ]] || { editing=false; continue; }
          MENU_INPUT_VALUE="$input_value"
          input_complete=true
          candidate="$pending_key"
          editing=false ;;
        escape) editing=false; MENU_INPUT_VALUE=""; continue ;;
        parent) input_value="${input_value%?}"; continue ;;
        *) [[ ${#UI_KEY} == 1 && "$UI_KEY" != [[:cntrl:]] ]] && input_value+="$UI_KEY"; continue ;;
      esac
    elif [[ "$confirming" == true ]]; then
      case "$UI_KEY" in
        left) confirm_yes=false ;;
        right) confirm_yes=true ;;
        y) confirm_yes=true ;;
        n) confirm_yes=false ;;
        pageup) detail_offset=$((detail_offset-detail_height)) ;;
        pagedown) detail_offset=$((detail_offset+detail_height)) ;;
        enter)
          if [[ "$confirm_yes" == true ]]; then MENU_SELECTED="$pending_key"; return 0; fi
          confirming=false ;;
        escape) confirming=false ;;
      esac
      continue
    else
    case "$UI_KEY" in
      up|k) selected=$(((selected+${#keys[@]}-1)%${#keys[@]})) ;;
      down|j) selected=$(((selected+1)%${#keys[@]})) ;;
      home) selected=0 ;;
      end) selected=$((${#keys[@]}-1)) ;;
      enter) candidate="${keys[$selected]}" ;;
      escape) MENU_SELECTED=0; return 0 ;;
      *)
        choice="$UI_KEY"
        # Una tecla puede ser prefijo de otra opción (1 y 10).
        # Esperar brevemente permite escribir 10 sin ejecutar primero la 1.
        prefix=false
        for i in "${!keys[@]}"; do
          [[ "${keys[$i]}" == "$choice"?* ]] && prefix=true
        done
        if [[ "$prefix" == true && "$choice" == [0-9] ]]; then
          if IFS= read -r -s -n 1 -t 0.4 next; then
            case "$next" in
              [0-9]) choice+="$next" ;;
              ''|$'\r') ;;
              $'\e') MENU_SELECTED=0; return 0 ;;
              *) continue ;;
            esac
          fi
        fi
        for i in "${!keys[@]}"; do
          if [[ "${choice,,}" == "${keys[$i],,}" ]]; then candidate="${keys[$i]}"; selected=$i; break; fi
        done ;;
    esac
    fi
    if [[ -n "$candidate" ]]; then
      if [[ "$input_enabled" == true && "$input_complete" != true ]]; then
        MENU_INPUT_VALUE=""
        input_label=$("$UI_MENU_INPUT_PROMPT" "$candidate") || continue
        if [[ -n "$input_label" ]]; then
          pending_key="$candidate"
          input_value=""
          editing=true
          continue
        fi
      fi
      confirm_message=''
      if [[ "$confirmation_enabled" == true ]]; then
        confirm_message=$("$UI_MENU_CONFIRM_PROMPT" "$candidate" "$MENU_INPUT_VALUE") || continue
      fi
      if [[ -n "$confirm_message" ]]; then
        pending_key="$candidate"
        confirm_yes=false
        detail_offset=0
        confirming=true
      else
        MENU_SELECTED="$candidate"
        return 0
      fi
    fi
  done
}

# La pantalla alternativa vive solo durante la elección, no durante las acciones.
ui_menu_select() {
  local result status=0
  MENU_SELECTED=""
  MENU_INPUT_VALUE=""
  if [[ ! -t 0 || ! -t 1 || -z "${TERM:-}" || "$TERM" == dumb || "${MENU_MODE:-}" == numeric ]]; then
    ui_menu_select_impl "$@"
    return "$?"
  fi
  result=$(
    exec 3>&1
    exec 1>&2
    trap 'if [[ "${UI_MENU_NESTED:-0}" == 1 ]]; then printf "\033[0m"; else printf "\033[0m\033[?25h\033[?1049l"; fi' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
    [[ "${UI_MENU_NESTED:-0}" == 1 ]] || printf '\033[?1049h'
    if ui_menu_select_impl "$@"; then
      printf '%s\n%s' "$MENU_SELECTED" "${MENU_INPUT_VALUE:-}" >&3
    else
      exit "$?"
    fi
  ) || status=$?
  (( status == 0 )) || return "$status"
  [[ -n "$result" ]] || return 1
  MENU_SELECTED="${result%%$'\n'*}"
  [[ "$result" != *$'\n'* ]] || MENU_INPUT_VALUE="${result#*$'\n'}"
}
