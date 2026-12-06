#!/bin/bash

# Routing only: operational functions stay in cli/ipfs-cli.sh and system
# scripts retain their own checks, confirmations and privilege requirements.
manager_is_remote() {
  case "${IPFS_CONNECTION_KIND:-}" in
    remote) return 0 ;;
    local) return 1 ;;
  esac
  case "${API:-}" in
    ''|/unix/*|/ip4/127.0.0.1/*|/ip6/::1/*|/dns/localhost/*|/dns4/localhost/*|/dns6/localhost/*) return 1 ;;
    *) return 0 ;;
  esac
}

manager_node_action() {
  if ! command -v ipfs &>/dev/null; then
    ui_show_result 'Kubo Client Required' printf '%s\n' \
      'Kubo client (ipfs) was not found in PATH. Install it under System Setup.'
    return
  fi
  "$@"
}

manager_system_action() {
  local script="$1" privileged="${2:-true}" preserve=IPFS_USER
  if manager_is_remote; then
    printf '[WARN] This action affects THIS LOCAL MACHINE, not the connected remote node.\n'
    ui_confirm_inline 'Continue with the local system action?' || return 0
  fi
  (
    # Never forward the remote endpoint/credentials to a local installer/init.
    unset API AUTH
    export IPFS_USER="${IPFS_USER:-${SUDO_USER:-$USER}}"
    export IPFS_CMD="sudo -u $IPFS_USER ipfs"
    if [[ "$privileged" == true ]]; then
      if [[ -n "${IPFS_PATH:-}" ]]; then export IPFS_PATH; preserve+=,IPFS_PATH; fi
      sudo --preserve-env="$preserve" bash "$CLI_DIR/../$script"
    else
      bash "$CLI_DIR/../$script"
    fi
  )
}

manager_content_menu() {
  local choice
  while ui_menu_select 'Content Management' 1 "${API:-Direct local node}" \
      1 'Files / CID (add, download, read, CAR)' \
      2 'MFS - Mutable File System' 3 'Pins' 4 'IPNS and keys' 0 'Back'; do
    choice="$MENU_SELECTED"
    case "$choice" in
      1) manager_node_action menu_archivos ;;
      2) manager_node_action menu_mfs ;;
      3) manager_node_action menu_pins ;;
      4) manager_node_action menu_ipns ;;
      0) return ;;
    esac
  done
}

manager_node_menu() {
  local choice
  while ui_menu_select 'Node and Network' 1 "Connected node: ${API:-direct local}" \
      1 'Node information (connected node)' 2 'Network / Swarm (connected node)' \
      3 'Local services and status (this machine)' 0 'Back'; do
    choice="$MENU_SELECTED"
    case "$choice" in
      1) manager_node_action menu_nodo ;;
      2) manager_node_action menu_red ;;
      3) manager_system_action status/services.sh ;;
      0) return ;;
    esac
  done
}

manager_gateway_menu() {
  local choice
  while ui_menu_select 'Gateway and RPC Setup' 0 'This local machine' \
      1 'Install Caddy Server' 2 'Set up Gateway (PATH)' \
      3 'Set up RPC (API + WebUI)' 4 'Set up both (PATH + RPC)' \
      '!5' 'Disable PATH and RPC' 0 'Back to system setup'; do
    choice="$MENU_SELECTED"
    case "$choice" in
      1) manager_system_action gateway/caddy-installer.sh ;;
      2) manager_system_action gateway/path.sh ;;
      3) manager_system_action gateway/RPC.sh ;;
      4) manager_system_action gateway/path+RPC.sh ;;
      5) manager_system_action gateway/disable.sh ;;
      0) return ;;
    esac
  done
}

manager_uninstall_menu() {
  local choice
  ui_menu_select 'Uninstall' 0 'Warning: removes components from this local machine' \
    '!a' 'Uninstall Caddy' '!b' 'Uninstall IPFS (Kubo)' 0 'Cancel' || return 0
  choice="$MENU_SELECTED"
  case "$choice" in
    a) manager_system_action uninstaller/uninstaller-caddy.sh ;;
    b) manager_system_action uninstaller/uninstaller-ipfs.sh ;;
  esac
}

manager_system_menu() {
  local choice
  while ui_menu_select 'System Setup' 0 'Tasks affect this local machine, not a remote node' \
      1 'Install IPFS (Kubo)' 2 'Initialize local repository' \
      3 'Set up local node (daemon)' 4 'Gateway and RPC' \
      '!5' 'Uninstall components' 0 'Back'; do
    choice="$MENU_SELECTED"
    case "$choice" in
      1) manager_system_action installer/ipfs-installer.sh ;;
      2) manager_system_action repo/init.sh false ;;
      3) manager_system_action node/daemon.sh ;;
      4) manager_gateway_menu ;;
      5) manager_uninstall_menu ;;
      0) return ;;
    esac
  done
}

manager_advanced_menu() {
  local choice
  while ui_menu_select 'Advanced Tools' 0 "${API:-Direct local node}" \
      '!1' 'Custom IPFS command' 0 'Back'; do
    choice="$MENU_SELECTED"
    case "$choice" in
      1) manager_node_action menu_libre ;;
      0) return ;;
    esac
  done
}

manager_main_menu() {
  local return_to="${1:-exit}" choice context back_label='Exit'
  [[ "$return_to" != connection ]] || back_label='Back to connection setup'
  while true; do
    context="${CONNECTION_STATUS:-Unverified} | Node: ${API:-direct local} | System tasks: this local machine"
    ui_menu_select 'IPFS Manager' 1 "$context" \
      1 'Local - MFS Explorer' 2 'Content Management' 3 'Node and Network' \
      4 'Repository' 5 'System Setup' 6 'Advanced Tools' 0 "$back_label" || return 0
    choice="$MENU_SELECTED"
    case "$choice" in
      1) manager_node_action navegar_dos_pane ;;
      2) manager_content_menu ;;
      3) manager_node_menu ;;
      4) manager_node_action menu_repo ;;
      5) manager_system_menu ;;
      6) manager_advanced_menu ;;
      0) return 0 ;;
    esac
  done
}
