# IPFS Manager CLI (kubo)

[![Build Status](https://travis-ci.org/joemccann/dillinger.svg?branch=master)](https://raw.githubusercontent.com/AndyDevla/ipfs-auto-installer/main/ipfs-auto-installer.sh)

**IPFS Manager CLI** is a modular ecosystem of scripts designed to automate the full lifecycle of an IPFS (Kubo) node. It transforms a simple binary installation into a solid-grade suite capable of managing SSL Gateways, remote RPC access, and repository maintenance through an intuitive command-line interface.

## 📂 Project Structure

The suite is organized into functional modules to ensure a clean and scalable architecture:

```text
ipfs-manager
├── cli
│   └── ipfs-cli.sh            # Management console (MFS, Swarm, CLI)
├── gateway
│   ├── caddy-installer.sh     # Caddy Server setup
│   ├── disable.sh             # Revert Gateway/RPC to factory defaults
│   ├── path+RPC.sh            # Combined SSL Gateway & API setup
│   ├── path.sh                # Path-based Gateway SSL setup
│   └── RPC.sh                 # Remote API & WebUI SSL setup
├── installer
│   └── ipfs-installer.sh      # Binary installation & architecture detection
├── main.sh                    # Main entry point & menu system
├── node
│   └── daemon.sh              # Daemon configuration: systemd or limited processes
├── repo
│   └── init.sh                # Repository initialization and tuning
├── status
│   └── services.sh            # Service monitoring and status overview
└── uninstaller
    ├── uninstaller-caddy.sh   # Caddy removal tool
    └── uninstaller-ipfs.sh    # IPFS/Kubo removal tool
```

## ✨ Key Features

  - **Path Gateway:** Configure a gateway path to serve IPFS content over a secure HTTPS connection. The suite automates the reverse proxy setup via Caddy, ensuring your content is accessible through a standard web browser with  SSL encryption.
  - **Hybrid Connection Management:** Switch between direct local connections, localhost RPC, or remote RPC(**https://webui.ipfs.io**) via custom domains with ease.
  - **Automated SSL/TLS:** Full integration with **Caddy Server** for automatic HTTPS certificates on your Gateway and API endpoints.
  - **Smart Maintenance:** Includes a Garbage Collector (GC) toggle to prevent disk storage from reaching its limit.
  - **Fail-Safe Reversion:** The "Disable" sub-option allows you to reset `.config` and `Caddyfile` network settings to their original state in one click.
  - **Best-Effort Multi-Init Support:** While primarily designed to work with **systemd**, the suite includes logic to detect and support other init systems.

## 🚀 Installation & Usage

### One-Liner Shell Command

Download the repository and automatically run ```main.sh```

```bash
curl -sSL https://github.com/AndyDevla/ipfs-manager-cli/archive/refs/heads/main.tar.gz | tar xz && cd ipfs-manager-cli-main && chmod +x main.sh && ./main.sh
```

### Online Execution (Alpha)

Run an **standalone** version of **ipfs-manager-cli** directly from GitHub without manual cloning:

```bash
bash <(wget -qO- https://raw.githubusercontent.com/AndyDevla/ipfs-manager-cli/refs/heads/main/main.sh)
```
#### or try
```bash
bash <(curl -sSL https://raw.githubusercontent.com/AndyDevla/ipfs-manager-cli/refs/heads/main/main.sh)
```

### Local Setup

Clone the repository for persistent access and development:

```bash
git clone https://github.com/AndyDevla/ipfs-manager-cli.git
cd ipfs-manager-cli
chmod +x main.sh
./main.sh
```

## 🛠 Requirements

### CLI connection and tests

After connection setup, `main.sh` opens the new hierarchy:

```text
IPFS Manager
  1  Local - MFS Explorer
  2  Content Management
       Files / CID, MFS, Pins, IPNS and keys
  3  Node and Network
       Node information, Network / Swarm, local services and status
  4  Repository
  5  System Setup
       Install Kubo, initialize repository, daemon, Gateway/RPC, uninstall
  6  Advanced Tools
       Custom IPFS command
  0  Back to connection setup
```

The explorer is initially highlighted but does not open automatically. It has
one entry point, at the main menu, and returns directly there. Existing
operational submenus retain their actions; there is no parallel classic console.
Running `bash cli/ipfs-cli.sh` independently opens the same management hierarchy
with an Exit entry instead of returning to connection setup. Sourcing that file
loads functions only, without starting menus or querying a node.

After selecting a connection in `main.sh`, a read-only identity check runs
before the main menu opens. Each attempt has a separate 5-second process
deadline (requires `timeout`) and Kubo request timeout; it does not change
`IPFS_COMMAND_TIMEOUT` for normal operations. Direct local checks explicitly
use the daemon endpoint in the selected repository's `api` file, rather than
accepting an offline local identity. A missing API file leaves the connection
unverified; start the daemon or choose Local RPC. Checks for another selected
user use non-interactive sudo and fail safely if authorization is unavailable.

Successful checks show **Connected** in the main menu without another prompt.
Failures offer Retry, Back, Continue without verification, and optional error
details with credentials redacted. Continuing shows **Unverified**. This is an
initial check, not continuous health monitoring; the standalone CLI starts
unverified because it does not run connection setup.

System Setup and Services/Status affect **this local machine**, not the remote
node. With a remote connection, each local action requires an explicit warning
confirmation. Remote API/authentication settings are removed from the local
script's environment, while the selected local user is retained. System menus
remain accessible when the Kubo client is not installed; node operations explain
that the client is required. Installer/uninstaller scripts retain their checks.

Node operations use the installed Kubo client. Connection arguments are
passed separately through `IPFS_USER`, `API` and `AUTH`; `IPFS_CMD` is not parsed
by the console. Without these variables, it uses the current user's local node.
Optionally set `IPFS_COMMAND_TIMEOUT` (for example, `10s`) to limit commands;
by default transfers and monitoring commands have no additional timeout.

Run the client wrapper tests without accessing a real node:

```bash
bash tests/client-test.sh
bash tests/gateway-config-test.sh
bash tests/files-test.sh
bash tests/download-progress-test.sh
bash tests/mfs-ui-test.sh
bash tests/mfs-keys-test.sh
bash tests/selectors-test.sh
bash tests/menu-test.sh
bash tests/inline-confirm-test.sh
bash tests/screen-test.sh
bash tests/results-test.sh
bash tests/theme-test.sh
bash tests/module-ui-test.sh
bash tests/service-control-test.sh
bash tests/daemon-config-test.sh
bash tests/local-install-test.sh
bash tests/local-gateway-test.sh
bash tests/local-uninstall-test.sh
bash tests/dual-pane-ui-test.sh
bash tests/dual-pane-batch-test.sh
bash tests/manager-menus-test.sh
bash tests/content-menu-routing-test.sh
bash tests/node-network-routing-test.sh
bash tests/system-info-test.sh
# Optional terminal integration test (Python 3, no real node access):
python3 tests/mfs-terminal-test.py
python3 tests/menu-terminal-test.py
python3 tests/cli-menus-test.py
python3 tests/main-routing-test.py
python3 tests/connection-probe-test.py
python3 tests/ui-idle-test.py
python3 tests/node-result-test.py
python3 tests/system-info-terminal-test.py
python3 tests/results-terminal-test.py
python3 tests/confirmation-terminal-test.py
python3 tests/system-language-test.py
python3 tests/module-ui-terminal-test.py
python3 tests/services-terminal-test.py
python3 tests/sensitive-menu-terminal-test.py
python3 tests/gateway-inline-terminal-test.py
python3 tests/service-process-test.py
python3 tests/service-adoption-test.py
python3 tests/daemon-terminal-test.py
python3 tests/dual-pane-terminal-test.py
python3 tests/dual-pane-transfer-terminal-test.py
python3 tests/dual-pane-batch-terminal-test.py
python3 tests/dual-pane-state-terminal-test.py
```

The custom-command menu accepts space-separated arguments, not shell syntax or
quoted paths. Use the dedicated file/MFS menus for paths containing spaces.

### Node and Network

This category distinguishes **Node information (connected node)** and
**Network / Swarm (connected node)** from **Local services and status (this
machine)**. The latter opens the shared keyboard-navigable service menu and retains
the extra local-machine warning when a remote connection is selected.

Local Services and Status shows the service manager, Kubo/Caddy states and the
proxy mode detected from the local Caddyfile (configuration, not a connectivity
test). Configurations without a recognised Gateway/RPC upstream display
`Disabled`; unreadable configurations display `Unknown`. This does not test
whether other custom Caddy sites are active.
Options 1–2 toggle Start/Stop, 3–4 restart individual services, and 5–6 stop/start
both and disable/enable startup at boot. Back is selected by default. Use arrows,
Enter, number shortcuts or Escape; `R` refreshes service/proxy information.
Service states are colored: running is green, stopped/unmanaged is yellow and
failures are red; disabled proxy configuration is muted. `NO_COLOR` retains
plain status text.
Status is queried only on entry, refresh and after an action, not periodically.
Stop, Restart and combined actions require confirmation in the same menu footer;
service/proxy status and the selected action stay visible. `No` is selected by
default; use Left/Right and Enter, or Escape to cancel without leaving the menu.
Selecting Yes alone does not execute anything until Enter is pressed. Numeric
or incompatible terminals retain an inline Y/N text prompt, defaulting to No.
Restart never
starts a stopped service or changes its boot configuration. Successful actions
return directly to the refreshed menu without a result screen. Failed actions
retain their command output and errors in the result viewer.

With accessible systemd units, actions use the system service manager. Without
systemd, the limited Linux backend stops/restarts processes with a verified
PID/start time/UID/executable/command-line identity. Caddy remains limited to
processes launched by this manager. Kubo can also recognise a unique externally
started `ipfs daemon` for the selected user, installed executable and repository.
The simple launch form, optionally with `--enable-gc[=true|false]`, is supported;
unrecognised flags, multiple candidates or unreadable identities/environments
are refused. Unverifiable external processes remain `Unmanaged`.
Concurrent limited-mode actions are locked; a stop that cannot be confirmed
never proceeds to a restart or force-kill. Kubo shutdown allows up to 30 seconds
for a graceful exit, signals only the verified PID once and leaves a still-live
process untouched after the timeout. Refresh recognises later exits, including
zombies, without claiming that a live process has stopped. A well-formed Kubo
record whose process incarnation has ended (including PID reuse) is retired
under the action lock before the next action. Invalid/unreadable records still
block control. Menu refresh/discovery does not write metadata; externally
started Kubo is registered only when an action is selected and verified again.
Its repository and GC choice are retained for subsequent starts/restarts.
The private records/logs live in
`~/.ipfs-manager-cli-services` (or `/run/ipfs-manager-cli-services` for root).
Limited starts run Kubo as the selected local IPFS user and Caddy as the current
effective user; successful launch only confirms the process, not readiness.
Combined boot actions remain visible but unavailable without systemd.
OpenRC/runit integration is not provided; systems with unavailable systemd
management do not silently fall back to process control. The dummy-process test
uses a temporary executable and requires `cc`; other service tests use simulations.

The daemon configuration screen uses the same backend. On Linux without
systemd (including Cloud Shell-like environments), it starts a verified local
process instead of calling `systemctl` and does not offer unsupported autostart.
The selected GC setting and repository path are saved privately for subsequent
limited-mode starts/restarts from the service menu. Unverifiable processes are
never adopted or killed. This mode requires Linux `/proc`,
`pgrep`, `flock`, `sha256sum` and standard Unix utilities.

Daemon configuration reports success only after the process/service is running
and a bounded `id` query succeeds against the selected repository's local API.
It requires `timeout`; a remote endpoint in the repository's `api` file is not
queried. Launch/readiness failures retain the actual error or daemon log, do
not claim success and do not assume a repository ownership problem. A readiness
timeout leaves the process alone for inspection. This confirms local API
readiness, not Internet connectivity or availability of content blocks.
Google Cloud Shell itself has not been tested here; checks use a simulated
no-systemd environment and temporary dummy processes, not a live IPFS node.
Processes are not guaranteed to survive Cloud Shell suspension or restart.

| Key | Node Information | Network / Swarm |
| --- | --- | --- |
| 1 | Node identity | Connected peers |
| 2 | IPFS version | Node addresses |
| 3 | Bitswap statistics | Find peer |
| 4 | Connected node system information | Find CID providers |
| 5 | Active node commands | List bootstrap peers |
| 6 | Monitor bandwidth | Connect to peer |
| 7 | — | Disconnect peer |
| 8 | — | Ping peer |
| 0 | Back | Back |

Repository statistics now has a single menu entry under **Repository → 1**.
Bandwidth and Ping keep their original commands and text-based operation;
their options/output indicate Ctrl+C to stop. This reordering does not change
the existing connection forms, command arguments or service actions.

Connected node system information formats the single `diag sys` response into
Node, Platform/Runtime, Storage, Memory, Network and Environment sections.
Disk capacities show human-readable sizes alongside the reported byte counts;
memory fields and filesystem type retain their reported values without guessed
units or type decoding. Additional fields are retained. In the result viewer,
`R` toggles the readable report and original JSON snapshot without querying the
node again; scrolling, Home/End and Q/Escape remain available. Unrecognised
output, missing `jq`, formatting failures and command errors fall back to the
original output, preserving the command's exit status.

### Files and MFS

Content Management separates CID-oriented operations from MFS paths. The
submenus use the following numeric keys (these replace the previous numbering):

| Key | Files / CID | MFS |
| --- | --- | --- |
| 1 | Add local file to IPFS | Browse MFS |
| 2 | Add local directory to IPFS | Create MFS directory |
| 3 | Download CID to Local | Add Local content to MFS |
| 4 | Read CID content | Copy CID into MFS |
| 5 | List CID links | Download MFS entry to Local |
| 6 | CID DAG statistics | MFS path information / CID |
| 7 | Export CID as CAR | Read MFS file |
| 8 | Import CAR | Move MFS entry |
| 9 | — | Delete MFS entry |
| 10 | — | Flush MFS |
| 0 | Back | Back |

**MFS → 3. Add Local content to MFS** opens a File (1) / Directory (2) /
Cancel (0) menu. **MFS → 5. Download MFS entry to Local** uses the local and
MFS pickers to choose the paths. **MFS → 8. Move MFS entry** keeps the entry's
name when you choose its destination folder.

A CAR archive preserves the content blocks and root CID. Export by CID with
**Files / CID → 7. Export CID as CAR** or from **X → Export CAR** on an MFS
entry. To restore the content, select the destination node, choose
**Content Management → Files / CID → 8. Import CAR**, and select the local
`.car` file. Copy the root CID from the result. To make it visible in MFS,
use **Content Management → MFS → 4. Copy CID into MFS**, enter
`/ipfs/<root-cid>`, choose the content type, and select a destination folder
with **S**. Enter the name to use in MFS.

Connection and main menus support arrow keys, Enter, Escape and direct numeric
shortcuts. The main menu initially selects the Local - MFS Explorer, not a
system-changing action. Use `MENU_MODE=numeric` to force text selection;
non-interactive or incompatible terminals use that fallback automatically.
The content/node/files/MFS/pins/network/repository/IPNS menus, gateway
setup and uninstallation also use the shared menu controls.
To select option 10 (MFS Flush) with a numeric shortcut,
type both digits together; arrows and Enter work without a timing requirement.
The main menu opens the dual-pane browser directly (option 1): local
files and MFS by default. Press **W** to switch to **MFS + MFS**. The headings
`MFS LEFT` and `MFS RIGHT` identify the two panes on the same connected node.
Each mode remembers its two paths while the
explorer is open. Switching modes clears marks. Copy and move in MFS / MFS
operate on references in Kubo, and the explorer checks the destination before
removing the source of a move.

Press **X** on an MFS file or directory to open its actions: share a link,
publish to IPNS, copy its CID, inspect it, manage its pin, download, export
CAR, rename, or delete. Publishing lets you choose or create a key. For an
existing key, the explorer shows the current target and checks it again
after confirmation. It stops when it cannot verify the previous target.

Press **G** to set the optional HTTPS sharing gateway for this connection
or use **Set sharing gateway** in the actions menu. The gateway is stored
separately from the RPC address. Sharing offers the HTTPS gateway first
when configured, plus native `ipfs://` and `ipns://` links. Generating a link
does not check retrieval.

**B** creates a folder and **E** renames the selected entry. **I** shows
details, **P** previews up to 8 KiB of UTF-8 text (Python 3 required), and
**Y** copies the CID of an MFS entry or displays it for manual copying.
In numeric mode use `W`, `G`, `X M 2`, `MK L`, `RN M 2`, `I M 2`,
`P L 2` and `Y M 2`.

In Local / MFS, the browser shows local
directories on the left and MFS on the right. The local panel starts in `$HOME`
by default; callers can provide another initial path. Tab changes focus, Enter opens
directories, and a `DIR ..` row in each non-root panel opens its parent;
Backspace does the same and Q/Escape returns. `N`, `T` and `Z` sort the focused
panel by name, type and size; `S` reverses that sort. The initial provider order
is preserved until sorting is requested. `C` copies the selected file or directory
between Local and MFS; `M` moves it after confirmation. `D` deletes the selected
entry from the active panel after a separate confirmation. Folder deletion is
explicitly recursive; Local symlinks are removed as links without following their
targets. MFS deletion removes only the MFS reference; it does not immediately
free space or run garbage collection. In the interactive dual-pane browser,
Space toggles a mark on the current entry, `A` marks all visible entries, `U`
clears all marks in the active panel, and `V` inverts the visible marks.
Marked names display `[*]`; the panel heading counts all marked entries and
those hidden by the current filter. Marks are independent in each panel,
survive search changes and sorting, and clear when changing folders.
Parent rows and unsupported entry types cannot be marked.

With marks, `C`, `M` and `D` operate on the marked batch, including hidden marks;
without marks they retain their single-entry behavior. Copy batches start
without an initial confirmation. Move/delete batches keep a brief confirmation
with entry/folder/link counts and hidden entries; `V` optionally opens a
scrollable name review, then `Y` confirms (anything else cancels). Batch deletion
explicitly authorizes recursive removal of folders. Links may be marked for
deletion, but copy/move requires excluding links or cancelling the batch.
Existing destinations offer skip, skip all remaining conflicts, or cancel the
remainder; replacing/merging is never offered. Errors do not stop the rest of
the batch. Fully successful batches show only a summary in the footer until
the next keypress, with no extra results screen. If errors, skips or unprocessed entries remain, a detailed
results screen lists completed, failed, skipped and unprocessed names;
only successes are unmarked, while pending marks remain if the entry exists.
During a batch, Q/Escape finishes the current entry and stops before the next;
completed operations are not rolled back. The numeric fallback retains its
single-entry actions.

Existing destination names are never overwritten,
and symlinks and parent rows cannot be transferred. A transfer
attempt refreshes both panels; if a refresh fails, each keeps its last valid
listing. In the interactive dual-pane view, single-file transfers show a
percentage in the shortcut footer and keep the completed 100% visible until the
next keypress. Single-file MFS downloads measure both `content` and Kubo's numeric
temporary payloads, displaying received bytes and a percentage when the total
is known. Logs are excluded and overlapping temporary/final files are not
double-counted. After 30 seconds without byte growth, `No advance: Ns` shows
the elapsed time; growth clears that notice. It neither diagnoses missing
blocks nor cancels the download. Progress stays below 100% until the entry is
successfully saved to its destination. Directory transfers show an indeterminate
copy state rather than estimating a total with extra recursive queries.
`F` filters the active panel's current folder by a partial, case-insensitive
name match; it does not search subfolders or make extra MFS queries. Enter an
empty query to clear it, or press Escape while the filter is active. The
non-interactive browser accepts `F L <text>` or `F M <text>`; omit the text to
clear that panel's filter.
Both dual-pane layouts show a contextual status below the shortcuts for the
active panel: entry position (excluding `..`), marked/hidden counts, and the
current filter with its match count. Short marking/action hints appear when
space permits. The horizontal layout uses one status line; the stacked layout
can use a second spare row without reducing either listing. Progress, errors
and operation results temporarily replace the normal status. All status data
comes from the loaded listings, without extra Local scans or MFS queries.
Local symlinks are shown but not followed. After visiting an MFS directory with
at least 1,000 entries, an advisory remains on screen until Enter is pressed; the
threshold is only a guide, not an indication that Kubo will necessarily remain
slow. If it does, restarting from Service & Status Manager briefly disconnects
the node. Narrow terminals use a stacked two-panel layout; the existing MFS
browser remains unchanged.
Menus use a centered blue title, cyan context, full-row highlighting and a
separate return/cancel entry. Sensitive actions have a red `[!]` marker, also
visible without color (`NO_COLOR=1`). Long menus scroll to keep the selection
visible in smaller terminals.
Menus and browser panels only update changed screen lines. Idle keyboard
timeouts do not redraw the terminal; resizing or returning from an action
restores the complete panel when necessary.
Interactive menu selection uses the terminal's alternate screen and restores
the normal screen when selecting or cancelling. Forms and command output
remain on the normal screen. In the connection and IPNS publishing forms,
Enter accepts the field and Esc cancels. Password input is hidden.

In **Advanced Tools → 1. Custom IPFS command**, enter a Kubo subcommand and
space-separated arguments, such as `id` or `files stat /`. Enter runs the
command. Esc or `0` returns to **Advanced Tools**.
Finite queries use a persistent, file-backed result viewer: Q/Escape returns,
arrows/Page Up/Page Down scroll, and Home/End jump to either end. This covers
node identity/version/statistics/diagnostics, CID links and DAG statistics,
MFS path information (including browser I), pin lists/verification, network
lookups/lists, repository queries, IPNS operations, and short custom commands
such as `id` and `files stat /`. Each command runs once. Resizing rewraps its
snapshot and idle periods do not redraw. Private
temporary files are removed on exit. Without a compatible terminal, output is
printed normally. Bandwidth monitoring, installer and service progress, and
stream-oriented custom commands use live output on the normal screen.

The main interface, console and shared browsers are English-only.
Pin removal and key deletion collect their case-sensitive CID/key name in the
existing menu footer, then show the exact target (escaped for safe display)
and consequences before confirmation. No/Yes defaults to No; choose with
Left/Right and press Enter, or cancel with Escape. Empty input cancels safely.
Long targets/warnings wrap inside the menu; when they cannot all fit,
PgUp/PgDn scroll the details without losing the selected action.

Gateway/RPC forms (including restore, Caddy installation and explicit whole-Caddyfile
replacement authorisation) retain their existing summaries/warnings and use an
inline No/Yes selector below them. Repository garbage collection and sensitive
MFS actions use the same Left/Right, Enter and Escape controls.
Numeric/non-interactive terminals retain text fields and inline Y/N prompts:
only Y or y is affirmative, and empty input means No. Result output, errors,
commands, rollback and permissions remain unchanged. Explorers, batches and
other installer confirmations are not part of this migration.
Installation, repository and daemon scripts also use English messages.
Destructive uninstallers retain stronger final confirmation:
type `YES` exactly; a single Y is not sufficient. Optional repository/service
removal uses Y/N. Commands, config keys, node data and output from external
system utilities are not translated. Spanish source comments may remain.

`lib/theme.sh` defines the shared palette: blue titles, cyan navigation,
green success, yellow warnings, red errors/destructive actions and gray help.
Text badges keep meaning without color. Menu sensitivity is explicit metadata
(a `!` before the internal option key), independent of label language; the
dispatch key is returned without that prefix. `NO_COLOR=1` disables colors
while preserving reverse-video selection.

### Stream-oriented system modules

The Kubo installer, repository setup, daemon setup, Gateway/RPC and Caddy
scripts, and uninstallers use shared titles, responsive section separators and
aligned status badges. They print progress and external command output live,
keeping the terminal scrollback and any existing log files available. Colors
are disabled for non-terminal output and with `NO_COLOR=1`.

The MFS browser uses a single keyboard-driven Bash panel in ANSI-compatible
terminals, without dialog. Use arrows (or J/K) to select, Enter to open folders,
Backspace to go up, I for information, C to copy, M to move, R to rename, D to
delete with confirmation, G to download, L to refresh and Q/Escape to leave.
Page Up/Down and Home/End navigate long lists. Actions apply to the highlighted
entry, including directories; deleting does not require entering its path.
Copy/move open the same panel to select an MFS destination folder: Enter opens
folders, S selects the current folder and Q/Escape cancels. The original name
is retained and the operation requires confirmation. Existing names, the root,
identical paths and directory destinations inside the source are rejected.
Rename asks only for a new name. Multi-selection is not yet implemented.

The single-panel file picker selects local and MFS paths for add, import,
download and export actions. Use the arrows to select an entry, Enter to open
a folder or select a file, Backspace to go to the parent, S to choose the
current folder, P to enter an absolute path, and Esc to cancel.

Without a compatible terminal, the numeric browser is used automatically.
Set `MFS_BROWSER_MODE=numeric` to select it manually. In that mode, use `L/M N`
to browse entry N, or `C/M L/M N` to copy/move entry N between panels; moves
require confirmation. Directory sizes require the information action; the
listing does not calculate cumulative sizes.

Downloads require a new output path and are staged before moving to their final
destination. CAR exports ask before replacing a file, and replace it only after
the export succeeds. Both operations clean up temporary output on failure.

### Local installation and administration

**System Setup → Install IPFS (Kubo)** offers the latest stable release, up to
15 recent stable releases, an exact stable version tag, and
**Reinstall current version** when a stable build is installed. You can use
the arrow keys or enter the numbered choices. Manager shows the selected
version and installation path before downloading. It checks whether the
release has a Linux archive for your architecture. Manager verifies the
archive's SHA-512 and the installed executable, and restores the previous
binary if the replacement fails. Native Kubo packages are managed by their
distribution's package manager. [Official Kubo binaries](https://docs.ipfs.tech/install/command-line/#install-official-binary-distributions)

For upgrades, stop the daemon before running the installer. An existing
repository permits reinstalling the current release or selecting a newer one
with a compatible repository format. When the format needs to be upgraded,
back up your repository and review the release notes before deciding when to
run the migration and start the service. [Kubo repository migrations](https://docs.ipfs.tech/reference/kubo/cli/#ipfs-repo-migrate)

**Initialize local repository** uses the detected service account and repo
path, or the selected local user's default repo when no unit is installed.
For a unit whose environment file defines the repo, pass its actual
`IPFS_PATH` when starting Manager. **Set up local node (daemon)** creates a
systemd unit for an initialized repo or uses the existing unit and its daemon
arguments. **Local services and status** uses the discovered Kubo and Caddy
units. The complete local setup uses systemd. The existing limited process
controls remain available for Kubo on hosts without systemd.

**Gateway and RPC → Install Caddy Server** offers a Caddy package from the
enabled repositories as the default when available. The official Linux binary
is available as an alternative. Manager checks the release asset's SHA-256
digest, installs its own systemd unit and exposes the executable as `caddy`
on the command line. The installers use Bash, standard Linux utilities such as
`flock` and `pgrep`, `curl`, `jq`, the platform package tools, and `sudo` for
system changes. [Caddy packages by distribution](https://caddyserver.com/docs/install)

The official unit runs `/usr/local/bin/ipfs-manager-caddy` with the standard
executable label under SELinux. The `caddy` command points to that executable.
[Caddy's systemd and SELinux documentation](https://caddyserver.com/docs/running#selinux-considerations)

With SELinux enforcing on Fedora, Manager makes `semanage` available before
installing the Caddy RPM so its package scripts can register the admin listener.
For a confined Caddy, Manager configures HTTP/1.1 and HTTP/2 over TCP. Gateway
setup adds the TCP 4002 label when needed and removes a Manager-added label on
rollback or when switching off the Gateway.
[Fedora Caddy package](https://packages.fedoraproject.org/pkgs/caddy/caddy/)

Gateway/RPC setup uses the Caddyfile from the active service definition and
the Kubo repo from its unit. RPC requires a loopback TCP API address. Manager
asks before replacing an existing unmanaged Caddyfile, validates the candidate
configuration, and restores the saved files and prior running states if
activation fails. **Disable PATH and RPC** restores the previous Caddyfile and
the Kubo fields changed by setup, preserving other repo settings. For native
Caddy units that start with `--resume`, Manager saves the previous autosave
configuration and restores it when disabling the proxy.

**Uninstall components** shows the installation source, executable and unit.
Manager removes its own official binaries or uses the package manager for a
Caddy package it installed. Standard removal preserves the repository,
configuration and certificates. The purge choice lists the data to delete and
requires typing `YES`.

The automated fixtures cover the four package backends, Kubo version selection,
reinstalls, architecture availability, existing packages and active daemons.
They also exercise invalid checksums, binary rollback and Gateway/RPC
configuration rollback using simulated services.

#### Distribution verification

The full systemd smoke test uses a disposable x86-64 VM. It installs and
reinstalls Kubo, initializes a repository, starts the daemon, checks Gateway
and authenticated RPC over HTTPS on a local test hostname, restores the
prior configuration, and removes both components while preserving the
repository, Caddyfile and certificates.

| Distribution | Package backend | Virtual machine verification |
| --- | --- | --- |
| Debian 13 | APT | Full smoke test with packaged Caddy. |
| Ubuntu 24.04.5 LTS | APT | Full smoke test with packaged Caddy. |
| Fedora Cloud 45 | DNF | Full smoke test with packaged Caddy and SELinux in `Enforcing` mode. Fedora Workstation and Server use the same package backend. |
| Arch Linux | pacman | Full smoke test with packaged Caddy. |
| openSUSE Leap 16.1 | Zypper | Full smoke test with official Caddy 2.11.9 and SELinux enforcing. A test unit using `--resume` verified autosave recovery. The Caddy 2.10.0 RPM panicked while validating its Caddyfile. |
| openSUSE Tumbleweed | Zypper | Full smoke test with official Caddy 2.11.9 and SELinux enforcing. SELinux blocked the packaged Caddy 2.11.4 admin listener on TCP 2019. |

## 📋 Suggested Workflow
1. Choose a direct local connection (**1**), Local RPC (**2**), or Remote RPC (**3**).
2. In **System Setup**, use **Install IPFS (Kubo)** and **Initialize local repository** to set up a local node.
3. Open **Set up local node (daemon)** to configure the daemon. Use **Gateway and RPC** to configure Caddy when needed.
4. Open **Local - MFS Explorer** to manage files or **Node and Network** to inspect the node and its peers.

## ⚖️ License

This project is licensed under the **GNU General Public License v3.0**. You are free to copy, modify, and distribute this software as long as the same license is maintained.

-----

Developed by [AndyDevla](https://github.com/AndyDevla) 🚀
