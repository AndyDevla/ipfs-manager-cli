#!/bin/bash

# ──────────────────────────────
# Configuración inicial
# ──────────────────────────────
BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
ENV_FILE="/etc/ipfs-metadata.env"
source "$BASE_DIR/lib/menu.sh"
source "$BASE_DIR/cli/ipfs-cli.sh"
source "$BASE_DIR/lib/connection-probe.sh"

# Colores compartidos  
CYAN="$UI_ACCENT"
GREEN="$UI_SUCCESS"
YELLOW="$UI_WARNING"
RED="$UI_ERROR"
RESET="$UI_RESET"

# ──────────────────────────────
# Cargar variables compartidas
# ──────────────────────────────
if [ -f "$ENV_FILE" ]; then
    source "$ENV_FILE"
    export TEMP_AUTH TEMP_DOMAIN
fi

# ──────────────────────────────────────────
# Cargar credenciales al ejecutar el script:
# ──────────────────────────────────────────
# ~$ TEMP_AUTH=user:password TEMP_DOMAIN=midominio.com ./main.sh

# =============================================================================
#  BUCLE MAESTRO DE LA APLICACIÓN
# =============================================================================
while true; do

    # ──────────────────────────────
    # Selección de Conexión
    # ──────────────────────────────
    while true; do
        ACTUAL_USER="${IPFS_USER:-${SUDO_USER:-$USER}}"
        USER_HOME=$(getent passwd "$ACTUAL_USER" | cut -d: -f6)
        CONFIG_PATH="${IPFS_PATH:-$USER_HOME/.ipfs}/config"


        # Estado de instalación con mensaje dinámico
        if command -v ipfs &>/dev/null; then
            IPFS_VER=$(ipfs --version | cut -d' ' -f3)
        else
            IPFS_VER=""
        fi
        
        connection_context="Local client: ${IPFS_VER:-not installed}"
        [[ -n "$TEMP_DOMAIN" ]] && connection_context+=" | Domain: $TEMP_DOMAIN"
        if ! ui_menu_select 'Connection Setup' 1 "$connection_context" \
          1 'Direct local connection (default)' \
          2 'Local RPC (localhost:5001)' \
          3 'Remote RPC (custom domain)' \
          4 'Find credentials in config' \
          0 'Exit application'; then exit 0; fi
        conn_opt="$MENU_SELECTED"

        case $conn_opt in
            1)
                export IPFS_CONNECTION_KIND=local
                export IPFS_CMD="sudo -u $ACTUAL_USER ipfs"
                export API=""
                export AUTH=""
                break 
                ;;
            2)
                ui_form_header 'RPC Credentials' 'Local RPC | Enter saves the field | Esc cancels'
                SUGGEST_AUTH="${TEMP_AUTH#basic:}"
                SUGGEST_USER="${SUGGEST_AUTH%%:*}"
                SUGGEST_PASS=""
                [[ "$SUGGEST_AUTH" == *:* ]] && SUGGEST_PASS="${SUGGEST_AUTH#*:}"
                
                ui_read_field "Username [${SUGGEST_USER:-admin}]: " rpc_user || continue
                rpc_user=${rpc_user:-${SUGGEST_USER:-admin}}
                ui_read_field "Password (Enter = saved password, if available): " rpc_pass true || continue
                rpc_pass=${rpc_pass:-$SUGGEST_PASS}

                export IPFS_CONNECTION_KIND=local
                export API="/ip4/127.0.0.1/tcp/5001"
                export AUTH="basic:$rpc_user:$rpc_pass"
                export IPFS_CMD="sudo -u $ACTUAL_USER ipfs --api $API --api-auth $AUTH"
                break
                ;;
            3)
                ui_form_header 'RPC Credentials' 'Remote RPC | Enter saves the field | Esc cancels'
                ui_read_field "Domain [${TEMP_DOMAIN:-my-node.com}]: " rpc_domain || continue
                # Limpiar https:// si el usuario lo escribe manualmente
                rpc_domain=${rpc_domain:-$TEMP_DOMAIN}
                rpc_domain=${rpc_domain#https://}
                rpc_domain=${rpc_domain#http://}
                
                SUGGEST_AUTH="${TEMP_AUTH#basic:}"
                SUGGEST_USER="${SUGGEST_AUTH%%:*}"
                SUGGEST_PASS=""
                [[ "$SUGGEST_AUTH" == *:* ]] && SUGGEST_PASS="${SUGGEST_AUTH#*:}"

                ui_read_field "Username [${SUGGEST_USER:-admin}]: " rpc_user || continue
                rpc_user=${rpc_user:-${SUGGEST_USER:-admin}}
                ui_read_field "Password (Enter = saved password, if available): " rpc_pass true || continue
                rpc_pass=${rpc_pass:-$SUGGEST_PASS}

                export IPFS_CONNECTION_KIND=remote
                export API="/dns/$rpc_domain/tcp/443/https"
                export AUTH="basic:$rpc_user:$rpc_pass"
                export IPFS_CMD="sudo -u $ACTUAL_USER ipfs --api $API --api-auth $AUTH"
                break
                ;;
            4)
                if ! command -v jq &>/dev/null; then
                    echo -e "\n${RED}[ERROR] 'jq' is not installed.${RESET}"
                    sleep 2; continue
                fi
                if [[ ! -f "$CONFIG_PATH" ]]; then
                    echo -e "\n${RED}[ERROR] Config file not found.${RESET}"
                    sleep 2; continue
                fi

                echo -e "\n${CYAN}[INFO]${RESET} Reading saved settings..."
                TEMP_AUTH=$(jq -r '.API.Authorizations.api.AuthSecret // empty' "$CONFIG_PATH")
                # Extraer y eliminar https:// o http:// mediante sed
                TEMP_DOMAIN=$(jq -r '.API.HTTPHeaders["Access-Control-Allow-Origin"][]' "$CONFIG_PATH" 2>/dev/null | grep -v "webui.ipfs.io" | head -n 1 | sed -e 's|^https://||' -e 's|^http://||')

                if [[ -n "$TEMP_AUTH" && -n "$TEMP_DOMAIN" ]]; then
                    echo -e "  - Domain: ${CYAN}$TEMP_DOMAIN${RESET}"
                    echo -e "  - Credentials: ${CYAN}(hidden)${RESET}"
                    echo -e "\n${YELLOW}Settings saved. Select option 2 or 3 to connect.${RESET}"
                    sleep 3
                else
                    echo -e "\n${RED}[ERROR] No complete connection settings found in config.${RESET}"
                    sleep 2
                fi
                continue 
                ;;
            0) exit 0 ;;
            *) echo -e "\n${RED}[ERROR] Invalid option.${RESET}"; sleep 1 ;;
        esac
    done

    export IPFS_USER=$ACTUAL_USER

    connection_verify_selected || continue
    manager_main_menu connection

done # Fin del Bucle Maestro
