# Escape control characters in data before displaying them in a terminal.
def display:
  (if . == null then "Not reported"
   elif type == "string" then .
   else tojson end)
  | @json | .[1:-1];

def row($label; $value):
  "  " + $label + (" " * ([1, 28 - ($label | length)] | max))
  + ($value | display);

def bytes:
  if type == "number" and . >= 0 then
    . as $original
    | {value: ., unit: 0}
    | until(.value < 1000 or .unit == 6; .value /= 1000 | .unit += 1)
    | ["B", "KB", "MB", "GB", "TB", "PB", "EB"][.unit] as $unit
    | "\((.value * 10 | round) / 10) \($unit) (\($original) bytes)"
  else . end;

def group($title; $data; $fields):
  "", $title,
  (if ($data | type) == "object" then
    ($fields[] as $field | row($field[1]; $data[$field[0]])),
    ($data | to_entries[]
      | select(.key as $key | all($fields[]; .[0] != $key))
      | row(.key + " (reported)"; .value))
   elif $data == null then "  Not reported"
   else row("Reported value"; $data)
   end);

.
| "NODE",
  row("Kubo version"; .ipfs_version),
  row("Commit"; .ipfs_commit),
  row("Online"; (if .online == true then "Yes"
                 elif .online == false then "No" else .online end)),
  group("PLATFORM AND RUNTIME"; .runtime; [
    ["os", "Operating system"], ["arch", "Architecture"],
    ["version", "Go version"], ["compiler", "Compiler"],
    ["numcpu", "CPUs"], ["gomaxprocs", "GOMAXPROCS"],
    ["numgoroutines", "Goroutines"]
  ]),
  "",
  "STORAGE",
  (if (.diskinfo | type) == "object" then
    row("Total space"; (.diskinfo.total_space | bytes)),
    row("Free space"; (.diskinfo.free_space | bytes)),
    row("Filesystem type (reported)"; .diskinfo.fstype),
    (.diskinfo | to_entries[]
      | select(.key != "total_space" and .key != "free_space" and .key != "fstype")
      | row(.key + " (reported)"; .value))
   elif .diskinfo == null then "  Not reported"
   else row("Reported value"; .diskinfo) end),
  group("MEMORY - REPORTED VALUES (units not inferred)"; .memory; [
    ["virt", "virt (reported)"], ["swap", "swap (reported)"]
  ]),
  "",
  "NETWORK",
  (if (.net | type) == "object" then
    "  Interface addresses",
    (if (.net.interface_addresses | type) == "array" then
      (if (.net.interface_addresses | length) == 0 then "    (None reported)"
       else .net.interface_addresses[] | "    " + display end)
     else row("Reported value"; .net.interface_addresses) end),
    (.net | to_entries[] | select(.key != "interface_addresses")
      | row(.key + " (reported)"; .value))
   elif .net == null then "  Not reported"
   else row("Reported value"; .net) end),
  group("ENVIRONMENT"; .environment; [
    ["IPFS_PATH", "Repository (IPFS_PATH)"], ["GOPATH", "GOPATH"]
  ]),
  ([to_entries[] | select(.key != "ipfs_version" and .key != "ipfs_commit"
      and .key != "online" and .key != "runtime" and .key != "diskinfo"
      and .key != "memory" and .key != "net" and .key != "environment")] as $extra
    | if ($extra | length) > 0 then
        "", "ADDITIONAL FIELDS", ($extra[] | row(.key; .value))
      else empty end)
