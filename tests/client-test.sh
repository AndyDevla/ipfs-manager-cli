#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$BASE_DIR/lib/client.sh"

# Dobles de prueba: nunca contactar ni modificar un nodo real.
captured=()
mock_status=0
ipfs() { captured=("$@"); return "$mock_status"; }
sudo() { captured=("sudo" "$@"); return "$mock_status"; }
IPFS_USER="$(id -un)"
API=""
AUTH=""
IPFS_COMMAND_TIMEOUT=""
ipfs_run files stat "/carpeta con espacios/archivo"
[[ ${#captured[@]} == 3 && ${captured[2]} == "/carpeta con espacios/archivo" ]]

API="/dns/example.org/tcp/443/https"
AUTH='basic:user:clave con espacios *'
IPFS_COMMAND_TIMEOUT=10s
ipfs_run key ls -l
[[ ${#captured[@]} == 9 ]]
[[ ${captured[0]} == --api && ${captured[1]} == "$API" ]]
[[ ${captured[2]} == --api-auth && ${captured[3]} == "$AUTH" ]]
[[ ${captured[4]} == --timeout && ${captured[5]} == 10s ]]

IPFS_USER="usuario-prueba"
ipfs_run version
[[ ${captured[0]} == sudo && ${captured[2]} == "$IPFS_USER" && ${captured[3]} == ipfs ]]

mock_status=7
status=0
message=$(ipfs_run version 2>&1) || status=$?
[[ "$status" == 7 && "$message" == *"exit code 7"* && "$message" != *"$AUTH"* ]]
echo "OK: argumentos, autenticación, timeout, usuario y propagación de errores."
