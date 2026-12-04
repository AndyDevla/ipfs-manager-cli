#!/bin/bash

# El llamador mantiene UI_SCREEN_LINES y UI_SCREEN_GEOMETRY como variables
# locales, de modo que paneles anidados no comparten la caché de pantalla.
ui_render_frame() {
  local frame="$1" geometry="$2" i changed=false old_count=${#UI_SCREEN_LINES[@]}
  local -a lines=()
  mapfile -t lines <<< "$frame"
  if [[ "$UI_SCREEN_GEOMETRY" != "$geometry" ]]; then
    printf '\033[H\033[2J'
    UI_SCREEN_LINES=()
    old_count=0
    UI_SCREEN_GEOMETRY="$geometry"
  fi
  for i in "${!lines[@]}"; do
    if [[ "${UI_SCREEN_LINES[$i]+present}" != present || "${UI_SCREEN_LINES[$i]}" != "${lines[$i]}" ]]; then
      printf '\033[%d;1H%s\033[0m\033[K' "$((i+1))" "${lines[$i]}"
      changed=true
    fi
  done
  for ((i=${#lines[@]}; i<old_count; i++)); do
    printf '\033[%d;1H\033[0m\033[K' "$((i+1))"
    changed=true
  done
  UI_SCREEN_LINES=("${lines[@]}")
  if [[ "$changed" == true ]]; then
    printf '\033[%d;1H' "${#lines[@]}"
  fi
  return 0
}
