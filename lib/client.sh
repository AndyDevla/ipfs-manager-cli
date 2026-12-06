#!/bin/bash

# Construir el comando con argumentos separados, nunca con eval.
ipfs_run() {
  local -a command=(ipfs)
  if [[ -n "${IPFS_USER:-}" && "${IPFS_USER}" != "$(id -un)" ]]; then
    command=(sudo -u "$IPFS_USER")
    if [[ -z "${API:-}" && -n "${IPFS_PATH:-}" ]]; then command+=(env "IPFS_PATH=$IPFS_PATH"); fi
    command+=(ipfs)
  fi
  [[ -n "${API:-}" ]] && command+=(--api "$API")
  [[ -n "${AUTH:-}" ]] && command+=(--api-auth "$AUTH")
  # Opcional: no limitar por defecto transferencias ni comandos de monitorización.
  [[ -n "${IPFS_COMMAND_TIMEOUT:-}" ]] && command+=(--timeout "$IPFS_COMMAND_TIMEOUT")
  local status=0
  "${command[@]}" "$@" || status=$?
  if (( status != 0 )); then
    printf '[ERROR] IPFS operation failed (exit code %s).\n' "$status" >&2
  fi
  return "$status"
}
