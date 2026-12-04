#!/bin/bash
# =============================================================================
#  IPFS (Kubo) Uninstaller — Seguro, Agnóstico y Bajo Confirmación
# =============================================================================

set -euo pipefail

# --- Colores y Estética ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/module-ui.sh"
ui_module_init 'Kubo Uninstaller'

RED="$UI_MODULE_ERROR"
GREEN="$UI_MODULE_OK"
YELLOW="$UI_MODULE_WARN"
CYAN="$UI_MODULE_INFO"
NC="$UI_MODULE_RESET"

banner() { ui_module_section "$1"; }

info() { ui_module_info "$1"; }
warn() { ui_module_warn "$1"; }
error() { ui_module_error "$1"; }
removed() { echo -e "${RED}[REMOVED]${NC} $1"; }

confirm_keyword() {
    local _r
    read -r -p "$(echo -e "${YELLOW}[?]${NC} Confirm full uninstallation? [type 'YES' to proceed]: ")" _r
    [[ "$_r" == "YES" ]]
}

# =============================================================================
#  1. PRE-REQUISITOS Y DETECCIÓN
# =============================================================================
if [[ "$EUID" -ne 0 ]]; then
    error "This script must run with sudo or as root."
    exit 1
fi

LOG_FILE="/tmp/ipfs-uninstall-$(date +%Y%m%d-%H%M).log"
exec > >(tee -a "$LOG_FILE") 2>&1

ui_module_header
banner "Setup: IPFS Uninstaller"

# Detectar Usuario
DEFAULT_USER="${SUDO_USER:-$USER}"
read -r -p "$(echo -e "${CYAN}[>]${NC} User that managed IPFS [$DEFAULT_USER]: ")" user_name
user_name="${user_name:-$DEFAULT_USER}"

USER_HOME=$(getent passwd "$user_name" | cut -d: -f6 || echo "")
if [[ -z "$USER_HOME" ]]; then
    error "Could not find the home directory for user '$user_name'."
    exit 1
fi

# Detectar Sistema de Init
INIT_SYSTEM="unknown"
if [[ -d /run/systemd/system ]]; then INIT_SYSTEM="systemd";
elif [[ -f /sbin/openrc ]]; then INIT_SYSTEM="openrc";
elif command -v sv &>/dev/null; then INIT_SYSTEM="runit"; fi

# =============================================================================
#  2. PREGUNTAS (Antes de aplicar cambios)
# =============================================================================

# Pregunta: Repositorio
DEL_REPO="n"
IPFS_REPO="${USER_HOME}/.ipfs"
if [[ -d "$IPFS_REPO" ]]; then
    echo -e "\n${YELLOW}[!] Repository detected at: $IPFS_REPO ($(du -sh "$IPFS_REPO" 2>/dev/null | cut -f1))${NC}"
    read -r -p "$(echo -e "${CYAN}[?]${NC} Delete the REPOSITORY and all your data (CIDs/Keys)? [y/N]: ")" DEL_REPO
fi

# Pregunta: Servicio
DEL_SERVICE="n"
HAS_SERVICE=false
case "$INIT_SYSTEM" in
    systemd) [[ -f /etc/systemd/system/ipfs.service ]] && HAS_SERVICE=true ;;
    openrc)  [[ -f /etc/init.d/ipfs ]] && HAS_SERVICE=true ;;
    runit)   [[ -d /etc/sv/ipfs ]] && HAS_SERVICE=true ;;
esac

if [ "$HAS_SERVICE" = true ]; then
    echo -e "${YELLOW}[!] IPFS service files detected ($INIT_SYSTEM).${NC}"
    read -r -p "$(echo -e "${CYAN}[?]${NC} Delete the system SERVICE? [y/N]: ")" DEL_SERVICE
fi

# =============================================================================
#  3. RESUMEN Y CONFIRMACIÓN FINAL
# =============================================================================
echo -e "\n${BOLD}ACTION SUMMARY:${NC}"
echo -e "  - Any running IPFS processes will be stopped."
echo -e "  - The binary will be removed: $(command -v ipfs || echo 'Not found')"
[[ "${DEL_REPO,,}" == "y" ]] && echo -e "  - ${RED}CRITICAL DELETION:${NC} The repository at $IPFS_REPO will be removed." || echo "  - The repository will be kept intact."
[[ "${DEL_SERVICE,,}" == "y" ]] && echo -e "  - Service files will be removed ($INIT_SYSTEM)." || echo "  - Service files will be preserved."
echo ""

if ! confirm_keyword; then
    warn "Uninstallation aborted. No changes were made."
    exit 0
fi

# =============================================================================
#  4. EJECUCIÓN (A partir de aquí se aplican cambios)
# =============================================================================
banner "Running Uninstallation"

# A. Detener procesos (Automático e Idempotente)
info "Stopping IPFS processes and services..."
if [[ "$INIT_SYSTEM" == "systemd" ]]; then
    systemctl stop ipfs 2>/dev/null || true
    systemctl disable ipfs 2>/dev/null || true
elif [[ "$INIT_SYSTEM" == "openrc" ]]; then
    rc-service ipfs stop 2>/dev/null || true
fi
pkill -9 -x ipfs 2>/dev/null || true
info "Processes stopped."

# B. Eliminar Servicio (Si se confirmó)
if [[ "${DEL_SERVICE,,}" == "y" ]]; then
    case "$INIT_SYSTEM" in
        systemd)
            rm -f /etc/systemd/system/ipfs.service
            systemctl daemon-reload
            removed "Systemd service file"
            ;;
        openrc)
            rm -f /etc/init.d/ipfs
            removed "OpenRC init script"
            ;;
        runit)
            rm -rf /etc/sv/ipfs /var/service/ipfs
            removed "Runit service directory"
            ;;
    esac
fi

# C. Eliminar Binario
IPFS_PATH=$(command -v ipfs || echo "/usr/local/bin/ipfs")
if [[ -f "$IPFS_PATH" ]]; then
    rm -f "$IPFS_PATH"
    removed "Binary: $IPFS_PATH"
fi

# D. Eliminar Repositorio (Si se confirmó)
if [[ "${DEL_REPO,,}" == "y" ]]; then
    if [[ -d "$IPFS_REPO" ]]; then
        rm -rf "$IPFS_REPO"
        removed "Data repository: $IPFS_REPO"
    fi
fi

# =============================================================================
#  5. VERIFICACIÓN Y CIERRE
# =============================================================================
banner "Process Finished"

if ! command -v ipfs &>/dev/null; then
    info "IPFS (Kubo) has been removed successfully."
else
    warn "The binary still appears to be present. Verify manually."
fi

info "Detailed log: $LOG_FILE"
echo ""
