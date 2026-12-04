"""main.sh connection -> new hierarchy, using fake clients only."""
import getpass
import json
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="main-routing-", dir="/tmp/opencode") as work:
    work = Path(work)
    log = work / "ipfs.jsonl"
    sudo_log = work / "sudo.log"
    binary = work / "ipfs"
    binary.write_text('''#!/usr/bin/env python3
import json, os, sys
with open(os.environ["MOCK_LOG"], "a") as log:
    log.write(json.dumps(sys.argv[1:]) + "\\n")
if sys.argv[1:] == ["--version"]:
    print("ipfs version 0.0.0-test")
elif "--format=<id>" in sys.argv:
    print("TestPeerIdentity123")
elif sys.argv[-1:] == ["id"]:
    print("FAKE-NODE-IDENTITY")
else:
    sys.exit(99)
''')
    binary.chmod(0o700)
    sudo = work / "sudo"
    sudo.write_text('#!/bin/bash\nprintf "%s\\n" "$*" >> "$SUDO_LOG"\nexit 97\n')
    sudo.chmod(0o700)
    repo = work / "repo"
    repo.mkdir()
    (repo / "api").write_text("/ip4/127.0.0.1/tcp/5999\n")
    env = dict(os.environ, PATH=str(work) + ":" + os.environ["PATH"],
               MOCK_LOG=str(log), SUDO_LOG=str(sudo_log), MENU_MODE="numeric",
               MFS_BROWSER_MODE="numeric", TERM="dumb", IPFS_USER=getpass.getuser(),
               API="", AUTH="", TEMP_AUTH="", TEMP_DOMAIN="", IPFS_PATH=str(repo))

    def run(inputs):
        log.write_text("")
        result = subprocess.run(["/bin/bash", str(root / "main.sh")],
                                input=inputs, text=True, capture_output=True,
                                env=env, timeout=15)
        assert result.returncode == 0, result
        assert not sudo_log.exists(), "Unexpected system operation"
        return result.stdout, [json.loads(line) for line in log.read_text().splitlines()]

    # Loading functions must not open the old console before connection setup.
    output, calls = run("1\n2\n1\n0\n0\n0\n0\n")
    assert output.index("Connection Setup") < output.index("IPFS Manager")
    assert "Content Management" in output and "Files / CID" in output
    assert "Management Console" not in output and "Dual-pane browser (read-only)" not in output
    assert output.count("Connection Setup") == 2
    checks = [call for call in calls if call != ["--version"]]
    assert checks == [["--api", "/ip4/127.0.0.1/tcp/5999", "--timeout", "5s",
                       "id", "--format=<id>"]], checks
    assert "Connected | Node:" in output

    # Connection parameters survive navigation and arrive as separate arguments.
    credentials = "3\nrpc.example.test\nfake-user\nfake pass\\word\n"
    output, calls = run(credentials + "3\n1\n1\n0\n0\n0\n0\n")
    assert "FAKE-NODE-IDENTITY" in output
    checks = [call for call in calls if "--format=<id>" in call]
    assert checks == [["--api", "/dns/rpc.example.test/tcp/443/https",
                       "--api-auth", "basic:fake-user:fake pass\\word",
                       "--timeout", "5s", "id", "--format=<id>"]], checks
    queries = [call for call in calls if call != ["--version"] and "--format=<id>" not in call]
    assert queries == [["--api", "/dns/rpc.example.test/tcp/443/https",
                        "--api-auth", "basic:fake-user:fake pass\\word", "id"]], queries

    # Merely visiting setup, or declining a local action in remote mode, does
    # not run any installer, service control command or node mutation.
    output, calls = run(credentials + "5\n1\n\n4\n0\n5\n0\n0\n0\n0\n")
    assert "THIS LOCAL MACHINE" in output and "not the connected remote node" in output
    assert "Gateway and RPC Setup" in output and "Uninstall" in output
    assert all(call == ["--version"] or "--format=<id>" in call for call in calls), calls
print("OK: main connection routing, credentials, return paths and remote local-action cancellation; no real operations.")
