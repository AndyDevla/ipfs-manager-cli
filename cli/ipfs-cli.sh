#!/bin/bash

# ──────────────────────────────
#  Configuración de conexión
# ──────────────────────────────
# local RPC node
#API="/ip4/127.0.0.1/tcp/5001"
# remote RPC reverse proxy
#API="/dns/midominio.com.contaboserver.net/tcp/443/https"
# user and password from .ipfs/config file
#AUTH="basic:USER:PASSWORD"
# ipfs command string
#IPFS="ipfs --api $API --api-auth $AUTH"
#IPFS="ipfs "

# ──────────────────────────────
#  Configuración de conexión (Dinámica)
# ──────────────────────────────
# Si las variables vienen de main.sh, se usan. Si no, se usan los valores por defecto.

# 1. Definir API (Prioriza la de main.sh, si no, usa una local por defecto)
#API="${API:-/ip4/127.0.0.1/tcp/5001}"
#API="${API:-/dns/midominio.com/tcp/443/https}"
# 2. Definir AUTH (Prioriza la de main.sh)
#AUTH="${AUTH:-}"

# 3. Definir el comando IPFS principal
# Si existe IPFS_CMD (definido en main.sh con sudo y flags), lo usamos.
# Si no, construimos el comando manualmente para uso independiente.
# main.sh exporta IPFS_USER, API y AUTH por separado. IPFS_CMD no se
# interpreta como código ni se divide en palabras (las claves pueden tener espacios).
CLI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$CLI_DIR/../lib/client.sh"
source "$CLI_DIR/../lib/files.sh"
source "$CLI_DIR/../lib/mfs-ui.sh"
source "$CLI_DIR/../lib/dual-pane-ui.sh"
source "$CLI_DIR/../lib/menu.sh"
source "$CLI_DIR/../lib/results.sh"
source "$CLI_DIR/../lib/forms.sh"
source "$CLI_DIR/../lib/confirm.sh"
source "$CLI_DIR/../lib/system-info.sh"
IPFS=ipfs_run

# ──────────────────────────────
#  Colores
# ──────────────────────────────
CYAN="$UI_ACCENT"
GREEN="$UI_SUCCESS"
YELLOW="$UI_WARNING"
RED="$UI_ERROR"
RESET="$UI_RESET"

# ──────────────────────────────
#  Utilidades
# ──────────────────────────────
pause() { :; }

ask() { read -r -p "$1" "$2"; }

menu_nodo() {
  local opt
  while true; do
    if ! ui_menu_select 'Node Information' 1 "Connected node: ${API:-direct local}" \
      1 'Node identity (id)' 2 'IPFS version' 3 'Bitswap statistics' \
      4 'Connected node system information' 5 'Active node commands' \
      6 'Monitor bandwidth (Ctrl+C to stop)' 0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1) ui_show_result 'Node Identity' ipfs_run id ;;
      2) ui_show_result 'IPFS Version' ipfs_run version ;;
      3) ui_show_result 'Bitswap Statistics' ipfs_run stats bitswap -v --human ;;
      4) ui_show_system_information ;;
      5) ui_show_result 'Active Commands' ipfs_run diag cmds ;;
      6)
        ui_form_header 'Bandwidth Monitor' 'Connected node | Ctrl+C to stop'
        "$IPFS" stats bw --poll -i 1s
        pause ;;
      0) break ;;
    esac
  done
}

# ══════════════════════════════════════════════
#  2. ARCHIVOS — ipfs add / get / cat / ls
# ══════════════════════════════════════════════
seleccionar_ruta() {
  RUTA_SELECCIONADA=""
  local mode=file
  [[ "${1:-archivo}" == directorio ]] && mode=dir
  browser_select local "$mode" "${HOME:-/}" || return 1
  RUTA_SELECCIONADA="$BROWSER_SELECTED"
}

seleccionar_mfs_origen() {
  MFS_ORIGEN=""
  browser_select mfs any / || return 1
  MFS_ORIGEN="$BROWSER_SELECTED"
}

seleccionar_mfs() {
  MFS_SELECCIONADO=""
  browser_select mfs dir / || return 1
  MFS_SELECCIONADO="${BROWSER_SELECTED%/}/${1:-}"
}

# Existing Local/MFS forms, shared without entering another operational menu.
mfs_download_to_local() {
  seleccionar_mfs_origen
  if [ -z "$MFS_ORIGEN" ]; then pause; return; fi
  local cid_origen
  cid_origen=$($IPFS files stat --format="<hash>" "$MFS_ORIGEN" 2>/dev/null)
  if [ -z "$cid_origen" ]; then
    echo -e "${RED}[ERROR] Could not get the CID of $MFS_ORIGEN${RESET}"
    pause; return
  fi
  echo -e "${CYAN}  MFS source : $MFS_ORIGEN${RESET}"
  echo -e "${CYAN}  CID        : $cid_origen${RESET}"
  echo
  seleccionar_ruta "directorio"
  if [ -z "$RUTA_SELECCIONADA" ]; then pause; return; fi
  local nombre_base
  nombre_base=$(basename "$MFS_ORIGEN")
  local destino_local="$RUTA_SELECCIONADA/$nombre_base"
  echo -e "${CYAN}[INFO] Downloading to: $destino_local${RESET}"
  if ! download_safe /ipfs/"$cid_origen" "$destino_local"; then
    pause; return
  fi
  echo -e "${GREEN}[OK] Saved to: $destino_local${RESET}"
  pause
}

mfs_add_local_content() {
  local tipo_add dest
  if ! ui_menu_select 'Add to MFS' 0 '' 1 'File' 2 'Directory' 0 'Cancel'; then return; fi
  tipo_add="$MENU_SELECTED"
  case "$tipo_add" in
    1) seleccionar_ruta "archivo" ;;
    2) seleccionar_ruta "directorio" ;;
    *) return ;;
  esac
  if [ -z "$RUTA_SELECCIONADA" ]; then pause; return; fi
  seleccionar_mfs "$(basename -- "$RUTA_SELECCIONADA")"
  dest="$MFS_SELECCIONADO"
  [[ -n "$dest" ]] || return
  if [[ "$dest" != /* ]]; then
    echo -e "${RED}[ERROR] MFS destination must start with /.${RESET}"
    pause; return
  fi
  local -a add_args=(add -Q -p --to-files="$dest" --preserve-mode --preserve-mtime)
  [[ -d "$RUTA_SELECCIONADA" ]] && add_args+=(-r)
  if $IPFS "${add_args[@]}" "$RUTA_SELECCIONADA"; then
    echo "[OK] Saved to MFS: $dest"
  fi
  pause
}

menu_archivos() {
  while true; do
    if ! ui_menu_select 'Files / CID' 0 "${API:-Local node}" \
      1 'Add local file to IPFS' 2 'Add local directory to IPFS' \
      3 'Download CID to Local' 4 'Read CID content' \
      5 'List CID links' 6 'CID DAG statistics' \
      7 'Export CID as CAR' 8 'Import CAR' 0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1)
        seleccionar_ruta "archivo"
        if [ -z "$RUTA_SELECCIONADA" ]; then pause; continue; fi
        echo -e "${CYAN}[INFO] Adding: $RUTA_SELECCIONADA${RESET}"
        local cid
        if ! cid=$($IPFS add -Q -p --preserve-mode --preserve-mtime "$RUTA_SELECCIONADA"); then
          pause; continue
        fi
        if [ -z "$cid" ]; then
          echo -e "${RED}[ERROR] Could not add the file.${RESET}"
          pause; continue
        fi
        echo -e "${GREEN}[OK] CID: $cid${RESET}"
        echo "Added to IPFS with a pin; MFS was not changed."
        pause ;;
      2)
        seleccionar_ruta "directorio"
        if [ -z "$RUTA_SELECCIONADA" ]; then pause; continue; fi
        ask "Add without a pin? [y/N]: " nopin
        if ui_is_yes "$nopin"; then
          echo "[WARN] Without a pin or MFS reference, GC may remove this content."
        fi
        echo -e "${CYAN}[INFO] Adding directory: $RUTA_SELECCIONADA${RESET}"
        local cid
        if ui_is_yes "$nopin"; then
          if ! cid=$($IPFS add -r -Q -p --preserve-mode --preserve-mtime --pin=false "$RUTA_SELECCIONADA"); then
            pause; continue
          fi
        else
          if ! cid=$($IPFS add -r -Q -p --preserve-mode --preserve-mtime "$RUTA_SELECCIONADA"); then
            pause; continue
          fi
        fi
        if [ -z "$cid" ]; then
          echo -e "${RED}[ERROR] Could not add the directory.${RESET}"
          pause; continue
        fi
        echo -e "${GREEN}[OK] CID: $cid${RESET}"
        echo "Added to IPFS; MFS was not changed."
        pause ;;
      3)
        ask "CID to download: " cid
        seleccionar_ruta directorio
        [[ -n "$RUTA_SELECCIONADA" ]] || continue
        ask "Output name (new file/directory): " nombre_salida
        if [[ -z "$nombre_salida" || "$nombre_salida" == */* || "$nombre_salida" == . || "$nombre_salida" == .. ]]; then
          echo 'Invalid name.'; pause; continue
        fi
        dest="${RUTA_SELECCIONADA%/}/$nombre_salida"
        download_safe "$cid" "$dest"
        pause ;;
      4)
        ask "CID or path: " cid
        $IPFS cat "$cid"
        pause ;;
      5)
        ask "CID or path: " cid
        ui_show_result 'CID Links' ipfs_run ls -v -l "$cid"
        pause ;;
      6)
        ask "CID: " cid
        ui_show_result 'DAG Statistics' ipfs_run dag stat "$cid"
        pause ;;
      7)
        ask "Root CID: " cid
        seleccionar_ruta directorio
        [[ -n "$RUTA_SELECCIONADA" ]] || continue
        ask "Output filename (.car): " nombre_salida
        if [[ -z "$nombre_salida" || "$nombre_salida" == */* || "$nombre_salida" == . || "$nombre_salida" == .. ]]; then
          echo 'Invalid name.'; pause; continue
        fi
        out="${RUTA_SELECCIONADA%/}/$nombre_salida"
        export_car_safe "$cid" "$out"
        pause ;;
      8)
        seleccionar_ruta archivo
        [[ -n "$RUTA_SELECCIONADA" ]] || continue
        archivo="$RUTA_SELECCIONADA"
        $IPFS dag import "$archivo"
        pause ;;
      0) break ;;
      *) echo -e "${RED}Invalid option.${RESET}"; sleep 1 ;;
    esac
  done
}

# ══════════════════════════════════════════════
#  3. MFS — Mutable File System
# ══════════════════════════════════════════════
menu_mfs() {
  while true; do
    if ! ui_menu_select 'MFS - Mutable File System' 1 "${API:-Local node}" \
      1 'Browse MFS' 2 'Create MFS directory' 3 'Add Local content to MFS' \
      4 'Copy CID into MFS' 5 'Download MFS entry to Local' \
      6 'MFS path information / CID' 7 'Read MFS file' \
      8 'Move MFS entry' '!9' 'Delete MFS entry' 10 'Flush MFS' \
      0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1)
        navegar_mfs ;;
      2)
        if ! browser_select mfs dir /; then continue; fi
        ask "New directory name: " nombre_dest
        if [[ -z "$nombre_dest" || "$nombre_dest" == */* || "$nombre_dest" == . || "$nombre_dest" == .. ]]; then
          echo 'Invalid name.'; pause; continue
        fi
        path="${BROWSER_SELECTED%/}/$nombre_dest"
        $IPFS files mkdir -p "$path"
        pause ;;
      3) mfs_add_local_content ;;
      5) mfs_download_to_local ;;
      4)
        ask "Source CID (e.g. /ipfs/Qm...): " cid
        echo
        echo -e "${CYAN}  Choose the content type.${RESET}"
        if ! ui_menu_select 'Content Type' 0 '' 1 'File' 2 'Directory' 0 'Cancel'; then continue; fi
        tipo_cp="$MENU_SELECTED"
        [[ "$tipo_cp" != 0 ]] || continue
        echo -e "${CYAN}  Select the destination directory in MFS.${RESET}"
        if ! browser_select mfs dir /; then pause; continue; fi
        local dir_destino="$BROWSER_SELECTED"
        local stat_tipo
        stat_tipo=$($IPFS files stat --format="<type>" "$dir_destino" 2>/dev/null)
        [ "$stat_tipo" != "directory" ] && dir_destino=$(dirname "$dir_destino")
        # Garantizar que empiece con /
        [[ "$dir_destino" != /* ]] && dir_destino="/$dir_destino"
        # Normalizar doble slash
        dir_destino="${dir_destino//\/\//\/}"
        if [[ "$tipo_cp" == "1" ]]; then
          ask "Filename (including extension, e.g. photo.jpg): " nombre_dest
        else
          ask "Directory name: " nombre_dest
        fi
        local dest_final
        if [ "$dir_destino" = "/" ]; then
          dest_final="/$nombre_dest"
        else
          dest_final="${dir_destino%/}/$nombre_dest"
        fi
        echo -e "${CYAN}[INFO] Copying $cid → $dest_final${RESET}"
        if ! $IPFS files cp "$cid" "$dest_final"; then
          pause; continue
        fi
        echo -e "${GREEN}[OK] Available in MFS: $dest_final${RESET}"
        pause ;;
      8)
        seleccionar_mfs_origen
        [[ -n "$MFS_ORIGEN" ]] || continue
        src="$MFS_ORIGEN"
        if browser_select mfs dir /; then
          dest="${BROWSER_SELECTED%/}/${src##*/}"
          tipo_cp=$($IPFS files stat --format='<type>' "$src") || { pause; continue; }
          [[ "$tipo_cp" == directory ]] && tipo_cp=1 || tipo_cp=0
          printf 'Source: %q\nDestination: %q\n' "$src" "$dest"
          if ui_confirm_inline "Move the selected MFS entry?"; then
            mfs_transfer mv "$src" "$dest" "$tipo_cp"
          fi
        fi
        pause ;;
      9)
        seleccionar_mfs_origen
        [[ -n "$MFS_ORIGEN" ]] || continue
        path="$MFS_ORIGEN"
        if [[ "$path" != /* || "$path" == "/" ]]; then
          echo -e "${RED}[ERROR] Enter an absolute MFS path other than /.${RESET}"
          pause; continue
        fi
        ui_confirm_inline "Delete $(printf '%q' "$path")?" || { pause; continue; }
        esdir=$($IPFS files stat --format='<type>' "$path") || { pause; continue; }
        if [[ "$esdir" == directory ]]; then
          $IPFS files rm -r "$path"
        else
          $IPFS files rm "$path"
        fi
        pause ;;
      6)
        seleccionar_mfs_origen
        [[ -n "$MFS_ORIGEN" ]] || continue
        path="$MFS_ORIGEN"
        ui_show_result 'MFS Path Information' ipfs_run files stat "$path"
        pause ;;
      7)
        if ! browser_select mfs file /; then continue; fi
        path="$BROWSER_SELECTED"
        $IPFS files read "$path"
        pause ;;
      10)
        seleccionar_mfs_origen
        [[ -n "$MFS_ORIGEN" ]] || continue
        path="$MFS_ORIGEN"
        $IPFS files flush "$path"
        pause ;;
      0) break ;;
      *) echo -e "${RED}Invalid option.${RESET}"; sleep 1 ;;
    esac
  done
}

# ══════════════════════════════════════════════
#  4. PINS
# ══════════════════════════════════════════════
cli_sensitive_input_prompt() {
  case "${CLI_CONFIRM_KIND:-}:$1" in
    pins:3) printf 'CID to unpin:' ;;
    ipns:5) printf 'Key name to delete:' ;;
  esac
  return 0
}

cli_sensitive_confirm_prompt() {
  local target
  printf -v target '%q' "${2:-}"
  case "${CLI_CONFIRM_KIND:-}:$1" in
    pins:3)
      printf 'Remove pin: %s\nRemoving this pin does not run garbage collection.\nBlocks without another pin or MFS reference may be removed by a later GC.' "$target" ;;
    ipns:5)
      printf 'Delete key: %s\nThis removes the local private key. Without a backup you may lose the ability to update its IPNS name.' "$target" ;;
  esac
  return 0
}

cli_sensitive_menu_select() {
  local CLI_CONFIRM_KIND="$1"
  local UI_MENU_INPUT_PROMPT=cli_sensitive_input_prompt
  local UI_MENU_CONFIRM_PROMPT=cli_sensitive_confirm_prompt
  shift
  ui_menu_select "$@"
}

menu_pins() {
  while true; do
    if ! cli_sensitive_menu_select pins 'Pins' 1 "${API:-Local node}" \
      1 'List pins' 2 'Add pin' '!3' 'Remove pin' 4 'Verify pins' 0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1)
        if ! ui_menu_select 'Pin Type' a '' a 'All' b 'Recursive' c 'Direct' d 'Indirect' 0 'Cancel'; then continue; fi
        tipo="$MENU_SELECTED"
        [[ "$tipo" != 0 ]] || continue
        case $tipo in
          b) ui_show_result 'Recursive Pins' ipfs_run pin ls --type=recursive ;;
          c) ui_show_result 'Direct Pins' ipfs_run pin ls --type=direct ;;
          d) ui_show_result 'Indirect Pins' ipfs_run pin ls --type=indirect ;;
          *) ui_show_result 'All Pins' ipfs_run pin ls ;;
        esac
        pause ;;
      2)
        ui_form_header 'Add Pin' 'Enter saves the field | Esc cancels'
        ui_read_field "CID to pin: " cid || continue
        [[ -n "$cid" ]] || continue
        ui_show_result 'Add Pin' ipfs_run pin add "$cid" ;;
      3)
        cid="$MENU_INPUT_VALUE"
        ui_show_result 'Remove Pin' ipfs_run pin rm "$cid" ;;
      4)
        ui_show_result 'Pin Verification' ipfs_run pin verify
        pause ;;
      0) break ;;
      *) echo -e "${RED}Invalid option.${RESET}"; sleep 1 ;;
    esac
  done
}

# ══════════════════════════════════════════════
#  5. RED — Swarm y peers
# ══════════════════════════════════════════════
menu_red() {
  while true; do
    if ! ui_menu_select 'Network / Swarm' 1 "Connected node: ${API:-direct local}" \
      1 'Connected peers' 2 'Node addresses' 3 'Find peer' \
      4 'Find CID providers' 5 'List bootstrap peers' \
      6 'Connect to peer' '!7' 'Disconnect peer' 8 'Ping peer (Ctrl+C to stop)' 0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1) ui_show_result 'Connected Peers' ipfs_run swarm peers ;;
      2) ui_show_result 'Node Addresses' ipfs_run swarm addrs local ;;
      6)
        ask "Peer multiaddr: " peer
        $IPFS swarm connect "$peer"
        pause ;;
      7)
        ask "Peer multiaddr: " peer
        $IPFS swarm disconnect "$peer"
        pause ;;
      3)
        ask "PeerID: " peer
        ui_show_result 'Find Peer' ipfs_run routing findpeer "$peer"
        pause ;;
      4)
        ask "CID: " cid
        ui_show_result 'CID Providers' ipfs_run routing findprovs "$cid"
        pause ;;
      8)
        ask "PeerID: " peer
        echo -e "${CYAN}[INFO] Ping from the connected node — Ctrl+C to stop${RESET}"
        $IPFS ping "$peer"
        pause ;;
      5)
        ui_show_result 'Bootstrap Peers' ipfs_run bootstrap list
        pause ;;
      0) break ;;
      *) echo -e "${RED}Invalid option.${RESET}"; sleep 1 ;;
    esac
  done
}

# ══════════════════════════════════════════════
#  6. REPOSITORIO — GC y mantenimiento
# ══════════════════════════════════════════════
menu_repo() {
  while true; do
    if ! ui_menu_select 'Repository' 1 "${API:-Local node}" \
      1 'Repository statistics' '!2' 'Garbage collection (GC)' \
      3 'Verify integrity' 4 'List local CIDs' \
      5 'Provide stat (experimental)' 0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1) ui_show_result 'Repository Statistics' ipfs_run repo stat ;;
      2)
        echo -e "${YELLOW}[WARN] This removes blocks without a pin or MFS reference.${RESET}"
        if ui_confirm_inline "Run garbage collection?"; then
          $IPFS repo gc
        fi
        pause ;;
      3) ui_show_result 'Repository Integrity' ipfs_run repo verify ;;
      4) ui_show_result 'Local CIDs' ipfs_run refs local ;;
      5) ui_show_result 'Provide Statistics' ipfs_run provide stat ;;
      0) break ;;
      *) echo -e "${RED}Invalid option.${RESET}"; sleep 1 ;;
    esac
  done
}

# ══════════════════════════════════════════════
#  7. IPNS — Nombres y claves
# ══════════════════════════════════════════════
menu_ipns() {
  while true; do
    if ! cli_sensitive_menu_select ipns 'IPNS / Keys' 0 "${API:-Local node}" \
      1 'Publish CID to IPNS' 2 'Resolve IPNS name' 3 'List keys' \
      4 'Generate key' '!5' 'Delete key' 0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1)
        echo -e "${CYAN}  Select the MFS file or directory to publish.${RESET}"
        seleccionar_mfs_origen
        if [ -z "$MFS_ORIGEN" ]; then pause; continue; fi
        local cid_pub
        cid_pub=$($IPFS files stat --format="<hash>" "$MFS_ORIGEN" 2>/dev/null)
        if [ -z "$cid_pub" ]; then
          echo -e "${RED}[ERROR] Could not get the CID of $MFS_ORIGEN${RESET}"
          pause; continue
        fi
        local clave
        ui_form_header 'Publish to IPNS' "MFS path: $(printf '%q' "$MFS_ORIGEN")" "CID: $cid_pub" \
          'Available keys | Enter uses self | Esc cancels'
        "$IPFS" key ls -l 2>/dev/null | sed 's/^/    /'
        ui_read_field 'Key name (Enter = self): ' clave || continue
        clave="${clave:-self}"
        ui_show_result 'IPNS Publication' ipfs_run name publish --key="$clave" "/ipfs/$cid_pub"
        ;;
      2)
        ui_read_field "IPNS name or PeerID: " nombre || continue
        ui_show_result 'IPNS Resolution' ipfs_run name resolve "$nombre"
        pause ;;
      3)
        ui_show_result 'Keys' ipfs_run key ls -l ;;
      4)
        ui_read_field "New key name: " nombre || continue
        ui_show_result 'Generate Key' ipfs_run key gen "$nombre" ;;
      5)
        nombre="$MENU_INPUT_VALUE"
        ui_show_result 'Delete Key' ipfs_run key rm "$nombre" ;;
      0) break ;;
      *) echo -e "${RED}Invalid option.${RESET}"; sleep 1 ;;
    esac
  done
}

# ══════════════════════════════════════════════
#  8. COMANDO LIBRE
# ══════════════════════════════════════════════
menu_libre() {
  local cmd
  local -a args
  while true; do
    ui_form_header 'Custom IPFS Command' "${API:-Direct local node}" \
      'Enter the IPFS subcommand and space-separated arguments.' \
      'Examples: id | files stat / | swarm peers' \
      'Enter runs the command | Esc or 0 returns'
    ui_read_field 'ipfs > ' cmd || return 0
    [[ "$cmd" != 0 ]] || return 0
    read -r -a args <<< "$cmd"
    (( ${#args[@]} > 0 )) || continue
    case "${args[0]}:${args[1]:-}" in
      id:|version:|files:stat|repo:stat|stats:bitswap|diag:sys|key:ls|name:resolve)
        ui_show_result 'IPFS Result' ipfs_run "${args[@]}" || : ;;
      *) "$IPFS" "${args[@]}" || :; ui_wait_return ;;
    esac
  done
}

# ══════════════════════════════════════════════
#  MENÚ PRINCIPAL
# ══════════════════════════════════════════════
source "$CLI_DIR/../lib/manager-menus.sh"

# Loading functions from main.sh must not enter another menu or query a node.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  manager_main_menu
fi
