# LocSim + WireGuard integration plan

**Current status:** the repository now contains a source-level routing policy prototype, 10 focused tests, and a packet-provider change that uses the policy in local-only mode. The app's current local tunnel behavior is preserved; no WireGuard engine has been integrated.

## Goal

Explore a future version of LocSim in which its existing iOS location-simulation connection and an optional WireGuard internet VPN can operate through **one** iOS Packet Tunnel Provider.

The existing LocSim app must continue to work unchanged during this work. Experiments remain isolated from `main`.

## Current architecture

- The XcodeGen project defines the `LocSim` iOS app, `LocSimTunnel` packet-tunnel extension, `LocSimWidgets` extension, and the `LocSimCore` Swift package.
- The packet tunnel is currently a narrow local path to the iPhone's own developer services, not a general internet VPN.
- The app's location-simulation flow uses the pairing/device-link code and Apple's DVT developer services.
- The repository CI is configured to run core Swift tests and an unsigned iOS build/check. A successful unsigned build does not grant Network Extension entitlements or prove on-device behavior.
- The README states that installing a device build with Network Extension functionality requires paid Apple Developer membership.

Detailed source inventory: [EXISTING-TUNNEL-INVENTORY.md](EXISTING-TUNNEL-INVENTORY.md).

WireGuard integration findings: [WIREGUARD-INTEGRATION-RESEARCH.md](WIREGUARD-INTEGRATION-RESEARCH.md).

## Non-negotiable safety rules

1. Preserve the existing location simulation, pairing, DVT, and local loopback behavior.
2. Keep one coordinated packet-tunnel provider and one owner of packet I/O. Do not create two competing providers or two readers on the same tunnel interface.
3. Keep experiments on dedicated branches; do not commit experiments directly to `main`.
4. Never commit WireGuard private keys, peer configuration secrets, pairing files, provisioning profiles, certificates, device identifiers, or personal logs.
5. Never claim that a source build or unsigned artifact proves the extension can be installed or run on an iPhone.
6. Preserve upstream LocSim and WireGuard license/attribution requirements.

## Completed work in this branch

### Source inventory

- Inspected `PacketTunnelProvider.swift`, `LoopbackTunnel.swift`, `SimulationSession.swift`, `DeviceLink.swift`, and the core tunnel helpers.
- Documented the current addresses, narrow IPv4 route, packet reflection behavior, heartbeat lifecycle, and DVT location path.
- Confirmed that the existing provider only reflects matching IPv4 TCP packets to/from its reserved local peer.

### Pure routing-policy prototype

Added `TunnelPacketRoutingPolicy` to `Packages/LocSimCore` with tests.

- Supports IPv4 and IPv6 CIDR prefix matching.
- Reserves the LocSim peer before evaluating WireGuard AllowedIPs.
- Reflects valid LocSim packets using the existing `LoopbackPacket.reflected` helper.
- Drops unexpected traffic to the reserved LocSim peer so it is not leaked to a WireGuard peer.
- Sends other packets to the WireGuard path only when they match an allowed prefix; otherwise drops them.

**Test result:** the new routing helper and its ten tests passed in an isolated Linux Swift package using the same LocSim core helper implementations (10 passed, 0 failed). This does not count as a run of the repository's complete core test suite. The helper is connected to the packet-tunnel provider in local-only mode, with WireGuard forwarding disabled.

## Remaining phases

### Phase 0 — Full baseline validation

- Run the complete `swift test --package-path Packages/LocSimCore` suite against the combined PR tree.
- Run the existing pull-request CI, including the unsigned iOS build and bundle checks.
- Record any pre-existing test or build failures separately from new changes.

**Status:** the complete core suite passed on GitHub Actions: 112 tests, 0 failures. Setup-script and translation checks also passed. The unsigned iOS app build and bundle checks also passed in GitHub Actions with Xcode 27.2. The app, packet-tunnel extension and widgets extension built successfully; the expected extension point identifiers, privacy manifests and localized resources were present. This was an unsigned build, not a signed installation or on-device runtime test.

### Phase 1 — Routing seam

- Keep the existing local-loopback implementation as the default.
- Use the new pure routing policy as a decision component only.
- Add or refine tests based on full CI feedback.
- Do not refactor the DVT/pairing path or change provider runtime behavior yet.

**Status:** testable core decision component added and wired into the provider with WireGuard forwarding disabled until a real engine is present.

### Phase 2 — WireGuard engine feasibility

An isolated experimental branch now contains a custom Go socket-TUN bridge prototype. It adapts one endpoint of a connected Unix datagram socketpair to WireGuard Go's `tun.Device` interface, exposes a small C ABI for start/stop/configuration/rebind, and includes tests plus a macOS iOS-archive CI job. The experiment is not connected to LocSim's provider. Its Go 1.23.12 Linux CI passed formatting, race-enabled tests, vet and host C-archive compilation. macOS 15 / Xcode 16.4 also produced an unsigned iOS arm64 C archive and header. These results validate the isolated bridge compile/tests only; they do not prove an installed app, working VPN routing, or iPhone runtime. See the separate draft PR for review.

The official WireGuard for Apple `WireGuardAdapter` applies its own network settings and starts the Go backend against the packet-tunnel utun descriptor. The current LocSim provider also reads from that packet-flow boundary. Simply adding the adapter beside the existing packet reader is therefore not a safe integration.

The next prototype must investigate a custom WireGuard Go TUN device or equivalent bridge so a single Swift packet dispatcher can:
- reflect the reserved LocSim peer packets locally; and
- deliver only the selected remaining packets to WireGuard.

The official Swift package also requires an external build step for the `wireguard-go-bridge` library; a package declaration alone is not enough. See [WIREGUARD-INTEGRATION-RESEARCH.md](WIREGUARD-INTEGRATION-RESEARCH.md).

**Exit condition:** a separate proof of concept with documented packet I/O, lifecycle, build and licensing behavior, plus automated tests.

### Phase 3 — Combined iOS packet-flow implementation

Only after the isolated engine prototype is sound:

- Make one provider the sole owner of `packetFlow`.
- Connect the route policy to a custom WireGuard TUN bridge.
- Specify route precedence, split/full tunnel behavior, DNS, IPv4/IPv6, MTU, fragmentation, packet ordering, backpressure, cancellation, endpoint reachability, reconnect, and failure behavior.
- Ensure LocSim's local developer-service traffic cannot be sent to the VPN peer.
- Preserve the heartbeat timeout and cleanup behavior.
- Add deterministic unit tests and as much platform integration testing as the available environment permits.

**Exit condition:** reviewed implementation, tests, and rollback path before release work.

### Phase 4 — Physical-device validation

- Build and sign with the required Apple Network Extension entitlement and provisioning.
- Test start/stop, backgrounding, network changes, VPN reconnect, DNS, IPv4/IPv6, and LocSim pairing/location updates.
- Compare the combined build against the unchanged LocSim baseline.

**Current external blocker:** this project owner has no paid Apple Developer membership or Mac. Free source-level tests and CI compilation cannot provide Apple's entitlement or verify runtime behavior on a physical iPhone. That constraint must be resolved before a custom packet-tunnel build can be installed and validated.

### Phase 5 — Android (separate native track)

Android requires native mock-location and `VpnService` implementations; iOS DVT and Network Extension code cannot be reused as-is. Share protocol-independent models/tests only where useful. This remains a separate track after the iOS architecture is proven.

## Validation available without paid Apple signing

The repository workflow can run shell/PowerShell syntax checks, translation checks, Swift package tests, and an unsigned iOS build plus bundle-structure checks on its configured macOS runner. These checks do not validate iOS entitlement activation, installation, real VPN routing, or runtime behavior on a physical iPhone.

## Next concrete actions

1. Obtain a complete repository CI result for the new core source and tests.
2. Build an isolated custom-TUN feasibility prototype without changing the existing packet provider.
3. Automate Go bridge build/linking in the XcodeGen and CI configuration, based on the upstream integration method.
4. Only after those succeed, connect the packet routing policy to a single packet I/O implementation.
