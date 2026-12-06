#!/bin/bash

# Resolve supported package families without sourcing os-release as shell code.
local_platform_detect() {
  local release="${1:-/etc/os-release}" key value id='' like='' variant=''
  LOCAL_DISTRO='' LOCAL_PACKAGE_MANAGER='' LOCAL_ARCH=''
  [[ "$(uname -s)" == Linux && -r "$release" ]] || return 1
  while IFS='=' read -r key value; do
    value=${value#\"}; value=${value%\"}
    case "$key" in
      ID) id="$value" ;;
      ID_LIKE) like="$value" ;;
      VARIANT_ID) variant="$value" ;;
    esac
  done < "$release"
  case "$id:$variant" in
    *:silverblue|*:kinoite|*:coreos|*:sericea|*:onyx|*:iot|*:atomic|*microos:*|*aeon:*|*kalpa:*) return 1 ;;
  esac
  [[ ! -e /run/ostree-booted ]] || return 1
  case "$id" in
    debian|ubuntu|raspbian) LOCAL_PACKAGE_MANAGER=apt ;;
    fedora) LOCAL_PACKAGE_MANAGER=dnf ;;
    arch) LOCAL_PACKAGE_MANAGER=pacman ;;
    opensuse|opensuse-leap|opensuse-tumbleweed) LOCAL_PACKAGE_MANAGER=zypper ;;
    *)
      if [[ " $like " == *' debian '* || " $like " == *' ubuntu '* ]]; then
        LOCAL_PACKAGE_MANAGER=apt
      else
        return 1
      fi ;;
  esac
  LOCAL_DISTRO="$id"
  case "$(uname -m)" in
    x86_64) LOCAL_ARCH=amd64 ;;
    aarch64|arm64) LOCAL_ARCH=arm64 ;;
    riscv64) LOCAL_ARCH=riscv64 ;;
  esac
}

local_require_tools() {
  local tool
  local -a missing=()
  for tool in "$@"; do
    command -v "$tool" >/dev/null || missing+=("$tool")
  done
  (( ${#missing[@]} == 0 )) && return 0
  printf '[ERROR] Missing tools on %s. Install with %s: %s\n' \
    "${LOCAL_DISTRO:-Linux}" "${LOCAL_PACKAGE_MANAGER:-your package manager}" "${missing[*]}" >&2
  return 1
}

# Return only an unambiguous package name, never package-manager output used as code.
local_package_owner() {
  local path="$1" canonical
  [[ -e "$path" || -L "$path" ]] || return 1
  if local_package_query_path "$path"; then return 0; fi
  canonical=$(readlink -e -- "$path") || return 1
  [[ "$canonical" != "$path" ]] && local_package_query_path "$canonical"
}

local_package_query_path() {
  local path="$1" result
  case "$LOCAL_PACKAGE_MANAGER" in
    apt)
      result=$(LC_ALL=C dpkg-query -S -- "$path" 2>/dev/null) || return 1
      [[ "$result" != *$'\n'* && "$result" == *": $path" ]] || return 1
      result="${result%": $path"}" ;;
    dnf|zypper) result=$(rpm -qf --queryformat '%{NAME}\n' -- "$path" 2>/dev/null) || return 1 ;;
    pacman) result=$(pacman -Qoq -- "$path" 2>/dev/null) || return 1 ;;
    *) return 1 ;;
  esac
  [[ "$result" =~ ^[a-zA-Z0-9][a-zA-Z0-9._+:-]*$ ]] || return 1
  printf '%s\n' "$result"
}

local_caddy_package_available() {
  local result
  case "$LOCAL_PACKAGE_MANAGER" in
    apt)
      result=$(LC_ALL=C apt-cache policy caddy 2>/dev/null) || return 1
      [[ "$result" =~ Candidate:[[:blank:]]+[^[:blank:]\(] ]] ;;
    dnf) dnf -q list --available caddy >/dev/null 2>&1 ;;
    pacman) pacman -Si -- caddy >/dev/null 2>&1 ;;
    zypper)
      result=$(zypper --non-interactive --xmlout search --match-exact --type package caddy 2>/dev/null) || return 1
      [[ "$result" == *'<solvable '* && "$result" == *'name="caddy"'* ]] ;;
  esac
}

local_caddy_package_installed() {
  case "$LOCAL_PACKAGE_MANAGER" in
    apt) [[ "$(dpkg-query -W -f='${Status}' -- caddy 2>/dev/null)" == 'install ok installed' ]] ;;
    dnf|zypper) rpm -q --quiet caddy ;;
    pacman) pacman -Q -- caddy >/dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}

# Native removal leaves dependency cleanup to the administrator.
local_caddy_package_action() {
  local action="$1"
  [[ "$action" == install || "$action" == remove ]] || return 1
  case "$LOCAL_PACKAGE_MANAGER" in
    apt) apt-get "$action" caddy ;;
    dnf) dnf --setopt=clean_requirements_on_remove=False "$action" caddy ;;
    pacman)
      if [[ "$action" == install ]]; then pacman -S --needed caddy; else pacman -R caddy; fi ;;
    zypper)
      if [[ -t 0 && -t 1 ]]; then zypper "$action" caddy
      else zypper --non-interactive "$action" caddy; fi ;;
  esac
}

# As root, keep system writes confined to directories that users cannot replace.
local_system_directory() {
  local path info
  path=$(readlink -e -- "$1") || return 1
  [[ "$path" == "$1" ]] || return 1
  while :; do
    [[ -d "$path" ]] || return 1
    info=$(stat -c '%u:%a' -- "$path") || return 1
    [[ "$info" =~ ^0:([0-7]{3,4})$ ]] || return 1
    (( (8#${BASH_REMATCH[1]} & 022) == 0 )) || return 1
    [[ "$path" != / ]] || return 0
    path="${path%/*}"; path="${path:-/}"
  done
}

# Stage beside the destination for an atomic rename. Pass a mode for new files.
local_atomic_copy() (
  local source="$1" target="$2" mode="${3:-}" stage
  [[ -f "$source" && ! -L "$target" && ( ! -e "$target" || -f "$target" ) ]] || return 1
  stage=$(mktemp -- "${target%/*}/.ipfs-manager.XXXXXXXX") || return 1
  trap 'rm -f -- "$stage"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  if [[ -n "$mode" ]]; then
    install -m "$mode" -- "$source" "$stage" || return 1
  else
    cp -p -- "$source" "$stage" || return 1
  fi
  mv -fT -- "$stage" "$target"
)

local_restore_label() {
  if [[ -e /sys/fs/selinux/enforce ]] || { command -v selinuxenabled >/dev/null && selinuxenabled; }; then
    command -v restorecon >/dev/null && restorecon -- "$1"
    return "$?"
  fi
}

local_selinux_enforcing() {
  if [[ -r /sys/fs/selinux/enforce ]]; then [[ "$(< /sys/fs/selinux/enforce)" == 1 ]]
  else command -v getenforce >/dev/null && [[ "$(getenforce)" == Enforcing ]]; fi
}

local_selinux_http_port() {
  local port="$1" listing
  shift
  listing=$(LC_ALL=C semanage port --list "$@") || return 2
  awk -v port="$port" '
    $1 == "http_port_t" && $2 == "tcp" {
      for (i = 3; i <= NF; i++) {
        gsub(/,/, "", $i)
        split($i, range, "-")
        if (port >= range[1] + 0 && port <= (range[2] == "" ? range[1] : range[2]) + 0) found = 1
      }
    }
    END { exit !found }
  ' <<< "$listing"
}
