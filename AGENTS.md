# IPFS Manager CLI agent guide

This modular Bash suite runs node operations through a locally installed Kubo client. Its System Setup modules administer the machine running Manager.

## Resume work

1. At startup and when resuming after compaction, open `docs/agents/Session/current-task.md` if it exists. Otherwise, start with [ongoing work](docs/agents/Memory/medium-term/workstreams.md). Check the recorded paths and work state against this checkout. In a Git checkout, compare the handoff with `git status --short` and the relevant diff.
2. Use [architecture](docs/agents/Brain/architecture.md) to locate the module and check whether it targets the connected node or the local machine. Use [testing](docs/agents/Brain/testing.md) to choose the checks for the task.
3. Consult [durable decisions](docs/agents/Memory/long-term/decisions.md) or [verification history](docs/agents/Memory/long-term/verification.md) when the task needs that context.

## Work in this repository

- Start at `main.sh` for connection setup and `cli/ipfs-cli.sh` for management actions. Keep node calls routed through `ipfs_run` and local setup routed through the system modules.
- Preserve the shared terminal conventions and both explorer modes when working on the UI. Consult [IPFS HTTP CLI](https://github.com/AndyDevla/ipfs-http-cli) for corresponding behavior and adapt to Manager's Kubo client backend.
- Use synthetic credentials and service fixtures when testing. Run installation, Gateway/RPC, and removal smoke tests in disposable Linux VMs. Store redacted evidence and keep host credentials and node keys out of project notes, logs, and commits.

## Maintain the handoff

Keep the checkpoint local to the checkout. Create it as needed and update it after a verified milestone and before a manual compaction. Record the objective, relevant paths, actual test results, and the next action. Mark the task closed when it is complete.

Record outstanding work or hypotheses in the workstreams file. Add a durable decision when the user confirms it or the code and tests support it. Date verification records and state their environment and scope. Keep references relative to this repository and consult only the files relevant to the task.
