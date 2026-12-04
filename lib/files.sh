#!/bin/bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/theme.sh"

# Kubo may write a numeric temporary file before renaming it to content.
# Inspect only regular top-level payload files, never logs, links or subtrees.
# Use the largest candidate so a rename/overlap cannot double-count bytes.
download_progress_bytes() {
  local staging_dir="$1" output_name="$2" candidate base size max_bytes=0
  for candidate in "$staging_dir/content" "$staging_dir"/[0-9]*; do
    base="${candidate##*/}"
    [[ "$base" == content || "$base" =~ ^[0-9]+$ ]] || continue
    [[ -f "$candidate" && ! -L "$candidate" ]] || continue
    size=$(stat -c '%s' -- "$candidate" 2>/dev/null) || continue
    [[ "$size" =~ ^[0-9]+$ ]] || continue
    (( size <= max_bytes )) || max_bytes="$size"
  done
  printf -v "$output_name" '%s' "$max_bytes"
}

download_progress_clock() {
  printf -v "$1" '%s' "$SECONDS"
}

# Rechazar destinos existentes: nunca mezclar una descarga con datos locales.
download_safe() (
  local cid="$1" dest="$2" staging progress="${3:-false}"
  local total_bytes="${4:-0}" progress_file="${5:-}" action="${6:-cp}" type="${7:-0}"
  local get_pid get_status=0 current_bytes high_water=0 last_advance now idle
  local -a get_args
  if [[ -z "$dest" || -e "$dest" || -L "$dest" ]]; then
    echo "[ERROR] Destination is empty or already exists. Choose a new name." >&2
    return 1
  fi
  staging=$(mktemp -d "$(dirname -- "$dest")/.ipfs-download.XXXXXXXX") || return 1
  trap 'rm -rf -- "$staging"' EXIT
  get_args=(get "$cid" -o "$staging/content")
  if [[ "$progress" == true && -n "$progress_file" ]]; then
    get_args+=(--progress=false)
    (
      if ipfs_run "${get_args[@]}" > "$staging/get.stdout" 2> "$staging/get.stderr"; then
        get_status=0
      else
        get_status=$?
      fi
      printf '%s\n' "$get_status" > "$staging/get.status"
      exit "$get_status"
    ) &
    get_pid=$!
    download_progress_clock last_advance
    while [[ ! -f "$staging/get.status" ]]; do
      if [[ "$type" == 0 ]]; then
        download_progress_bytes "$staging" current_bytes
        download_progress_clock now
        if (( current_bytes > high_water )); then
          high_water="$current_bytes"
          last_advance="$now"
        fi
        idle=$((now-last_advance))
        (( idle >= 0 )) || idle=0
        dual_panel_transfer_progress_write "$action" "$high_water" "$total_bytes" download "$idle"
      fi
      sleep 0.1
    done
    wait "$get_pid" || get_status=$?
    (( get_status == 0 )) || return "$get_status"
  else
    [[ "$progress" != true ]] || get_args+=(--progress)
    ipfs_run "${get_args[@]}" || return 1
  fi
  # -n también protege si el destino aparece durante la descarga.
  mv -T -n -- "$staging/content" "$dest" || return 1
  if [[ -e "$staging/content" || -L "$staging/content" ]]; then
    echo "[ERROR] Destination appeared during download; it was not replaced." >&2
    return 1
  fi
  printf '[OK] Saved to: %s\n' "$dest"
)

export_car_safe() (
  local cid="$1" dest="$2" staging overwrite="" existed=false
  local allow_overwrite="${3:-true}"
  if [[ -z "$dest" || -d "$dest" || -L "$dest" ]]; then
    echo "[ERROR] Specify an output file, not a directory or symbolic link." >&2
    return 1
  fi
  if [[ -e "$dest" ]]; then
    if [[ "$allow_overwrite" != true ]]; then
      echo "[ERROR] Destination exists; it was not replaced." >&2
      return 1
    fi
    existed=true
    ask "File exists. Replace it after export completes? [y/N]: " overwrite
    ui_is_yes "$overwrite" || return 1
  fi
  staging=$(mktemp "$(dirname -- "$dest")/.ipfs-export.XXXXXXXX") || return 1
  trap 'rm -f -- "$staging"' EXIT
  ipfs_run dag export "$cid" > "$staging" || return 1
  if [[ "$existed" == true ]]; then
    [[ ! -d "$dest" && ! -L "$dest" ]] || return 1
    mv -T -- "$staging" "$dest" || return 1
  else
    mv -T -n -- "$staging" "$dest" || return 1
    [[ ! -e "$staging" ]] || return 1
  fi
  printf '[OK] Exported to: %s\n' "$dest"
)
