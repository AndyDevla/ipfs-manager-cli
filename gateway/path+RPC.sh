#!/bin/bash

# =============================================================================
#  IPFS Secure Gateway Path + RPC - Universal & Robust Rollback (Option 4 -> Sub 4)
# =============================================================================

set -euo pipefail
umask 077
LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)"
source "$LIB_DIR/caddy-guard.sh"
source "$LIB_DIR/confirm.sh"
source "$LIB_DIR/module-ui.sh"
ui_module_init 'Gateway + RPC Setup'

# --- Colores ---
RED="$UI_MODULE_ERROR"
GREEN="$UI_MODULE_OK"
YELLOW="$UI_MODULE_WARN"
CYAN="$UI_MODULE_INFO"
NC="$UI_MODULE_RESET"

# --- Funciones Visuales ---
banner() {
    ui_module_section "$1"
}
info()    { ui_module_info "$1"; }
success() { ui_module_ok "$1"; }
warn()    { ui_module_warn "$1"; }
error()   { ui_module_error "$1"; }
confirm() { ui_confirm_inline "$1"; }
ui_module_header

# --- Detección de Sistema de Inicio ---
if [[ -d /run/systemd/system ]]; then
    INIT_SYSTEM="systemd"
else
    INIT_SYSTEM="manual"
fi

# --- Variables de Contexto ---
user_name="${IPFS_USER:-${SUDO_USER:-$USER}}"
USER_HOME=$(getent passwd "$user_name" | cut -d: -f6)
IPFS_PATH="${USER_HOME}/.ipfs"
CONFIG_PATH="$IPFS_PATH/config"
DATE=$(date +"%Y%m%d-%H%M")

# =============================================================================
#  1. FUNCIÓN DE ROLLBACK (Red de Seguridad)
# =============================================================================
rollback() {
    local exit_code=$?
    if [ $exit_code -ne 0 ]; then
        banner "Automatic Rollback"
        warn "ERROR DETECTED! Starting automatic emergency rollback..."
        
        # 1. Restaurar Archivos
        if [ -f "${CONFIG_PATH}.bak" ]; then
            sudo cp "${CONFIG_PATH}.bak" "$CONFIG_PATH"
            sudo chown "$user_name:$user_name" "$CONFIG_PATH"
            info "IPFS configuration restored from backup."
        fi
        
        if [ -f "/etc/caddy/Caddyfile.bak" ]; then
            sudo cp "/etc/caddy/Caddyfile.bak" "/etc/caddy/Caddyfile"
            info "Caddyfile restored from backup."
        fi
        
        # 2. Intentar levantar servicios para evitar downtime
        info "Attempting to resume services with their previous configuration..."
        if [[ "$INIT_SYSTEM" == "systemd" ]]; then
            sudo systemctl start ipfs || true
            sudo systemctl restart caddy || true
        else
            sudo -u "$user_name" nohup ipfs daemon > "$IPFS_PATH/ipfs.log" 2>&1 &
            sudo nohup caddy run --config /etc/caddy/Caddyfile --adapter caddyfile > /var/log/caddy_manual.log 2>&1 &
            disown
        fi
        
        warn "Rollback finished. The system should be back in its previous state."
        echo -e "${RED}──────────────────────────────────────────────────────────────${NC}\n"
    fi
    exit $exit_code
}

# Activar el rollback ante cualquier error (ERR) o interrupción (SIGINT/SIGTERM)
trap rollback ERR SIGINT SIGTERM

# =============================================================================
#  2. ANÁLISIS DE REQUISITOS
# =============================================================================
banner "Requirements Check"

info "Detected init system: ${CYAN}$INIT_SYSTEM${NC}"

if ! command -v caddy &>/dev/null; then
    warn "Caddy was not found. Install it using sub-option 1."
    exit 1
fi

if ! command -v jq &>/dev/null; then
    info "Installing jq for JSON processing..."
    sudo apt update && sudo apt install -y jq
fi

# =============================================================================
#  3. RECOLECCIÓN DE CREDENCIALES
# =============================================================================
ask_credentials() {
    read -r -p "  🌐 RPC domain (e.g. rpc.example.com): " DOMAIN
    read -r -p "  👤 Authentication username: " RPC_USER
    
    while true; do
        read -r -s -p "  🔒 Authentication password: " RPC_PASS
        echo
        read -r -s -p "  🔒 Confirm password: " RPC_PASS_CONFIRM
        echo
        
        if [[ "$RPC_PASS" == "$RPC_PASS_CONFIRM" ]]; then
            break
        else
            warn "Passwords do not match. Try again."
        fi
    done
}

ask_credentials

if [[ -z "$DOMAIN" || -z "$RPC_USER" || -z "$RPC_PASS" ]]; then
    warn "All fields are required."
    exit 1
fi

# --- Configuration summary ---
ui_module_summary 'Configuration Summary' \
    Domain "$DOMAIN" \
    'RPC username' "$RPC_USER" \
    'Init system' "$INIT_SYSTEM" \
    'Gateway + RPC' 'Enabled' \
    'WebUI access' 'Enabled (CORS)'

if ! confirm "Apply this security configuration now?"; then
    info "Operation cancelled by the user."
    exit 0
fi

# =============================================================================
#  4. EJECUCIÓN
# =============================================================================
banner "Applying Gateway + RPC Configuration"

# --- Backups Reales ---
if ! check_caddy_replacement; then
    info "Operation cancelled; configuration was not modified."
    exit 0
fi
info "Creating backups..."
sudo cp "$CONFIG_PATH" "${CONFIG_PATH}.bak"
[[ -f /etc/caddy/Caddyfile ]] && sudo cp /etc/caddy/Caddyfile "/etc/caddy/Caddyfile.bak"

info "Stopping services for safe configuration..."
if [[ "$INIT_SYSTEM" == "systemd" ]]; then
    sudo systemctl stop ipfs || true
    sudo systemctl stop caddy || true
else
    sudo -u "$user_name" pkill -x ipfs || true
    sudo pkill -x caddy || true
fi
sleep 1

# --- Inyección con JQ ---
info "Configuring AuthSecret and CORS in IPFS..."
FULL_DOMAIN="https://$DOMAIN"

sudo jq \
  --arg domain "$FULL_DOMAIN" \
  --arg user "$RPC_USER" \
  --arg pass "$RPC_PASS" \
  --arg mode combined -f "$LIB_DIR/gateway-config.jq" \
  "$CONFIG_PATH" > "${CONFIG_PATH}.tmp"

sudo mv "${CONFIG_PATH}.tmp" "$CONFIG_PATH"
sudo chown "$user_name:$user_name" "$CONFIG_PATH"

# --- Caddyfile ---
info "Updating Caddyfile..."
CADDY_CONTENT=$(cat <<EOF
# Managed by IPFS Manager CLI
# --- 1. WebSocket Swarm (Puerto 4002) ---
$DOMAIN:4002 {
    reverse_proxy localhost:8081
    
    # Nota: Caddy maneja automáticamente los headers de WebSocket (Upgrade/Connection)
}

# --- 2. Servidor Principal (Puerto 443): Gateway + RPC ---
$DOMAIN {

    # A. Manejo de CORS para la API (RPC)
    @api {
        path /api/v0*
    }
    
    handle @api {
        # Preflight para la WebUI
        @options {
            method OPTIONS
        }
        handle @options {
            header {
                Access-Control-Allow-Origin "https://webui.ipfs.io"
                Access-Control-Allow-Methods "GET, POST, PUT, DELETE, OPTIONS"
                Access-Control-Allow-Headers "*"
                Access-Control-Allow-Credentials "true"
            }
            respond 204
        }

        # Proxy al puerto 5001 (Kubo RPC)
        # Caddy NO usa buffering por defecto, así que tus 3.5GB fluirán sin errores.
        reverse_proxy localhost:5001 {
            header_up Host {host}
            # Caddy pasa los headers de Auth automáticamente
        }
    }

    # B. Manejo del Gateway (Todo lo que no sea /api/v0)
    handle {
        reverse_proxy localhost:8080
    }

    # Logs en formato JSON (opcional)
    log {
        output file /var/log/caddy/ipfs.log
        format json
    }
}
EOF
)
echo "$CADDY_CONTENT" | sudo tee /etc/caddy/Caddyfile > /dev/null
sudo chmod 644 /etc/caddy/Caddyfile
sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile

# =============================================================================
#  5. REINICIO MULTI-SISTEMA
# =============================================================================
banner "Restarting Services"

if [[ "$INIT_SYSTEM" == "systemd" ]]; then
    info "Restarting via systemctl..."
    sudo systemctl daemon-reload
    sudo systemctl start ipfs
    sudo systemctl restart caddy
else
    info "Starting IPFS manually..."
    sudo -u "$user_name" nohup ipfs daemon > "$IPFS_PATH/ipfs.log" 2>&1 &
    info "Starting Caddy manually..."
    sudo nohup caddy run --config /etc/caddy/Caddyfile --adapter caddyfile > /var/log/caddy_manual.log 2>&1 &
    disown
fi

# =============================================================================
#  6. VERIFICACIÓN FINAL
# =============================================================================
sleep 3
if pgrep -x "ipfs" > /dev/null && pgrep -x "caddy" > /dev/null; then
    ui_module_summary 'Setup Completed' \
        RPC "https://$DOMAIN/api/v0 (credentials not displayed)" \
        Gateway "https://$DOMAIN/ipfs/" \
        'Swarm WebSocket' "wss://$DOMAIN:4002" \
        Backups 'Retained as .bak files'
    success "RPC is configured. Use https://webui.ipfs.io to connect."
    success "Gateway is configured for https://$DOMAIN"
else
    # Si llegamos aquí y no hay procesos, forzamos el error para disparar el rollback
    warn "Services did not start after configuration. Activating rollback..."
    false 
fi
