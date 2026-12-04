#!/bin/bash

# =============================================================================
#  IPFS Gateway - Caddy Installation (Option 4 -> Sub 1)
# =============================================================================

set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/confirm.sh"

# --- Colores ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/module-ui.sh"
ui_module_init 'Caddy Installer'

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
DATE=$(date +"%Y%m%d-%H%M")

# =============================================================================
#  1. ANÁLISIS DE INSTALACIÓN (Idempotencia)
# =============================================================================
ui_module_header
banner "Caddy Server Check"

if command -v caddy &>/dev/null; then
    CADDY_VER=$(caddy version | awk '{print $1}')
    info "Caddy is already installed on this system."
    echo -e "  - Version: ${CYAN}$CADDY_VER${NC}"
    
    if systemctl is-active --quiet caddy; then
        echo -e "  - Status:  ${GREEN}Service active${NC}"
    else
        echo -e "  - Status:  ${RED}Service inactive/stopped${NC}"
    fi
    echo ""
    if ! confirm "Force reinstallation or update repositories?"; then
        info "Skipping installation. Caddy is already ready."
        exit 0
    fi
else
    info "Caddy was not found. Starting the official installation..."
fi

# =============================================================================
#  2. CONFIGURACIÓN DE REPOSITORIOS
# =============================================================================
banner "Configuring Repositories"

info "Installing transport and key-management dependencies..."
sudo apt update
sudo apt install -y debian-keyring debian-archive-keyring apt-transport-https curl gnupg

# Instalación de la llave oficial de Caddy
if [ ! -f /usr/share/keyrings/caddy-stable-archive-keyring.gpg ]; then
    info "Downloading the Caddy GPG key..."
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | \
    sudo gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg --yes
fi

# Configuración del source list
if [ ! -f /etc/apt/sources.list.d/caddy-stable.list ]; then
    info "Adding the official repository to sources.list.d..."
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' | \
    sudo tee /etc/apt/sources.list.d/caddy-stable.list >/dev/null
fi

# =============================================================================
#  3. INSTALACIÓN DEL BINARIO
# =============================================================================
banner "Running Installation"

info "Updating package indexes..."
sudo apt update

info "Installing Caddy..."
sudo apt install -y caddy

# =============================================================================
#  4. GESTIÓN DEL SERVICIO
# =============================================================================
banner "Service Configuration"

if [[ -d /run/systemd/system ]]; then
    info "Enabling Caddy autostart with systemd..."
    sudo systemctl enable caddy
    sudo systemctl start caddy
    
    # Verificación rápida
    if systemctl is-active --quiet caddy; then
        info "Caddy service: ${GREEN}OK${NC}"
    else
        warn "Caddy is installed, but the service did not start. Check 'journalctl -u caddy'"
    fi
else
    warn "Systemd was not detected. Start Caddy manually:"
    echo -e "${CYAN}  sudo caddy run --config /etc/caddy/Caddyfile &${NC}"
fi

# =============================================================================
#  5. FINALIZACIÓN
# =============================================================================
banner "Caddy Installed!"
info "The binary is ready at: ${CYAN}$(which caddy)${NC}"
info "Version: ${GREEN}$(caddy version | awk '{print $1}')${NC}"
echo ""
info "Note: /etc/caddy/Caddyfile is kept intact."
info "Use the following sub-options to configure the reverse proxy and CORS."
