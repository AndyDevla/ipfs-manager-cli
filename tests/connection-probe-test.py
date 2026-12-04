"""Connection success/recovery/deadline tests; fake IPFS and sudo only."""
import base64
import getpass
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
import urllib.parse

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="connection-probe-", dir="/tmp/opencode") as work:
    work = Path(work)
    log = work / "calls"
    attempts = work / "attempts"
    repo = work / "repo"
    repo.mkdir()
    (repo / "api").write_text("/ip4/127.0.0.1/tcp/5999\n")
    binary = work / "ipfs"
    binary.write_text('''#!/usr/bin/env python3
import base64, json, os, pathlib, sys, time, urllib.parse
args = sys.argv[1:]
with open(os.environ["MOCK_LOG"], "a") as log:
    log.write(json.dumps(args) + "\\n")
if args == ["--version"]:
    print("ipfs version test")
    sys.exit(0)
if "--format=<id>" not in args:
    print("Regular identity")
    sys.exit(0)
counter = pathlib.Path(os.environ["ATTEMPTS"])
n = int(counter.read_text()) + 1 if counter.exists() else 1
counter.write_text(str(n))
mode = os.environ["MOCK_MODE"]
if mode == "sleep":
    time.sleep(30)
if mode == "fail" or (mode == "retry" and n == 1):
    auth = os.environ.get("AUTH", "")
    bare = auth.removeprefix("basic:")
    print("Error: refused " + auth + " " + bare + " " +
          base64.b64encode(bare.encode()).decode() + " " +
          urllib.parse.quote(bare, safe=""), file=sys.stderr)
    sys.exit(9)
print("not an identity" if mode == "invalid" else "TestPeerIdentity123")
''')
    binary.chmod(0o700)
    sudo = work / "sudo"
    sudo_log = work / "sudo.log"
    sudo.write_text('''#!/bin/bash
printf '%s\\n' "$*" >> "$SUDO_LOG"
if [[ "${MOCK_SUDO:-}" == allow && "$1" == -n && "$2" == -u ]]; then
  shift 3
  exec "$@"
fi
echo 'Mock sudo authorization unavailable' >&2
exit 97
''')
    sudo.chmod(0o700)
    env = dict(os.environ, PATH=str(work) + ":" + os.environ["PATH"],
               MOCK_LOG=str(log), ATTEMPTS=str(attempts), IPFS_PATH=str(repo),
               IPFS_USER=getpass.getuser(), MENU_MODE="numeric", TERM="dumb",
               TMPDIR=str(work), IPFS_COMMAND_TIMEOUT="77s", API="", AUTH="",
               TEMP_AUTH="", TEMP_DOMAIN="", SUDO_LOG=str(sudo_log))
    remote = "3\nrpc.example.test\nprobe-user\np a:ss\\[x]\n"

    def run(mode, inputs):
        log.write_text("")
        attempts.unlink(missing_ok=True)
        result = subprocess.run(["/bin/bash", str(root / "main.sh")],
                                input=inputs, text=True, capture_output=True,
                                env=dict(env, MOCK_MODE=mode), timeout=12)
        assert result.returncode == 0, result
        assert not sudo_log.exists(), "Unexpected privilege request"
        assert not list(work.glob("ipfs-connection.*")), "Probe files leaked"
        return result, [json.loads(line) for line in log.read_text().splitlines()]

    for selection in ("1\n", "2\nprobe-user\nprobe-password\n", remote):
        result, calls = run("success", selection + "0\n0\n")
        checks = [call for call in calls if "--format=<id>" in call]
        assert len(checks) == 1, calls
        assert checks[0][-4:] == ["--timeout", "5s", "id", "--format=<id>"]
        assert "Connected | Node:" in result.stdout
        assert "Connection Check Failed" not in result.stdout

    result, calls = run("retry", remote + "1\n0\n0\n")
    assert len([call for call in calls if "--format=<id>" in call]) == 2
    assert "Connected | Node:" in result.stdout
    result, calls = run("fail", remote + "0\n0\n")
    assert result.stdout.count("Connection Setup") == 2
    assert "Local - MFS Explorer" not in result.stdout
    result, calls = run("fail", remote + "3\n2\n0\n0\n")
    assert "Connection check failed (exit code 9)." in result.stdout and "[REDACTED]" in result.stdout
    assert "Unverified | Node:" in result.stdout
    for secret in ("basic:probe-user:p a:ss\\[x]", "probe-user", "p a:ss\\[x]",
                   base64.b64encode(b"probe-user:p a:ss\\[x]").decode(),
                   urllib.parse.quote("probe-user:p a:ss\\[x]", safe="")):
        assert secret not in result.stdout + result.stderr, secret
    result, calls = run("invalid", remote + "2\n0\n0\n")
    assert "Unverified | Node:" in result.stdout

    # The fixed probe timeout must not change the user's normal command limit.
    result, calls = run("success", remote + "3\n1\n1\n0\n0\n0\n0\n")
    normal = [call for call in calls if call != ["--version"] and "--format=<id>" not in call]
    assert len(normal) == 1 and normal[0][-3:] == ["--timeout", "77s", "id"], normal

    # Direct local must not accept an offline identity without an API file.
    (repo / "api").unlink()
    result, calls = run("success", "1\n2\n0\n0\n")
    assert "Unverified | Node:" in result.stdout
    assert all(call == ["--version"] for call in calls), calls

    start = time.monotonic()
    result, calls = run("sleep", remote + "3\n2\n0\n0\n")
    elapsed = time.monotonic() - start
    assert 4.5 <= elapsed < 9, elapsed
    assert "5-second time limit" in result.stdout
    assert "Unverified | Node:" in result.stdout

    # A different selected user is preserved, using non-interactive sudo only.
    probe_call = ['bash', '-c',
                  'source "$1"; connection_probe_once; printf "%s" "$CONNECTION_STATUS"',
                  'probe-test', str(root / 'lib/connection-probe.sh')]
    different_user = dict(env, API="/dns/example.test/tcp/443/https",
                          AUTH="basic:test:secret", IPFS_USER="mock-other-user",
                          MOCK_MODE="success", MOCK_SUDO="allow")
    result = subprocess.run(probe_call, text=True, capture_output=True,
                            env=different_user, timeout=8)
    assert result.returncode == 0 and result.stdout == "Connected", result
    assert sudo_log.read_text().startswith("-n -u mock-other-user ipfs --api "), sudo_log.read_text()
    assert not list(work.glob("ipfs-connection.*"))
print("OK: local/RPC/remote probes, recovery, redaction, offline rejection, fixed deadline and unchanged normal timeout.")
