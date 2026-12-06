#!/bin/bash
# Local daemon configuration shares service detection/control with the manager.
DAEMON_MODULE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$DAEMON_MODULE_DIR/lib/module-ui.sh"
ui_module_init 'Daemon Setup'
source "$DAEMON_MODULE_DIR/lib/service-control.sh"
source "$DAEMON_MODULE_DIR/lib/local-install.sh"

banner() { ui_module_section "$1"; }
info() { ui_module_info "$1"; }
warn() { ui_module_warn "$1"; }
confirm() {
  local answer=''
  read -r -p "$1 [y/N]: " answer || answer=''
  [[ "${answer,,}" == y ]]
}

daemon_root() {
  if (( EUID == 0 )); then "$@"; else sudo "$@"; fi
}

daemon_as_user() {
  service_as_user "$ACTUAL_USER" env "IPFS_PATH=$IPFS_PATH" "$@"
}

daemon_unit_quote() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  value="${value//%/%%}"
  [[ "${2:-}" != executable ]] || value="${value//\$/\$\$}"
  printf '"%s"' "$value"
}

daemon_write_unit() {
  printf '# Managed by IPFS Manager CLI\n[Unit]\nDescription=IPFS Kubo Daemon\nWants=network-online.target\nAfter=network-online.target\n\n'
  printf '[Service]\nType=simple\nUser=%s\nGroup=%s\n' \
    "$(id -u "$ACTUAL_USER")" "$(id -g "$ACTUAL_USER")"
  printf 'Environment='; daemon_unit_quote "IPFS_PATH=$IPFS_PATH"; printf '\n'
  printf 'ExecStart='; daemon_unit_quote "$IPFS_BIN" executable
  printf ' daemon'; [[ "$SERVICE_IPFS_GC" != enabled ]] || printf ' --enable-gc'
  printf '\nRestart=on-failure\nRestartSec=5s\nKillSignal=SIGINT\n\n[Install]\nWantedBy=multi-user.target\n'
}

daemon_restore_unit() {
  local recovery_status=0
  # Do not discard concurrent edits by another administrator.
  if [[ -L "$SERVICE_FILE" ]] || ! local_files_match "$DAEMON_WORK/$DAEMON_UNIT" "$SERVICE_FILE"; then
    warn 'The service file changed concurrently; it was not overwritten during recovery.'
    return 1
  fi
  if [[ "$DAEMON_START_ATTEMPTED" == true && "$DAEMON_OLD_STATE" != Running ]]; then
    service_systemctl stop ipfs || recovery_status=1
  fi
  if [[ "$DAEMON_HAD_UNIT" == false && "$DAEMON_BOOT_ATTEMPTED" == true ]]; then
    service_systemctl disable ipfs || recovery_status=1
  fi
  if [[ "$DAEMON_HAD_UNIT" == true ]]; then
    local_atomic_copy "$DAEMON_WORK/old-unit" "$SERVICE_FILE" &&
      local_restore_label "$SERVICE_FILE" || recovery_status=1
  else
    daemon_root rm -f -- "$SERVICE_FILE" || recovery_status=1
  fi
  daemon_root systemctl --system daemon-reload || recovery_status=1
  if [[ "$DAEMON_HAD_UNIT" == true ]]; then daemon_restore_service || recovery_status=1; fi
  return "$recovery_status"
}

daemon_restore_service() {
  if [[ "$DAEMON_BOOT_ATTEMPTED" == true ]]; then
    case "$DAEMON_OLD_ENABLED" in
      enabled) service_systemctl enable ipfs || return 1 ;;
      disabled) service_systemctl disable ipfs || return 1 ;;
    esac
  fi
  if [[ "$DAEMON_START_ATTEMPTED" == false ]]; then return 0; fi
  if [[ "$DAEMON_OLD_STATE" == Running ]]; then
    service_systemctl restart ipfs || return 1
  elif [[ "$(service_query_state ipfs)" == Running ]]; then
    service_systemctl stop ipfs || return 1
  fi
}

daemon_validate_unit() {
  systemd-analyze verify "$1"
}

daemon_apply_systemd() (
  local boot_action=disable start_action=start candidate="$DAEMON_WORK/$DAEMON_UNIT"
  local DAEMON_BOOT_ATTEMPTED=false DAEMON_START_ATTEMPTED=false
  local unit_written=false committed=false
  DAEMON_HAD_UNIT=false
  DAEMON_OLD_STATE=$(service_query_state ipfs)
  DAEMON_OLD_ENABLED=$(systemctl --system is-enabled "$DAEMON_UNIT" 2>/dev/null) || :
  [[ "$AUTO_START" != y ]] || boot_action=enable
  [[ "$DAEMON_OLD_STATE" != Running ]] || start_action=restart
  trap '
    if [[ "$committed" == false ]]; then
      if [[ "$unit_written" == true ]]; then
        daemon_restore_unit || warn "Could not fully restore the prior systemd configuration."
      elif [[ "$DAEMON_VENDOR_UNIT" == true ]]; then
        daemon_restore_service || warn "Could not restore the prior service state."
      fi
    fi
  ' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  if [[ "$DAEMON_VENDOR_UNIT" == true ]]; then
    case "$DAEMON_OLD_ENABLED" in
      enabled|disabled)
        DAEMON_BOOT_ATTEMPTED=true
        service_systemctl "$boot_action" ipfs || return 1 ;;
    esac
  else
    if [[ -L "$SERVICE_FILE" || ( -e "$SERVICE_FILE" && ! -f "$SERVICE_FILE" ) ]]; then
      warn 'Refusing to replace a linked or non-regular systemd unit.'
      return 1
    fi
    if [[ -f "$SERVICE_FILE" ]]; then
      DAEMON_HAD_UNIT=true
      cp -p -- "$SERVICE_FILE" "$DAEMON_WORK/old-unit" || return 1
    fi
    daemon_write_unit > "$candidate" && daemon_validate_unit "$candidate" || return 1
    if [[ "$DAEMON_HAD_UNIT" == true ]]; then
      local_files_match "$DAEMON_WORK/old-unit" "$SERVICE_FILE" || return 1
    else [[ ! -e "$SERVICE_FILE" && ! -L "$SERVICE_FILE" ]] || return 1; fi
    local_atomic_copy "$candidate" "$SERVICE_FILE" 644 || return 1
    unit_written=true
    local_restore_label "$SERVICE_FILE" && daemon_root systemctl --system daemon-reload || return 1
    DAEMON_BOOT_ATTEMPTED=true
    service_systemctl "$boot_action" ipfs || return 1
  fi
  DAEMON_START_ATTEMPTED=true
  if ! service_control "$start_action" ipfs; then
    warn "${SERVICE_MESSAGE:-Could not apply the systemd configuration.}"
    return 1
  fi
  daemon_wait_ready || return 1
  committed=true
)

daemon_apply_limited() {
  local state action=start
  state=$(service_query_state ipfs)
  case "$state" in
    Running) action=restart ;;
    Stopped) ;;
    *) warn "Cannot configure Kubo safely: $state. No process was stopped or launched."; return 1 ;;
  esac
  service_control "$action" ipfs || { warn "$SERVICE_MESSAGE"; return 1; }
}

# Check only the selected local repository/API, not the connected remote node.
# A running process alone is not proof that Kubo has finished starting.
daemon_wait_ready() {
  local attempt code endpoint=''
  for ((attempt=0; attempt<20; attempt++)); do
    if [[ "$(service_query_state ipfs)" != Running ]]; then
      warn 'The daemon is no longer running or its identity cannot be verified.'
      return 1
    fi
    if [[ -r "$IPFS_PATH/api" ]]; then
      IFS= read -r endpoint < "$IPFS_PATH/api" || :
      case "$endpoint" in
        /ip4/0.0.0.0/*) endpoint="/ip4/127.0.0.1/${endpoint#/ip4/0.0.0.0/}" ;;
        /ip6/::/*) endpoint="/ip6/::1/${endpoint#/ip6/::/}" ;;
      esac
      case "$endpoint" in
        /ip4/127.0.0.1/*|/ip6/::1/*|/unix/*|/dns/localhost/*|/dns4/localhost/*|/dns6/localhost/*)
          if code=$(service_kubo_http_status "$ACTUAL_USER" "$endpoint"); then
            case "$code" in 200|401|403) return 0 ;; esac
          fi
          if daemon_as_user timeout 2s "$IPFS_BIN" --api "$endpoint" --timeout=1s \
               id --format='<id>' > "$DAEMON_WORK/probe" 2>&1 &&
             [[ -s "$DAEMON_WORK/probe" && "$(service_query_state ipfs)" == Running ]]; then
            return 0
          fi ;;
        *) warn 'Cannot verify readiness: the repository API endpoint is not recognised as local.'; return 1 ;;
      esac
    fi
    sleep 0.5
  done
  warn 'The process is running, but local API readiness was not confirmed.'
  [[ ! -s "$DAEMON_WORK/probe" ]] || cat -- "$DAEMON_WORK/probe"
  return 1
}

daemon_failure_details() {
  if [[ "$SERVICE_MODE" == limited ]]; then
    if [[ -f "$SERVICE_STATE_DIR/ipfs.log" && ! -L "$SERVICE_STATE_DIR/ipfs.log" ]]; then
      printf '\nLocal daemon log:\n'
      cat -- "$SERVICE_STATE_DIR/ipfs.log"
    fi
  else
    systemctl --system status "$DAEMON_UNIT" --no-pager || :
  fi
}

daemon_main() (
  local current_state fragment status=0
  local SERVICE_FILE=/etc/systemd/system/ipfs.service
  local AUTO_START=n SERVICE_IPFS_GC=disabled SERVICE_MESSAGE=''
  local IPFS_BIN='' IPFS_PATH="${IPFS_PATH:-}" DAEMON_WORK
  local DAEMON_HAD_UNIT DAEMON_OLD_STATE DAEMON_OLD_ENABLED
  local DAEMON_UNIT=ipfs.service DAEMON_VENDOR_UNIT=false
  # Never reuse a selected remote endpoint or its authentication.
  unset API AUTH
  service_context_init
  ui_theme_init
  service_detect_mode
  if [[ "$SERVICE_MODE" == unavailable ]]; then
    warn 'Systemd is detected but unavailable; no process-control fallback will be attempted.'
    return 1
  fi
  if [[ "$SERVICE_MODE" == systemd ]]; then
    (( EUID == 0 )) || { warn 'Run System Setup with sudo to configure the systemd service.'; return 1; }
    if DAEMON_UNIT=$(service_unit ipfs); then
      ACTUAL_USER=$(service_unit_user "$DAEMON_UNIT") || return 1
      IPFS_BIN=$(service_unit_executable "$DAEMON_UNIT") || return 1
      fragment=$(systemctl --system show "$DAEMON_UNIT" --property=FragmentPath --value) || return 1
      if [[ "$fragment" != "$SERVICE_FILE" || -L "$fragment" ]] ||
         ! grep -Fxq '# Managed by IPFS Manager CLI' "$fragment"; then
        DAEMON_VENDOR_UNIT=true
      fi
    else
      status=$?
      if (( status == 2 )); then warn 'Resolve the conflicting systemd units for Kubo first.'; return 1; fi
      DAEMON_UNIT=ipfs.service
      local_system_directory "${SERVICE_FILE%/*}" && [[ ! -e "$SERVICE_FILE" && ! -L "$SERVICE_FILE" ]] || {
        warn "The existing unit path is unavailable: $SERVICE_FILE"; return 1
      }
    fi
  fi
  IPFS_PATH=$(service_ipfs_repo_path) || { warn 'Could not locate the repository for the selected service user.'; return 1; }
  if [[ -z "$IPFS_BIN" ]]; then
    IPFS_BIN=$(service_binary_path ipfs) || { warn 'Kubo (ipfs) is not installed or is not in PATH.'; return 1; }
  fi
  IPFS_BIN=$(readlink -f -- "$IPFS_BIN") || return 1
  if [[ "$IPFS_PATH" != /* || "$IPFS_PATH$IPFS_BIN" == *$'\n'* ]]; then
    warn 'Repository and executable paths must be absolute and contain no newlines.'; return 1
  fi
  if ! daemon_as_user test -r "$IPFS_PATH/config"; then
    warn 'The repository is not initialised or its configuration is unreadable by the selected user.'
    return 1
  fi
  command -v timeout >/dev/null || { warn 'The timeout utility is required to verify local daemon readiness.'; return 1; }
  ui_module_header
  banner 'System Check'
  info "Service manager: $SERVICE_MODE"
  current_state=$(service_query_state ipfs)
  printf '  User: %s\n  Repository: %s\n  Current status: %s\n' "$ACTUAL_USER" "$IPFS_PATH" "$current_state"
  if [[ "$SERVICE_MODE" == limited ]]; then
    info 'Limited process management: no supported startup-at-boot mechanism.'
    SERVICE_FILE=''
    case "$current_state" in
      Running|Stopped) ;;
      *) warn 'The process cannot be safely managed. Nothing was changed.'; return 1 ;;
    esac
  fi
  if [[ "$DAEMON_VENDOR_UNIT" == true || "$current_state" == Running || ( -n "$SERVICE_FILE" && -e "$SERVICE_FILE" ) ]]; then
    confirm 'The service already exists. Reconfigure it (interrupts connections)?' || return 0
  fi
  banner 'Node Configuration'
  if [[ "$DAEMON_VENDOR_UNIT" == true ]]; then
    info "Using $DAEMON_UNIT with its existing daemon arguments."
    SERVICE_IPFS_GC='from existing unit'
  elif confirm 'Enable Garbage Collector?'; then SERVICE_IPFS_GC=enabled; fi
  if [[ "$SERVICE_MODE" == systemd ]]; then
    if confirm 'Start IPFS automatically at boot?'; then AUTO_START=y; fi
  fi
  printf '\nConfiguration summary\n  User: %s\n  IPFS path: %s\n  Manager: %s\n  Garbage collector: %s\n' \
    "$ACTUAL_USER" "$IPFS_PATH" "$SERVICE_MODE" "$SERVICE_IPFS_GC"
  if [[ "$SERVICE_MODE" == systemd ]]; then printf '  Autostart: %s\n' "$AUTO_START"
  else printf '  Autostart: unavailable (no supported boot manager)\n'; fi
  confirm 'Apply these changes to the system?' || { info 'Operation cancelled.'; return 0; }
  umask 077
  DAEMON_WORK=$(mktemp -d "${TMPDIR:-/tmp}/ipfs-daemon.XXXXXXXX") || return 1
  trap 'rm -rf -- "$DAEMON_WORK"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  banner 'Applying Changes'
  if [[ "$SERVICE_MODE" == systemd ]]; then
    local_require_tools flock stat || return 1
    local_install_lock || return 1
    if ! daemon_apply_systemd; then daemon_failure_details; return 1; fi
  else
    if ! daemon_apply_limited; then daemon_failure_details; return 1; fi
    if ! daemon_wait_ready; then daemon_failure_details; return 1; fi
  fi
  banner 'Configuration Successful!'
  info "The local daemon is running and its API is ready as user: $ACTUAL_USER"
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then daemon_main; fi
