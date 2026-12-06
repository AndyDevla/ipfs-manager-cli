#!/bin/bash

# Local service backend only. No detection or control is performed on import.
service_context_init() {
  ACTUAL_USER="${IPFS_USER:-${SUDO_USER:-${USER:-$(id -un)}}}"
  CADDYFILE=/etc/caddy/Caddyfile
  if (( EUID == 0 )); then SERVICE_STATE_DIR=/run/ipfs-manager-cli-services
  else SERVICE_STATE_DIR="${HOME}/.ipfs-manager-cli-services"; fi
}

service_detect_mode() {
  local init=''
  [[ ! -r /proc/1/comm ]] || IFS= read -r init < /proc/1/comm
  if [[ "$init" == systemd || -d /run/systemd/system ]]; then
    if command -v systemctl >/dev/null &&
       systemctl --system show --property=SystemState --value >/dev/null 2>&1; then
      SERVICE_MODE=systemd
    else SERVICE_MODE=unavailable; fi
  else SERVICE_MODE=limited; fi
}

# Resolve common packaged units and deduplicate aliases using systemd's Id.
service_unit() {
  local role="$1" unit loaded canonical selected=''
  local -a candidates
  case "$role" in
    ipfs) candidates=(ipfs.service kubo.service ipfs-daemon.service) ;;
    caddy) candidates=(caddy.service) ;;
    *) return 1 ;;
  esac
  for unit in "${candidates[@]}"; do
    loaded=$(systemctl --system show "$unit" --property=LoadState --value 2>/dev/null) || continue
    [[ "$loaded" == loaded ]] || continue
    canonical=$(systemctl --system show "$unit" --property=Id --value 2>/dev/null) || continue
    [[ "$canonical" =~ ^[a-zA-Z0-9_.@-]+\.service$ ]] || continue
    if [[ -n "$selected" && "$selected" != "$canonical" ]]; then return 2; fi
    selected="$canonical"
  done
  [[ -n "$selected" ]] || return 1
  printf '%s\n' "$selected"
}

service_unit_present() { service_unit "$1" >/dev/null; }

service_binary_path() {
  local role="$1" binary
  case "$role" in ipfs|caddy) ;; *) return 1 ;; esac
  if binary=$(type -P -- "$role"); then printf '%s\n' "$binary"; return 0; fi
  # Some distributions omit /usr/local/bin from sudo's secure_path.
  binary="/usr/local/bin/$role"
  [[ -f "$binary" && -x "$binary" ]] || return 1
  printf '%s\n' "$binary"
}

service_unit_executable() {
  local start path executable='(^|[[:space:]])path=(/[^;]+)[[:space:]];'
  start=$(systemctl --system show "$1" --property=ExecStart --value 2>/dev/null) || return 1
  [[ "$start" =~ $executable ]] || return 1
  path="${BASH_REMATCH[2]}"
  [[ -f "$path" && -x "$path" ]] || return 1
  readlink -e -- "$path"
}

service_unit_user() {
  local user
  user=$(systemctl --system show "$1" --property=User --value) || return 1
  id -un -- "${user:-root}"
}

service_as_user() {
  local user="$1" uid
  shift
  uid=$(id -u -- "$user") || return 1
  if [[ "$uid" == "$EUID" ]]; then "$@"
  elif (( EUID == 0 )); then sudo -n -H -u "$user" -- "$@"
  else sudo -H -u "$user" -- "$@"; fi
}

# Resolve the repo before initialization, without executing systemd environment files.
service_ipfs_repo_path() {
  local home unit environment files repo="${IPFS_PATH:-}" configured result
  local quoted='(^|[[:space:]])"IPFS_PATH=([^"]+)"'
  local plain='(^|[[:space:]])IPFS_PATH=([^[:space:]]+)'
  if [[ "${SERVICE_MODE:-}" == systemd ]]; then
    if unit=$(service_unit ipfs); then
      environment=$(systemctl --system show "$unit" --property=Environment --value 2>/dev/null) || return 1
      files=$(systemctl --system show "$unit" --property=EnvironmentFiles --value 2>/dev/null) || return 1
      if [[ -n "$files" ]]; then
        if [[ -z "$repo" ]]; then
          printf '[ERROR] Set IPFS_PATH to the repository configured by %s.\n' "$unit" >&2
          return 1
        fi
      elif [[ "$environment" =~ $quoted || "$environment" =~ $plain ]]; then
        configured="${BASH_REMATCH[2]}"
        if [[ -n "$repo" && "$repo" != "$configured" ]]; then
          printf '[ERROR] IPFS_PATH differs from the repository configured by %s (%s).\n' "$unit" "$configured" >&2
          return 1
        fi
        repo="$configured"
      fi
    else
      result=$?
      if (( result == 2 )); then
        printf '[ERROR] Multiple Kubo units found. Resolve the service conflict first.\n' >&2
        return 1
      fi
    fi
  fi
  if [[ -z "$repo" ]]; then
    home=$(getent passwd "$ACTUAL_USER" | cut -d: -f6)
    [[ "$home" == /* ]] || return 1
    repo="${home%/}/.ipfs"
  fi
  [[ "$repo" == /* && "$repo" != / && "$repo" != *$'\n'* ]] || return 1
  printf '%s\n' "$repo"
}

# Match only TCP endpoints that can be probed on this machine.
service_loopback_api() {
  local pattern='^(/ip4/(127\.0\.0\.1|0\.0\.0\.0)|/ip6/(::1|::))/tcp/([0-9]{1,5})$' port
  [[ "$1" =~ $pattern ]] || return 1
  port="${BASH_REMATCH[4]}"
  (( 10#$port > 0 && 10#$port <= 65535 )) || return 1
  case "${BASH_REMATCH[1]}" in
    /ip4/*) printf '127.0.0.1:%d\n' "$((10#$port))" ;;
    /ip6/*) printf '[::1]:%d\n' "$((10#$port))" ;;
  esac
}

service_kubo_http_status() {
  local user="$1" endpoint="$2" address
  local -a socket=()
  if [[ "$endpoint" == /unix/* ]]; then
    address=localhost
    socket=(--unix-socket "${endpoint#/unix}")
  else address=$(service_loopback_api "$endpoint") || return 1; fi
  service_as_user "$user" curl -q -s --noproxy '*' --proto '=http' --max-time 2 \
    -X POST -o /dev/null -w '%{http_code}' "${socket[@]}" "http://$address/api/v0/version"
}

service_caddy_config_path() {
  local unit="$1" start path
  local config='[[:space:]]--config[=[:space:]]+(/[^[:space:];}]+)'
  start=$(systemctl --system show "$unit" --property=ExecStart --value 2>/dev/null) || return 1
  [[ "$start" =~ $config ]] || return 1
  path="${BASH_REMATCH[1]}"
  [[ "$path" != *.json ]] || return 1
  if [[ "$start" == *--adapter* && "$start" != *'--adapter caddyfile'* && "$start" != *'--adapter=caddyfile'* ]]; then
    return 1
  fi
  printf '%s\n' "$path"
}

service_caddy_uses_resume() {
  local start resume='[[:space:]]--resume([[:space:];}]|$)'
  start=$(systemctl --system show "$1" --property=ExecStart --value 2>/dev/null) || return 2
  [[ "$start" =~ $resume ]]
}

service_caddy_autosave_path() {
  local unit="$1" user="$2" binary="$3" environment files name value quoted plain path
  local -a caddy_env=(env -u XDG_CONFIG_HOME)
  environment=$(systemctl --system show "$unit" --property=Environment --value) || return 1
  files=$(systemctl --system show "$unit" --property=EnvironmentFiles --value) || return 1
  [[ -z "$files" && "$user" != root ]] || return 1
  for name in HOME XDG_CONFIG_HOME; do
    quoted="(^|[[:space:]])\"$name=([^\"]+)\""
    plain="(^|[[:space:]])$name=([^[:space:]]+)"
    if [[ "$environment" =~ $quoted || "$environment" =~ $plain ]]; then
      value="${BASH_REMATCH[2]}"
      [[ "$value" == /* ]] || return 1
      caddy_env+=("$name=$value")
    fi
  done
  path=$(service_as_user "$user" "${caddy_env[@]}" "$binary" environ |
    sed -n 's/^caddy.ConfigAutosavePath=//p') || return 1
  [[ "$path" == /*/autosave.json && "$path" != *$'\n'* ]] || return 1
  printf '%s\n' "$path"
}

service_caddy_default_admin() {
  local unit="$1" environment files
  environment=$(systemctl --system show "$unit" --property=Environment --value) || return 1
  files=$(systemctl --system show "$unit" --property=EnvironmentFiles --value) || return 1
  [[ "$environment" != *CADDY_ADMIN=* && -z "$files" ]] || return 1
  # Probe the standard loopback endpoint only when the config uses it.
  jq -e '(.admin.disabled // false | not) and
    (.admin.listen // "localhost:2019" | . == "localhost:2019" or . == "127.0.0.1:2019") and
    (.admin.enforce_origin // false | not) and (.admin.origins == null)' >/dev/null
}

service_caddy_stable() {
  local unit="$1" expect_admin="${2:-false}" first current attempt admin_ready=false
  local pid='(^|[[:space:]])MainPID=[1-9][0-9]*([[:space:]]|$)'
  first=$(systemctl --system show "$unit" --property=ActiveState --property=MainPID) || return 1
  [[ $'\n'"$first"$'\n' == *$'\nActiveState=active\n'* && "$first" =~ $pid ]] || return 1
  if [[ "$expect_admin" == true ]]; then
    for ((attempt=0; attempt<20; attempt++)); do
      if curl -q -fs --noproxy '*' --proto '=http' --max-time 2 -o /dev/null http://localhost:2019/config/; then
        admin_ready=true
        break
      fi
      sleep 0.5
      current=$(systemctl --system show "$unit" --property=ActiveState --property=MainPID) || return 1
      [[ "$current" == "$first" ]] || return 1
    done
    [[ "$admin_ready" == true ]] || return 1
  fi
  # Some Caddy builds signal systemd just before attempting to bind.
  for attempt in 1 2; do
    sleep 1
    current=$(systemctl --system show "$unit" --property=ActiveState --property=MainPID) || return 1
    [[ "$current" == "$first" ]] || return 1
  done
}

# A PID is never enough: record and recheck its start time, UID, executable and
# NUL-delimited command line hash. No shell code is read from the metadata.
service_process_identity() {
  local pid="$1" stat_line remainder uid executable digest
  local -a fields=()
  [[ "$pid" =~ ^[1-9][0-9]*$ && -r "/proc/$pid/stat" ]] || return 1
  stat_line=$(<"/proc/$pid/stat") || return 1
  remainder="${stat_line##*) }"
  read -r -a fields <<< "$remainder"
  [[ "${fields[0]:-}" != Z && "${fields[19]:-}" =~ ^[0-9]+$ ]] || return 1
  uid=$(awk '/^Uid:/ {print $2; exit}' "/proc/$pid/status" 2>/dev/null) || return 1
  executable=$(readlink -- "/proc/$pid/exe" 2>/dev/null) || return 1
  digest=$(sha256sum "/proc/$pid/cmdline" 2>/dev/null) || return 1
  [[ "$uid" =~ ^[0-9]+$ && -n "$executable" && "$executable" != *$'\n'* ]] || return 1
  printf '%s\n' "${fields[19]}" "$uid" "$executable" "${digest%% *}"
}

service_state_directory() {
  local owner
  [[ ! -L "$SERVICE_STATE_DIR" ]] || return 1
  if [[ ! -d "$SERVICE_STATE_DIR" ]]; then
    (umask 077; mkdir -m 700 -- "$SERVICE_STATE_DIR") || return 1
  fi
  owner=$(stat -c '%u' -- "$SERVICE_STATE_DIR") || return 1
  [[ "$owner" == "$EUID" ]] || return 1
  chmod 700 -- "$SERVICE_STATE_DIR" || return 1
}

service_managed_identity() {
  local service="$1" current
  local -a recorded=()
  [[ ! -L "$SERVICE_STATE_DIR" && -d "$SERVICE_STATE_DIR" &&
     ! -L "$SERVICE_STATE_DIR/$service.pid" && -f "$SERVICE_STATE_DIR/$service.pid" ]] || return 1
  [[ "$(stat -c '%u' -- "$SERVICE_STATE_DIR" 2>/dev/null)" == "$EUID" &&
     "$(stat -c '%a' -- "$SERVICE_STATE_DIR" 2>/dev/null)" == 700 &&
     "$(stat -c '%u' -- "$SERVICE_STATE_DIR/$service.pid" 2>/dev/null)" == "$EUID" ]] || return 1
  mapfile -t recorded < "$SERVICE_STATE_DIR/$service.pid"
  (( ${#recorded[@]} == 5 )) || return 1
  current=$(service_process_identity "${recorded[0]}") || return 1
  [[ "$current" == "$(printf '%s\n' "${recorded[@]:1}")" ]] || return 1
  printf '%s' "${recorded[0]}"
}

# Only a well-formed, privately owned record can be retired automatically.
# An unreadable/changed live process is NOT evidence that it has exited.
service_record_gone() {
  local service="$1" stat_line remainder
  local -a recorded=() fields=()
  [[ ! -L "$SERVICE_STATE_DIR" && -d "$SERVICE_STATE_DIR" &&
     "$(stat -c '%u:%a' -- "$SERVICE_STATE_DIR" 2>/dev/null)" == "$EUID:700" &&
     -f "$SERVICE_STATE_DIR/$service.pid" && -r "$SERVICE_STATE_DIR/$service.pid" &&
     ! -L "$SERVICE_STATE_DIR/$service.pid" &&
     "$(stat -c '%u' -- "$SERVICE_STATE_DIR/$service.pid" 2>/dev/null)" == "$EUID" ]] || return 1
  mapfile -t recorded < "$SERVICE_STATE_DIR/$service.pid" || return 1
  (( ${#recorded[@]} == 5 )) || return 1
  [[ "${recorded[0]}" =~ ^[1-9][0-9]*$ && "${recorded[1]}" =~ ^[0-9]+$ &&
     "${recorded[2]}" =~ ^[0-9]+$ && "${recorded[3]}" == /* &&
     "${recorded[4]}" =~ ^[a-f0-9]{64}$ ]] || return 1
  [[ -d "/proc/${recorded[0]}" ]] || return 0
  [[ -r "/proc/${recorded[0]}/stat" ]] || return 1
  stat_line=$(<"/proc/${recorded[0]}/stat") || return 1
  remainder="${stat_line##*) }"
  read -r -a fields <<< "$remainder"
  [[ "${fields[19]:-}" =~ ^[0-9]+$ ]] || return 1
  # A reused PID also proves the recorded incarnation has ended.
  [[ "${fields[19]}" != "${recorded[1]}" || "${fields[0]}" == Z ]]
}

service_ipfs_selected_repo() {
  local home repo
  home=$(getent passwd "$ACTUAL_USER" | cut -d: -f6)
  [[ -n "$home" ]] || return 1
  repo="${IPFS_PATH:-$home/.ipfs}"
  if [[ -z "${IPFS_PATH:-}" && ( -e "$SERVICE_STATE_DIR/ipfs.repo" || -L "$SERVICE_STATE_DIR/ipfs.repo" ) ]]; then
    [[ ! -L "$SERVICE_STATE_DIR" &&
       "$(stat -c '%u:%a' -- "$SERVICE_STATE_DIR" 2>/dev/null)" == "$EUID:700" &&
       -f "$SERVICE_STATE_DIR/ipfs.repo" && ! -L "$SERVICE_STATE_DIR/ipfs.repo" &&
       "$(stat -c '%u' -- "$SERVICE_STATE_DIR/ipfs.repo" 2>/dev/null)" == "$EUID" ]] || return 1
    repo=$(<"$SERVICE_STATE_DIR/ipfs.repo")
  fi
  [[ "$repo" == /* && "$repo" != *$'\n'* && -d "$repo" ]] || return 1
  readlink -e -- "$repo"
}

service_process_exited() {
  local pid="$1" stat_line remainder
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  [[ -d "/proc/$pid" ]] || return 0
  [[ -r "/proc/$pid/stat" ]] || return 1
  if ! IFS= read -r stat_line 2>/dev/null < "/proc/$pid/stat"; then
    [[ ! -d "/proc/$pid" ]]
    return "$?"
  fi
  remainder="${stat_line##*) }"
  [[ "$remainder" == Z\ * || "$remainder" == X\ * ]]
}

# Recognise the old launcher's simple "ipfs daemon [--enable-gc]" form.
# Unknown flags, unreadable environments and multiple matches fail closed.
# No signal or metadata write is performed during discovery.
service_external_ipfs_matches() {
  local pid="$1" binary identity uid entry process_home='' process_repo='' selected_repo arg
  local -a parts=() argv=() environment=()
  service_process_exited "$pid" && return 3
  binary=$(service_binary_path ipfs) || return 1
  binary=$(readlink -e -- "$binary") || return 1
  identity=$(service_process_identity "$pid") || return 1
  mapfile -t parts <<< "$identity"
  uid=$(id -u "$ACTUAL_USER") || return 1
  [[ "${parts[1]:-}" == "$uid" && "${parts[2]:-}" == "$binary" ]] || return 1
  mapfile -d '' -t argv 2>/dev/null < "/proc/$pid/cmdline" || return 1
  [[ "${argv[1]:-}" == daemon ]] || return 1
  SERVICE_EXTERNAL_GC=disabled
  for arg in "${argv[@]:2}"; do
    case "$arg" in
      --enable-gc|--enable-gc=true) SERVICE_EXTERNAL_GC=enabled ;;
      --enable-gc=false) SERVICE_EXTERNAL_GC=disabled ;;
      *) return 1 ;;
    esac
  done
  mapfile -d '' -t environment 2>/dev/null < "/proc/$pid/environ" || return 1
  for entry in "${environment[@]}"; do
    case "$entry" in
      IPFS_PATH=*) process_repo="${entry#IPFS_PATH=}" ;;
      HOME=*) process_home="${entry#HOME=}" ;;
    esac
  done
  if [[ -z "$process_repo" ]]; then
    [[ -n "$process_home" ]] || process_home=$(getent passwd "$ACTUAL_USER" | cut -d: -f6)
    [[ -n "$process_home" ]] || return 1
    process_repo="$process_home/.ipfs"
  fi
  [[ "$process_repo" == /* && "$process_repo" != *$'\n'* && -d "$process_repo" ]] || return 1
  process_repo=$(readlink -e -- "$process_repo") || return 1
  selected_repo=$(service_ipfs_selected_repo) || return 1
  [[ "$process_repo" == "$selected_repo" &&
     "$(service_process_identity "$pid")" == "$identity" ]] || return 1
  SERVICE_EXTERNAL_REPO="$process_repo"
  SERVICE_EXTERNAL_IDENTITY="$identity"
}

service_find_external_ipfs() {
  local candidates="$1" candidate found='' status
  while IFS= read -r candidate; do
    [[ "$candidate" =~ ^[1-9][0-9]*$ ]] || return 1
    if service_external_ipfs_matches "$candidate"; then
      [[ -z "$found" ]] || return 1
      found="$candidate"
    else
      status=$?
      (( status == 3 )) || return 1
    fi
  done <<< "$candidates"
  [[ -n "$found" ]] || return 3
  printf '%s' "$found"
}

# Called only under the existing action lock, never from menu rendering.
service_ipfs_reconcile() {
  local candidates='' status=0 pid identity repo gc temp name
  service_managed_identity ipfs >/dev/null && return 0
  if [[ -e "$SERVICE_STATE_DIR/ipfs.pid" || -L "$SERVICE_STATE_DIR/ipfs.pid" ]]; then
    service_record_gone ipfs || {
      SERVICE_MESSAGE='Kubo process record cannot be verified; no process was signalled or launched.'
      return 1
    }
    rm -f -- "$SERVICE_STATE_DIR/ipfs.pid" || return 1
  fi
  candidates=$(pgrep -x ipfs 2>/dev/null) || status=$?
  if (( status == 1 )); then return 0; fi
  if (( status != 0 )); then
    SERVICE_MESSAGE='Could not inspect local Kubo processes; no action was performed.'
    return 1
  fi
  status=0
  pid=$(service_find_external_ipfs "$candidates") || status=$?
  (( status != 3 )) || return 0
  if (( status != 0 )); then
    SERVICE_MESSAGE='No unique Kubo daemon could be verified for the selected user, executable and repository. No process was signalled.'
    return 1
  fi
  service_external_ipfs_matches "$pid" || return 1
  identity="$SERVICE_EXTERNAL_IDENTITY"
  repo="$SERVICE_EXTERNAL_REPO"
  gc="$SERVICE_EXTERNAL_GC"
  # Save only verified configuration as data, never source external files.
  for name in repo gc pid; do
    temp=$(mktemp "$SERVICE_STATE_DIR/.ipfs-adopt.XXXXXXXX") || return 1
    case "$name" in
      repo) printf '%s\n' "$repo" > "$temp" ;;
      gc) printf '%s\n' "$gc" > "$temp" ;;
      pid) printf '%s\n%s\n' "$pid" "$identity" > "$temp" ;;
    esac
    chmod 600 -- "$temp" || { rm -f -- "$temp"; return 1; }
    if [[ "$(service_process_identity "$pid")" != "$identity" ]] ||
       ! mv -T -- "$temp" "$SERVICE_STATE_DIR/ipfs.$name"; then
      rm -f -- "$temp"
      SERVICE_MESSAGE='Kubo identity changed during verification; no process was signalled.'
      return 1
    fi
  done
}

service_query_state() {
  local service="$1" active pid candidates unit status=0 external_status=0
  case "$service" in ipfs|caddy) ;; *) printf Unknown; return ;; esac
  if [[ "$SERVICE_MODE" == systemd ]]; then
    if unit=$(service_unit "$service"); then :
    else
      if (( $? == 2 )); then printf 'Ambiguous units'; else printf 'Not managed'; fi
      return 0
    fi
    active=$(systemctl --system show "$unit" --property=ActiveState --value 2>/dev/null) || {
      printf Unknown; return
    }
    case "$active" in
      active) printf Running ;;
      inactive) printf Stopped ;;
      failed) printf Failed ;;
      *) printf 'Transition / Unknown' ;;
    esac
  elif [[ "$SERVICE_MODE" == limited ]]; then
    if pid=$(service_managed_identity "$service"); then printf Running; return; fi
    if ! command -v pgrep >/dev/null; then printf Unknown; return; fi
    candidates=$(pgrep -x "$service" 2>/dev/null) || status=$?
    if (( status != 0 && status != 1 )); then printf Unknown; return; fi
    if [[ "$service" == ipfs &&
          ( -e "$SERVICE_STATE_DIR/ipfs.pid" || -L "$SERVICE_STATE_DIR/ipfs.pid" ) ]] &&
       ! service_record_gone ipfs; then printf 'Identity unavailable'; return; fi
    if (( status == 0 )); then
      if [[ "$service" == ipfs ]]; then
        service_find_external_ipfs "$candidates" >/dev/null || external_status=$?
        case "$external_status" in
          0) printf Running; return ;;
          3) ;; # Only already-exited/zombie candidates remain.
          *) printf Unmanaged; return ;;
        esac
      else printf Unmanaged; return; fi
    fi
    if [[ "$service" != ipfs && -f "$SERVICE_STATE_DIR/$service.pid" ]]; then
      # Invalid/stale identity may represent a changed executable or reused PID.
      # Do not silently authorize a new launch until this has been inspected.
      printf 'Identity unavailable'
    elif service_binary_path "$service" >/dev/null; then printf Stopped
    else printf 'Not installed'; fi
  else printf 'Manager unavailable'; fi
}

service_proxy_mode() {
  local gateway=false rpc=false
  if [[ ! -r "$CADDYFILE" ]]; then printf Unknown; return; fi
  case "$(sed -n '2p' "$CADDYFILE")" in
    '# IPFS Manager mode: gateway') printf 'Gateway only'; return ;;
    '# IPFS Manager mode: rpc') printf 'RPC only'; return ;;
    '# IPFS Manager mode: combined') printf 'Gateway + RPC'; return ;;
  esac
  grep -Eq '^[[:space:]]*reverse_proxy[[:space:]]+(localhost|127[.]0[.]0[.]1):8080([[:space:]]|$)' "$CADDYFILE" && gateway=true
  grep -Eq '^[[:space:]]*reverse_proxy[[:space:]]+(localhost|127[.]0[.]0[.]1):5001([[:space:]]|$)' "$CADDYFILE" && rpc=true
  if [[ "$gateway" == true && "$rpc" == true ]]; then printf 'Gateway + RPC'
  elif [[ "$gateway" == true ]]; then printf 'Gateway only'
  elif [[ "$rpc" == true ]]; then printf 'RPC only'
  else printf Disabled; fi
}

service_refresh() {
  local unit config CADDYFILE="${CADDYFILE:-}"
  service_detect_mode
  SERVICE_IPFS_STATE=$(service_query_state ipfs)
  SERVICE_CADDY_STATE=$(service_query_state caddy)
  if [[ "$SERVICE_MODE" == systemd ]] && unit=$(service_unit caddy); then
    if config=$(service_caddy_config_path "$unit"); then CADDYFILE="$config"
    else CADDYFILE=''; fi
  fi
  SERVICE_PROXY=$(service_proxy_mode)
}

service_systemctl() {
  local unit
  unit=$(service_unit "$2") || return 1
  if (( EUID == 0 )); then systemctl --system "$1" "$unit"
  else sudo systemctl --system "$1" "$unit"; fi
}

service_limited_start() {
  local service="$1" binary uid launch_pid pid='' identity tries home repo gc=disabled
  local -a command_line=() gc_args=()
  command -v sha256sum >/dev/null || { SERVICE_MESSAGE='Cannot verify process identity: sha256sum is unavailable.'; return 1; }
  service_state_directory || { SERVICE_MESSAGE='The private service state directory is unavailable or unsafe.'; return 1; }
  binary=$(service_binary_path "$service") || return 1
  binary=$(readlink -f -- "$binary") || return 1
  [[ -f "$binary" && -x "$binary" ]] || return 1
  if [[ "$service" == ipfs ]]; then
    uid=$(id -u "$ACTUAL_USER") || return 1
    home=$(getent passwd "$ACTUAL_USER" | cut -d: -f6)
    [[ -n "$home" ]] || { SERVICE_MESSAGE='Could not locate the local Kubo user home.'; return 1; }
    repo="${IPFS_PATH:-$home/.ipfs}"
    if [[ -z "${IPFS_PATH:-}" && ( -e "$SERVICE_STATE_DIR/ipfs.repo" || -L "$SERVICE_STATE_DIR/ipfs.repo" ) ]]; then
      [[ -f "$SERVICE_STATE_DIR/ipfs.repo" && ! -L "$SERVICE_STATE_DIR/ipfs.repo" &&
         "$(stat -c '%u' -- "$SERVICE_STATE_DIR/ipfs.repo")" == "$EUID" ]] || {
        SERVICE_MESSAGE='Unsafe saved Kubo repository configuration.'; return 1
      }
      repo=$(<"$SERVICE_STATE_DIR/ipfs.repo")
    fi
    [[ "$repo" == /* && "$repo" != *$'\n'* ]] || {
      SERVICE_MESSAGE='Kubo repository path must be absolute and contain no newlines.'; return 1
    }
    if [[ -n "${SERVICE_IPFS_GC:-}" ]]; then gc="$SERVICE_IPFS_GC"
    elif [[ -e "$SERVICE_STATE_DIR/ipfs.gc" || -L "$SERVICE_STATE_DIR/ipfs.gc" ]]; then
      [[ -f "$SERVICE_STATE_DIR/ipfs.gc" && ! -L "$SERVICE_STATE_DIR/ipfs.gc" &&
         "$(stat -c '%u' -- "$SERVICE_STATE_DIR/ipfs.gc")" == "$EUID" ]] || {
        SERVICE_MESSAGE='Unsafe saved Kubo GC configuration.'; return 1
      }
      gc=$(<"$SERVICE_STATE_DIR/ipfs.gc")
    fi
    case "$gc" in
      enabled) gc_args=(--enable-gc) ;;
      disabled) ;;
      *) SERVICE_MESSAGE='Invalid Kubo GC configuration; no process was launched.'; return 1 ;;
    esac
    command_line=(env "IPFS_PATH=$repo" "$binary" daemon "${gc_args[@]}")
    if [[ "$uid" != "$EUID" ]]; then
      command_line=(sudo -n -H -u "$ACTUAL_USER" "${command_line[@]}")
    fi
  else
    uid="$EUID"
    command_line=("$binary" run --config "$CADDYFILE")
  fi
  # The selected user's shell prints its own PID before exec. The file is
  # opened here, so it stays private even when Kubo runs as another user.
  # Do not overwrite an old log/state through a symlink.
  [[ ! -L "$SERVICE_STATE_DIR/$service.log" && ! -L "$SERVICE_STATE_DIR/$service.pid" ]] || {
    SERVICE_MESSAGE='Unsafe service log or PID file.'; return 1
  }
  (umask 077; : > "$SERVICE_STATE_DIR/$service.log") || return 1
  # A failed/unverifiable launch must block retries, not risk a second daemon.
  (umask 077; printf 'Launch pending\n' > "$SERVICE_STATE_DIR/$service.pid") || return 1
  if [[ "$service" == ipfs && "$uid" != "$EUID" ]]; then
    command_line=(sudo -n -H -u "$ACTUAL_USER" bash -c \
      'trap "" HUP; printf "%s\n" "$$"; exec "$@"' service-launch \
      env "IPFS_PATH=$repo" "$binary" daemon "${gc_args[@]}")
  else
    command_line=(bash -c 'trap "" HUP; printf "%s\n" "$$"; exec "$@"' service-launch "${command_line[@]}")
  fi
  (
    umask 077
    # The long-lived daemon must not inherit the action lock.
    if [[ -n "${lock_fd:-}" ]]; then exec {lock_fd}>&-; fi
    exec "${command_line[@]}" </dev/null > "$SERVICE_STATE_DIR/$service.log" 2>&1
  ) &
  launch_pid=$!
  for ((tries=0; tries<30; tries++)); do
    if [[ -s "$SERVICE_STATE_DIR/$service.log" ]]; then
      IFS= read -r pid < "$SERVICE_STATE_DIR/$service.log" || :
      if [[ "$pid" =~ ^[1-9][0-9]*$ ]] && identity=$(service_process_identity "$pid"); then
        local -a parts=()
        mapfile -t parts <<< "$identity"
        if [[ "${parts[1]:-}" == "$uid" && "${parts[2]:-}" == "$binary" ]]; then
          (umask 077; printf '%s\n%s\n' "$pid" "$identity" > "$SERVICE_STATE_DIR/$service.pid") || return 1
          if [[ "$service" == ipfs ]]; then
            local gc_file repo_file
            gc_file=$(mktemp "$SERVICE_STATE_DIR/.ipfs-gc.XXXXXXXX") || return 1
            if ! printf '%s\n' "$gc" > "$gc_file" ||
               ! mv -T -- "$gc_file" "$SERVICE_STATE_DIR/ipfs.gc"; then
              rm -f -- "$gc_file"
              SERVICE_MESSAGE='Kubo was launched, but its GC setting could not be saved.'
              return 1
            fi
            repo_file=$(mktemp "$SERVICE_STATE_DIR/.ipfs-repo.XXXXXXXX") || return 1
            if ! printf '%s\n' "$repo" > "$repo_file" ||
               ! mv -T -- "$repo_file" "$SERVICE_STATE_DIR/ipfs.repo"; then
              rm -f -- "$repo_file"
              SERVICE_MESSAGE='Kubo was launched, but its repository setting could not be saved.'
              return 1
            fi
          fi
          SERVICE_MESSAGE="Started $service (limited process management)."
          return 0
        fi
      fi
    fi
    if ! kill -0 "$launch_pid" 2>/dev/null; then
      SERVICE_MESSAGE="Could not start or verify $service. See its private service log."
      return 1
    fi
    sleep 0.1
  done
  SERVICE_MESSAGE="Could not verify the launched $service process. No process was signalled; inspect the service log before retrying."
  return 1
}

service_limited_stop() {
  local service="$1" pid deadline wait_seconds=5
  pid=$(service_managed_identity "$service") || {
    SERVICE_MESSAGE="Cannot safely identify $service; no process was signalled."; return 1
  }
  # Recheck immediately before signalling only this recorded PID.
  [[ "$(service_managed_identity "$service")" == "$pid" ]] || return 1
  if ! kill -TERM "$pid"; then
    if ! service_record_gone "$service"; then
      SERVICE_MESSAGE="Could not signal $service."; return 1
    fi
  fi
  [[ "$service" != ipfs ]] || wait_seconds=30
  deadline=$((SECONDS+wait_seconds))
  while true; do
    if service_process_exited "$pid" || service_record_gone "$service"; then
      rm -f -- "$SERVICE_STATE_DIR/$service.pid"
      SERVICE_MESSAGE="Stopped $service."
      return 0
    fi
    # Identity can become unreadable while the process exits. Wait for a
    # confirmed exit instead of mistaking that transition for a failed stop.
    # Never send another signal (even if the PID is reused).
    (( SECONDS < deadline )) || break
    sleep 0.1
  done
  SERVICE_MESSAGE="Could not confirm $service (PID $pid) stopped within ${wait_seconds}s; it was not force-killed or restarted. Refresh status to check for a later exit."
  return 1
}

service_control() {
  local lock_fd status=0
  if [[ "$SERVICE_MODE" != limited ]]; then
    service_control_impl "$@"
    return "$?"
  fi
  if ! command -v flock >/dev/null || ! service_state_directory ||
     [[ -L "$SERVICE_STATE_DIR/control.lock" ]]; then
    SERVICE_MESSAGE='Limited service control requires a safe state directory and flock. No action was performed.'
    return 1
  fi
  exec {lock_fd}> "$SERVICE_STATE_DIR/control.lock" || return 1
  if ! flock -n "$lock_fd"; then
    exec {lock_fd}>&-
    SERVICE_MESSAGE='Another local service action is in progress. No action was performed.'
    return 1
  fi
  if [[ "${2:-}" == ipfs && ( "${1:-}" == start || "${1:-}" == stop || "${1:-}" == restart ) ]]; then
    if service_ipfs_reconcile; then service_control_impl "$@" || status=$?
    else status=1; fi
  else service_control_impl "$@" || status=$?; fi
  exec {lock_fd}>&-
  return "$status"
}

service_control_impl() {
  local action="$1" service="$2" state unit
  SERVICE_MESSAGE=''
  case "$service" in ipfs|caddy) ;; *) SERVICE_MESSAGE='Unsupported local service.'; return 1 ;; esac
  case "$action" in start|stop|restart) ;; *) SERVICE_MESSAGE='Unsupported service action.'; return 1 ;; esac
  state=$(service_query_state "$service")
  case "$state" in
    Running)
      if [[ "$action" == start ]]; then SERVICE_MESSAGE="$service is already running."; return 0; fi ;;
    Stopped|Failed)
      if [[ "$action" != start ]]; then
        SERVICE_MESSAGE="$service is not running. Use Start instead."; return 1
      fi ;;
    *) SERVICE_MESSAGE="Control unavailable for $service: $state. No action was performed."; return 1 ;;
  esac
  if [[ "$SERVICE_MODE" == systemd ]]; then
    if ! service_systemctl "$action" "$service"; then
      SERVICE_MESSAGE="Could not $action $service."; return 1
    fi
    if [[ "$service" == caddy && "$action" != stop ]] &&
       { ! unit=$(service_unit caddy) || ! service_caddy_stable "$unit"; }; then
      SERVICE_MESSAGE='Caddy did not remain active after startup. Review its systemd journal.'
      return 1
    fi
    state=$(service_query_state "$service")
    if [[ ( "$action" == stop && "$state" == Stopped ) ||
          ( "$action" != stop && "$state" == Running ) ]]; then
      SERVICE_MESSAGE="$service: $action completed."; return 0
    fi
    SERVICE_MESSAGE="$service: requested $action, but current state is $state."
    return 1
  fi
  if [[ "$action" == stop ]]; then service_limited_stop "$service"
  elif [[ "$action" == start ]]; then service_limited_start "$service"
  else
    service_limited_stop "$service" || return 1
    [[ "$(service_query_state "$service")" == Stopped ]] || {
      SERVICE_MESSAGE="Could not confirm $service stopped; restart aborted."; return 1
    }
    service_limited_start "$service"
  fi
}

service_control_both() {
  local action="$1" service status=0 state unit
  SERVICE_MESSAGE=''
  if [[ "$SERVICE_MODE" != systemd ]] ||
     ! service_unit_present ipfs || ! service_unit_present caddy; then
    SERVICE_MESSAGE='Combined startup actions require accessible systemd units for both Kubo and Caddy. Nothing was changed.'
    return 1
  fi
  case "$action" in start|stop) ;; *) return 1 ;; esac
  for service in ipfs caddy; do
    if [[ "$action" == start ]]; then
      service_systemctl enable "$service" || status=1
      service_systemctl start "$service" || status=1
      if [[ "$service" == caddy ]]; then
        unit=$(service_unit caddy) && service_caddy_stable "$unit" || status=1
      fi
    else
      service_systemctl stop "$service" || status=1
      service_systemctl disable "$service" || status=1
    fi
    state=$(service_query_state "$service")
    [[ ( "$action" == start && "$state" == Running ) ||
       ( "$action" == stop && "$state" == Stopped ) ]] || status=1
  done
  if (( status == 0 )); then SERVICE_MESSAGE="Both services: $action and startup configuration completed."
  else SERVICE_MESSAGE='Some service/startup actions failed. Review the reported errors and refreshed status; completed changes were not rolled back.'; fi
  return "$status"
}
