# LocSim + WireGuard integration plan

**Status:** Planning only. No application or tunnel behavior is changed by this document.

## Goal

Explore a future version of LocSim in which its existing iOS location-simulation connection and an optional WireGuard internet VPN can operate through **one** iOS Packet Tunnel Provider.

The existing LocSim app must continue to work unchanged while this work is researched and developed. The first implementation work must be isolated from the current app and tunnel.

## Current architecture (verified from the repository)

- The XcodeGen project defines the `LocSim` iOS app, `LocSimTunnel` packet-tunnel extension, `LocSimWidgets` extension, and the `LocSimCore` Swift package.
- The app's location-simulation flow uses Apple's developer services and the pairing/device-link code.
- The packet tunnel currently provides a narrowly scoped local path for LocSim's connection to the iPhone's own developer service endpoint. It is not a general-purpose internet VPN.
- The repository already has a Linux Swift package test job (`swift test --package-path Packages/LocSimCore`) and an unsigned iOS build/check job in GitHub Actions.
- The README states that installing a device build with Network Extension functionality requires paid Apple Developer membership. CI compilation does not grant signing entitlements or device installation capability.

These are repository observations, not a claim that a combined VPN has been implemented or tested.

## Non-negotiable safety rules

1. Do not change the current location simulation, pairing, DVT, or packet handling as part of the planning phase.
2. Do not replace the existing tunnel with WireGuard or introduce a second competing iOS VPN provider. iOS VPN configuration/lifecycle constraints mean the eventual design should be one coordinated packet-tunnel provider.
3. Keep experiments on dedicated branches. Do not commit experiments directly to `main`.
4. Never commit WireGuard private keys, peer configuration secrets, pairing files, provisioning profiles, certificates, device identifiers, or personal logs. Use placeholders in examples and document local-only secret handling.
5. Do not claim that a successful unsigned build proves the Network Extension can be installed or run on a physical iPhone.
6. Preserve the upstream LocSim license and attribution requirements when changing or redistributing code.

## Proposed phases

### Phase 0 — Baseline and inventory (next)

- Record the starting commit and branch.
- Run the existing Swift package tests and inspect their coverage.
- Inspect the current tunnel provider, tunnel configuration, app-to-extension communication, and lifecycle handling.
- Document the current route, address, DNS, IPv4/IPv6, packet-flow, reconnect, and shutdown behavior before proposing changes.
- Keep this phase read-only apart from documentation and test reports.

**Exit condition:** a repeatable baseline and a clear map of the current tunnel behavior.

### Phase 1 — Design seams, without changing runtime behavior

- Identify a small abstraction around tunnel lifecycle/configuration only where the existing code supports it.
- Keep the current local-loopback implementation as the default and preserve its behavior.
- Add tests around pure configuration and routing decisions where practical.
- Avoid broad refactors or moving the DVT/pairing implementation.

**Exit condition:** tests demonstrate that the existing mode retains its current configuration and behavior.

### Phase 2 — Isolated WireGuard feasibility prototype

- Research the supported WireGuardKit/boringtun integration and its licensing, platform, packaging, and maintenance implications.
- Prototype only on a separate experimental branch and behind an explicit disabled-by-default setting.
- Define a safe configuration model; keep private keys out of source control, logs, screenshots, and CI artifacts.
- Test WireGuard independently before attempting to combine it with LocSim.
- Do not activate two packet-tunnel providers concurrently.

**Exit condition:** a separately testable WireGuard proof of concept with documented limitations and no impact on the normal LocSim mode.

### Phase 3 — Combined iOS packet-flow design

Only after the isolated prototype is sound:

- Design a single provider that owns both the local LocSim path and the optional WireGuard path.
- Specify route precedence, split-tunnel behavior, DNS, IPv4/IPv6, MTU, packet ordering, backpressure, cancellation, reconnects, and failure handling.
- Ensure LocSim's local developer-service traffic cannot be accidentally sent into the public VPN route.
- Ensure VPN failure cannot silently corrupt or strand the LocSim simulation session.
- Add unit tests for routing/configuration and integration tests where the platform permits.

**Exit condition:** reviewed design, tests, and an explicit rollback path before any production integration.

### Phase 4 — Device validation and release decision

- Validate on a physical device using the required Apple signing entitlement and provisioning.
- Test start/stop, app backgrounding, network changes, VPN reconnect, DNS, IPv4/IPv6, and LocSim pairing/location updates.
- Compare behavior with the unchanged LocSim baseline.
- Do not release or claim device compatibility until real-device tests pass.

**Current blocker:** the project owner has no paid Apple Developer membership or Mac. Free CI can help with source-level tests and unsigned compilation, but cannot supply Apple's Network Extension entitlement or prove on-device behavior. This blocker must be resolved before a custom iOS packet-tunnel build can be installed and validated.

### Phase 5 — Android (separate project track)

Android requires a native implementation, not a direct port of the iOS DVT/Network Extension code.

- Build a native Android UI and location simulation using Android's developer/mock-location mechanisms.
- Implement VPN functionality with Android `VpnService` and a suitable WireGuard implementation.
- Keep Android VPN and mock-location permissions, lifecycle, and user consent explicit.
- Share protocol-independent specifications and tests where useful; do not assume Swift/iOS code is reusable.

**Exit condition:** an independently tested Android design and prototype. It is not a dependency for the iOS work.

## Validation available without paid Apple signing

The repository's existing CI can run:

- Shell and PowerShell syntax checks.
- Translation consistency checks.
- `swift test --package-path Packages/LocSimCore`.
- An unsigned iOS build and bundle-structure checks on the configured macOS runner.

These checks are useful but do not validate installation, entitlement activation, VPN routing, or runtime behavior on a physical iPhone.

## Immediate next actions

1. Establish and record the baseline commit on this branch.
2. Inspect `LocSimTunnel/PacketTunnelProvider.swift` and the app's tunnel manager/session code.
3. Write a current-behavior inventory before editing implementation files.
4. Run existing tests and record their actual results.
5. Return with findings and a proposed minimal first code change for review.

No production code changes are authorized by this plan alone.
