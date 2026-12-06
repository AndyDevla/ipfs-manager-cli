# Ongoing work

Reviewed 2026-12-06. Use this baseline in a clean checkout. If a local checkpoint exists at `docs/agents/Session/current-task.md`, read it first.

## Local installation and administration candidate

The Kubo installer, platform detection, Caddy and Gateway/RPC transaction, daemon and service discovery, and uninstaller updates were prepared locally against `testing-ui`. The Manager review checkout was based on `51c3e8a` and showed these updates in its working tree. Confirm the current branch and diff in a Git checkout when the user requests publication.

Publish the continuity guide alongside this candidate. Its installation module and test links resolve against the candidate.

The latest full baseline is described in [verification history](../long-term/verification.md). It includes the official Caddy fallback for both openSUSE variants and its observed RPM failure conditions. Use these cases when evaluating changes to package selection, SELinux handling, or rollback.

## Next CLI change

The next feature will be selected in the next task. Use [architecture](../../Brain/architecture.md) to find the responsible module and [testing](../../Brain/testing.md) to choose the checks that match its scope.
