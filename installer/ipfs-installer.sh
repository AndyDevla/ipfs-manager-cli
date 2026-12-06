#!/bin/bash

INSTALLER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$INSTALLER_DIR/lib/module-ui.sh"
source "$INSTALLER_DIR/lib/menu.sh"
source "$INSTALLER_DIR/lib/forms.sh"
source "$INSTALLER_DIR/lib/confirm.sh"
source "$INSTALLER_DIR/lib/local-install.sh"
source "$INSTALLER_DIR/lib/service-control.sh"

kubo_daemon_idle() {
  local pids pid state unit status=0
  local -a args
  if [[ "$SERVICE_MODE" == systemd ]]; then
    state=$(service_query_state ipfs)
    case "$state" in
      Running|'Transition / Unknown'|'Ambiguous units'|Unknown)
        if [[ "$state" == Running ]] && unit=$(service_unit ipfs); then
          ui_module_warn "Stop the Kubo daemon with sudo systemctl stop $unit, then retry."
        else ui_module_warn "Kubo service state is $state. Check Local Services and Status before retrying."; fi
        return 1 ;;
    esac
  elif [[ "$SERVICE_MODE" == unavailable ]]; then
    ui_module_warn 'Systemd status is unavailable. Verify service access before replacing the Kubo binary.'
    return 1
  fi
  pids=$(pgrep -x 'ipfs|kubo') || status=$?
  (( status == 1 )) && return 0
  (( status == 0 )) || return 1
  for pid in $pids; do
    [[ "$pid" =~ ^[0-9]+$ ]] || return 1
    service_process_exited "$pid" && continue
    if ! mapfile -d '' -t args 2>/dev/null < "/proc/$pid/cmdline" ||
       [[ " ${args[*]} " == *' daemon '* ]]; then
      ui_module_warn "Stop the running Kubo daemon (PID $pid) before installing a version."
      return 1
    fi
  done
}

kubo_choose_version() {
  local current="$1" version i latest="${KUBO_VERSIONS[0]:-}" default=4
  local -a options=(2 'Browse stable versions') list=()
  KUBO_VERSION=''
  if [[ -n "$latest" ]]; then
    options=(1 "Latest stable ($latest)" "${options[@]}")
    default=1
  fi
  if [[ -n "$current" ]]; then options+=(3 "Reinstall current version ($current)"); fi
  options+=(4 'Enter an exact stable version' 0 'Cancel')
  while ui_menu_select 'Install IPFS (Kubo)' "$default" \
      "Installed: ${current:-not detected} | Linux $LOCAL_ARCH" "${options[@]}"; do
    case "$MENU_SELECTED" in
      1) KUBO_VERSION="$latest"; return 0 ;;
      2)
        if (( ${#KUBO_VERSIONS[@]} == 0 )); then
          ui_module_warn 'Could not load the list. Enter an exact version to try the official downloads.'
          continue
        fi
        list=()
        for i in "${!KUBO_VERSIONS[@]}"; do list+=("$((i+1))" "${KUBO_VERSIONS[i]}"); done
        if ui_menu_select 'Stable Kubo versions' 1 "Linux $LOCAL_ARCH" "${list[@]}" 0 'Back' &&
           [[ "$MENU_SELECTED" != 0 ]]; then
          KUBO_VERSION="${KUBO_VERSIONS[MENU_SELECTED-1]}"
          return 0
        fi ;;
      3) KUBO_VERSION="$current"; return 0 ;;
      4)
        ui_read_field 'Stable version (vMAJOR.MINOR.PATCH): ' version || continue
        if KUBO_VERSION=$(local_stable_tag "$version"); then return 0; fi
        ui_module_warn 'Enter a stable numeric version, for example v0.43.2.' ;;
      0) return 1 ;;
    esac
  done
  return 1
}

kubo_version_allowed() {
  local current="$1" selected="$2" repo="$3" highest
  [[ -e "$repo/config" || -e "$repo/version" || -e "$repo/datastore" || -e "$repo/blocks" ]] || return 0
  [[ -n "$current" ]] || return 0  # The archive is checked against the repo format below.
  highest=$(printf '%s\n' "$current" "$selected" | LC_ALL=C sort -V | tail -n 1) || return 1
  if [[ "$highest" != "$selected" ]]; then
    ui_module_error "Repository found at $repo. Reinstall $current or choose a newer compatible release."
    return 1
  fi
}

kubo_check_repo_format() {
  local repo="$1" binary="$2" declared supported
  [[ -e "$repo/config" || -e "$repo/version" || -e "$repo/datastore" || -e "$repo/blocks" ]] || return 0
  if [[ ! -f "$repo/version" ]] || ! declared=$(cat -- "$repo/version") ||
     ! supported=$("$binary" --offline version --repo) ||
     [[ ! "$declared" =~ ^[0-9]{1,9}$ || ! "$supported" =~ ^[0-9]{1,9}$ ]]; then
    ui_module_error "Could not verify the repository format at $repo."
    return 1
  fi
  if (( 10#$declared > 10#$supported )); then
    ui_module_error "This binary supports repository format $supported. The repository at $repo uses $declared."
    return 1
  fi
  if (( 10#$declared < 10#$supported )); then
    ui_module_warn "The repository must be migrated from format $declared to $supported before starting the new daemon."
    ui_module_info 'The installer leaves the repository untouched. Review the release notes and back up the repo before migrating.'
  fi
}

kubo_install_main() (
  local target=/usr/local/bin/ipfs binary daemon_binary='' candidate owner current='' catalog repo work unit old_digest='' mode
  local -a KUBO_VERSIONS=()
  local KUBO_VERSION=''
  umask 077
  ui_module_init 'Kubo Installer'
  ui_module_header
  (( EUID == 0 )) || { ui_module_error 'Run the Kubo installer from System Setup or with sudo.'; return 1; }
  local_platform_detect || { ui_module_error 'Unsupported Linux distribution for local installation.'; return 1; }
  [[ -n "$LOCAL_ARCH" ]] || { ui_module_error 'No supported Kubo build for this architecture.'; return 1; }
  local_require_tools curl jq tar sha512sum sha256sum stat getent flock sort pgrep || return 1
  case "$LOCAL_PACKAGE_MANAGER" in
    apt) local_require_tools dpkg-query || return 1 ;;
    dnf|zypper) local_require_tools rpm || return 1 ;;
    pacman) local_require_tools pacman || return 1 ;;
  esac

  service_context_init
  service_detect_mode
  binary=$(service_binary_path ipfs) || binary=''
  if [[ "$SERVICE_MODE" == systemd ]] && unit=$(service_unit ipfs); then
    ACTUAL_USER=$(service_unit_user "$unit") || return 1
    daemon_binary=$(service_unit_executable "$unit") || daemon_binary=''
  fi
  for candidate in "$binary" "$daemon_binary" /bin/ipfs /usr/bin/ipfs "$target"; do
    if owner=$(local_package_owner "$candidate"); then
      ui_module_info "ipfs belongs to package $owner at $candidate. Manage it with $LOCAL_PACKAGE_MANAGER."
      return 0
    fi
  done
  for candidate in "$binary" "$daemon_binary"; do
    if [[ -n "$candidate" && ! "$candidate" -ef "$target" ]]; then
      ui_module_error "Another Kubo installation was detected at $candidate. Use its original installation method."
      return 1
    fi
  done
  repo=$(service_ipfs_repo_path) || { ui_module_error 'Could not determine the local Kubo repository.'; return 1; }
  local_system_directory "${target%/*}" || { ui_module_error "The destination directory for $target is unavailable or unsafe."; return 1; }
  if [[ -e "$target" || -L "$target" ]]; then
    mode=$(stat -c '%u:%a' -- "$target") || return 1
    if [[ -L "$target" || ! -f "$target" || ! -x "$target" || ! "$mode" =~ ^0:([0-7]{3,4})$ ]] ||
       (( (8#${BASH_REMATCH[1]} & 022) != 0 )) ||
       ! current=$(local_binary_version ipfs "$target") ||
       ! old_digest=$(local_digest "$target"); then
      ui_module_error "Could not verify the local Kubo executable at $target."
      return 1
    fi
  fi
  kubo_daemon_idle || return 1
  ui_module_info 'Looking up stable Kubo releases.'
  if catalog=$(local_release_catalog ipfs/kubo "$LOCAL_ARCH"); then
    mapfile -t KUBO_VERSIONS <<< "$catalog"
    KUBO_VERSIONS=("${KUBO_VERSIONS[@]:0:15}")
  fi
  kubo_choose_version "$current" || return 0
  kubo_version_allowed "$current" "$KUBO_VERSION" "$repo" || return 1
  ui_module_summary 'Installation Summary' \
    Distribution "$LOCAL_DISTRO" Architecture "linux-$LOCAL_ARCH" User "$ACTUAL_USER" \
    Current "${current:-not detected}" Version "$KUBO_VERSION" Destination "$target" Repository "$repo"
  ui_confirm_inline 'Install this Kubo binary?' || return 0
  local_install_lock || { ui_module_error 'Could not lock the local installation state.'; return 1; }
  work=$(mktemp -d /tmp/ipfs-manager-kubo.XXXXXXXX) || return 1
  trap 'rm -rf -- "$work"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  local_download_binary ipfs "$KUBO_VERSION" "$LOCAL_ARCH" "$work" || return 1
  kubo_daemon_idle || return 1
  if [[ -n "$old_digest" ]]; then
    [[ ! -L "$target" && "$(local_digest "$target")" == "$old_digest" ]] || return 1
  elif [[ -e "$target" || -L "$target" ]]; then
    ui_module_error "An executable appeared at $target during setup. Retry to inspect it."
    return 1
  fi
  if owner=$(local_package_owner "$target"); then
    ui_module_error "$target now belongs to $owner. Manage it with $LOCAL_PACKAGE_MANAGER."
    return 1
  fi
  kubo_version_allowed "$current" "$KUBO_VERSION" "$repo" || return 1
  kubo_check_repo_format "$repo" "$work/ipfs" || return 1
  local_install_verified_binary ipfs "$KUBO_VERSION" "$work/ipfs" "$target" "$work" || {
    ui_module_error "Could not verify and install Kubo at $target."
    return 1
  }
  ui_module_ok "Installed Kubo $KUBO_VERSION at $target."
  ui_module_info 'Use System Setup to initialize a repository or start the daemon when ready.'
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then kubo_install_main; fi
