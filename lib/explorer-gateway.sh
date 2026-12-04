#!/bin/bash

explorer_gateway_valid() {
  local pattern='^https://(\[[A-Za-z0-9:.%_-]+\]|[A-Za-z0-9._-]+)(:[0-9]+)?(/[A-Za-z0-9._~/-]*)?$'
  [[ "$1" =~ $pattern ]]
}

explorer_gateway_file() {
  local key id="${API:-direct-local}"
  # Remote URLs are keyed by address; local addresses include the local repo.
  if [[ "${IPFS_CONNECTION_KIND:-}" != remote && "$id" != /dns* ]]; then
    id+="|${IPFS_USER:-$(id -un)}|${IPFS_PATH:-}"
  fi
  key=$(printf '%s' "$id" | sha256sum) || return 1
  printf '%s/ipfs-manager-cli/gateways/%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}" "${key%% *}"
}

explorer_gateway_load() {
  local file value
  EXPLORER_GATEWAY=''
  file=$(explorer_gateway_file) || return 0
  if [[ -f "$file" && ! -L "$file" && -O "$file" ]]; then
    IFS= read -r value < "$file" || return 0
  else
    value="${IPFS_GATEWAY_URL:-}"
  fi
  if explorer_gateway_valid "$value"; then EXPLORER_GATEWAY="${value%/}"; fi
}

explorer_gateway_save() (
  umask 077
  local value="$1" file dir stage
  [[ -z "$value" ]] || explorer_gateway_valid "$value" || return 1
  file=$(explorer_gateway_file) || return 1
  dir="${file%/*}"
  mkdir -p -- "$dir" || return 1
  [[ -d "$dir" && -O "$dir" && ! -L "$dir" ]] || return 1
  chmod 700 -- "$dir" || return 1
  stage=$(mktemp -- "$dir/.gateway.XXXXXXXX") || return 1
  trap 'rm -f -- "$stage"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  printf '%s\n' "${value%/}" > "$stage" && mv -T -- "$stage" "$file"
)

explorer_gateway_prompt() {
  local value
  explorer_action_ask "Gateway: ${EXPLORER_GATEWAY:-not set}"$'\n''HTTPS base URL (- clears, Enter cancels):' || return 0
  value="$DUAL_PANEL_BATCH_ANSWER"
  [[ "$value" != - ]] || value=''
  if explorer_gateway_save "$value"; then
    EXPLORER_GATEWAY="${value%/}"
    message="Sharing gateway: ${EXPLORER_GATEWAY:-not set}."
  else
    explorer_action_view 'Gateway not saved' 'Use an HTTPS URL without credentials, query, or fragment.'
    return 1
  fi
}
