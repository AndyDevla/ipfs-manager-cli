#!/bin/bash

explorer_mfs_stat() {
  local output
  output=$(ipfs_run files stat --enc=json "$1") || return 1
  jq -ers --arg expected "${2:-}" '
    select(length == 1) | .[0]
    | select((.Type == "file" or .Type == "directory") and
        ($expected == "" or .Type == (if $expected == "1" then "directory" else "file" end)) and
        (.Hash | strings | test("^[A-Za-z0-9]+$")) and
        (.Size | numbers | . >= 0 and . <= 9007199254740991 and floor == .))
    | "\(.Hash) \(.Size) \(.Type)"
  ' <<< "$output"
}

explorer_mfs_transfer() {
  local action="$1" source="$2" destination="$3" kind="$4" original target current cid
  [[ "$action" == cp || "$action" == mv ]] || return 1
  if [[ "$source" != /* || "$destination" != /* || "$source" == / || "$destination" == / ||
        "$source" == "$destination" || "$destination" == "$source/"* ||
        "$source/" == *//* || "$source/" == */./* || "$source/" == */../* ||
        "$destination/" == *//* || "$destination/" == */./* || "$destination/" == */../* ]]; then
    printf '[ERROR] Choose a different destination outside the source.\n' >&2
    return 1
  fi
  original=$(explorer_mfs_stat "$source" "$kind") || return 1
  cid="${original%% *}"
  # The default Kubo copy refuses existing entries. Never enable --force.
  ipfs_run files cp "/ipfs/$cid" "$destination" >/dev/null || return 1
  if ! target=$(explorer_mfs_stat "$destination" "$kind") || [[ "$target" != "$original" ]]; then
    printf '[ERROR] Could not verify the destination; source removal was not attempted.\n' >&2
    return 1
  fi
  [[ "$action" == mv ]] || return 0
  if ! current=$(explorer_mfs_stat "$source" "$kind") || [[ "$current" != "$original" ]]; then
    printf '[ERROR] Destination created; the source changed or could not be verified.\n' >&2
    return 2
  fi
  local -a remove=(files rm)
  [[ "$kind" != 1 ]] || remove+=(-r)
  if ! ipfs_run "${remove[@]}" "$source" >/dev/null; then
    printf '[ERROR] Destination created; source removal could not be confirmed.\n' >&2
    return 2
  fi
}

explorer_valid_entry_name() {
  [[ -n "$1" && "$1" != . && "$1" != .. && "$1" != */* && "$1" != *[[:cntrl:]]* ]]
}

explorer_create_folder() {
  local backend="$1" dir="$2" name="$3" dest
  if ! explorer_valid_entry_name "$name"; then
    message='Enter a folder name without slashes or control characters.'
    return 1
  fi
  dual_panel_child_path dest "$dir" "$name"
  if [[ "$backend" == local ]]; then
    if [[ ! -d "$dir" || -L "$dir" ]] || ! mkdir -- "$dest" 2>/dev/null; then
      message='Could not create the Local folder. Check the name and permissions.'
      return 1
    fi
  elif ! ipfs_run files mkdir "$dest" >/dev/null 2>&1; then
    message='Could not confirm folder creation in MFS. Check the listing before retrying.'
    return 1
  fi
  printf -v message 'Created %q in %s.' "$name" "$backend"
}

explorer_rename_entry() {
  local backend="$1" dir="$2" old_name="$3" kind="$4" name="$5" source dest diagnostic
  if [[ -z "$old_name" || "$old_name" == . || "$old_name" == .. || "$old_name" == */* ||
        ( "$kind" != 0 && "$kind" != 1 ) ]]; then
    message='Select a file or folder to rename.'
    return 1
  fi
  if ! explorer_valid_entry_name "$name" || [[ "$name" == "$old_name" ]]; then
    message='Enter a different name without slashes or control characters.'
    return 1
  fi
  dual_panel_child_path source "$dir" "$old_name"
  dual_panel_child_path dest "$dir" "$name"
  if [[ "$backend" == local ]]; then
    if [[ ! -d "$dir" || -L "$dir" || -L "$source" ||
          ( "$kind" == 0 && ! -f "$source" ) || ( "$kind" == 1 && ! -d "$source" ) ]]; then
      message='The Local entry is unavailable or changed type.'
      return 1
    fi
    if ! mv -T -n -- "$source" "$dest" 2>/dev/null || [[ -e "$source" || -L "$source" ]]; then
      message='Could not rename the Local entry. Check for an existing destination.'
      return 1
    fi
  elif ! diagnostic=$(explorer_mfs_transfer mv "$source" "$dest" "$kind" 2>&1); then
    message="${diagnostic##*$'\n'}"
    [[ -n "$message" ]] || message='Could not confirm the MFS rename.'
    return 1
  fi
  printf -v message 'Renamed %q to %q.' "$old_name" "$name"
}
