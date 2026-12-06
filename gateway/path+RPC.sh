#!/bin/bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/local-gateway.sh"

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then gateway_main "combined"; fi
