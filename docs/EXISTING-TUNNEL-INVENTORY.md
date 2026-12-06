# Existing iOS tunnel: source inventory and routing prototype

**Scope:** this document records the inspected source implementation and the new isolated routing-policy helper. The production app UI, session manager and DVT/pairing code have not been changed. The packet-tunnel provider has one small, isolated change: it now uses the tested core routing policy in local-only mode.

## Components and responsibilities

| Component | Current responsibility |
| --- | --- |
| `LocSim/Session/SimulationSession.swift` | Coordinates the location simulation session, reconnects, sends/resends, pairing checks, and user consent. Owns a `LoopbackTunnel` and a `DeviceLink`. |
| `LocSim/Device/LoopbackTunnel.swift` | Loads/saves the app's `NETunnelProviderManager`, starts/stops the provider, watches status, handles user-approved takeover/configuration creation, and sends heartbeat messages. |
| `LocSimTunnel/PacketTunnelProvider.swift` | Configures the packet tunnel, reads packets, reflects eligible packets, and shuts down after heartbeat loss. |
| `Packages/LocSimCore/Sources/LocSimCore/TunnelAddress.swift` | Defines the fixed local tunnel addresses and heartbeat timings. |
| `Packages/LocSimCore/Sources/LocSimCore/LoopbackPacket.swift` | Pure packet filter/reflection logic used by the provider. |
| `Packages/LocSimCore/Sources/LocSimCore/TunnelPacketRouting.swift` | New pure routing policy prototype. It decides whether a packet should be reflected locally, handed to a WireGuard backend, or dropped. The provider currently uses it in local-only mode. |
| `LocSim/Device/DeviceLink.swift` | Uses pairing data and idevice/RPPairing APIs to connect to Apple's developer services and operate DVT location simulation. |

## Current network configuration

The existing provider creates `NEPacketTunnelNetworkSettings` with:

- Tunnel remote address: `10.7.0.0` (`TunnelAddress.device`).
- IPv4 interface address: `10.7.0.0`.
- Host mask: `255.255.255.255`.
- Included route: only `10.7.0.1/32` (`TunnelAddress.peer`).
- Excluded route: the IPv4 default route.
- No DNS settings are configured in the inspected provider.
- The provider read loop handles IPv4 packets only and filters for TCP packets.

The source constants clarify that `10.7.0.0` is the device/interface address and `10.7.0.1` is the peer/route address.

## Current packet behavior

1. `PacketTunnelProvider.readPackets()` reads from `packetFlow`.
2. It considers only packets whose protocol family is `AF_INET`.
3. `LoopbackPacket.reflected(_:) ` accepts IPv4 TCP packets with source `10.7.0.0` and destination `10.7.0.1`.
4. Accepted packets have their IPv4 source and destination addresses swapped and are written back to the packet flow.
5. All other packets are discarded by this provider's existing read loop.

The existing `LoopbackPacket` helper contains unit tests for matching addresses, non-TCP packets, IPv6, truncated packets, and Data slices with non-zero starting indices.

## Lifecycle and heartbeat

- The app starts its own `NETunnelProviderManager` configuration only after the relevant user notice/consent path.
- On-demand is disabled; the app explicitly starts and stops the tunnel.
- The app sends the provider message `alive`.
- Heartbeat interval: 85 seconds; tolerance: 5 seconds; provider timeout: 120 seconds.
- Each heartbeat reschedules the provider watchdog.
- If heartbeats stop, the provider cancels the tunnel.
- The app watches VPN status and handles unexpected drops/reconnects through `SimulationSession`.

## Location-service path

`DeviceLink` uses the imported pairing data and idevice/RPPairing interfaces to establish the remote pairing tunnel, query/mount the Developer Disk Image when needed, connect to the DVT remote server, and call the location simulation service. The session resends the location as needed. Closing the DVT channel resets the simulated location, as documented in source.

## New pure routing policy

The new `TunnelPacketRoutingPolicy` is designed as a testable decision component for a future one-provider architecture:

- CIDR prefixes support both 4-byte IPv4 and 16-byte IPv6 network addresses.
- It reads the destination from the IPv4 or IPv6 header.
- For the reserved LocSim peer `10.7.0.1`, it uses the original `LoopbackPacket.reflected` behavior and returns the reflected packet.
- Any other packet to that reserved peer is dropped, even if WireGuard has `0.0.0.0/0` configured. This avoids sending unexpected LocSim-peer traffic to the VPN.
- Other traffic is selected for WireGuard only when its destination belongs to one of the supplied AllowedIPs prefixes; otherwise it is dropped.
- IPv4 parsing checks minimum header size, IPv4 header length, and total length. IPv6 validates its fixed header; IPv6 extension-header parsing remains the downstream backend's responsibility.

The helper is now used by `PacketTunnelProvider` with an empty WireGuard AllowedIPs list. This preserves local-only behavior: valid LocSim packets are reflected and all other packets are dropped. No packet is currently sent to WireGuard.

### Isolated test result

The new routing helper and its ten tests compiled and passed in a temporary minimal Linux Swift package, using the same `LoopbackPacket` and `TunnelAddress` source logic.

- Tests executed: 10
- Passed: 10
- Failed: 0

The full repository `swift test --package-path Packages/LocSimCore` suite has now also passed in GitHub Actions: 112 tests, 0 failures, including these 10 routing-policy tests. The unsigned iOS app build and bundle checks passed in GitHub Actions with Xcode 27.2; both expected extensions, privacy manifests and localized resources were present. No signed installation or physical-device runtime test has been completed.

## WireGuard constraint

The stock official WireGuardKit adapter sets the packet-tunnel network settings and starts the WireGuard Go engine on the packet-tunnel utun descriptor. LocSim's provider currently reads packets from the packet-flow boundary itself. Running the stock adapter alongside LocSim's existing read loop would create competing ownership of packet I/O. The integration therefore needs a custom WireGuard TUN bridge or equivalent single-owner dispatcher; it cannot safely be done by simply adding a WireGuardAdapter instance to the existing provider.

See [WIREGUARD-INTEGRATION-RESEARCH.md](WIREGUARD-INTEGRATION-RESEARCH.md) for upstream source references, Go bridge build requirements, and the proposed next prototype.

## Separate WireGuard bridge experiment

A separate branch now contains a Go socket-TUN proof-of-concept that would let one Swift packet dispatcher exchange IP datagrams with WireGuard Go over a Unix datagram socketpair. The experiment is not connected to this provider. Verified CI on Go 1.23.12 passed formatting, race-enabled Go tests, `go vet`, and a host C archive build. macOS 15 / Xcode 16.4 successfully built an unsigned iOS arm64 C archive and generated header. This is compilation evidence only; it is not an app build, Network Extension signing, or device-runtime validation.

## Validation still outstanding

- Complete repository unit-test run.
- Pull-request GitHub Actions results and unsigned iOS bundle build.
- Swift-side socketpair/packet-flow dispatcher, Network Extension routing/DNS settings, full lifecycle handling, and signed physical-device testing.
- Combined IPv4/IPv6, DNS, MTU, route, lifecycle, and real-device testing.
