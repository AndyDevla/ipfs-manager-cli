#!/bin/bash

# Presentation only. Keep unrecognised fields and the original snapshot in the
# result viewer; never query the node from a formatter.
ui_format_system_information() {
  local input="$1" formatter_dir
  command -v jq >/dev/null || return 1
  formatter_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  jq -e -s '
    length == 1 and (.[0] | type == "object" and
      any(keys[]; . == "ipfs_version" or . == "runtime" or . == "diskinfo"
        or . == "memory" or . == "net" or . == "environment"))
  ' "$input" >/dev/null 2>&1 || return 1
  jq -r -f "$formatter_dir/system-info.jq" "$input"
}

ui_show_system_information() {
  UI_RESULT_FORMATTER=ui_format_system_information \
    ui_show_result 'System Information' ipfs_run diag sys
}
