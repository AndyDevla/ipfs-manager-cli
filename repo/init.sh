#!/bin/bash

# =============================================================================
#  IPFS Repository Init Script - Optimizado
# =============================================================================

set -euo pipefail

# --- Colores ---
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/module-ui.sh"
ui_module_init 'Repository Setup'

RED="$UI_MODULE_ERROR"
GREEN="$UI_MODULE_OK"
YELLOW="$UI_MODULE_WARN"
CYAN="$UI_MODULE_INFO"
NC="$UI_MODULE_RESET"

banner() { ui_module_section "$1"; }
info() { ui_module_info "$1"; }
warn() { ui_module_warn "$1"; }
confirm() { local _r; read -r -p "$(echo -e "${YELLOW}[?]${NC} $1 [y/N]: ")" _r; [[ "${_r,,}" == "y" ]]; }

# --- Recuperar contexto del Master Script ---
user_name="${IPFS_USER:-$USER}"
USER_HOME=$(getent passwd "$user_name" | cut -d: -f6)
# Usamos el comando exportado, o uno local por defecto si se corre solo
EXEC_IPFS="${IPFS_CMD:-ipfs}"

ui_module_header
banner "Initial Repository Setup"

# =============================================================================
#  1. PERFIL DE SERVIDOR (AHORA PRIMERO)
# =============================================================================
info "Step 1: Select a usage profile"
echo -e "The ${CYAN}'server'${NC} profile disables local discovery (mDNS) to save bandwidth in cloud environments."
read -r -p "$(echo -e "${YELLOW}[?]${NC} Apply the server profile? [y/N]: ")" s_prof
echo ""

# =============================================================================
#  2. ALMACENAMIENTO (MENÚ NUMERADO)
# =============================================================================
info "Step 2: Storage capacity"
DISK_INFO=$(df -BG "$USER_HOME" | awk 'NR==2 {print $4}')
DISK_AVAIL=$(echo "$DISK_INFO" | tr -d 'G')

echo -e "Available space: ${GREEN}${DISK_AVAIL}GB${NC}"
percentages=(10 25 50 60 80 95)

for i in "${!percentages[@]}"; do
    p="${percentages[$i]}"
    val=$(( DISK_AVAIL * p / 100 ))
    [[ $val -eq 0 ]] && val=1
    echo -e "  $((i+1))) ${p}% (~${val} GB)"
done
echo -e "  7) Custom amount"
echo ""

while true; do
    read -r -p "  Select an option [1-7]: " opt
    case $opt in
        [1-6])
            max_storage=$(( DISK_AVAIL * ${percentages[$((opt-1))]} / 100 ))
            [[ $max_storage -eq 0 ]] && max_storage=1
            break ;;
        7)
            read -r -p "  Enter GB: " max_storage
            [[ "$max_storage" =~ ^[0-9]+$ ]] && break || echo "Invalid number." ;;
        *) echo "Invalid option." ;;
    esac
done

# =============================================================================
#  3. CONFIRMACIÓN Y EJECUCIÓN
# =============================================================================
echo -e "\n${CYAN}Summary:${NC}"
echo "  - User: $user_name"
echo "  - Server profile: $([[ "${s_prof,,}" == "y" ]] && echo "YES" || echo "NO")"
echo "  - Capacity: ${max_storage}GB"
echo ""

if ! confirm "Apply initial configuration?"; then
    info "Cancelled."
    exit 0
fi

# Ejecución de comandos usando la variable global
IPFS_REPO="${USER_HOME}/.ipfs"

if [[ ! -d "$IPFS_REPO" ]]; then
    info "Initializing repository..."
    if [[ "${s_prof,,}" == "y" ]]; then
        $EXEC_IPFS init --profile server
    else
        $EXEC_IPFS init
    fi
else
    warn "The repository already exists at $IPFS_REPO. Skipping init."
fi

info "Setting the storage limit..."
$EXEC_IPFS config Datastore.StorageMax "${max_storage}GB"

banner "Repository Configured!"
