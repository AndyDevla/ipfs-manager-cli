# Durable decisions

Baseline recorded on 2026-12-05 from confirmed project decisions and the implementation.

## Distinguish node actions from local setup

Node actions use `ipfs_run` and the selected connection. System Setup and service management act on the local machine. A remote connection requires the local-action warning and removal of remote RPC arguments from the system module's environment. This preserves the ability to install Kubo and set up a fresh machine from Manager. [Menu routing](../../../../lib/manager-menus.sh) · [Client wrapper](../../../../lib/client.sh)

## Keep the installer configurable and recoverable

Offer stable release selection and reinstall while checking architecture, package ownership, active daemons, and compatibility with the existing repository. Keep distro-owned Kubo binaries under their package manager. Verify official Kubo assets with SHA-512 and restore the previous executable on replacement failure. Leave daemon startup and repository migration under the user's control. [Kubo installer](../../../../installer/ipfs-installer.sh) · [Installer fixtures](../../../../tests/local-install-test.sh)

## Make Gateway/RPC changes reversible

Prefer packaged Caddy when it is available and provide the official SHA-256-verified binary as an alternative. Detect the actual unit, repository, and Caddy configuration paths. Validate the candidate before applying it and restore saved files and service states on activation failure. Preserve native Caddy autosave state for units using `--resume`. Keep standard removal separate from purge, which requires typing `YES`. [Gateway transaction](../../../../lib/local-gateway.sh) · [Removal helpers](../../../../lib/local-uninstall.sh)

## Keep terminal behavior aligned

Share the menu, result, picker, numeric fallback, and explorer conventions with [IPFS HTTP CLI](https://github.com/AndyDevla/ipfs-http-cli). Preserve independent pane paths, confirmation defaults, verified copies before removing MFS sources, and the two explorer modes. Manager's explorer uses the Kubo client backend. See [architecture](../../Brain/architecture.md).
