#!/bin/bash
SERVICE_MODULE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$SERVICE_MODULE_DIR/lib/menu.sh"
source "$SERVICE_MODULE_DIR/lib/results.sh"
source "$SERVICE_MODULE_DIR/lib/service-control.sh"

service_context_init

service_confirm() {
  local answer=''
  read -r -p "$1 [y/N]: " answer || answer=''
  ui_is_yes "$answer"
}

service_action_result() {
  local status=0
  "$@" || status=$?
  printf '%s\n' "$SERVICE_MESSAGE"
  return "$status"
}

service_action_notice() {
  printf '%s\n' "$1"
  return 1
}

# Pure selection metadata: confirmation stays in the active menu screen.
service_menu_confirm_prompt() {
  local service action
  case "$1" in
    1|3) [[ "$SERVICE_IPFS_STATE" == Running ]] || return 0; service=Kubo ;;
    2|4) [[ "$SERVICE_CADDY_STATE" == Running ]] || return 0; service=Caddy ;;
    5|6)
      [[ "$SERVICE_MODE" == systemd ]] || return 0
      [[ "$1" == 5 ]] && action=Stop || action=Start
      printf 'Confirm %s of BOTH services and change startup at boot?' "$action"
      return 0 ;;
    *) return 0 ;;
  esac
  case "$1" in 1|2) action=Stop ;; *) action=Restart ;; esac
  printf 'Confirm %s %s? Connections will be interrupted.' "$action" "$service"
}

# The shared menu clips plain text before adding color, so ANSI sequences
# cannot consume the available width or be cut midway on narrow terminals.
service_context_format() {
  local text="$1" value color prefix
  if [[ -n "${NO_COLOR:-}" ]]; then printf ' %s\n' "$text"; return; fi
  case "$text" in
    'Kubo: '*)
      for prefix in Kubo Caddy; do
        if [[ "$prefix" == Kubo ]]; then value="$SERVICE_IPFS_STATE"
        else value="$SERVICE_CADDY_STATE"; fi
        case "$value" in
          Running) color="$UI_SUCCESS" ;;
          Stopped|Unmanaged|'Not managed'|'Transition / Unknown') color="$UI_WARNING" ;;
          'Not installed') color="$UI_MUTED" ;;
          *) color="$UI_ERROR" ;;
        esac
        text="${text//"$prefix: $value"/"$prefix: $color$value$UI_RESET"}"
      done ;;
    'Proxy (configured): '*)
      case "$SERVICE_PROXY" in
        Disabled) color="$UI_MUTED" ;;
        Unknown) color="$UI_WARNING" ;;
        *) color="$UI_ACCENT" ;;
      esac
      text="${text/#'Proxy (configured): '/'Proxy (configured): '"$color"}" ;;
    *) text="$UI_ACCENT$text" ;;
  esac
  printf ' %s%s%s\n' "$UI_RESET" "$text" "$UI_RESET"
}

service_action_failure() {
  cat -- "$1"
  return "$2"
}

# Execute once; successful output is deliberately silent. Failed output is
# captured intact for the existing scrollable viewer with its original status.
service_run_quietly() (
  local output status
  umask 077
  output=$(mktemp "${TMPDIR:-/tmp}/ipfs-service-action.XXXXXXXX") || return 1
  trap 'rm -f -- "$output"' EXIT
  if "$@" > "$output" 2>&1; then return 0; else status=$?; fi
  ui_show_result 'Local Service Action' service_action_failure "$output" "$status" || :
  return "$status"
)

service_menu() {
  local UI_MENU_CONTEXT_FORMATTER=service_context_format
  local UI_MENU_CONFIRM_PROMPT=service_menu_confirm_prompt
  local context mode_label choice service action state both_suffix=''
  local -a options=()
  local -a result_command=()
  service_refresh
  while true; do
    case "$SERVICE_MODE" in
      systemd) mode_label=systemd; both_suffix='' ;;
      limited) mode_label='Limited (no systemd)'; both_suffix=' [unavailable: requires systemd]' ;;
      *) mode_label='systemd unavailable'; both_suffix=' [unavailable]' ;;
    esac
    context="This local machine | Manager: $mode_label"
    context+=$'\n'"Kubo: $SERVICE_IPFS_STATE | Caddy: $SERVICE_CADDY_STATE"
    context+=$'\n'"Proxy (configured): $SERVICE_PROXY"
    options=()
    if [[ "$SERVICE_IPFS_STATE" == Running ]]; then options+=('!1' 'Stop Kubo')
    else options+=(1 'Start Kubo'); fi
    if [[ "$SERVICE_CADDY_STATE" == Running ]]; then options+=('!2' 'Stop Caddy')
    else options+=(2 'Start Caddy'); fi
    options+=('!3' 'Restart Kubo' '!4' 'Restart Caddy'
      '!5' "Stop both and disable startup at boot$both_suffix"
      '!6' "Start both and enable startup at boot$both_suffix"
      r 'Refresh status and proxy (R)' 0 'Back to Node and Network')
    ui_menu_select 'Local Services and Status' 0 "$context" "${options[@]}" || return 0
    choice="$MENU_SELECTED"
    case "$choice" in
      0) return 0 ;;
      r) service_refresh; continue ;;
      1|2|3|4)
        case "$choice" in 1|3) service=ipfs; state="$SERVICE_IPFS_STATE" ;;
          *) service=caddy; state="$SERVICE_CADDY_STATE" ;; esac
        case "$choice" in 3|4) action=restart ;;
          *) [[ "$state" == Running ]] && action=stop || action=start ;; esac
        # Do not turn Restart into Start when the service is stopped.
        if [[ "$action" == restart && "$state" != Running ]]; then
          result_command=(service_action_notice "$service is not running or safely managed. Use Start if it is stopped.")
        else
          result_command=(service_action_result service_control "$action" "$service")
        fi ;;
      5|6)
        if [[ "$SERVICE_MODE" != systemd ]]; then
          result_command=(service_action_notice 'These combined actions require systemd startup management. Nothing was changed.')
        else
          [[ "$choice" == 5 ]] && action=stop || action=start
          result_command=(service_action_result service_control_both "$action")
        fi ;;
    esac
    service_run_quietly "${result_command[@]}" || :
    service_refresh
  done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then service_menu; fi
