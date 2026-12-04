#!/bin/bash

# =============================================================================
#  IPFS Gateway & RPC - Reset to Defaults (Option 4 -> Sub 5)
#  Versión corregida para entornos GCP / No-Systemd
# =============================================================================

set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/confirm.sh"

# --- Colores ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/module-ui.sh"
ui_module_init 'Disable Gateway and RPC'

RED="$UI_MODULE_ERROR"
GREEN="$UI_MODULE_OK"
YELLOW="$UI_MODULE_WARN"
CYAN="$UI_MODULE_INFO"
NC="$UI_MODULE_RESET"

banner() { ui_module_section "$1"; }
info() { ui_module_info "$1"; }
warn() { ui_module_warn "$1"; }
confirm() { ui_confirm_inline "$1"; }

# --- Variables de Contexto ---
user_name="${IPFS_USER:-${SUDO_USER:-$USER}}"
USER_HOME=$(getent passwd "$user_name" | cut -d: -f6)
IPFS_PATH="${USER_HOME}/.ipfs"
CONFIG_PATH="$IPFS_PATH/config"

# =============================================================================
#  1. DETECCIÓN ROBUSTA DE INIT
# =============================================================================
ui_module_header
banner "Configuration Reset: Default Mode"

if [[ -d /run/systemd/system ]] || grep -q "systemd" <(ps -p 1 -o comm= 2>/dev/null); then
    INIT_SYSTEM="systemd"
else
    INIT_SYSTEM="unknown"
fi

if ! command -v jq &>/dev/null; then
    info "Installing jq for file editing..."
    sudo apt update && sudo apt install -y jq
fi

echo -e "  - Detected init system: ${YELLOW}$INIT_SYSTEM${NC}"
echo -e "  ${YELLOW}This action restores network defaults and the Caddyfile.${NC}\n"

if ! confirm "Proceed with the reset?"; then
    exit 0
fi

# =============================================================================
#  2. GESTIÓN DE SERVICIO CADDY
# =============================================================================
banner "Caddy Server Management"

if [[ "$INIT_SYSTEM" == "systemd" ]]; then
    if systemctl is-active --quiet caddy; then
        info "Caddy is active."
        if confirm "Stop and disable Caddy?"; then
            sudo systemctl stop caddy
            sudo systemctl disable caddy
            info "Caddy disabled."
        fi
    fi
else
    warn "Systemd was not detected. Stop Caddy manually if it is running."
fi

# =============================================================================
#  3. APLICACIÓN DE CAMBIOS (IPFS & CADDYFILE)
# =============================================================================
banner "Restoring Configuration Files"

rollback() {
    local exit_code=$?
    if [ $exit_code -ne 0 ]; then
        warn "Error detected! Reverting configuration changes..."
        [ -f "${CONFIG_PATH}.bak" ] && sudo cp "${CONFIG_PATH}.bak" "$CONFIG_PATH"
    fi
    exit $exit_code
}
trap rollback ERR

# --- Backup y Parada de IPFS ---
info "Creating a backup..."
sudo cp "$CONFIG_PATH" "${CONFIG_PATH}.bak"

if [[ "$INIT_SYSTEM" == "systemd" ]]; then
    if systemctl is-active --quiet ipfs; then
        info "Stopping IPFS for safe editing..."
        sudo systemctl stop ipfs
        sleep 1
    fi
fi

# --- Reset de IPFS Addresses via JQ ---
info "Restoring .Addresses.Swarm in the config..."

SWARM_DEFAULTS='[
  "/ip4/0.0.0.0/tcp/4001",
  "/ip6/::/tcp/4001",
  "/ip4/0.0.0.0/udp/4001/webrtc-direct",
  "/ip4/0.0.0.0/udp/4001/quic-v1",
  "/ip4/0.0.0.0/udp/4001/quic-v1/webtransport",
  "/ip6/::/udp/4001/webrtc-direct",
  "/ip6/::/udp/4001/quic-v1",
  "/ip6/::/udp/4001/quic-v1/webtransport"
]'

sudo jq --argjson swarm "$SWARM_DEFAULTS" '.Addresses.Swarm = $swarm | .API = {"HTTPHeaders": {}}' "$CONFIG_PATH" > "${CONFIG_PATH}.tmp"
sudo mv "${CONFIG_PATH}.tmp" "$CONFIG_PATH"
sudo chown "$user_name:$user_name" "$CONFIG_PATH"

# --- Reset de Caddyfile ---
info "Restoring the default Caddyfile..."
CADDY_DEFAULT=$(cat <<EOF
# The Caddyfile is an easy way to configure your Caddy web server.
#
# Unless the file starts with a global options block, the first
# uncommented line is always the address of your site.
#
# To use your own domain name (with automatic HTTPS), first make
# sure your domain's A/AAAA DNS records are properly pointed to
# this machine's public IP, then replace ":80" below with your
# domain name.

:80 {
	# Set this path to your site's directory.
	root * /usr/share/caddy

	# Enable the static file server.
	file_server

	# Another common task is to set up a reverse proxy:
	# reverse_proxy localhost:8080

	# Or serve a PHP site through php-fpm:
	# php_fastcgi localhost:9000
}

# Refer to the Caddy docs for more information:
# https://caddyserver.com/docs/caddyfile
EOF
)
echo "$CADDY_DEFAULT" | sudo tee /etc/caddy/Caddyfile > /dev/null

# =============================================================================
#  4. REINICIO Y FINALIZACIÓN
# =============================================================================
banner "Restarting Services"

if [[ "$INIT_SYSTEM" == "systemd" ]]; then
    info "Starting IPFS..."
    sudo systemctl start ipfs
    
    if systemctl is-enabled --quiet caddy; then
        info "Restarting Caddy..."
        sudo systemctl restart caddy
    fi
else
    info "File configuration completed."
    warn "Systemd was not detected; restart IPFS manually if needed."
fi

banner "Reset Completed!"
