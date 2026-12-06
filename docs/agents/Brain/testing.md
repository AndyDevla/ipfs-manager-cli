# IPFS Manager CLI testing

Run fixtures from the project root with Bash, `jq`, Python 3 for terminal tests, and standard Linux utilities. The fixtures substitute test commands, configuration, and services. Use a disposable Linux VM for real package installs and changes to services or repositories.

## Select checks for the change

| Change | Start with |
| --- | --- |
| Connection arguments or initial verification | [Client](../../../tests/client-test.sh), [connection probe](../../../tests/connection-probe-test.py), and [main routing](../../../tests/main-routing-test.py). |
| Installation, package detection, or removal | [Local installer](../../../tests/local-install-test.sh) and [local uninstaller](../../../tests/local-uninstall-test.sh). |
| Gateway, daemon, or service handling | [Gateway transaction](../../../tests/local-gateway-test.sh), [daemon configuration](../../../tests/daemon-config-test.sh), and [service control](../../../tests/service-control-test.sh). |
| Explorer, marks, or file operations | [Dual-pane UI](../../../tests/dual-pane-ui-test.sh), [dual-pane terminal](../../../tests/dual-pane-terminal-test.py), [transfer terminal](../../../tests/dual-pane-transfer-terminal-test.py), and [batch actions](../../../tests/dual-pane-batch-test.sh). |

```bash
bash tests/client-test.sh
bash tests/local-install-test.sh
bash tests/local-gateway-test.sh
bash tests/local-uninstall-test.sh
env -u NO_COLOR python3 tests/dual-pane-terminal-test.py
```

The dual-pane terminal fixture asserts ANSI selection colors. Run it with `NO_COLOR` unset as shown above.

## Full fixture suite

```bash
(
  set -e
  for test_file in tests/*-test.sh; do
    bash "$test_file"
  done
  for test_file in tests/*-test.py; do
    env -u NO_COLOR python3 "$test_file"
  done
)
```

## Local system smoke test

Use a disposable systemd VM with the target distribution. Install and reinstall Kubo, initialize the repository, start the daemon, and verify the Gateway and authenticated RPC over HTTPS on a test hostname. Exercise configuration restoration and then standard removal. Verify the repository, Caddyfile, and certificates are preserved. Record the package backend, architecture, versions, and SELinux state when relevant.

See the [distribution matrix](../../../README.md#distribution-verification) and [verification history](../Memory/long-term/verification.md) for the environments already exercised.
