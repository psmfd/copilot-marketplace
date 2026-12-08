# Debian Baseline

**Enforcement:** self-report only

All agent framework rules, guidance, and examples that reference Linux distributions assume **Debian 13 (Trixie)** as the baseline.

## When This Rule Applies

- Server and VM configuration guidance (package installation, service management, firewall rules)
- Ansible playbooks and roles targeting Linux hosts
- Docker base images for project-owned containers (unless a specific image is required by a dependency)
- Shell script examples that use distro-specific commands or paths

## When This Rule Does Not Apply

- macOS or Windows tooling — those platforms have their own conventions
- Container base images dictated by upstream dependencies (e.g., a vendor image based on Alpine)
- Distro-agnostic guidance that does not reference package managers, paths, or system behavior

## Debian Idioms

Use Debian conventions for all Linux examples:

- **Package management:** `apt` (not `yum`, `dnf`, or `apk`)
- **Init system:** `systemd` with `systemctl`
- **Firewall:** `nftables` (not `iptables` or `ufw`)
- **APT sources:** DEB822 format (`.sources` files in `/etc/apt/sources.list.d/`), not legacy one-line format

## Key Differences from Ubuntu 24.04

Agents providing Linux guidance should be aware of these Debian 13 behaviors that diverge from Ubuntu 24.04:

| Area | Debian 13 | Ubuntu 24.04 |
|---|---|---|
| SSH | `ssh.socket` activation on fresh installs; upgrades from Debian 12 keep the traditional `ssh.service` | `ssh.socket` activation by default (since 22.10); existing installs are migrated on upgrade |
| Firewall | `nftables` as default backend | `iptables` with `ufw` frontend |
| APT sources | DEB822 `.sources` format | DEB822 `/etc/apt/sources.list.d/ubuntu.sources` on fresh installs |
| Cloud-init | Minimal default config, network-config v2 | Opinionated defaults, Netplan integration |
| Kernel | 6.x mainline | 6.x HWE, backport cadence differs |

SSH activation can vary across install paths. Query `ssh.socket` and
`ssh.service` separately with `systemctl is-active`. Both can be active under
socket activation. `service_facts` lists service units only.

- **Daemon settings** such as authentication options belong to `sshd_config`.
  Validate them with `sshd -t`. In service-only mode, reload the running
  `ssh.service`. With socket activation, restart a running `ssh.service`
  while keeping the socket active. An inactive daemon reads the configuration
  on its next activation.
- **Listener settings** belong to the unit that binds the address. For
  service-only activation, apply `Port` and `ListenAddress` through
  `sshd_config` and the service. With socket activation, update the
  distro-specific configuration for `ssh.socket`. Stop `ssh.socket` first,
  then stop `ssh.service` in a separate command to prevent reactivation while
  applying the change. Reload systemd's unit definitions, then start `ssh.socket`.
  Run this full sequence from a console or in a single remote task so the
  automation can finish without reconnecting between commands. For remote
  changes, have an independent management path available for recovery.
  Verify a new SSH connection on the configured listener before ending the
  maintenance session.

## Rationale

- Debian 13 is the current stable release and widely deployed in self-hosted and server contexts
- Package names and paths are predictable and well-documented
- Consistent with common ARM64 VPS deployments
- Avoids Ubuntu-ism creep in guidance that should follow upstream Debian conventions where possible
