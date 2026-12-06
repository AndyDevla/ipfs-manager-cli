#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/installer/ipfs-installer.sh"
umask 077
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/official" "$work/official/kubo" "$work/download" "$work/destination" "$work/state"
export MENU_MODE=numeric NO_COLOR=1
ui_module_init "Kubo Installer Test"
LOCAL_INSTALL_STATE="$work/state"

for distribution in debian ubuntu fedora arch opensuse-leap opensuse-tumbleweed; do
  printf 'ID="%s"\n' "$distribution" > "$work/os"
  local_platform_detect "$work/os"
  case "$distribution" in
    debian|ubuntu) [[ "$LOCAL_PACKAGE_MANAGER" == apt ]] ;;
    fedora) [[ "$LOCAL_PACKAGE_MANAGER" == dnf ]] ;;
    arch) [[ "$LOCAL_PACKAGE_MANAGER" == pacman ]] ;;
    opensuse-*) [[ "$LOCAL_PACKAGE_MANAGER" == zypper ]] ;;
  esac
done
printf 'ID=fedora\nVARIANT_ID=kinoite\n' > "$work/os"
if local_platform_detect "$work/os"; then exit 1; fi

# Recognize package ownership for each backend without running a package manager.
touch "$work/owned"
dpkg-query() { printf 'kubo: %s\n' "${*: -1}"; }
rpm() { printf '%s\n' kubo; }
pacman() { printf '%s\n' kubo; }
for LOCAL_PACKAGE_MANAGER in apt dnf pacman zypper; do
  [[ "$(local_package_owner "$work/owned")" == kubo ]]
  if local_package_owner "$work/missing"; then exit 1; fi
done

apt-cache() { printf 'caddy:\n  Candidate: 2.11.9\n'; }
apt-get() { printf '%s\n' "$*"; }
dnf() { printf '%s\n' "$*"; }
pacman() { printf '%s\n' "$*"; }
zypper() {
  if [[ "$*" == *search* ]]; then printf '<solvable name="caddy" status="not-installed"/>\n'
  else printf '%s\n' "$*"; fi
}
for LOCAL_PACKAGE_MANAGER in apt dnf pacman zypper; do
  local_caddy_package_available
  case "$LOCAL_PACKAGE_MANAGER" in
    apt) [[ "$(local_caddy_package_action remove)" == 'remove caddy' ]] ;;
    zypper) [[ "$(local_caddy_package_action remove </dev/null)" == '--non-interactive remove caddy' ]] ;;
    dnf) [[ "$(local_caddy_package_action remove)" == '--setopt=clean_requirements_on_remove=False remove caddy' ]] ;;
    pacman) [[ "$(local_caddy_package_action remove)" == '-R caddy' ]] ;;
  esac
done
apt-cache() { printf 'caddy:\n  Candidate: (none)\n'; }
LOCAL_PACKAGE_MANAGER=apt
if local_caddy_package_available; then exit 1; fi

LOCAL_ARCH=amd64
KUBO_VERSIONS=(v2.3.0 v2.2.0 v2.1.0)
kubo_choose_version '' <<< 1 >/dev/null
[[ "$KUBO_VERSION" == v2.3.0 ]]
kubo_choose_version '' <<< $'2\n3' >/dev/null
[[ "$KUBO_VERSION" == v2.1.0 ]]
kubo_choose_version v2.2.0 <<< 3 >/dev/null
[[ "$KUBO_VERSION" == v2.2.0 ]]
kubo_choose_version '' <<< $'4\n2.0.0' >/dev/null
[[ "$KUBO_VERSION" == v2.0.0 ]]
if kubo_choose_version '' <<< $'4\nv2.4.0-rc1\n0' >/dev/null; then exit 1; fi
mkdir "$work/repo"
kubo_version_allowed v2.3.0 v2.2.0 "$work/repo"
printf '19\n' > "$work/repo/version"
if kubo_version_allowed v2.3.0 v2.2.0 "$work/repo" >/dev/null; then exit 1; fi
kubo_version_allowed v2.3.0 v2.3.0 "$work/repo"
kubo_version_allowed v2.3.0 v2.4.0 "$work/repo"
SERVICE_MODE=systemd
service_query_state() { printf Running; }
pgrep() { return 1; }
if kubo_daemon_idle >/dev/null; then exit 1; fi
service_query_state() { printf Stopped; }
kubo_daemon_idle

cat > "$work/official/kubo/ipfs" <<'BIN'
#!/bin/bash
case "$*" in
  '--offline version --number') printf '2.3.0\n' ;;
  '--offline version --repo') printf '20\n' ;;
  *) exit 90 ;;
esac
BIN
kubo_archive=kubo_v2.3.0_linux-amd64.tar.gz
tar -czf "$work/official/$kubo_archive" -C "$work/official" kubo/ipfs
(cd "$work/official" && sha512sum "$kubo_archive" > "$kubo_archive.sha512")
chmod +x "$work/official/kubo/ipfs"
if kubo_check_repo_format "$work/repo" "$work/official/kubo/ipfs" >/dev/null; then :; else exit 1; fi
printf '21\n' > "$work/repo/version"
if kubo_check_repo_format "$work/repo" "$work/official/kubo/ipfs" >/dev/null; then exit 1; fi
printf '#!/bin/bash\nprintf "v3.1.0 branch\\n"\n' > "$work/official/caddy"
caddy_archive=caddy_3.1.0_linux_amd64.tar.gz
tar -czf "$work/official/$caddy_archive" -C "$work/official" caddy
digest=$(local_digest "$work/official/$caddy_archive")
FIXTURE_RELEASE=$(jq -nc --arg archive "$caddy_archive" --arg digest "$digest" '
  {tag_name: "v3.1.0", draft: false, prerelease: false,
   assets: [{name: $archive, digest: ("sha256:" + $digest)}]}')
FIXTURE_ROOT="$work"
local_https() {
  local url="${*: -1}"
  case "$url" in
    */releases/tags/v3.1.0) printf '%s\n' "$FIXTURE_RELEASE" ;;
    */caddy/releases/latest) printf '%s\n' "$FIXTURE_RELEASE" ;;
    */caddy/releases\?*) printf '[%s]\n' "$FIXTURE_RELEASE" ;;
    */kubo/releases\?*) jq -nc --arg file "$kubo_archive" '
      [{tag_name:"v2.3.0", prerelease:false, draft:false,
        assets:[{name:$file},{name:($file + ".sha512")}]},
       {tag_name:"v2.4.0", prerelease:false, draft:false, assets:[]},
       {tag_name:"v2.5.0-rc1", prerelease:true, draft:false, assets:[]}]' ;;
    *) cp -- "$FIXTURE_ROOT/official/${url##*/}" "$4" ;;
  esac
}
[[ "$(local_release_catalog ipfs/kubo amd64)" == v2.3.0 ]]
[[ "$(local_release_catalog caddyserver/caddy amd64)" == v3.1.0 ]]
local_download_binary ipfs v2.3.0 amd64 "$work/download" >/dev/null
local_download_binary caddy v3.1.0 amd64 "$work/download" >/dev/null
[[ "$(local_binary_version caddy "$work/download/caddy")" == v3.1.0 ]]
if local_download_binary ipfs v2.3.0 arm64 "$work/download" >/dev/null 2>&1; then exit 1; fi
printf '%0128d  %s\n' 0 "$kubo_archive" > "$work/official/$kubo_archive.sha512"
if local_download_binary ipfs v2.3.0 amd64 "$work/download" >/dev/null 2>&1; then exit 1; fi

# Exercise the same atomic rename and recovery paths against temporary files.
local_system_directory() { [[ "$1" == "$work/destination" ]]; }
local_restore_label() { :; }
target="$work/destination/ipfs"
local_install_verified_binary ipfs v2.3.0 "$work/official/kubo/ipfs" "$target" "$work"
[[ "$(local_binary_version ipfs "$target")" == v2.3.0 ]]
local_install_read ipfs
[[ "$LOCAL_INSTALL_BACKEND" == official && "$LOCAL_INSTALL_ID" == "$(local_digest "$target")" ]]
old_digest="$LOCAL_INSTALL_ID"
cat > "$work/unusable-at-destination" <<'BIN'
#!/bin/bash
[[ "$0" == */unusable-at-destination ]] || exit 42
printf '2.4.0\n'
BIN
chmod +x "$work/unusable-at-destination"
if local_install_verified_binary ipfs v2.4.0 "$work/unusable-at-destination" "$target" "$work" >/dev/null 2>&1; then exit 1; fi
[[ "$(local_digest "$target")" == "$old_digest" ]]
local_install_read ipfs
[[ "$LOCAL_INSTALL_ID" == "$old_digest" ]]
echo 'OK: Linux backends, version selection, checked assets, repository compatibility, active daemon and binary recovery.'
