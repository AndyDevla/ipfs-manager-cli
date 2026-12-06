#!/bin/bash

REPO_MODULE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$REPO_MODULE_DIR/lib/module-ui.sh"
source "$REPO_MODULE_DIR/lib/menu.sh"
source "$REPO_MODULE_DIR/lib/forms.sh"
source "$REPO_MODULE_DIR/lib/confirm.sh"
source "$REPO_MODULE_DIR/lib/service-control.sh"

repo_choose_capacity() {
  local available="$1" i amount custom
  local -a percentages=(10 25 50 60 80 95) options=()
  for i in "${!percentages[@]}"; do
    amount=$((available * percentages[i] / 100))
    if (( amount < 1 )); then amount=1; fi
    options+=("$((i+1))" "${percentages[i]}% (~$amount GB)")
  done
  while ui_menu_select 'Storage Capacity' 1 "Free space: approximately $available GB" \
      "${options[@]}" 7 'Custom amount' 0 'Cancel'; do
    case "$MENU_SELECTED" in
      [1-6])
        REPO_CAPACITY=$((available * percentages[MENU_SELECTED-1] / 100))
        if (( REPO_CAPACITY < 1 )); then REPO_CAPACITY=1; fi
        return 0 ;;
      7)
        ui_read_field 'Storage limit in GB: ' custom || continue
        if [[ "$custom" =~ ^[1-9][0-9]{0,8}$ ]]; then REPO_CAPACITY="$custom"; return 0; fi
        ui_module_warn 'Enter a positive whole number of GB.' ;;
      0) return 1 ;;
    esac
  done
  return 1
}

repo_init_main() (
  local repo binary unit ancestor available REPO_CAPACITY='' initialized=false
  local -a init_args=()
  unset API AUTH
  ui_module_init 'Repository Setup'
  ui_module_header
  service_context_init
  service_detect_mode
  if [[ "$SERVICE_MODE" == systemd ]] && unit=$(service_unit ipfs); then
    ACTUAL_USER=$(service_unit_user "$unit") || return 1
    binary=$(service_unit_executable "$unit") || return 1
  else
    binary=$(service_binary_path ipfs) || { ui_module_error 'Install Kubo before initializing a local repository.'; return 1; }
  fi
  repo=$(service_ipfs_repo_path) || return 1
  if service_as_user "$ACTUAL_USER" test -f "$repo/config"; then initialized=true; fi
  if [[ "$initialized" == false ]]; then
    ui_module_info 'The server profile disables local multicast discovery (mDNS).'
    if ui_confirm_inline 'Apply the server profile?'; then init_args=(--profile server); fi
  fi
  ancestor="$(dirname -- "$repo")"
  if service_as_user "$ACTUAL_USER" test -d "$repo"; then ancestor="$repo"; fi
  while ! service_as_user "$ACTUAL_USER" test -d "$ancestor"; do
    [[ "$ancestor" != / ]] || return 1
    ancestor="$(dirname -- "$ancestor")"
  done
  available=$(service_as_user "$ACTUAL_USER" df -B1G --output=avail -- "$ancestor") || return 1
  available=$(awk 'NR==2 {print $1}' <<< "$available")
  [[ "$available" =~ ^[0-9]{1,9}$ ]] || { ui_module_error 'Could not read available storage.'; return 1; }
  repo_choose_capacity "$((10#$available))" || return 0
  ui_module_summary 'Repository Summary' User "$ACTUAL_USER" Repository "$repo" \
    "Existing repository" "$initialized" "Storage limit" "${REPO_CAPACITY}GB"
  ui_confirm_inline 'Apply the repository settings?' || return 0
  if [[ "$initialized" == false ]]; then
    service_as_user "$ACTUAL_USER" env "IPFS_PATH=$repo" "$binary" init "${init_args[@]}" || return 1
  fi
  service_as_user "$ACTUAL_USER" env "IPFS_PATH=$repo" "$binary" --offline \
    config Datastore.StorageMax "${REPO_CAPACITY}GB" || return 1
  ui_module_ok 'Local repository configured.'
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then repo_init_main; fi
