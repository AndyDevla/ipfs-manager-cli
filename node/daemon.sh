#!/bin/bash
# Local daemon configuration shares service detection/control with the manager.
DAEMON_MODULE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$DAEMON_MODULE_DIR/lib/module-ui.sh"
ui_module_init 'Daemon Setup'
source "$DAEMON_MODULE_DIR/lib/service-control.sh"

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
  if [[ "$(id -u "$ACTUAL_USER")" == "$EUID" ]]; then
    env "IPFS_PATH=$IPFS_PATH" "$@"
  else
    sudo -n -H -u "$ACTUAL_USER" env "IPFS_PATH=$IPFS_PATH" "$@"
  fi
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
  printf '[Unit]\nDescription=IPFS Kubo Daemon\nAfter=network.target\nWants=network-online.target\n\n'
  printf '[Service]\nType=simple\nUser=%s\nGroup=%s\n' \
    "$(id -u "$ACTUAL_USER")" "$(id -g "$ACTUAL_USER")"
  printf 'Environment='; daemon_unit_quote "IPFS_PATH=$IPFS_PATH"; printf '\n'
  printf 'ExecStart='; daemon_unit_quote "$IPFS_BIN" executable
  printf ' daemon'; [[ "$SERVICE_IPFS_GC" != enabled ]] || printf ' --enable-gc'
  printf '\nRestart=on-failure\nRestartSec=5s\nKillSignal=SIGINT\n\n[Install]\nWantedBy=multi-user.target\n'
}

daemon_restore_unit() {
  # Do not discard concurrent edits by another administrator.
  if ! daemon_root cmp -s -- "$DAEMON_WORK/new-unit" "$SERVICE_FILE"; then
    warn 'The service file changed concurrently; it was not overwritten during recovery.'
    return 1
  fi
  if [[ "$DAEMON_HAD_UNIT" == true ]]; then
    daemon_root install -m 644 -- "$DAEMON_WORK/old-unit" "$SERVICE_FILE" || return 1
  else
    daemon_root rm -f -- "$SERVICE_FILE" || return 1
  fi
  daemon_root systemctl --system daemon-reload || return 1
  case "$DAEMON_OLD_ENABLED" in
    enabled) service_systemctl enable ipfs || return 1 ;;
    disabled) service_systemctl disable ipfs || return 1 ;;
    *) [[ "$DAEMON_HAD_UNIT" == true ]] || service_systemctl disable ipfs || return 1 ;;
  esac
  if [[ "$DAEMON_OLD_STATE" == Running ]]; then
    service_systemctl restart ipfs || return 1
  fi
}

daemon_apply_systemd() {
  DAEMON_HAD_UNIT=false
  DAEMON_OLD_STATE=$(service_query_state ipfs)
  DAEMON_OLD_ENABLED=$(systemctl --system is-enabled ipfs.service 2>/dev/null) || :
  if [[ -L "$SERVICE_FILE" || ( -e "$SERVICE_FILE" && ! -f "$SERVICE_FILE" ) ]]; then
    warn 'Refusing to replace a linked or non-regular systemd unit.'
    return 1
  fi
  if [[ -f "$SERVICE_FILE" ]]; then
    DAEMON_HAD_UNIT=true
    daemon_root cat -- "$SERVICE_FILE" > "$DAEMON_WORK/old-unit" || return 1
  fi
  daemon_write_unit > "$DAEMON_WORK/new-unit" || return 1
  daemon_root install -m 644 -- "$DAEMON_WORK/new-unit" "$SERVICE_FILE" || return 1
  local boot_action=disable start_action=start
  [[ "$AUTO_START" != y ]] || boot_action=enable
  [[ "$DAEMON_OLD_STATE" != Running ]] || start_action=restart
  if daemon_root systemctl --system daemon-reload &&
     service_systemctl "$boot_action" ipfs &&
     service_control "$start_action" ipfs; then
    return 0
  fi
  warn "${SERVICE_MESSAGE:-Could not apply the systemd configuration.}"
  daemon_restore_unit || warn 'Recovery was incomplete; inspect the local service configuration.'
  return 1
}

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
  local attempt endpoint=''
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
  warn 'The process is running, but local API readiness was not confirmed. It has not been force-stopped.'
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
    systemctl --system status ipfs.service --no-pager || :
  fi
}

daemon_main() (
  local user_home current_state
  local SERVICE_FILE=/etc/systemd/system/ipfs.service
  local AUTO_START=n SERVICE_IPFS_GC=disabled SERVICE_MESSAGE=''
  local IPFS_BIN IPFS_PATH="${IPFS_PATH:-}" DAEMON_WORK
  local DAEMON_HAD_UNIT DAEMON_OLD_STATE DAEMON_OLD_ENABLED
  # Never reuse a selected remote endpoint or its authentication.
  unset API AUTH
  service_context_init
  ui_theme_init
  user_home=$(getent passwd "$ACTUAL_USER" | cut -d: -f6)
  if [[ -z "$user_home" ]] || ! id -u "$ACTUAL_USER" >/dev/null 2>&1; then
    warn 'The selected local IPFS user could not be resolved.'; return 1
  fi
  IPFS_PATH="${IPFS_PATH:-$user_home/.ipfs}"
  IPFS_BIN=$(command -v ipfs) || { warn 'Kubo (ipfs) is not installed or is not in PATH.'; return 1; }
  IPFS_BIN=$(readlink -f -- "$IPFS_BIN") || return 1
  if [[ "$IPFS_PATH" != /* || "$IPFS_PATH$IPFS_BIN" == *$'\n'* ]]; then
    warn 'Repository and executable paths must be absolute and contain no newlines.'; return 1
  fi
  if ! daemon_as_user test -r "$IPFS_PATH/config"; then
    warn 'The repository is not initialised or its configuration is unreadable by the selected user.'
    return 1
  fi
  command -v timeout >/dev/null || { warn 'The timeout utility is required to verify local daemon readiness.'; return 1; }
  service_detect_mode
  ui_module_header
  banner 'System Check'
  info "Service manager: $SERVICE_MODE"
  current_state=$(service_query_state ipfs)
  printf '  User: %s\n  Repository: %s\n  Current status: %s\n' "$ACTUAL_USER" "$IPFS_PATH" "$current_state"
  if [[ "$SERVICE_MODE" == unavailable ]]; then
    warn 'Systemd is detected but unavailable; no process-control fallback will be attempted.'
    return 1
  fi
  if [[ "$SERVICE_MODE" == limited ]]; then
    info 'Limited process management: no supported startup-at-boot mechanism.'
    SERVICE_FILE=''
    case "$current_state" in
      Running|Stopped) ;;
      *) warn 'The process cannot be safely managed. Nothing was changed.'; return 1 ;;
    esac
  fi
  if [[ "$current_state" == Running || ( -n "$SERVICE_FILE" && -e "$SERVICE_FILE" ) ]]; then
    confirm 'The service already exists. Reconfigure it (interrupts connections)?' || return 0
  fi
  banner 'Node Configuration'
  if confirm 'Enable Garbage Collector?'; then SERVICE_IPFS_GC=enabled; fi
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
    if ! daemon_apply_systemd; then daemon_failure_details; return 1; fi
  else
    if ! daemon_apply_limited; then daemon_failure_details; return 1; fi
  fi
  if ! daemon_wait_ready; then
    daemon_failure_details
    return 1
  fi
  banner 'Configuration Successful!'
  info "The local daemon is running and its API is ready as user: $ACTUAL_USER"
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then daemon_main; fi
