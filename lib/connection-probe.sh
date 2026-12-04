#!/bin/bash

# This worker runs in its own timeout-controlled process group. Never source
# application menus here, and never fall back to an offline `ipfs id`.
connection_probe_worker() {
  local user="${IPFS_USER:-$(id -un)}" endpoint="${API:-}" repo home
  local -a client=(ipfs) reader=(cat)
  if [[ "$user" != "$(id -un)" ]]; then
    client=(sudo -n -u "$user" ipfs)
    reader=(sudo -n -u "$user" cat)
  fi
  if [[ -z "$endpoint" ]]; then
    repo="${IPFS_PATH:-}"
    if [[ -z "$repo" ]]; then
      home=$(getent passwd "$user" | cut -d: -f6)
      [[ -n "$home" ]] || { echo 'Could not locate the selected user repository.' >&2; return 1; }
      repo="$home/.ipfs"
    fi
    endpoint=$("${reader[@]}" "$repo/api") || {
      echo 'Local daemon API file is unavailable. Start the daemon or choose Local RPC.' >&2
      return 1
    }
    [[ "$endpoint" == /* && "$endpoint" != *$'\n'* ]] || {
      echo 'Invalid local daemon API address.' >&2; return 1
    }
  fi
  client+=(--api "$endpoint")
  [[ -z "${AUTH:-}" ]] || client+=(--api-auth "$AUTH")
  "${client[@]}" --timeout 5s id '--format=<id>'
}

connection_probe_sanitize() {
  local text="$1" auth="${AUTH:-}" bare user password token encoded
  local -a secrets=()
  if [[ -n "$auth" ]]; then
    bare="${auth#basic:}"
    user="${bare%%:*}"; password=''
    [[ "$bare" != *:* ]] || password="${bare#*:}"
    secrets=("$auth" "$bare")
    if command -v base64 >/dev/null; then
      encoded=$(printf '%s' "$bare" | base64 | tr -d '\n')
      secrets+=("$encoded")
    fi
    # Also cover the common URL-encoded and JSON-escaped representations.
    if command -v jq >/dev/null; then
      for token in "$auth" "$bare" "$password" "$user"; do
        [[ -n "$token" ]] || continue
        encoded=$(printf '%s' "$token" | jq -Rrs '@uri')
        secrets+=("$encoded")
        encoded=$(printf '%s' "$token" | jq -Rrs 'tojson | .[1:-1]')
        secrets+=("$encoded")
      done
    fi
    secrets+=("$password" "$user")
    for token in "${secrets[@]}"; do
      [[ -z "$token" ]] || text="${text//"$token"/[REDACTED]}"
    done
  fi
  # Diagnostics are data, not terminal escape sequences.
  printf '%s' "$text" | LC_ALL=C tr -cd '\11\12\40-\176'
}

connection_probe_once() {
  local probe_dir probe_script status=0 peer='' diagnostic
  CONNECTION_STATUS=Unverified
  CONNECTION_PEER_ID=''
  CONNECTION_PROBE_DETAIL=''
  if ! command -v timeout >/dev/null; then
    CONNECTION_PROBE_DETAIL='Cannot enforce the 5-second check: the timeout utility is unavailable.'
    return 1
  fi
  probe_script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/connection-probe.sh"
  probe_dir=$(umask 077; mktemp -d "${TMPDIR:-/tmp}/ipfs-connection.XXXXXXXX") || {
    CONNECTION_PROBE_DETAIL='Could not create a private temporary directory for the connection check.'
    return 1
  }
  # Fixed limit for this check only; IPFS_COMMAND_TIMEOUT remains unchanged.
  {
    timeout --signal=KILL 5s bash "$probe_script" --worker \
      > "$probe_dir/output" 2> "$probe_dir/error"
  } 2> "$probe_dir/launcher-error" || status=$?
  peer=$(<"$probe_dir/output")
  if (( status == 0 )) && [[ "$peer" =~ ^[A-Za-z0-9]+$ ]]; then
    CONNECTION_STATUS=Connected
    CONNECTION_PEER_ID="$peer"
    rm -rf -- "$probe_dir"
    return 0
  fi
  if (( status == 137 || status == 124 )); then
    diagnostic='The connection check exceeded its 5-second time limit.'
  elif (( status == 0 )); then
    diagnostic='The node returned an unexpected identity response.'
  else
    diagnostic="Connection check failed (exit code $status)."
  fi
  [[ ! -s "$probe_dir/error" ]] || diagnostic+=$'\n'"$(<"$probe_dir/error")"
  CONNECTION_PROBE_DETAIL=$(connection_probe_sanitize "$diagnostic")
  rm -rf -- "$probe_dir"
  return 1
}

connection_verify_selected() {
  local choice
  CONNECTION_STATUS=Unverified
  CONNECTION_PEER_ID=''
  while true; do
    printf '[INFO] Checking node connection (up to 5 seconds)...\n'
    if connection_probe_once; then return 0; fi
    while true; do
      ui_menu_select 'Connection Check Failed' 0 'Connection could not be verified' \
        1 'Retry connection check' 2 'Continue without verification' \
        3 'View error details (credentials redacted)' 0 'Back to connection setup' || return 1
      choice="$MENU_SELECTED"
      case "$choice" in
        1) break ;;
        2) return 0 ;;
        3) ui_show_result 'Connection Check Details' printf '%s\n' "$CONNECTION_PROBE_DETAIL" || : ;;
        0) return 1 ;;
      esac
    done
  done
}

if [[ "${BASH_SOURCE[0]}" == "$0" && "${1:-}" == --worker ]]; then
  connection_probe_worker
fi
