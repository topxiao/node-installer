# Upstream Provenance

## Source

This project is a renamed, standalone derivative of:

- Public installer: `hcloudlab/hcloudlab-kittui-mobile-installer`
- Public installer commit:
  `b2ee0bcc3df66a5046c01df3f8f7ea44db19f248`
- Core archive: `kittui-mobile-v0.2.0-beta.3.tar.gz`
- Core archive SHA-256:
  `185708092eb1de8107861f2b9a35ac09953d332dc17bcd245269634dd01a58e7`

The archive hash was verified before its source was integrated. The upstream
MIT copyright and license notice are retained in `LICENSE`.

## Downstream Identity

The downstream project is intentionally versioned independently:

```text
Project: Xiao Node Installer
Version: 0.3.0
Repository: node-installer
Script: install.sh
Command: xiao
Runtime root: /opt/xiao
```

## Integrated Runtime Sources

The behavior in `install.sh` derives from these upstream runtime files:

```text
install.sh
uninstall.sh
lib/constants.sh
lib/log.sh
lib/os.sh
lib/state.sh
lib/ports.sh
lib/conflicts.sh
lib/users.sh
lib/permissions.sh
lib/download.sh
lib/firewall.sh
lib/service.sh
lib/xray.sh
lib/hysteria2.sh
lib/validate.sh
lib/output.sh
lib/client_output.sh
lib/main.sh
```

## Downstream Changes

1. All runtime modules were concatenated into the standalone `install.sh`.
2. Repository-side `source lib/*.sh` and `PROJECT_DIR` dependencies were
   removed.
3. The runtime product, command, paths, services, users, node labels,
   functions, variables, and internal Hysteria2 SNI were renamed to Xiao.
4. The installed manager is a self-contained script at
   `/opt/xiao/app/install.sh`, exposed through `/usr/local/bin/xiao`.
5. The downstream version is `0.3.0`; it does not claim to be an upstream
   release.
6. `/opt/kittui` and `/opt/kittui-mobile` remain only as legacy conflict
   detection paths to prevent accidental overlap with an existing upstream
   installation.
7. Downstream safety hardening adds read-only state validation for `status`,
   complete-state requirements for `repair`, binary integrity revalidation,
   cleanup after failed fresh installs, manager/firewall recovery during
   repair, and legacy upstream unit conflict detection.
8. Hysteria2 is pinned to `app/v2.10.0`. The downstream configuration adds
   optional public certificates, built-in ACME HTTP-01, HTTPS masquerade
   targets, and ECH. sing-box `v1.13.12` is downloaded with an architecture-
   specific pinned SHA-256 only when an ECH key pair must be generated; it is
   not a runtime dependency.
9. An optional, separately credentialed Salamander fallback service and
   installer-owned nftables port-hopping table are available without changing
   the primary low-overhead Hysteria2 path.
10. Existing `v0.1.0` state is migrated in place without rotating node
    credentials. Reconfiguration creates a scoped snapshot and restores the
    previous state, configuration, certificates, outputs, and units on failure.
11. Install and uninstall support selecting Reality, Hysteria2, or both. The
    enabled protocol set is persisted, and partial uninstall regenerates
    firewall rules, services, subscriptions, and client configurations for the
    remaining protocol.

Protocol configuration, fixed binary downloads, checksum verification,
permissions, service isolation, firewall handling, client outputs, and scoped
uninstall behavior remain derived from the audited upstream core. The optional
v0.2.0 Hysteria2 modes intentionally extend the upstream wire configuration;
the original self-signed default remains available for backward compatibility.
