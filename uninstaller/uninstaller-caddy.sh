#!/bin/bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/local-uninstall.sh"
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then uninstall_main caddy; fi
