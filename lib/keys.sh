#!/bin/bash

ui_read_key() {
  local char rest="" next escape_timeout=0.4 read_timeout="${1:-1}" preserve_case="${2:-false}"
  local pageup_re='^\[5(;[0-9]+)?~$' pagedown_re='^\[6(;[0-9]+)?~$'
  UI_KEY=""
  if IFS= read -r -s -n 1 -t "$read_timeout" char; then :; else return "$?"; fi
  case "$char" in
    $'\e')
      # Arrow/function keys arrive as ESC-prefixed sequences. A 100 ms gap can
      # make a slow terminal look like a standalone Escape and leak [A to the
      # next prompt; allow a brief inter-byte delay before classifying Escape.
      if IFS= read -r -s -n 1 -t "$escape_timeout" next; then
        rest="$next"
        if [[ "$next" == '[' || "$next" == O ]]; then
          while IFS= read -r -s -n 1 -t "$escape_timeout" next; do
            rest+="$next"
            [[ "$next" == [a-zA-Z~] || ${#rest} -ge 12 ]] && break
          done
        fi
      fi
      case "$rest" in
        '[A'|OA) UI_KEY=up ;;
         '[B'|OB) UI_KEY=down ;;
         '[C'|OC) UI_KEY=right ;;
         '[D'|OD) UI_KEY=left ;;
        '[H'|OH|'[1~') UI_KEY=home ;;
        '[F'|OF|'[4~') UI_KEY=end ;;
        '[3~') UI_KEY=delete ;;
        '') UI_KEY=escape ;;
        *) UI_KEY=unknown ;;
      esac ;;
    ''|$'\r') UI_KEY=enter ;;
    $'\177'|$'\b') UI_KEY=parent ;;
    *) if [[ "$preserve_case" == true ]]; then UI_KEY="$char"; else UI_KEY="${char,,}"; fi ;;
  esac
  if [[ "$rest" =~ $pageup_re ]]; then
    UI_KEY=pageup
  elif [[ "$rest" =~ $pagedown_re ]]; then
    UI_KEY=pagedown
  fi
}
