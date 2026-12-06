# Verification history

## 2026-12-05 · Local installation and administration baseline

The recorded implementation run passed **47 automated Bash and Python checks**. The local fixtures covered package detection, release selection, existing packages and active daemons, invalid digests, binary recovery, and rollback after Gateway/RPC activation failure. [Fixture commands](../../Brain/testing.md)

The complete smoke test ran in six disposable x86-64 VMs with systemd. It covered install and reinstall, repository initialization, daemon startup, Gateway and authenticated RPC over HTTPS, restoration, and standard removal with repository and configuration preserved.

| VM | Package backend | Caddy and verification result |
| --- | --- | --- |
| Debian 13 | APT | Full run passed with packaged Caddy. |
| Ubuntu 24.04.5 LTS | APT | Full run passed with packaged Caddy. |
| Fedora Cloud 45 | DNF | Full run passed with packaged Caddy and SELinux Enforcing. |
| Arch Linux | pacman | Full run passed with packaged Caddy. |
| openSUSE Leap 16.1 | Zypper | Full run passed with official Caddy 2.11.9 and SELinux Enforcing. The packaged 2.10.0 build panicked during Caddyfile validation. A test unit using `--resume` verified autosave recovery. |
| openSUSE Tumbleweed | Zypper | Full run passed with official Caddy 2.11.9 and SELinux Enforcing. SELinux blocked the packaged 2.11.4 admin listener on TCP 2019. |

These results apply to the recorded distributions and configurations. [README verification matrix](../../../../README.md#distribution-verification)

## 2026-12-05 · Continuity documentation checkpoint

Five fixtures passed at this checkpoint. They cover the client wrapper, local installation, the Gateway transaction, standard removal and purge confirmation, and independent explorer navigation. See the commands under [Select checks for the change](../../Brain/testing.md#select-checks-for-the-change).

The first terminal run inherited `NO_COLOR=1` and failed the ANSI selection assertion. The fixture passed when rerun with `NO_COLOR` unset.

## 2026-12-06 · testing-ui readiness

All 47 fixtures passed in the installation review checkout based on `51c3e8a`, which matched `testing-ui` on GitHub at this check. The 27 changed files matched the local Manager project, and the diff passed whitespace checks. The shared guides and root ignore rule also passed staging and link checks in a temporary tree containing the installation candidate.
