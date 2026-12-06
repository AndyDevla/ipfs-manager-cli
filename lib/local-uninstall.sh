#!/bin/bash

LOCAL_UNINSTALL_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$LOCAL_UNINSTALL_LIB/module-ui.sh"
source "$LOCAL_UNINSTALL_LIB/menu.sh"
source "$LOCAL_UNINSTALL_LIB/forms.sh"
source "$LOCAL_UNINSTALL_LIB/local-install.sh"
source "$LOCAL_UNINSTALL_LIB/service-control.sh"

uninstall_confirm() {
  local answer
  ui_read_field "$1 [type YES]: " answer && [[ "$answer" == YES ]]
}

uninstall_find_component() {
  local name="$1" found owner executable fragment result method='its original installer'
  found=$(type -P "$name") || found="/usr/local/bin/$name"
  owner=$(local_package_owner "$found") || owner=''
  if ! local_install_read "$name"; then
    if [[ -n "$owner" ]]; then method="$LOCAL_PACKAGE_MANAGER to remove $owner"; fi
    ui_module_error "No Manager installation record for $name at $found. Use $method."
    return 1
  fi
  REMOVE_BACKEND="$LOCAL_INSTALL_BACKEND"
  REMOVE_ID="$LOCAL_INSTALL_ID"
  REMOVE_UNIT='' REMOVE_FRAGMENT='' REMOVE_CONFIG='' REMOVE_LINK=''
  if [[ "$SERVICE_MODE" == systemd ]]; then
    REMOVE_UNIT=$(service_unit "$name") || {
      result=$?
      (( result == 1 )) || return 1
    }
    if [[ -n "$REMOVE_UNIT" ]]; then
      executable=$(service_unit_executable "$REMOVE_UNIT") || return 1
      fragment=$(systemctl --system show "$REMOVE_UNIT" --property=FragmentPath --value) || return 1
      if [[ "$name" == ipfs ]]; then
        ACTUAL_USER=$(service_unit_user "$REMOVE_UNIT") || return 1
        if [[ "$fragment" == /etc/systemd/system/ipfs.service &&
              ! -L "$fragment" && -f "$fragment" ]] &&
           grep -Fxq '# Managed by IPFS Manager CLI' "$fragment"; then
          REMOVE_FRAGMENT="$fragment"
        fi
      else
        REMOVE_CONFIG=$(service_caddy_config_path "$REMOVE_UNIT") || {
          ui_module_error "Could not identify the Caddyfile for $REMOVE_UNIT to preserve it."
          return 1
        }
        if [[ "$REMOVE_BACKEND" == official ]]; then
          [[ "$fragment" == /etc/systemd/system/caddy.service &&
             ! -L "$fragment" && -f "$fragment" &&
             "$(local_digest "$fragment")" == "$LOCAL_INSTALL_UNIT_DIGEST" ]] || return 1
          REMOVE_FRAGMENT="$fragment"
        fi
      fi
    fi
  elif [[ "$SERVICE_MODE" != limited || "$REMOVE_BACKEND" != official || "$name" != ipfs ]]; then
    ui_module_error 'An accessible systemd service manager is required for this removal.'
    return 1
  fi
  if [[ "$REMOVE_BACKEND" == official ]]; then
    REMOVE_BINARY="/usr/local/bin/$name"
    if [[ "$name" == caddy && "$(readlink -- "$LOCAL_CADDY_LINK" 2>/dev/null)" == "$LOCAL_CADDY_BINARY" ]]; then
      REMOVE_BINARY="$LOCAL_CADDY_BINARY"
      REMOVE_LINK="$LOCAL_CADDY_LINK"
    fi
    [[ ! -L "$REMOVE_BINARY" && -f "$REMOVE_BINARY" &&
       "$(local_digest "$REMOVE_BINARY")" == "$REMOVE_ID" ]] || return 1
    if owner=$(local_package_owner "$REMOVE_BINARY"); then
      ui_module_error "$REMOVE_BINARY belongs to $owner. Manage it with $LOCAL_PACKAGE_MANAGER."
      return 1
    fi
    if [[ -n "${executable:-}" && "$executable" != "$REMOVE_BINARY" ]]; then return 1; fi
  else
    [[ "$name" == caddy && "$REMOVE_BACKEND" == "$LOCAL_PACKAGE_MANAGER" ]] || return 1
    REMOVE_BINARY="${executable:-$found}"
    [[ "$(local_package_owner "$REMOVE_BINARY")" == "$REMOVE_ID" ]] || return 1
  fi
  if [[ "$name" == caddy && -z "$REMOVE_CONFIG" ]]; then REMOVE_CONFIG=/etc/caddy/Caddyfile; fi
}

# The repository is removed under its service user's permissions, after checking
# that it is a recognizable Kubo repo at the exact path the user confirmed.
uninstall_verified_repo() {
  local path="$1" account_home
  account_home=$(getent passwd "$ACTUAL_USER" | cut -d: -f6)
  [[ -n "$account_home" && "$path" != "$account_home" ]] || return 1
  service_as_user "$ACTUAL_USER" bash -c '
    repo="$1"
    [[ "$repo" == /* && "$repo" != / && "$(readlink -e -- "$repo")" == "$repo" &&
       -d "$repo" && -O "$repo" && -f "$repo/config" && ! -L "$repo/config" &&
       -f "$repo/version" && ! -L "$repo/version" ]] &&
      grep -Exq "[0-9]+" "$repo/version" &&
      jq -e ".Identity.PeerID | strings | length > 0" "$repo/config" >/dev/null
  ' ipfs-purge "$path"
}

uninstall_no_processes() {
  local pattern="$1" pid status=0 pids
  pids=$(pgrep -x "$pattern") || status=$?
  if (( status == 1 )); then return 0; fi
  (( status == 0 )) || return 1
  for pid in $pids; do service_process_exited "$pid" || return 1; done
}

uninstall_restore_caddyfile() {
  local saved="$1" config="$2"
  if [[ ! -e "$config" && ! -L "$config" ]]; then
    if [[ ! -d "${config%/*}" && ! -L "${config%/*}" ]]; then
      local_system_directory "$(dirname -- "${config%/*}")" && mkdir -m 755 -- "${config%/*}" || return 1
    fi
    local_system_directory "${config%/*}" &&
      local_atomic_copy "$saved" "$config" && local_restore_label "$config" || return 1
  elif [[ -L "$config" ]] || ! local_files_match "$saved" "$config"; then
    # Preserve the original separately if another installer wrote a replacement.
    local_atomic_copy "$saved" "$LOCAL_INSTALL_STATE/caddyfile.saved" 600 || return 1
    ui_module_warn "The previous Caddyfile is available at $LOCAL_INSTALL_STATE/caddyfile.saved."
  fi
}

uninstall_component() (
  local name="$1" work prior_state='' prior_boot='' pattern="$1" fragment_digest=''
  local changed=false binary_removed=false unit_removed=false link_removed=false committed=false status=0
  if [[ "$name" == ipfs ]]; then pattern='ipfs|kubo'
  elif [[ -n "${REMOVE_LINK:-}" ]]; then pattern='caddy|ipfs-manager-ca'; fi
  if [[ -n "$REMOVE_UNIT" ]]; then
    prior_state=$(service_query_state "$name")
    case "$prior_state" in Running|Stopped|Failed) ;; *) return 1 ;; esac
    prior_boot=$(systemctl --system is-enabled "$REMOVE_UNIT" 2>/dev/null) || :
  fi
  work=$(mktemp -d /tmp/ipfs-manager-uninstall.XXXXXXXX) || return 1
  trap '
    if [[ "$committed" == false && "$changed" == true ]]; then
      if [[ "$binary_removed" == true ]]; then
        local_atomic_copy "$work/binary" "$REMOVE_BINARY" && local_restore_label "$REMOVE_BINARY" ||
          ui_module_error "Could not restore $REMOVE_BINARY."
      fi
      if [[ "$link_removed" == true ]]; then
        ln -sT -- "$REMOVE_BINARY" "$REMOVE_LINK" || ui_module_error "Could not restore $REMOVE_LINK."
      fi
      if [[ "$unit_removed" == true ]]; then
        local_atomic_copy "$work/unit" "$REMOVE_FRAGMENT" && local_restore_label "$REMOVE_FRAGMENT" &&
          systemctl --system daemon-reload || ui_module_error "Could not restore $REMOVE_FRAGMENT."
      fi
      if [[ -n "$REMOVE_UNIT" ]]; then
        if [[ "$prior_boot" == enabled ]]; then systemctl --system enable "$REMOVE_UNIT" || :; fi
        if [[ "$prior_state" == Running ]]; then systemctl --system start "$REMOVE_UNIT" || :; fi
      fi
    fi
    rm -rf -- "$work"
  ' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  if [[ -n "$REMOVE_FRAGMENT" ]]; then
    local_system_directory "${REMOVE_FRAGMENT%/*}" &&
      cp -p -- "$REMOVE_FRAGMENT" "$work/unit" || return 1
    fragment_digest=$(local_digest "$work/unit") || return 1
  fi
  if [[ "$REMOVE_BACKEND" == official ]]; then
    local_system_directory "${REMOVE_BINARY%/*}" &&
      [[ ! -L "$REMOVE_BINARY" && "$(local_digest "$REMOVE_BINARY")" == "$REMOVE_ID" ]] &&
      cp -p -- "$REMOVE_BINARY" "$work/binary" || return 1
  fi
  if [[ -n "$REMOVE_CONFIG" && ( -e "$REMOVE_CONFIG" || -L "$REMOVE_CONFIG" ) ]]; then
    local_system_directory "${REMOVE_CONFIG%/*}" && [[ -f "$REMOVE_CONFIG" && ! -L "$REMOVE_CONFIG" ]] &&
      cp -p -- "$REMOVE_CONFIG" "$work/Caddyfile" || return 1
  fi
  changed=true
  if [[ "$prior_state" == Running ]]; then systemctl --system stop "$REMOVE_UNIT" || return 1; fi
  uninstall_no_processes "$pattern" || {
    ui_module_error "Stop the remaining $name processes and retry."
    return 1
  }
  if [[ "$REMOVE_BACKEND" != official ]]; then
    local_caddy_package_action remove || status=$?
    if [[ -f "$work/Caddyfile" ]]; then uninstall_restore_caddyfile "$work/Caddyfile" "$REMOVE_CONFIG" || status=1; fi
    (( status == 0 )) && [[ -z "$(local_package_owner "$REMOVE_BINARY")" ]] || return 1
  else
    if [[ -n "$REMOVE_FRAGMENT" ]]; then
      [[ ! -L "$REMOVE_FRAGMENT" && "$(local_digest "$REMOVE_FRAGMENT")" == "$fragment_digest" ]] ||
        return 1
      systemctl --system disable "$REMOVE_UNIT" &&
        rm -- "$REMOVE_FRAGMENT" || return 1
      unit_removed=true
      systemctl --system daemon-reload || return 1
    fi
    if [[ -n "${REMOVE_LINK:-}" ]]; then
      [[ "$(readlink -- "$REMOVE_LINK")" == "$REMOVE_BINARY" ]] && rm -- "$REMOVE_LINK" || return 1
      link_removed=true
    fi
    [[ ! -L "$REMOVE_BINARY" && "$(local_digest "$REMOVE_BINARY")" == "$REMOVE_ID" ]] &&
      rm -- "$REMOVE_BINARY" || return 1
    binary_removed=true
  fi
  rm -f -- "$LOCAL_INSTALL_STATE/$name.install" || return 1
  committed=true
)

uninstall_main() (
  local name="$1" title choice repo='' caddy_home='' selection current path
  local REMOVE_BACKEND REMOVE_ID REMOVE_BINARY REMOVE_UNIT REMOVE_FRAGMENT REMOVE_CONFIG REMOVE_LINK
  local caddy_account=caddy
  local -a caddy_data=()
  umask 077
  case "$name" in ipfs) title='Kubo Uninstaller' ;; caddy) title='Caddy Uninstaller' ;; *) return 1 ;; esac
  ui_module_init "$title"
  ui_module_header
  (( EUID == 0 )) || { ui_module_error 'Run this module from System Setup or with sudo.'; return 1; }
  local_platform_detect && local_require_tools flock sha256sum stat pgrep || return 1
  service_context_init
  service_detect_mode
  uninstall_find_component "$name" || { ui_module_warn 'Could not verify that Manager owns this installation.'; return 1; }
  printf -v selection '%s\n' "$REMOVE_BACKEND" "$REMOVE_ID" "$REMOVE_BINARY" "$REMOVE_UNIT" "$REMOVE_FRAGMENT" "$REMOVE_CONFIG" "$REMOVE_LINK" "$ACTUAL_USER"
  ui_module_summary 'Installed Component' Executable "$REMOVE_BINARY" \
    Source "$REMOVE_BACKEND" Unit "${REMOVE_UNIT:-none}"
  ui_menu_select "$title" 0 'Choose how to remove the local installation' \
    1 'Standard removal (keep repository, configuration and certificates)' \
    '!2' 'Purge component and its data' 0 'Cancel' || return 0
  choice="$MENU_SELECTED"
  case "$choice" in
    0) return 0 ;;
    2)
      if [[ "$name" == ipfs ]]; then
        local_require_tools jq || return 1
        repo=$(service_ipfs_repo_path) && uninstall_verified_repo "$repo" || {
          ui_module_error 'Could not verify the Kubo repository for purging. Choose standard removal to keep it.'
          return 1
        }
        ui_module_warn "The repository, keys and all stored data will be deleted from $repo."
      else
        if [[ -n "$REMOVE_UNIT" ]]; then caddy_account=$(service_unit_user "$REMOVE_UNIT") || return 1; fi
        caddy_home=$(getent passwd "$caddy_account" | cut -d: -f6)
        if [[ "$caddy_home" == /var/lib/caddy ]]; then
          caddy_data=("$caddy_home/.local/share/caddy" "$caddy_home/.config/caddy")
        fi
        ui_module_warn "The Caddyfile will be deleted from $REMOVE_CONFIG."
        for path in "${caddy_data[@]}"; do ui_module_warn "Caddy data will be deleted from $path."; done
      fi
      uninstall_confirm 'Permanently delete the listed data and remove this component?' || return 0 ;;
    1) uninstall_confirm 'Remove this component and stop its service?' || return 0 ;;
    *) return 1 ;;
  esac
  local_install_lock || return 1
  uninstall_find_component "$name" || return 1
  printf -v current '%s\n' "$REMOVE_BACKEND" "$REMOVE_ID" "$REMOVE_BINARY" "$REMOVE_UNIT" "$REMOVE_FRAGMENT" "$REMOVE_CONFIG" "$REMOVE_LINK" "$ACTUAL_USER"
  [[ "$current" == "$selection" ]] || {
    ui_module_error 'The detected installation changed. Review it before retrying removal.'
    return 1
  }
  uninstall_component "$name" || { ui_module_error 'The removal could not be completed.'; return 1; }
  if [[ "$choice" == 2 ]]; then
    if [[ "$name" == ipfs ]]; then
      uninstall_verified_repo "$repo" &&
        service_as_user "$ACTUAL_USER" rm -rf --one-file-system -- "$repo" || return 1
    else
      if [[ -e "$REMOVE_CONFIG" || -L "$REMOVE_CONFIG" ]]; then
        local_system_directory "${REMOVE_CONFIG%/*}" &&
          [[ ! -L "$REMOVE_CONFIG" && -f "$REMOVE_CONFIG" ]] && rm -- "$REMOVE_CONFIG" || return 1
      fi
      for path in "${caddy_data[@]}"; do
        if [[ -d "$path" ]]; then
          service_as_user "$caddy_account" bash -c '
            [[ "$(readlink -e -- "$1")" == "$1" && -O "$1" ]] && rm -rf --one-file-system -- "$1"
          ' caddy-purge "$path" || return 1
        fi
      done
    fi
    ui_module_ok 'Component removed and selected data purged.'
  else ui_module_ok 'Component removed. Repository, configuration and certificates were kept.'; fi
)
