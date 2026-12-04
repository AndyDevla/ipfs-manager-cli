#!/bin/bash
# =============================================================================
#  IPFS (Kubo) Auto-Installer — Debian/Ubuntu y derivadas
#  Based on: AndyDevla/ipfs-auto-installer
#  Soportado: Debian, Ubuntu, Linux Mint, Pop!_OS, Zorin, Raspbian y derivadas
#  Gestor de paquetes requerido: APT
# =============================================================================

set -euo pipefail

# =============================================================================
#  COLORES
# =============================================================================
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/module-ui.sh"
ui_module_init 'Kubo Installer'
RED="$UI_MODULE_ERROR"
GREEN="$UI_MODULE_OK"
YELLOW="$UI_MODULE_WARN"
CYAN="$UI_MODULE_INFO"
NC="$UI_MODULE_RESET"

# =============================================================================
#  FUNCIONES UTILITARIAS
# =============================================================================

banner() {
    ui_module_section "$1"
}

info()    { ui_module_info "$1"; }
success() { ui_module_ok "$1"; }
warn()    { ui_module_warn "$1"; }
error()   { ui_module_error "$1"; }
confirm() { local _r; read -r -p "$(echo -e "${YELLOW}[?]${NC} $1 [y/N]: ")" _r; [[ "${_r,,}" == "y" ]]; }
ui_module_header

# =============================================================================
#  SISTEMA DE ROLLBACK
#  Registro de todo lo que se crea/modifica para poder revertirlo
# =============================================================================

ROLLBACK_ACTIONS=()

register_rollback() {
    ROLLBACK_ACTIONS+=("$1|$2")
}

do_rollback() {
    banner "Reverting Installation"

    if [[ "${#ROLLBACK_ACTIONS[@]}" -eq 0 ]]; then
        warn "There are no actions to revert."
        return
    fi

    local total="${#ROLLBACK_ACTIONS[@]}"
    for (( i=total-1; i>=0; i-- )); do
        local entry="${ROLLBACK_ACTIONS[$i]}"
        local desc="${entry%%|*}"
        local cmd="${entry##*|}"
        echo -e "  ${YELLOW}↩${NC}  $desc"
        eval "$cmd" 2>/dev/null || warn "Could not revert: $desc"
    done

    echo ""
    warn "Rollback completed. See the log for details: $LOG_FILE"
    echo ""
}

backup_if_exists() {
    local target="$1"
    local ts
    ts=$(date +%Y%m%d-%H%M%S)
    if [[ -f "$target" ]]; then
        cp "$target" "${target}.bak-${ts}"
        info "Backup created: ${target}.bak-${ts}"
    elif [[ -d "$target" ]]; then
        cp -r "$target" "${target}.bak-${ts}"
        info "Backup created: ${target}.bak-${ts}"
    fi
}

INSTALL_SUCCESSFUL=false
_on_exit() {
    if [[ "$INSTALL_SUCCESSFUL" == false ]]; then
        do_rollback
    fi
    _cleanup_tmpdir
}

TMPDIR=""
_cleanup_tmpdir() {
    [[ -n "$TMPDIR" && -d "$TMPDIR" ]] && rm -rf "$TMPDIR"
}

trap '_on_exit' EXIT
trap 'error "Error on line $LINENO. Starting rollback..."; exit 1' ERR

# =============================================================================
#  1. VERIFICAR QUE SE EJECUTA COMO ROOT
# =============================================================================
if [[ "$EUID" -ne 0 ]]; then
    error "This script must run with sudo or as root."
    echo "  Usage: sudo bash ipfs-installer.sh"
    INSTALL_SUCCESSFUL=true
    exit 1
fi

# =============================================================================
#  1b. VERIFICAR DISTRO COMPATIBLE (APT)
# =============================================================================
if [[ ! -f /etc/os-release ]]; then
    error "Cannot detect the operating system (/etc/os-release does not exist)."
    INSTALL_SUCCESSFUL=true
    exit 1
fi

OS_ID=$(grep -w "^ID" /etc/os-release | cut -d= -f2 | tr -d '"' || echo "unknown")
OS_ID_LIKE=$(grep -w "^ID_LIKE" /etc/os-release | cut -d= -f2 | tr -d '"' || echo "")
OS_CODENAME=$(grep -w "^VERSION_CODENAME" /etc/os-release | cut -d= -f2 | tr -d '"' || echo "")

case "$OS_ID" in
    linuxmint|pop|zorin|neon|elementary|parrot|kali) OS_ID="ubuntu" ;;
    raspbian)                                         OS_ID="debian" ;;
esac

if [[ "$OS_ID" != "debian" && "$OS_ID" != "ubuntu" ]]; then
    if echo "$OS_ID_LIKE" | grep -qE "(debian|ubuntu)"; then
        info "Derivative detected (ID_LIKE): compatible with APT."
    else
        error "Unsupported system: $OS_ID"
        echo "  This script only supports Debian, Ubuntu and their derivatives (APT)."
        echo "  Support for other distributions may be added in future releases."
        INSTALL_SUCCESSFUL=true
        exit 1
    fi
fi

if ! command -v apt-get &>/dev/null; then
    error "apt-get was not found. This script requires an APT-based system."
    INSTALL_SUCCESSFUL=true
    exit 1
fi

success "Compatible system: $OS_ID ${OS_CODENAME:+(${OS_CODENAME})}"

# =============================================================================
#  1c. LOGGING DUAL (stdout + archivo)
# =============================================================================
LOG_FILE="/tmp/ipfs-install-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG_FILE") 2>&1
info "Installation log saved to: $LOG_FILE"

# =============================================================================
#  2. VERIFICAR DEPENDENCIAS
# =============================================================================
banner "Checking Dependencies"

MISSING=()
for cmd in tar curl sha512sum; do
    if ! command -v "$cmd" &>/dev/null; then
        MISSING+=("$cmd")
    else
        success "$cmd available"
    fi
done

if [[ ${#MISSING[@]} -gt 0 ]]; then
    error "Missing tools: ${MISSING[*]}"
    echo "  Install them with:"
    echo "    sudo apt-get install -y ${MISSING[*]}"
    INSTALL_SUCCESSFUL=true
    exit 1
fi

# =============================================================================
#  3. DETECTAR ARQUITECTURA
# =============================================================================
banner "Detecting System Architecture"

ARCH=$(uname -m)
case $ARCH in
    x86_64)        ARCH_IPFS="amd64"   ;;
    aarch64|arm64) ARCH_IPFS="arm64"   ;;
    riscv64)       ARCH_IPFS="riscv64" ;;
    armv7l|armv6l)
        error "32-bit ARM architecture ($ARCH) is not supported by Kubo."
        echo "  Kubo only publishes builds for: amd64, arm64, riscv64."
        echo "  Consider building from source: https://github.com/ipfs/kubo"
        INSTALL_SUCCESSFUL=true
        exit 1
        ;;
    *)
        error "Unsupported architecture: $ARCH"
        echo "  Kubo only publishes builds for: amd64, arm64, riscv64."
        INSTALL_SUCCESSFUL=true
        exit 1
        ;;
esac
info "Detected architecture: $ARCH → Kubo build: linux-${ARCH_IPFS}"

# =============================================================================
#  4. CONSULTAR RELEASES ESTABLES Y SELECCIONAR VERSIÓN
# =============================================================================
SELECTED_VERSION=""
STABLE_VERSIONS=()

fetch_stable_versions() {
    local response="" versions=""
    local github_api="https://api.github.com/repos/ipfs/kubo/releases?per_page=100"

    info "Fetching stable Kubo versions from GitHub..."
    if response=$(curl -fsSL --retry 2 --connect-timeout 15 --max-time 60 \
        -H 'Accept: application/vnd.github+json' \
        -H 'User-Agent: kubo-auto-installer' "$github_api"); then
        # La API entrega las versiones en el campo tag_name.
        # Excluye sufijos como -rc1, -beta, etc. (versiones no estables).
        versions=$(printf '%s\n' "$response" \
            | grep -oE '"tag_name"[[:space:]]*:[[:space:]]*"v[0-9]+\.[0-9]+\.[0-9]+"' \
            | cut -d'"' -f4 || true)
    fi

    if [[ -z "$versions" ]]; then
        warn "Could not retrieve releases from GitHub; trying dist.ipfs.tech..."
        if response=$(curl -fsSL --retry 2 --connect-timeout 15 --max-time 60 \
            "https://dist.ipfs.tech/kubo/versions"); then
            versions=$(printf '%s\n' "$response" \
                | grep -E '^v?[0-9]+\.[0-9]+\.[0-9]+$' || true)
        fi
    fi

    if [[ -z "$versions" ]]; then
        error "Could not retrieve the stable version list from either source."
        return 1
    fi

    # Orden semántico: 0.43.1 antes que 0.43.0, 0.9.0, etc.
    mapfile -t STABLE_VERSIONS < <(
        printf '%s\n' "$versions" | sed -E 's/^([0-9])/v\1/' | sort -Vru
    )
    [[ ${#STABLE_VERSIONS[@]} -gt 0 ]]
}

if ! fetch_stable_versions; then
    INSTALL_SUCCESSFUL=true  # No hay cambios que revertir aún.
    exit 1
fi

LATEST_REMOTE="${STABLE_VERSIONS[0]}"
REMOTE_VER="${LATEST_REMOTE#v}"

if command -v ipfs &>/dev/null; then
    info "Checking for updates..."

    LOCAL_RAW=$(ipfs --version | cut -d' ' -f3)
    LOCAL_VER="${LOCAL_RAW#v}"

    warn "IPFS is already installed (current version: ${YELLOW}${LOCAL_RAW}${NC})"

    if [[ "$LOCAL_VER" == "$REMOTE_VER" ]]; then
        info "The latest stable version is already installed."
        echo ""
        if ! confirm "Reinstall IPFS anyway?"; then
            INSTALL_SUCCESSFUL=true
            exit 0
        fi
    fi

    echo ""
    info "Select the version to install:"
    echo "1) Current installed version (${LOCAL_RAW})"
    echo "2) Latest stable version (${LATEST_REMOTE})"
    echo "3) Choose from previous versions"
    echo "4) Cancel"
    echo ""
    read -r -p "Select an option [1-4]: " v_opt

    case $v_opt in
        1) SELECTED_VERSION="$LOCAL_RAW" ;;
        2) SELECTED_VERSION="$LATEST_REMOTE" ;;
        3)
            echo ""
            echo -e "${CYAN}Available stable versions (latest 15):${NC}"
            PS3=$(echo -e "\n${YELLOW}[?] Select a version number: ${NC}")
            select opt in "${STABLE_VERSIONS[@]:0:15}"; do
                if [[ -n "$opt" ]]; then
                    SELECTED_VERSION="$opt"
                    break
                else
                    error "Invalid option."
                fi
            done
            ;;
        *)
            info "Operation cancelled by the user."
            INSTALL_SUCCESSFUL=true
            exit 0
            ;;
    esac
else
    SELECTED_VERSION="$LATEST_REMOTE"
fi

LATEST_REMOTE="$SELECTED_VERSION"
info "Selected version to install: ${GREEN}${LATEST_REMOTE}${NC}"

# =============================================================================
#  5. RECOGER INPUTS DEL USUARIO
# =============================================================================
banner "Installation Setup"

# --- Usuario ---
DEFAULT_USER="${SUDO_USER:-$USER}"
read -r -p "User that will run IPFS [$DEFAULT_USER]: " user_name
user_name="${user_name:-$DEFAULT_USER}"

if ! id "$user_name" &>/dev/null; then
    error "User '$user_name' does not exist on this system."
    INSTALL_SUCCESSFUL=true
    exit 1
fi

USER_HOME=$(getent passwd "$user_name" | cut -d: -f6)
echo ""
info "User home: $USER_HOME"

if [[ -d "${USER_HOME}/.ipfs" ]]; then
    warn "An existing IPFS repository was found at ${USER_HOME}/.ipfs"
    warn "Reinstallation will NOT delete existing data."
fi
echo ""

# =============================================================================
#  5b. CONFIRMACIÓN PREVIA
# =============================================================================
ui_module_summary 'Installation Summary' \
    User "$user_name" Version "$LATEST_REMOTE" Home "$USER_HOME" \
    Architecture "linux-${ARCH_IPFS}"

if ! confirm "Confirm installation with these settings?"; then
    info "Installation cancelled by the user."
    INSTALL_SUCCESSFUL=true
    exit 0
fi
echo ""

# =============================================================================
#  A PARTIR DE AQUÍ EL ROLLBACK ESTÁ ACTIVO
# =============================================================================

# =============================================================================
#  6. DESCARGAR KUBO (GitHub primero, dist.ipfs.tech como alternativa)
# =============================================================================
banner "Downloading IPFS (Kubo)"

DOWNLOAD_VER="v${LATEST_REMOTE#v}"
TMPDIR=$(mktemp -d)
cd "$TMPDIR"

TARBALL="kubo_${DOWNLOAD_VER}_linux-${ARCH_IPFS}.tar.gz"
GITHUB_URL="https://github.com/ipfs/kubo/releases/download/${DOWNLOAD_VER}"
IPFS_URL="https://dist.ipfs.tech/kubo/${DOWNLOAD_VER}"

# Descargar binario Y su SHA512 desde el mismo origen y verificar ambos.
# Si falla cualquiera de los pasos, se prueba el otro servidor.
download_and_verify() {
    local source_name="$1" base_url="$2"
    info "Trying ${source_name}: ${TARBALL}"

    rm -f -- "$TARBALL" "${TARBALL}.sha512" \
        "${TARBALL}.part" "${TARBALL}.sha512.part"

    if ! curl -fL --retry 3 --retry-delay 2 --connect-timeout 15 \
        --max-time 600 --progress-bar \
        -o "${TARBALL}.part" "${base_url}/${TARBALL}"; then
        warn "Archive download failed from ${source_name}."
        return 1
    fi
    mv -- "${TARBALL}.part" "$TARBALL"

    if ! curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 \
        --max-time 60 \
        -o "${TARBALL}.sha512.part" "${base_url}/${TARBALL}.sha512"; then
        warn "Checksum download failed from ${source_name}."
        return 1
    fi
    mv -- "${TARBALL}.sha512.part" "${TARBALL}.sha512"

    if ! sha512sum -c "${TARBALL}.sha512"; then
        warn "SHA512 verification failed for ${source_name}."
        return 1
    fi

    success "Verified Kubo archive from ${source_name}."
}

if ! download_and_verify "GitHub" "$GITHUB_URL"; then
    warn "Trying official IPFS distribution as fallback..."
    if ! download_and_verify "dist.ipfs.tech" "$IPFS_URL"; then
        error "Download or checksum verification failed for both sources."
        exit 1
    fi
fi

# =============================================================================
#  7. INSTALAR KUBO
# =============================================================================
banner "Installing IPFS"

tar -xzf "$TARBALL"
cd kubo

# Guardar el binario anterior antes de sobrescribirlo. El rollback se ejecuta
# antes de eliminar TMPDIR, para no perder esta copia de seguridad.
INSTALL_BIN="/usr/local/bin/ipfs"
if [[ -f "$INSTALL_BIN" ]]; then
    cp -p -- "$INSTALL_BIN" "${TMPDIR}/ipfs-before-upgrade"
    register_rollback "Restore previous IPFS binary ($INSTALL_BIN)" \
        "cp -p '${TMPDIR}/ipfs-before-upgrade' '${INSTALL_BIN}'"
else
    register_rollback "Remove newly installed IPFS binary ($INSTALL_BIN)" \
        "rm -f '${INSTALL_BIN}'"
fi

bash install.sh
cd "$TMPDIR"

if [[ ! -x "$INSTALL_BIN" ]]; then
    error "IPFS installation failed: $INSTALL_BIN is missing."
    exit 1
fi

IPFS_VERSION=$("$INSTALL_BIN" --version 2>/dev/null || true)
if [[ "$IPFS_VERSION" != "ipfs version ${DOWNLOAD_VER#v}" ]]; then
    error "Unexpected installed version: ${IPFS_VERSION:-not detected}"
    exit 1
fi

success "Installed: $IPFS_VERSION"

#sudo -u "$user_name" bash -c \
#    "ipfs id | head -n 3 | tail -n 2 > \"${USER_HOME}/IPFS_identity.txt\""
#register_rollback "Eliminar ${USER_HOME}/IPFS_identity.txt" "rm -f '${USER_HOME}/IPFS_identity.txt'"
#info "Identidad guardada en ${USER_HOME}/IPFS_identity.txt"

# =============================================================================
#  8. RESUMEN FINAL
# =============================================================================
ui_module_summary 'Installation Completed' \
    User "$user_name" Version "$IPFS_VERSION" \
    Architecture "linux-${ARCH_IPFS}" Log "$LOG_FILE"
success 'Kubo installation completed.'

INSTALL_SUCCESSFUL=true
