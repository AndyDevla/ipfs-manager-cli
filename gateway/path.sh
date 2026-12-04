#!/bin/bash

# =============================================================================
#  IPFS Gateway & SSL Configuration - Cold Fix (Option 4 -> Sub 2)
# =============================================================================

set -euo pipefail
umask 077
LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)"
source "$LIB_DIR/caddy-guard.sh"
source "$LIB_DIR/confirm.sh"

# --- Colores ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/module-ui.sh"
ui_module_init 'Gateway Setup'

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
DATE=$(date +"%Y%m%d-%H%M")

# =============================================================================
#  1. ANÁLISIS DE REQUISITOS
# =============================================================================
ui_module_header
banner "Requirements Check: SSL Gateway"

if ! command -v caddy &>/dev/null; then
    warn "Caddy is not installed. Run sub-option 1 first."
    exit 1
fi

if ! command -v jq &>/dev/null; then
    info "Installing jq for file editing..."
    sudo apt update && sudo apt install -y jq
fi

# =============================================================================
#  2. RECOLECCIÓN DE DATOS
# =============================================================================
read -r -p "  🌐 Gateway domain: " DOMAIN

if [[ -z "$DOMAIN" ]]; then
    warn "The domain is required."
    exit 1
fi

echo -e "\n  ${YELLOW}┌─────────────────────────────────────────────┐"
printf "  │  %-43s│\n" "OPERATION SUMMARY (SAFE MODE)"
echo "  ├─────────────────────────────────────────────┤"
printf "  │  %-20s %-22s│\n" "IPFS user:" "$user_name"
printf "  │  %-20s %-22s│\n" "SSL domain:" "$DOMAIN"
printf "  │  %-20s %-22s│\n" "Method:" "Offline edit (no RPC lock)"
echo -e "  └─────────────────────────────────────────────┘${NC}\n"

if ! confirm "Apply this configuration?"; then
    exit 0
fi

# =============================================================================
#  3. APLICACIÓN CON PARADA PREVIA (Soluciona Access Denied)
# =============================================================================
banner "Applying Configuration"

rollback() {
    local exit_code=$?
    if [ $exit_code -ne 0 ]; then
        warn "Error detected! Reverting changes..."
        [ -f "${CONFIG_PATH}.bak" ] && sudo cp "${CONFIG_PATH}.bak" "$CONFIG_PATH"
        [ -f "/etc/caddy/Caddyfile.bak" ] && sudo cp "/etc/caddy/Caddyfile.bak" "/etc/caddy/Caddyfile"
        sudo chown "$user_name:$user_name" "$CONFIG_PATH" || true
    fi
    exit $exit_code
}
trap rollback ERR

# --- Backups y Parada de Seguridad ---
if ! check_caddy_replacement; then
    info "Operation cancelled; configuration was not modified."
    exit 0
fi
info "Creating backups and stopping services for editing..."
sudo cp "$CONFIG_PATH" "${CONFIG_PATH}.bak"
[[ -f /etc/caddy/Caddyfile ]] && sudo cp /etc/caddy/Caddyfile "/etc/caddy/Caddyfile.bak"

# Detenemos IPFS para poder editar el config sin que el RPC nos bloquee
if systemctl is-active --quiet ipfs; then
    sudo systemctl stop ipfs
    sleep 1
fi

# --- Edición con JQ (Offline) ---
info "Configuring Gateway/WebSocket while preserving API settings and transports..."

# Realizamos todos los cambios en un solo paso de JQ
sudo jq --arg mode gateway --arg domain "https://$DOMAIN" --arg user "" --arg pass "" \
    -f "$LIB_DIR/gateway-config.jq" "$CONFIG_PATH" > "${CONFIG_PATH}.tmp"

sudo mv "${CONFIG_PATH}.tmp" "$CONFIG_PATH"
sudo chown "$user_name:$user_name" "$CONFIG_PATH"

# --- Configuración Caddyfile ---
info "Updating Caddyfile..."
CADDY_CONTENT=$(cat <<EOF
# Managed by IPFS Manager CLI
# 1. Swarm WebSocket con SSL
$DOMAIN:4002 {
    reverse_proxy localhost:8081
}

# 2. Gateway Público con SSL
$DOMAIN {
    reverse_proxy localhost:8080 {
        header_up Host {host}
    }
}
EOF
)
echo "$CADDY_CONTENT" | sudo tee /etc/caddy/Caddyfile > /dev/null
sudo chmod 644 /etc/caddy/Caddyfile
sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile

# =============================================================================
#  4. REINICIO Y VERIFICACIÓN
# =============================================================================
banner "Restarting Services"

info "Starting IPFS..."
sudo systemctl daemon-reload
sudo systemctl start ipfs

info "Restarting Caddy..."
sudo systemctl restart caddy

# Verificación de salud
sleep 2
if systemctl is-active --quiet ipfs && systemctl is-active --quiet caddy; then
    banner "Configuration Successful!"
    info "SSL Gateway active: ${CYAN}https://$DOMAIN${NC}"
    info "Swarm WS active: ${CYAN}wss://$DOMAIN:4002${NC}"
    echo ""
    info "Visit: https://${CYAN}$DOMAIN${NC}/ipfs/bafkreig24ijzqxj3cxdp6yh6ia2ysxzvxsfnd6rzahxxjv6ofcuix52wtq"
    info "If you see the IPFS logo, the Gateway was configured correctly."
    echo ""
else
    warn "Services were configured, but one or more could not start."
    warn "Check: journalctl -xeu ipfs"
fi
