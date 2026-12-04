#!/bin/bash

# Hasta migrar a snippets, nunca reemplazar silenciosamente sitios ajenos.
check_caddy_replacement() {
  local config="${1:-/etc/caddy/Caddyfile}"
  if [[ -s "$config" ]] && ! grep -Fxq '# Managed by IPFS Manager CLI' "$config"; then
    warn "The existing Caddyfile is not marked as managed by IPFS Manager."
    warn "Replacing it can remove other sites. A backup will be created if you continue."
    confirm "Authorize replacing the ENTIRE Caddyfile?" || return 1
  fi
}
