#!/bin/bash

# Release and ownership helpers. Entry points choose fixed system destinations.
LOCAL_INSTALL_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$LOCAL_INSTALL_LIB/local-platform.sh"
LOCAL_INSTALL_STATE=/var/lib/ipfs-manager-cli
# Keep the official service executable on the platform's generic binary
# policy. The distro's Caddy-specific policy still applies to its own package.
LOCAL_CADDY_BINARY=/usr/local/bin/ipfs-manager-caddy
LOCAL_CADDY_LINK=/usr/local/bin/caddy

local_stable_tag() {
  local version="${1#v}" numeric='(0|[1-9][0-9]*)'
  [[ "$version" =~ ^$numeric\.$numeric\.$numeric$ ]] || return 1
  printf 'v%s\n' "$version"
}

local_https() {
  curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 1 --connect-timeout 10 "$@"
}

# Only versions with matching published assets are offered from GitHub.
local_release_catalog() (
  set -o pipefail
  local project="$1" arch="$2" response endpoint versions='' base="https://api.github.com/repos/$1/releases"
  local -a endpoints=()
  case "$project" in
    ipfs/kubo) endpoints=("$base?per_page=50") ;;
    caddyserver/caddy) endpoints=("$base/latest" "$base?per_page=12") ;;
    *) return 1 ;;
  esac
  for endpoint in "${endpoints[@]}"; do
    response=$(local_https --max-time 45 "$endpoint") || continue
    versions=$(jq -er --arg arch "$arch" --arg project "$project" '
    if type == "array" then .[] elif type == "object" then . else error("expected releases") end
    | select(.draft == false and .prerelease == false)
    | select(.tag_name | strings | test("^v(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$"))
    | .tag_name as $version
    | (if $project == "ipfs/kubo" then "kubo_\($version)_linux-\($arch).tar.gz"
       else "caddy_\($version[1:])_linux_\($arch).tar.gz" end) as $archive
    | select(any(.assets[]?; .name == $archive))
    | select(if $project == "ipfs/kubo" then any(.assets[]?; .name == "\($archive).sha512")
      else any(.assets[]?; .name == $archive and ((.digest // "") | test("^sha256:[a-f0-9]{64}$"))) end)
    | $version
    ' <<< "$response" 2>/dev/null) || versions=''
    [[ -z "$versions" ]] || break
  done
  if [[ -z "$versions" && "$project" == ipfs/kubo ]]; then
    response=$(local_https --max-time 35 https://dist.ipfs.tech/kubo/versions) || return 1
    versions=$(sed -nE 's/^v?((0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*))$/v\1/p' <<< "$response")
  fi
  [[ -n "$versions" ]] || return 1
  printf '%s\n' "$versions" | LC_ALL=C sort -Vru
)

local_release_checksum() {
  local algorithm="$1" manifest="$2" archive="$3" expected actual
  expected=$(LC_ALL=C awk -v size="$((algorithm/4))" -v name="${archive##*/}" -v algorithm="$algorithm" '
    length($1) == size && $1 !~ /[^0-9a-fA-F]/ &&
      ((NF == 2 && ($2 == name || $2 == "*" name)) || (NF == 1 && algorithm == 512)) {
      count++; digest = tolower($1)
    }
    END { if (count != 1) exit 1; print digest }
  ' "$manifest") || return 1
  actual=$("sha${algorithm}sum" -- "$archive") || return 1
  [[ "${actual%% *}" == "$expected" ]]
}

local_download_binary() {
  local name="$1" version="$2" arch="$3" work="$4"
  local archive checksum algorithm member base release digest
  local -a origins
  [[ -n "$version" && "$(local_stable_tag "$version")" == "$version" ]] || return 1
  case "$arch" in amd64|arm64|riscv64) ;; *) return 1 ;; esac
  case "$name" in
    ipfs)
      archive="kubo_${version}_linux-${arch}.tar.gz"
      checksum="$archive.sha512"; algorithm=512; member=kubo/ipfs
      origins=("https://github.com/ipfs/kubo/releases/download/$version" "https://dist.ipfs.tech/kubo/$version") ;;
    caddy)
      archive="caddy_${version#v}_linux_${arch}.tar.gz"
      checksum="$archive.sha256"; algorithm=256; member=caddy
      release=$(local_https --max-time 45 "https://api.github.com/repos/caddyserver/caddy/releases/tags/$version") || return 1
      digest=$(jq -er --arg name "$archive" --arg version "$version" '
        select(.tag_name == $version and .draft == false and .prerelease == false)
        | [.assets[]? | select(.name == $name) | .digest]
        | select(length == 1) | .[0] | strings
        | select(test("^sha256:[a-f0-9]{64}$")) | ltrimstr("sha256:")
      ' <<< "$release") || { printf '[ERROR] No published SHA-256 digest for %s.\n' "$archive" >&2; return 1; }
      printf '%s  %s\n' "$digest" "$archive" > "$work/$checksum" || return 1
      origins=("https://github.com/caddyserver/caddy/releases/download/$version") ;;
    *) return 1 ;;
  esac
  for base in "${origins[@]}"; do
    printf '[INFO] Retrieving %s from %s\n' "$archive" "$base"
    if { [[ "$name" == caddy ]] || local_https --max-time 45 -o "$work/$checksum" "$base/$checksum"; } &&
       local_https --max-time 600 -o "$work/$archive" "$base/$archive" &&
       local_release_checksum "$algorithm" "$work/$checksum" "$work/$archive" &&
       tar -xOzf "$work/$archive" -- "$member" > "$work/$name" &&
       [[ -s "$work/$name" ]] &&
       chmod 755 "$work/$name"; then
      return 0
    fi
    printf '[WARN] Download, SHA-%s verification or extraction failed at %s.\n' "$algorithm" "$base" >&2
  done
  printf '[ERROR] No verified %s archive for %s on linux-%s.\n' "$name" "$version" "$arch" >&2
  return 1
}

local_binary_version() {
  local name="$1" binary="$2" result
  case "$name" in
    ipfs) result=$("$binary" --offline version --number) || return 1 ;;
    caddy)
      result=$("$binary" version) || return 1
      result="${result%%[[:space:]]*}" ;;
    *) return 1 ;;
  esac
  local_stable_tag "$result"
}

local_digest() {
  local sum
  sum=$(sha256sum -- "$1") || return 1
  printf '%s\n' "${sum%% *}"
}

local_files_match() {
  local first second
  first=$(local_digest "$1") && second=$(local_digest "$2") && [[ "$first" == "$second" ]]
}

local_install_state_safe() {
  [[ ! -L "$LOCAL_INSTALL_STATE" && -d "$LOCAL_INSTALL_STATE" &&
     "$(stat -c '%u:%a' -- "$LOCAL_INSTALL_STATE")" == "$EUID:700" ]]
}

local_install_lock() {
  local_system_directory "${LOCAL_INSTALL_STATE%/*}" || return 1
  if [[ ! -e "$LOCAL_INSTALL_STATE" && ! -L "$LOCAL_INSTALL_STATE" ]]; then
    mkdir -m 700 -- "$LOCAL_INSTALL_STATE" || return 1
  fi
  local_install_state_safe && [[ ! -L "$LOCAL_INSTALL_STATE/setup.lock" ]] || return 1
  exec {LOCAL_INSTALL_LOCK_FD}>"$LOCAL_INSTALL_STATE/setup.lock" || return 1
  flock -n "$LOCAL_INSTALL_LOCK_FD" || { printf '[ERROR] Another local setup operation is running.\n' >&2; return 1; }
}

local_install_record() (
  local name="$1" backend="$2" identity="$3" unit_digest="${4:-}" stage
  stage=$(mktemp -- "$LOCAL_INSTALL_STATE/.install.XXXXXXXX") || return 1
  trap 'rm -f -- "$stage"' EXIT
  printf '%s\n' "$backend" "$identity" "$unit_digest" > "$stage" &&
    mv -fT -- "$stage" "$LOCAL_INSTALL_STATE/$name.install"
)

local_install_read() {
  local file="$LOCAL_INSTALL_STATE/$1.install"
  local -a record=()
  LOCAL_INSTALL_BACKEND='' LOCAL_INSTALL_ID='' LOCAL_INSTALL_UNIT_DIGEST=''
  local_install_state_safe && [[ -f "$file" && ! -L "$file" ]] || return 1
  [[ "$(stat -c '%u:%a' -- "$file")" == "$EUID:600" ]] || return 1
  mapfile -t record < "$file" || return 1
  (( ${#record[@]} == 3 )) || return 1
  case "${record[0]}" in
    official) [[ "${record[1]}" =~ ^[a-f0-9]{64}$ ]] || return 1 ;;
    apt|dnf|pacman|zypper) [[ "${record[1]}" == caddy ]] || return 1 ;;
    *) return 1 ;;
  esac
  [[ -z "${record[2]}" || "${record[2]}" =~ ^[a-f0-9]{64}$ ]] || return 1
  LOCAL_INSTALL_BACKEND="${record[0]}" LOCAL_INSTALL_ID="${record[1]}" LOCAL_INSTALL_UNIT_DIGEST="${record[2]}"
}

# Check the staged and installed executable. Recovery restores only our write.
local_install_verified_binary() (
  local name="$1" version="$2" source="$3" target="$4" work="$5"
  local backup="$work/previous-$name" written=false committed=false digest previous_digest=''
  [[ "$(local_binary_version "$name" "$source")" == "$version" ]] || return 1
  digest=$(local_digest "$source") || return 1
  local_system_directory "${target%/*}" && [[ ! -L "$target" ]] || return 1
  if [[ -e "$target" ]]; then
    [[ -f "$target" && "$(stat -c '%u' "$target")" == "$EUID" ]] || return 1
    cp -p -- "$target" "$backup" || return 1
    previous_digest=$(local_digest "$backup") || return 1
  fi
  trap '
    if [[ "$committed" == false && "$written" == true ]]; then
      if [[ ! -L "$target" && "$(local_digest "$target" 2>/dev/null)" == "$digest" ]]; then
        if [[ -f "$backup" ]]; then
          local_atomic_copy "$backup" "$target" && local_restore_label "$target" ||
            printf "[ERROR] Could not restore the previous executable.\n" >&2
        else rm -f -- "$target"; fi
      elif [[ -n "$previous_digest" && "$(local_digest "$target" 2>/dev/null)" == "$previous_digest" ]]; then :
      elif [[ -e "$target" || -L "$target" || -f "$backup" ]]; then
        printf "[WARN] Executable changed during recovery. Inspect %s.\n" "$target" >&2
      fi
    fi
  ' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  if [[ -n "$previous_digest" ]]; then
    [[ "$(local_digest "$target")" == "$previous_digest" ]] || return 1
  else [[ ! -e "$target" && ! -L "$target" ]] || return 1; fi
  written=true
  if ! local_atomic_copy "$source" "$target" 755 ||
     ! local_restore_label "$target" ||
     [[ "$(local_binary_version "$name" "$target")" != "$version" ]] ||
     ! local_install_record "$name" official "$digest" "${6:-}"; then
    printf '[ERROR] Could not finish installing %s %s at %s.\n' "$name" "$version" "$target" >&2
    return 1
  fi
  committed=true
)
