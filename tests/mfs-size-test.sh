#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/mfs-ui.sh"
[[ $(mfs_human_size 0) == '0 B' ]]
[[ $(mfs_human_size 999) == '999 B' ]]
[[ $(mfs_human_size 1000) == '1 KB' ]]
[[ $(mfs_human_size 1500) == '1.5 KB' ]]
[[ $(mfs_human_size 2500000) == '2.5 MB' ]]
[[ $(mfs_human_size 3200000000) == '3.2 GB' ]]
[[ $(mfs_human_size 1000000000000) == '1 TB' ]]
echo 'OK: tamaños legibles B, KB, MB, GB y TB.'
