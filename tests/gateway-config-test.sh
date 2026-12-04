#!/bin/bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
command -v jq >/dev/null
fixture='{
  "API": {
    "Custom": "preserve",
    "HTTPHeaders": {"X-Custom": ["preserve"]},
    "Authorizations": {
      "other": {"AuthSecret": "other-secret", "AllowedPaths": ["/api/v0/id"]},
      "api": {"Custom": "preserve"}
    }
  },
  "Addresses": {
    "API": "/ip4/127.0.0.1/tcp/5001",
    "Swarm": [
      "/ip4/0.0.0.0/tcp/4001",
      "/ip4/0.0.0.0/udp/4001/quic-v1",
      "/ip6/::/udp/4001/quic-v1/webtransport",
      "/ip4/127.0.0.1/tcp/9999"
    ]
  },
  "Custom": {"keep": true}
}'
transform() {
  jq --arg mode "$1" --arg domain https://rpc.example.org \
    --arg user admin --arg pass 'password with spaces' -f "$BASE_DIR/lib/gateway-config.jq"
}
for mode in gateway rpc combined; do
  result=$(transform "$mode" <<< "$fixture")
  twice=$(transform "$mode" <<< "$result")
  [[ "$result" == "$twice" ]]
  jq -e --argjson original "$fixture" '
    .Custom == $original.Custom and
    .API.Custom == $original.API.Custom and
    .API.HTTPHeaders["X-Custom"] == $original.API.HTTPHeaders["X-Custom"] and
    .API.Authorizations.other == $original.API.Authorizations.other and
    .API.Authorizations.api.Custom == "preserve" and
    .Addresses.API == $original.Addresses.API and
    .Addresses.Swarm[0:4] == $original.Addresses.Swarm and
    .Addresses.Gateway == "/ip4/127.0.0.1/tcp/8080"
  ' <<< "$result" >/dev/null
  if [[ "$mode" == gateway ]]; then
    jq -e --argjson original "$fixture" '.API == $original.API' <<< "$result" >/dev/null
  else
    jq -e '.API.Authorizations.api.AuthSecret == "basic:admin:password with spaces"' <<< "$result" >/dev/null
  fi
  if [[ "$mode" == rpc ]]; then
    jq -e --argjson original "$fixture" '.Addresses.Swarm == $original.Addresses.Swarm' <<< "$result" >/dev/null
  else
    jq -e '[.Addresses.Swarm[] | select(. == "/ip4/0.0.0.0/tcp/8081/ws")] | length == 1' <<< "$result" >/dev/null
  fi
done
transform gateway <<< '{}' | jq -e '.Addresses.Swarm | length == 1' >/dev/null
echo "OK: transportes, API, autorizaciones ajenas e idempotencia preservados."
