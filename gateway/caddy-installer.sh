#!/bin/bash

CADDY_INSTALL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$CADDY_INSTALL_DIR/lib/module-ui.sh"
source "$CADDY_INSTALL_DIR/lib/menu.sh"
source "$CADDY_INSTALL_DIR/lib/confirm.sh"
source "$CADDY_INSTALL_DIR/lib/local-install.sh"
source "$CADDY_INSTALL_DIR/lib/service-control.sh"

confirm() { ui_confirm_inline "$1"; }

caddy_write_unit() {
  cat <<UNIT
# Managed by IPFS Manager CLI
[Unit]
Description=Caddy Web Server
Wants=network-online.target
After=network-online.target

[Service]
Type=notify
User=caddy
Group=caddy
StateDirectory=caddy
Environment=HOME=/var/lib/caddy
ExecStart=$LOCAL_CADDY_BINARY run --config /etc/caddy/Caddyfile
ExecReload=$LOCAL_CADDY_BINARY reload --config /etc/caddy/Caddyfile --force
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
ProtectHome=true
Restart=on-failure

[Install]
WantedBy=multi-user.target
UNIT
}

caddy_fedora_policy_tools() {
  if [[ "$LOCAL_PACKAGE_MANAGER" == dnf ]] && local_selinux_enforcing &&
     ! command -v semanage >/dev/null; then
    ui_module_info 'Installing policycoreutils-python-utils for the Fedora Caddy package.'
    dnf install policycoreutils-python-utils
  fi
}

caddy_validate_startup() {
  local unit="$1" executable="$2" account="$3" config="$4" candidate autosave
  candidate=$(service_as_user "$account" "$executable" adapt --validate --config "$config" --adapter caddyfile) || return 1
  CADDY_CHECK_ADMIN=false
  if service_caddy_uses_resume "$unit"; then
    autosave=$(service_caddy_autosave_path "$unit" "$account" "$executable") || return 0
    if service_as_user "$account" test -f "$autosave"; then
      candidate=$(service_as_user "$account" cat -- "$autosave") || return 0
    fi
  fi
  if service_caddy_default_admin "$unit" <<< "$candidate"; then CADDY_CHECK_ADMIN=true; fi
}

caddy_activate_native() {
  local prior_boot="${1:-disabled}" unit='' config account executable boot_action=disable
  local CADDY_CHECK_ADMIN=false
  if systemctl --system daemon-reload && unit=$(service_unit caddy) &&
     config=$(service_caddy_config_path "$unit") &&
     account=$(service_unit_user "$unit") &&
     executable=$(service_unit_executable "$unit") &&
     caddy_validate_startup "$unit" "$executable" "$account" "$config" &&
     service_systemctl enable caddy && service_systemctl start caddy &&
     service_caddy_stable "$unit" "$CADDY_CHECK_ADMIN"; then
    ui_module_ok 'Packaged Caddy is running.'
    return 0
  fi
  if [[ -n "$unit" ]]; then
    systemctl --system status "$unit" --lines=8 --no-pager || :
    if [[ "$prior_boot" == enabled ]]; then boot_action=enable; fi
    systemctl --system stop "$unit" && systemctl --system "$boot_action" "$unit" ||
      ui_module_error "Could not restore the prior inactive service state for $unit."
  fi
  ui_module_error 'Caddy is installed. Configuration validation or service activation failed.'
  return 1
}

caddy_install_official() (
  local version="$1" work="$2" target="$LOCAL_CADDY_BINARY" shortcut="$LOCAL_CADDY_LINK"
  local unit=/etc/systemd/system/caddy.service config=/etc/caddy/Caddyfile
  local unit_digest source_digest config_digest account_shell
  local created_config=false created_unit=false created_link=false in_service=false committed=false
  local candidate CADDY_CHECK_ADMIN=false
  [[ ! -e "$target" && ! -L "$target" && ! -e "$shortcut" && ! -L "$shortcut" && ! -e "$unit" && ! -L "$unit" ]] || {
    ui_module_error 'An existing Caddy executable or unit must be managed by its original installer.'
    return 1
  }
  local_download_binary caddy "$version" "$LOCAL_ARCH" "$work" || return 1
  source_digest=$(local_digest "$work/caddy") || return 1
  caddy_write_unit > "$work/caddy.service" || return 1
  unit_digest=$(local_digest "$work/caddy.service") || return 1
  local_system_directory "${unit%/*}" || return 1
  local_system_directory "${config%/*}" || {
    local_system_directory "$(dirname -- "${config%/*}")" || return 1
    [[ ! -e "${config%/*}" && ! -L "${config%/*}" ]] && mkdir -m 755 -- "${config%/*}" || return 1
  }
  trap '
    if [[ "$committed" != true ]]; then
      if [[ "$in_service" == true ]]; then
        systemctl --system stop caddy.service && systemctl --system disable caddy.service ||
          printf "[ERROR] Could not undo Caddy service activation.\n" >&2
      fi
      if [[ "$created_unit" == true && "$(local_digest "$unit" 2>/dev/null)" == "$unit_digest" ]]; then
        rm -f -- "$unit"
        systemctl --system daemon-reload || :
      fi
      if [[ "$created_link" == true && "$(readlink -- "$shortcut")" == "$target" ]]; then
        rm -f -- "$shortcut"
      fi
      if [[ ! -L "$target" && "$(local_digest "$target" 2>/dev/null)" == "$source_digest" ]]; then
        rm -f -- "$target" "$LOCAL_INSTALL_STATE/caddy.install"
      fi
      if [[ "$created_config" == true && "$(local_digest "$config" 2>/dev/null)" == "$config_digest" ]]; then
        rm -f -- "$config"
      fi
    fi
  ' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  if [[ ! -e "$config" && ! -L "$config" ]]; then
    printf '# Managed by IPFS Manager CLI\n:80 {\n\tbind 127.0.0.1\n\trespond "Caddy is ready"\n}\n' > "$work/Caddyfile"
    config_digest=$(local_digest "$work/Caddyfile") || return 1
    local_atomic_copy "$work/Caddyfile" "$config" 644 || return 1
    created_config=true
    local_restore_label "$config" || return 1
  fi
  [[ -f "$config" && ! -L "$config" && "$(stat -c '%u' "$config")" == 0 ]] || return 1
  if ! id caddy >/dev/null 2>&1; then
    account_shell=$(type -P nologin) || return 1
    if getent group caddy >/dev/null; then
      useradd --system --gid caddy --home-dir /var/lib/caddy --shell "$account_shell" caddy || return 1
    else
      useradd --system --user-group --home-dir /var/lib/caddy --shell "$account_shell" caddy || return 1
    fi
  fi
  local_install_verified_binary caddy "$version" "$work/caddy" "$target" "$work" "$unit_digest" || return 1
  ln -sT -- "$target" "$shortcut" || return 1
  created_link=true
  # Validate with the same executable, account and storage location as the unit.
  local_system_directory /var/lib && [[ ! -L /var/lib/caddy ]] || return 1
  if [[ ! -e /var/lib/caddy ]]; then
    install -d -o caddy -g caddy -m 750 /var/lib/caddy || return 1
  fi
  local_restore_label /var/lib/caddy || return 1
  candidate=$(sudo -n -H -u caddy env HOME=/var/lib/caddy "$target" adapt --validate --config "$config" --adapter caddyfile) || return 1
  systemd-analyze verify "$work/caddy.service" || return 1
  local_atomic_copy "$work/caddy.service" "$unit" 644 || return 1
  created_unit=true
  local_restore_label "$unit" || return 1
  systemctl --system daemon-reload || return 1
  if service_caddy_default_admin caddy.service <<< "$candidate"; then CADDY_CHECK_ADMIN=true; fi
  in_service=true
  if ! service_systemctl enable caddy || ! service_systemctl start caddy ||
     ! service_caddy_stable caddy.service "$CADDY_CHECK_ADMIN"; then
    systemctl --system status caddy.service --lines=8 --no-pager || :
    return 1
  fi
  committed=true
)

caddy_install_main() (
  local current owner available version work state unit prior_boot source_choice=official
  umask 077
  ui_module_init 'Caddy Installer'
  ui_module_header
  (( EUID == 0 )) || { ui_module_error 'Run this installer from System Setup or with sudo.'; return 1; }
  local_platform_detect || { ui_module_error 'Unsupported Linux distribution for local installation.'; return 1; }
  service_context_init
  service_detect_mode
  [[ "$SERVICE_MODE" == systemd ]] || { ui_module_error 'This installer needs an accessible systemd service manager.'; return 1; }
  if current=$(service_binary_path caddy); then
    state=$(service_query_state caddy)
    ui_module_info "Caddy is already installed at $current. Service state: $state."
    if [[ "$LOCAL_PACKAGE_MANAGER" == dnf && "$state" != Running ]] &&
       local_selinux_enforcing && [[ "$(local_package_owner "$current")" == caddy ]] &&
       { ! command -v semanage >/dev/null || ! local_selinux_http_port 2019; }; then
      confirm 'Reinstall the Fedora package to apply its SELinux configuration?' || return 0
      unit=$(service_unit caddy) || return 1
      prior_boot=$(systemctl --system is-enabled "$unit" 2>/dev/null) || :
      local_require_tools jq curl stat flock && local_install_lock && caddy_fedora_policy_tools &&
        dnf reinstall caddy && caddy_activate_native "$prior_boot"
      return "$?"
    fi
    ui_module_info 'Use Local Services and Status to start or inspect it.'
    if [[ "$state" != Running ]] && local_install_read caddy && [[ "$LOCAL_INSTALL_BACKEND" == "$LOCAL_PACKAGE_MANAGER" ]]; then
      ui_module_info 'To switch to the official binary, use standard removal for this package and reopen the installer.'
    fi
    return 0
  fi
  if local_caddy_package_installed || service_unit_present caddy; then
    ui_module_error 'Found an existing Caddy package or systemd unit. Repair it using its original installation method.'
    return 1
  fi
  if local_caddy_package_available; then
    ui_menu_select 'Caddy Installation Source' 1 "$LOCAL_DISTRO | $LOCAL_PACKAGE_MANAGER" \
      1 'Package from enabled repositories' 2 'Official binary (verified SHA-256)' 0 'Cancel' || return 0
    case "$MENU_SELECTED" in
      1) source_choice=package ;;
      2) ;;
      0) return 0 ;;
    esac
  fi
  if [[ "$source_choice" == package ]]; then
    ui_module_summary 'Caddy Package' Distribution "$LOCAL_DISTRO" Manager "$LOCAL_PACKAGE_MANAGER" Package caddy
    confirm 'Install Caddy from an enabled package repository?' || return 0
    local_require_tools jq curl stat flock || return 1
    local_install_lock || return 1
    if local_caddy_package_installed || service_binary_path caddy >/dev/null || service_unit_present caddy; then
      ui_module_error 'A Caddy installation appeared during setup. Retry to inspect it.'
      return 1
    fi
    caddy_fedora_policy_tools && local_caddy_package_action install || return 1
    current=$(service_binary_path caddy) || { ui_module_error 'The package installed but caddy is missing from PATH.'; return 1; }
    owner=$(local_package_owner "$current") || return 1
    [[ "$owner" == caddy ]] && local_install_record caddy "$LOCAL_PACKAGE_MANAGER" "$owner" || return 1
    if caddy_activate_native; then return 0; fi
    ui_module_info 'The installer also offers a verified official binary after standard removal of this package.'
    return 1
  fi
  [[ -n "$LOCAL_ARCH" ]] || { ui_module_error 'No supported official Caddy architecture.'; return 1; }
  local_require_tools curl jq tar sha256sum stat getent flock sudo systemd-analyze || return 1
  available=$(local_release_catalog caddyserver/caddy "$LOCAL_ARCH") || {
    ui_module_error 'Could not find an official Caddy archive with a published checksum.'
    return 1
  }
  version="${available%%$'\n'*}"
  ui_module_summary 'Official Caddy Binary' Version "$version" Architecture "linux-$LOCAL_ARCH" \
    Destination "$LOCAL_CADDY_BINARY" Command "$LOCAL_CADDY_LINK"
  confirm 'Install the official binary, enable its service and start it?' || return 0
  local_install_lock || return 1
  if local_caddy_package_installed || service_binary_path caddy >/dev/null || service_unit_present caddy; then
    ui_module_error 'A Caddy installation appeared during setup. Retry to inspect it.'
    return 1
  fi
  work=$(mktemp -d /tmp/ipfs-manager-caddy.XXXXXXXX) || return 1
  trap 'rm -rf -- "$work"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  caddy_install_official "$version" "$work" || { ui_module_error 'Could not complete the official Caddy installation.'; return 1; }
  ui_module_ok "Caddy $version is installed and running."
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then caddy_install_main; fi
