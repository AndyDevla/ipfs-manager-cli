#!/bin/bash

LOCAL_GATEWAY_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$LOCAL_GATEWAY_LIB/module-ui.sh"
source "$LOCAL_GATEWAY_LIB/forms.sh"
source "$LOCAL_GATEWAY_LIB/confirm.sh"
source "$LOCAL_GATEWAY_LIB/local-install.sh"
source "$LOCAL_GATEWAY_LIB/service-control.sh"
source "$LOCAL_GATEWAY_LIB/caddy-guard.sh"

confirm() { ui_confirm_inline "$1"; }
warn() { ui_module_warn "$1"; }

gateway_read_credentials() {
  local confirmation
  ui_read_field 'RPC domain (e.g. rpc.example.com): ' DOMAIN || return 1
  ui_read_field 'Authentication username: ' RPC_USER || return 1
  while true; do
    ui_read_field 'Authentication password: ' RPC_PASS true || return 1
    ui_read_field 'Confirm password: ' confirmation true || return 1
    [[ "$RPC_PASS" == "$confirmation" ]] && return 0
    ui_module_warn 'Passwords do not match. Try again.'
  done
}

gateway_read_repo_config() {
  service_as_user "$ACTUAL_USER" bash -c '[[ -f "$1" && ! -L "$1" ]] && cat -- "$1"' gateway-read "$1"
}

gateway_write_repo_config() {
  gateway_write_user_config "$ACTUAL_USER" "$@"
}

gateway_write_user_config() {
  local user="$1" config="$2" input="$3" expected="$4"
  service_as_user "$user" bash -c '
    set -e
    umask 077
    config="$1"; expected="$2"; remove="$3"
    check_config() {
      [[ ! -L "$config" ]] || return 1
      if [[ "$expected" == absent ]]; then [[ ! -e "$config" ]]; return; fi
      [[ -f "$config" ]] || return 1
      checksum=$(sha256sum -- "$config") || return 1
      [[ "${checksum%% *}" == "$expected" ]]
    }
    check_config
    if [[ "$remove" == true ]]; then rm -f -- "$config"; exit; fi
    stage=$(mktemp -- "${config%/*}/.ipfs-manager.XXXXXXXX")
    trap '\''rm -f -- "$stage"'\'' EXIT
    cat > "$stage"
    check_config
    mv -fT -- "$stage" "$config"
  ' gateway-write "$config" "$expected" "$([[ -z "$input" ]] && printf true || printf false)" < "${input:-/dev/null}"
}

gateway_render_caddy() {
  local mode="$1" domain="$2" api="$3"
  printf '# Managed by IPFS Manager CLI\n# IPFS Manager mode: %s\n' "$mode"
  if [[ "${4:-false}" == true || -n "${5:-}" ]]; then
    printf '{\n'
    if [[ "${4:-false}" == true ]]; then printf '\tservers {\n\t\tprotocols h1 h2\n\t}\n'; fi
    if [[ -n "${5:-}" ]]; then printf '\tpersist_config off\n'; fi
    printf '}\n\n'
  fi
  if [[ "$mode" == gateway || "$mode" == combined ]]; then
    printf '%s:4002 {\n\treverse_proxy 127.0.0.1:8081\n}\n\n' "$domain"
  fi
  printf '%s {\n' "$domain"
  if [[ "$mode" == rpc || "$mode" == combined ]]; then
    cat <<'CADDY'
	@api path /api/v0/*
	handle @api {
		@options method OPTIONS
		handle @options {
			header Access-Control-Allow-Origin "https://webui.ipfs.io"
			header Access-Control-Allow-Methods "GET, POST, PUT, DELETE, OPTIONS"
			header Access-Control-Allow-Headers "*"
			header Access-Control-Allow-Credentials "true"
			respond 204
		}
CADDY
    printf '\t\thandle {\n\t\t\treverse_proxy %s\n\t\t}\n\t}\n' "$api"
  fi
  if [[ "$mode" == rpc ]]; then
    printf '\thandle {\n\t\treverse_proxy %s\n\t}\n' "$api"
  else
    printf '\thandle {\n\t\treverse_proxy 127.0.0.1:8080\n\t}\n'
  fi
  printf '\tlog {\n\t\toutput stdout\n\t\tformat json\n\t}\n}\n'
}

gateway_validate_caddy() (
  cd -- "${CADDYFILE%/*}" || return 1
  service_as_user "$CADDY_USER" "$CADDY_BIN" validate --config - --adapter caddyfile < "$1"
)

# Read only the fields this module changes. Omit identities, keys and other node settings.
gateway_config_fields() {
  jq -ec '{Gateway: .Addresses.Gateway, Swarm: .Addresses.Swarm,
    Origins: .API.HTTPHeaders["Access-Control-Allow-Origin"],
    Credentials: .API.HTTPHeaders["Access-Control-Allow-Credentials"],
    Authorization: .API.Authorizations.api}' "$1"
}

gateway_restore_repo_fields() {
  jq -e --slurpfile record "$1" '
    $record[0] as $state
    | def apply($path; $key):
        if $state.original[$key] == $state.applied[$key] then .
        elif getpath($path) != $state.applied[$key] then error("managed Kubo setting changed: " + $key)
        elif $state.original[$key] == null then delpaths([$path])
        else setpath($path; $state.original[$key]) end;
    apply(["Addresses", "Gateway"]; "Gateway")
    | apply(["Addresses", "Swarm"]; "Swarm")
    | apply(["API", "HTTPHeaders", "Access-Control-Allow-Origin"]; "Origins")
    | apply(["API", "HTTPHeaders", "Access-Control-Allow-Credentials"]; "Credentials")
    | apply(["API", "Authorizations", "api"]; "Authorization")
  ' "$2"
}

gateway_state_prepare() {
  local mode="$1" work="$2" state="$3" old_caddy_digest="$4"
  if [[ -f "$state" && ! -L "$state" && "$(stat -c '%u:%a' -- "$state")" == "$EUID:600" ]]; then
    jq -e --arg digest "$old_caddy_digest" '
      (.original | type == "object") and (.applied | type == "object")
      and (.caddyfile | type == "string") and .caddy_digest == $digest
    ' "$state" >/dev/null || {
      ui_module_error 'Gateway settings changed outside Manager. Review the current Caddyfile before replacing or restoring it.'
      return 1
    }
    cp -- "$state" "$work/state.old" || return 1
  elif [[ -e "$state" || -L "$state" ]]; then
    ui_module_error 'The saved gateway state is unsafe or unreadable.'
    return 1
  elif [[ "$mode" == disable ]]; then
    # Older Manager versions saved adjacent backups. Only adopt a backup of the
    # same node and an administrator-owned Caddyfile when both can be verified.
    if ! grep -Fxq '# Managed by IPFS Manager CLI' "$work/caddy.old" ||
       ! gateway_read_legacy_backup "$KUBO_CONFIG.bak" > "$work/legacy.ipfs" ||
       [[ -L "$CADDYFILE.bak" || ! -f "$CADDYFILE.bak" || "$(stat -c '%u' "$CADDYFILE.bak")" != 0 ]] ||
       ! jq -es '.[0].Identity.PeerID as $peer | ($peer | type == "string") and $peer == .[1].Identity.PeerID' \
         "$work/legacy.ipfs" "$work/ipfs.old" >/dev/null; then
      ui_module_error 'No verified pre-Gateway configuration was found. Restore the original files manually.'
      return 1
    fi
    gateway_config_fields "$work/legacy.ipfs" > "$work/original.json" &&
      gateway_config_fields "$work/ipfs.old" > "$work/applied.json" &&
      jq -n --slurpfile original "$work/original.json" --slurpfile applied "$work/applied.json" \
        --rawfile caddyfile "$CADDYFILE.bak" \
        '{original: $original[0], applied: $applied[0], caddyfile: $caddyfile}' > "$work/state.old" || return 1
  else
    gateway_config_fields "$work/ipfs.old" > "$work/original.json" &&
      jq -n --slurpfile original "$work/original.json" --rawfile caddyfile "$work/caddy.old" \
        '{original: $original[0], applied: $original[0], caddyfile: $caddyfile}' > "$work/state.old" || return 1
  fi
}

gateway_read_legacy_backup() {
  local file="$1"
  if gateway_read_repo_config "$file"; then return 0; fi
  [[ ! -L "$file" && -f "$file" && "$(stat -c '%u' -- "$file")" == 0 ]] || return 1
  dd "if=$file" iflag=nofollow,nonblock bs=1M count=16 status=none
}

gateway_service_state() {
  local state
  state=$(systemctl --system show "$1" --property=ActiveState --value) || return 1
  case "$state" in active|inactive|failed) printf '%s\n' "$state" ;; *) return 1 ;; esac
}

gateway_wait_kubo() {
  local attempt endpoint code
  for ((attempt=0; attempt<20; attempt++)); do
    [[ "$(gateway_service_state "$KUBO_UNIT")" == active ]] || return 1
    endpoint=$(service_as_user "$ACTUAL_USER" cat -- "${KUBO_CONFIG%/*}/api" 2>/dev/null) || endpoint=''
    if code=$(service_kubo_http_status "$ACTUAL_USER" "$endpoint"); then
      case "$code" in 200|401|403) return 0 ;; esac
    fi
    sleep 0.5
  done
  ui_module_error 'The Kubo service did not provide a ready local RPC listener.'
  return 1
}

gateway_restore_service() {
  local unit="$1" prior="$2" active
  active=$(gateway_service_state "$unit") || return 1
  if [[ "$prior" == active ]]; then
    [[ "$active" == active ]] || systemctl --system start "$unit"
  else
    [[ "$active" != active ]] || systemctl --system stop "$unit"
  fi
}

gateway_caddy_confined() {
  local_selinux_enforcing && [[ "$(stat -c '%C' -- "$CADDY_BIN")" == *:httpd_exec_t:* ]]
}

gateway_prepare_autosave() {
  local mode="$1" work="$2" status=0 remembered original=/dev/null
  [[ -n "${CADDY_AUTOSAVE:-}" ]] || return 0
  service_as_user "$CADDY_USER" bash -c '
    [[ ! -L "$1" ]] || exit 1
    [[ -e "$1" ]] || exit 3
    [[ -f "$1" && -O "$1" ]] && cat -- "$1"
  ' gateway-autosave "$CADDY_AUTOSAVE" > "$work/autosave.read" || status=$?
  case "$status" in
    0) mv -fT -- "$work/autosave.read" "$work/autosave.old"; original="$work/autosave.old" ;;
    3) ;;
    *) return 1 ;;
  esac
  remembered=$(jq -r '.caddy_autosave.path // empty' "$work/state.old") || return 1
  if [[ -n "$remembered" ]]; then
    [[ "$remembered" == "$CADDY_AUTOSAVE" && "$status" == 3 ]] || return 1
    if [[ "$mode" == disable ]] && jq -e '.caddy_autosave.contents != null' "$work/state.old" >/dev/null; then
      jq -ej '.caddy_autosave.contents' "$work/state.old" > "$work/autosave.new" || return 1
    fi
  elif [[ "$mode" != disable ]]; then
    jq --arg path "$CADDY_AUTOSAVE" --rawfile original "$original" --argjson status "$status" \
      '.caddy_autosave = {path: $path, contents: (if $status == 3 then null else $original end)}' \
      "$work/state.old" > "$work/state.resume" &&
      mv -fT -- "$work/state.resume" "$work/state.old" || return 1
  else return 1; fi
}

# Fedora's packaged Caddy runs in httpd_t. Add only the extra gateway listener.
# A label that predates Manager is preserved when disabling the gateway.
gateway_prepare_selinux() {
  local mode="$1" work="$2" check
  local was_managed
  was_managed=$(jq -er '(.selinux_ws_port == true) | tostring' "$work/state.old") || return 1
  if [[ "$mode" == gateway || "$mode" == combined ]] && gateway_caddy_confined; then
    local_require_tools semanage || return 1
    if local_selinux_http_port 4002; then return 0; else check=$?; fi
    (( check == 1 )) || return 1
    semanage port --add --type http_port_t --proto tcp 4002 || return 1
    SELINUX_PORT_CHANGE=added
  elif [[ "$was_managed" == true ]]; then
    local_require_tools semanage || return 1
    if local_selinux_http_port 4002 --locallist; then
      semanage port --delete --type http_port_t --proto tcp 4002 || return 1
      SELINUX_PORT_CHANGE=removed
    else
      check=$?
      (( check == 1 )) || return 1
    fi
  fi
}

gateway_apply_transaction() (
  local mode="$1" work="$2" state="$3" prior_ipfs prior_caddy
  local old_ipfs old_caddy new_ipfs new_caddy current
  local ipfs_written=false caddy_written=false started=false committed=false
  local SELINUX_PORT_CHANGE='' managed cache_old='' cache_new='' cache_written=false recovery_failed=false
  local cache_old_digest=absent cache_new_digest=absent
  prior_ipfs=$(gateway_service_state "$KUBO_UNIT") && prior_caddy=$(gateway_service_state "$CADDY_UNIT") || {
    ui_module_error 'A service is transitioning or systemd cannot report its state.'
    return 1
  }
  old_ipfs=$(local_digest "$work/ipfs.old") && old_caddy=$(local_digest "$work/caddy.old") &&
    new_ipfs=$(local_digest "$work/ipfs.new") && new_caddy=$(local_digest "$work/caddy.new") || return 1
  if [[ -f "$work/autosave.old" ]]; then
    cache_old="$work/autosave.old"; cache_old_digest=$(local_digest "$cache_old") || return 1
  fi
  if [[ -f "$work/autosave.new" ]]; then
    cache_new="$work/autosave.new"; cache_new_digest=$(local_digest "$cache_new") || return 1
  fi
  trap '
    if [[ "$committed" != true && "$started" == true ]]; then
      if [[ "$ipfs_written" == true || "$caddy_written" == true ]]; then
        systemctl --system stop "$CADDY_UNIT" "$KUBO_UNIT" ||
          printf "[ERROR] Could not stop services for configuration recovery.\n" >&2
      fi
      if [[ "$ipfs_written" == true ]]; then
        gateway_write_repo_config "$KUBO_CONFIG" "$work/ipfs.old" "$new_ipfs" ||
          printf "[ERROR] Could not restore the previous Kubo configuration.\n" >&2
      fi
      if [[ "$caddy_written" == true ]]; then
        if [[ "$(local_digest "$CADDYFILE" 2>/dev/null)" == "$new_caddy" ]] &&
           local_atomic_copy "$work/caddy.old" "$CADDYFILE" && local_restore_label "$CADDYFILE"; then :
        else printf "[ERROR] Could not restore the previous Caddyfile.\n" >&2; fi
      fi
      if [[ "$cache_written" == true ]]; then
        gateway_write_user_config "$CADDY_USER" "$CADDY_AUTOSAVE" "$cache_old" "$cache_new_digest" ||
          printf "[ERROR] Could not restore the prior Caddy autosave.\n" >&2
      fi
      case "$SELINUX_PORT_CHANGE" in
        added)
          semanage port --delete --type http_port_t --proto tcp 4002 ||
            printf "[ERROR] Could not restore the prior SELinux port policy.\n" >&2 ;;
        removed)
          semanage port --add --type http_port_t --proto tcp 4002 ||
            printf "[ERROR] Could not restore the prior SELinux port policy.\n" >&2 ;;
      esac
      gateway_restore_service "$KUBO_UNIT" "$prior_ipfs" || recovery_failed=true
      gateway_restore_service "$CADDY_UNIT" "$prior_caddy" || recovery_failed=true
      if [[ "$prior_caddy" == active ]]; then service_caddy_stable "$CADDY_UNIT" || recovery_failed=true; fi
      if [[ "$recovery_failed" == true ]]; then printf "[ERROR] Could not restore the prior service states.\n" >&2; fi
    fi
  ' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  [[ "$(local_digest "$CADDYFILE")" == "$old_caddy" ]] || return 1
  started=true
  if [[ "$prior_caddy" == active ]]; then systemctl --system stop "$CADDY_UNIT" || return 1; fi
  if [[ "$prior_ipfs" == active ]]; then systemctl --system stop "$KUBO_UNIT" || return 1; fi
  gateway_prepare_selinux "$mode" "$work" || return 1
  if [[ "$cache_old_digest" != "$cache_new_digest" ]]; then
    gateway_write_user_config "$CADDY_USER" "$CADDY_AUTOSAVE" "$cache_new" "$cache_old_digest" || return 1
    cache_written=true
  fi
  gateway_write_repo_config "$KUBO_CONFIG" "$work/ipfs.new" "$old_ipfs" || return 1
  ipfs_written=true
  current=$(local_digest "$CADDYFILE") || return 1
  [[ "$current" == "$old_caddy" ]] || return 1
  local_atomic_copy "$work/caddy.new" "$CADDYFILE" || return 1
  caddy_written=true
  local_restore_label "$CADDYFILE" || return 1
  if [[ "$mode" != disable || "$prior_ipfs" == active ]]; then
    systemctl --system start "$KUBO_UNIT" && gateway_wait_kubo || return 1
  fi
  if [[ "$mode" != disable || "$prior_caddy" == active ]]; then
    if ! systemctl --system start "$CADDY_UNIT" || ! service_caddy_stable "$CADDY_UNIT" "${CADDY_CHECK_ADMIN:-false}"; then
      systemctl --system status "$CADDY_UNIT" --lines=8 --no-pager || :
      return 1
    fi
  fi
  if [[ "$mode" == disable ]]; then rm -f -- "$state" || return 1
  else
    managed=$(jq -er '(.selinux_ws_port == true) | tostring' "$work/state.old") || return 1
    case "$SELINUX_PORT_CHANGE" in added) managed=true ;; removed) managed=false ;; esac
    jq -e --argjson managed "$managed" '.selinux_ws_port = $managed' "$work/state.new" > "$work/state.final" &&
      local_atomic_copy "$work/state.final" "$state" 600 || return 1
  fi
  committed=true
)

gateway_main() (
  local mode="$1" title work state key api='' listener old_digest new_digest confined=false resume_status
  local DOMAIN='' RPC_USER='' RPC_PASS='' KUBO_CONFIG KUBO_UNIT CADDY_UNIT CADDY_BIN CADDY_USER
  local CADDY_AUTOSAVE='' CADDY_CHECK_ADMIN=false
  local domain_pattern='^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?$'
  umask 077
  case "$mode" in
    gateway) title='Gateway Setup' ;;
    rpc) title='Secure RPC and WebUI Setup' ;;
    combined) title='Gateway + RPC Setup' ;;
    disable) title='Disable Gateway and RPC' ;;
    *) return 1 ;;
  esac
  ui_module_init "$title"
  ui_module_header
  (( EUID == 0 )) || { ui_module_error 'Run this module from System Setup or with sudo.'; return 1; }
  local_platform_detect && local_require_tools jq curl sha256sum flock sudo || return 1
  service_context_init
  service_detect_mode
  if [[ "$SERVICE_MODE" != systemd ]] ||
     ! KUBO_UNIT=$(service_unit ipfs) || ! CADDY_UNIT=$(service_unit caddy); then
    ui_module_error 'Accessible, unambiguous systemd units for Kubo and Caddy are required.'
    return 1
  fi
  ACTUAL_USER=$(service_unit_user "$KUBO_UNIT") || return 1
  KUBO_CONFIG=$(service_ipfs_repo_path) || return 1
  KUBO_CONFIG+=/config
  CADDYFILE=$(service_caddy_config_path "$CADDY_UNIT") || {
    ui_module_error "Could not identify the Caddyfile used by $CADDY_UNIT."
    return 1
  }
  [[ -f "$CADDYFILE" && ! -L "$CADDYFILE" && "$(stat -c '%u' "$CADDYFILE")" == 0 ]] &&
    local_system_directory "${CADDYFILE%/*}" || { ui_module_error 'The Caddyfile path is not safe to manage.'; return 1; }
  CADDY_USER=$(service_unit_user "$CADDY_UNIT") || return 1
  CADDY_BIN=$(service_unit_executable "$CADDY_UNIT") || return 1
  if service_caddy_uses_resume "$CADDY_UNIT"; then
    CADDY_AUTOSAVE=$(service_caddy_autosave_path "$CADDY_UNIT" "$CADDY_USER" "$CADDY_BIN") || {
      ui_module_error "Could not resolve the autosave path used by $CADDY_UNIT."
      return 1
    }
  else
    resume_status=$?
    (( resume_status == 1 )) || return 1
  fi
  if gateway_caddy_confined; then confined=true; fi
  if [[ "$mode" == rpc || "$mode" == combined ]]; then
    gateway_read_credentials || return 0
    [[ -n "$RPC_USER" && "$RPC_USER" != *:* && -n "$RPC_PASS" &&
       ! "$RPC_USER$RPC_PASS" =~ [[:cntrl:]] ]] || {
      ui_module_error 'Enter a username without colons and a non-empty password.'
      return 1
    }
  elif [[ "$mode" == gateway ]]; then
    ui_read_field 'Gateway domain: ' DOMAIN || return 0
  fi
  if [[ "$mode" != disable ]]; then
    [[ "$DOMAIN" =~ $domain_pattern && "$DOMAIN" != *..* ]] || {
      ui_module_error 'Enter a hostname without a scheme, port or path.'
      return 1
    }
    check_caddy_replacement "$CADDYFILE" || return 0
  fi
  ui_module_summary 'Configuration Summary' "Kubo service" "$KUBO_UNIT" "Kubo repository" "${KUBO_CONFIG%/*}" \
    "Caddy service" "$CADDY_UNIT" Caddyfile "$CADDYFILE" Domain "${DOMAIN:-restore saved configuration}"
  if [[ "$confined" == true && ( "$mode" == gateway || "$mode" == combined ) ]]; then
    local_require_tools semanage || return 1
    ui_module_info 'SELinux will authorize the Caddy WebSocket listener on TCP 4002 when needed.'
  fi
  confirm 'Apply this local gateway configuration? Active connections may be interrupted.' || return 0
  local_install_lock || return 1
  work=$(mktemp -d /tmp/ipfs-manager-gateway.XXXXXXXX) || return 1
  trap 'rm -rf -- "$work"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  key=$(printf '%s\0%s\0' "$KUBO_CONFIG" "$CADDYFILE" | sha256sum) || return 1
  state="$LOCAL_INSTALL_STATE/gateway-${key%% *}.json"
  gateway_read_repo_config "$KUBO_CONFIG" > "$work/ipfs.old" &&
    cp -p -- "$CADDYFILE" "$work/caddy.old" || return 1
  old_digest=$(local_digest "$work/caddy.old") || return 1
  gateway_state_prepare "$mode" "$work" "$state" "$old_digest" || return 1
  gateway_prepare_autosave "$mode" "$work" || {
    ui_module_error 'Could not verify the Caddy autosave configuration. Review it before applying changes.'
    return 1
  }
  if [[ "$mode" == disable ]]; then
    gateway_restore_repo_fields "$work/state.old" "$work/ipfs.old" > "$work/ipfs.new" &&
      jq -ej '.caddyfile' "$work/state.old" > "$work/caddy.new" || return 1
  else
    # Build from the original settings for fields managed by this module.
    gateway_restore_repo_fields "$work/state.old" "$work/ipfs.old" > "$work/ipfs.base" || return 1
    if [[ "$mode" == rpc || "$mode" == combined ]]; then
      listener=$(jq -er '.Addresses.API | select(type == "string")' "$work/ipfs.base") || return 1
      if [[ "$listener" != /ip4/127.0.0.1/* && "$listener" != /ip6/::1/* ]] ||
         ! api=$(service_loopback_api "$listener"); then
        ui_module_error 'Gateway RPC requires a loopback TCP listener in Addresses.API.'
        return 1
      fi
    fi
    printf '%s' "$RPC_PASS" > "$work/password"
    jq -e --arg domain "https://$DOMAIN" --arg user "$RPC_USER" --rawfile pass "$work/password" \
      --arg mode "$mode" -f "$LOCAL_GATEWAY_LIB/gateway-config.jq" "$work/ipfs.base" > "$work/ipfs.new" &&
      gateway_render_caddy "$mode" "$DOMAIN" "$api" "$confined" "$CADDY_AUTOSAVE" > "$work/caddy.new" || return 1
    rm -f -- "$work/password"
    gateway_config_fields "$work/ipfs.new" > "$work/applied.json" || return 1
    new_digest=$(local_digest "$work/caddy.new") || return 1
    jq --slurpfile applied "$work/applied.json" --arg digest "$new_digest" \
      '.applied = $applied[0] | .caddy_digest = $digest' "$work/state.old" > "$work/state.new" || return 1
  fi
  chmod --reference="$work/caddy.old" -- "$work/caddy.new" &&
    chown --reference="$work/caddy.old" -- "$work/caddy.new" || return 1
  gateway_validate_caddy "$work/caddy.new" || { ui_module_error 'The candidate Caddyfile failed validation.'; return 1; }
  if [[ "$mode" != disable ]] && service_caddy_default_admin "$CADDY_UNIT" <<< '{}'; then CADDY_CHECK_ADMIN=true; fi
  gateway_apply_transaction "$mode" "$work" "$state" || {
    ui_module_error 'Could not apply the configuration. Review any recovery errors and service logs.'
    return 1
  }
  ui_module_ok "$title completed."
)
