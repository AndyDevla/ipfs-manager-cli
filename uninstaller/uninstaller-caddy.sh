#!/bin/bash

# =============================================================================
#  IPFS Gateway - Caddy Uninstaller (Agnostic & Safe)
# =============================================================================

set -euo pipefail

# --- Colores ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/module-ui.sh"
ui_module_init 'Caddy Uninstaller'

RED="$UI_MODULE_ERROR"
GREEN="$UI_MODULE_OK"
YELLOW="$UI_MODULE_WARN"
CYAN="$UI_MODULE_INFO"
NC="$UI_MODULE_RESET"

banner() { ui_module_section "$1"; }

info() { ui_module_info "$1"; }
warn() { ui_module_warn "$1"; }
error() { ui_module_error "$1"; }

# Confirmación robusta
confirm_final() {
    local _r
    echo -e "\n${RED}⚠️  WARNING! This action cannot be undone.${NC}"
    read -r -p "$(echo -e "${YELLOW}[?]${NC} Are you sure you want to proceed? [type 'YES' to confirm]: ")" _r
    [[ "$_r" == "YES" ]]
}

# =============================================================================
#  1. VERIFICACIÓN INICIAL
# =============================================================================
ui_module_header
banner "Uninstallation Check"

if ! command -v caddy &>/dev/null; then
    warn "Caddy was not found on this system."
    echo -e "To install it, use ${CYAN}Option 4 -> Sub-option 1${NC} in the menu."
    exit 0
fi

info "Caddy detected: $(caddy version | awk '{print $1}')"

# =============================================================================
#  2. SELECCIÓN DE MODO
# =============================================================================
echo -e "\n${CYAN}Select the uninstallation level:${NC}"
echo "1) Standard: remove the binary; keep Caddyfile and SSL certificates."
echo "2) Full (PURGE): remove binaries, SSL, logs and repositories."
echo "0) Cancel"
echo ""
read -r -p "Option: " opt

case $opt in
    1)
        MODE="ESTÁNDAR"
        RESUMEN="The Caddy binary will be removed, but configuration will be preserved."
        ;;
    2)
        MODE="PURGA"
        RESUMEN="Caddy, SSL certificates, logs and system repositories will be removed."
        ;;
    *)
        info "Operation cancelled by the user."
        exit 0
        ;;
esac

# EXIGIR CONFIRMACIÓN ANTES DE TOCAR NADA
echo -e "\nSelected mode: ${YELLOW}$([[ "$MODE" == "PURGA" ]] && echo 'PURGE' || echo 'STANDARD')${NC}"
info "$RESUMEN"

if ! confirm_final; then
    warn "Uninstallation aborted. No changes were made."
    exit 0
fi

# =============================================================================
#  3. DETENCIÓN (Systemd o Process Kill)
# =============================================================================
banner "Step 1: Stopping Services"

if [[ -d /run/systemd/system ]]; then
    info "Using systemctl to stop Caddy..."
    sudo systemctl stop caddy || true
    sudo systemctl disable caddy &>/dev/null || true
else
    info "Systemd was not detected. Terminating Caddy processes..."
    sudo pkill -f caddy || warn "There were no active processes."
fi

# =============================================================================
#  4. EJECUCIÓN DE LIMPIEZA
# =============================================================================
banner "Step 2: Removing Packages"

if [[ "$MODE" == "PURGA" ]]; then
    sudo apt purge -y caddy
    sudo apt autoremove -y
    
    info "Cleaning up data and SSL files..."
    sudo rm -rf /var/lib/caddy
    sudo rm -rf /etc/caddy
    sudo rm -rf /var/log/caddy
    
    info "Removing keys and repositories..."
    sudo rm -f /usr/share/keyrings/caddy-stable-archive-keyring.gpg
    sudo rm -f /etc/apt/sources.list.d/caddy-stable.list
    sudo apt update &>/dev/null
else
    sudo apt remove -y caddy
    warn "Configuration in /etc/caddy was preserved."
fi

# =============================================================================
#  5. VERIFICACIÓN FINAL
# =============================================================================
echo ""
if ! command -v caddy &>/dev/null; then
    banner "Uninstallation Successful!"
    info "Caddy has been removed from the system."
else
    error "Something went wrong. The Caddy binary still responds."
fi
