# IPFS Manager CLI architecture

## Connection setup and node operations

[`main.sh`](../../../main.sh) offers direct local, Local RPC, and Remote RPC connections. It selects the local user, supplies `IPFS_USER`, `API`, and `AUTH` separately, and runs a read-only identity check through [`lib/connection-probe.sh`](../../../lib/connection-probe.sh). The direct local check uses the selected repository's daemon endpoint. The connection state is shown in the management menu.

[`cli/ipfs-cli.sh`](../../../cli/ipfs-cli.sh) loads the content and node actions and can also open the management menu directly. [`lib/manager-menus.sh`](../../../lib/manager-menus.sh) routes the explorer and categorized menus. [`lib/client.sh`](../../../lib/client.sh) builds argument arrays for `ipfs_run` using the locally installed `ipfs` binary, including when the selected node is remote. The optional `IPFS_COMMAND_TIMEOUT` applies to ordinary node operations.

System Setup and Local services and status operate on the machine running Manager. With a remote connection selected, the menu confirms that scope and clears remote RPC settings from the local module's environment. Setup is accessible before Kubo is installed. [Connection and setup guide](../../../README.md#cli-connection-and-tests)

## Installation and service modules

| Module | Responsibility |
| --- | --- |
| [Kubo installer](../../../installer/ipfs-installer.sh) | Selects the latest stable release, a recent stable release, an exact stable tag, or the current stable version for reinstall. Checks architecture, package ownership, daemon state, and repository compatibility. |
| [Local platform](../../../lib/local-platform.sh) and [local installer helpers](../../../lib/local-install.sh) | Detect APT, DNF, pacman, or Zypper. Resolve package ownership, match release assets, verify digests, and record and replace binaries with recovery on a failed check. |
| [Repository initialization](../../../repo/init.sh) and [daemon setup](../../../node/daemon.sh) | Initialize the selected repository and create or adopt the service using its user, repository path, and daemon arguments. |
| [Service control](../../../lib/service-control.sh) and [services and status](../../../status/services.sh) | Discover units, users, executable paths, repository paths, and Caddy configuration. Present state and handle service actions. |
| [Caddy installer](../../../gateway/caddy-installer.sh) | Offers a distribution package by default when available, or a verified official Linux binary with a Manager-owned systemd unit. |
| [Gateway](../../../gateway/path.sh), [RPC](../../../gateway/RPC.sh), [combined setup](<../../../gateway/path+RPC.sh>), and [disable](../../../gateway/disable.sh) | Invoke [the Gateway transaction](../../../lib/local-gateway.sh). It renders and validates candidate configuration, activates it, and restores prior files and service states on failure. The transaction uses [the Kubo config transform](../../../lib/gateway-config.jq) and [the Caddy replacement guard](../../../lib/caddy-guard.sh). |
| [Kubo removal](../../../uninstaller/uninstaller-ipfs.sh) and [Caddy removal](../../../uninstaller/uninstaller-caddy.sh) | Use [local uninstall helpers](../../../lib/local-uninstall.sh) to identify components and run standard removal or explicit purge. |

The official Kubo installer verifies SHA-512 and checks the replacement executable. The user chooses when to start the daemon and migrate a repository. Caddy's official assets are verified with SHA-256. Gateway/RPC uses the discovered Caddyfile and a loopback TCP Kubo API for RPC. Standard removal preserves the repository, configuration, and certificates. Purge requires typing `YES`.

Node commands require Bash, Kubo, and standard utilities. Local setup also uses tools such as `curl`, `jq`, `flock`, `pgrep`, the distribution package manager, and `sudo` for system changes. The full local service lifecycle uses systemd. Kubo has limited process controls on hosts without systemd. Python 3 is used by terminal tests and text preview. [Local installation and administration](../../../README.md#local-installation-and-administration)

## Explorer and terminal modules

| Module | Responsibility |
| --- | --- |
| [Dual-pane UI](../../../lib/dual-pane-ui.sh) and [batch actions](../../../lib/dual-pane-batch.sh) | Render the explorer, switch providers, track selection and paths, and apply marked actions. |
| [MFS operations](../../../lib/explorer-mfs.sh) and [MFS UI](../../../lib/mfs-ui.sh) | Validate MFS targets, implement MFS copy, move, creation and rename, and support the single-panel MFS workflow. |
| [Explorer actions](../../../lib/explorer-actions.sh), [details](../../../lib/explorer-details.sh), and [gateway](../../../lib/explorer-gateway.sh) | Provide per-entry sharing, IPNS, pins, CID copying, inspection, download, and CAR actions. |
| [File transfers](../../../lib/files.sh) and [selectors](../../../lib/selectors.sh) | Stage and finalize downloads and CAR exports, and adapt local or MFS paths to selection and transfer commands. |
| [System information](../../../lib/system-info.sh) and [formatter](../../../lib/system-info.jq) | Display diagnostics for the selected node. |
| [Menu](../../../lib/menu.sh), [keys](../../../lib/keys.sh), [screen](../../../lib/screen.sh), and [theme](../../../lib/theme.sh) | Route menu selection, decode keys, render frames, and define colors. |
| [Picker](../../../lib/picker.sh), [forms](../../../lib/forms.sh), [confirm](../../../lib/confirm.sh), [results](../../../lib/results.sh), and [module UI](../../../lib/module-ui.sh) | Reuse path selection, input, confirmation, result viewing, and stream-oriented setup output. |

- Key-driven views use arrows, Enter, numeric or letter shortcuts, and Escape. `MENU_MODE=numeric` and `MFS_BROWSER_MODE=numeric` select line input where applicable. `NO_COLOR=1` keeps reverse-video selection.
- **Local + MFS** combines a local directory with the connected node's MFS. **MFS + MFS** uses that node for both panes. `W` switches modes, retains both modes' paths, and clears marks when switching.
- Copy uses the active panel as source and the open directory in the other panel as destination. Reject collisions and verify a move's copy before removing its source. Sensitive confirmation prompts default to **No** and Escape cancels.
- Keep UI behavior aligned with [IPFS HTTP CLI](https://github.com/AndyDevla/ipfs-http-cli) while routing Manager node actions through `ipfs_run`.

See [Kubo configuration notes](../../kubo/config.md) for reference material.
