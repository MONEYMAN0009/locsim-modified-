# Existing iOS tunnel: baseline inventory

**Scope:** source inspection only. This document describes the current implementation on the `planning/architecture-roadmap` branch. No runtime code has been changed.

## Components and responsibilities

| Component | Current responsibility |
| --- | --- |
| `LocSim/Session/SimulationSession.swift` | Coordinates the location simulation session, reconnects, sends/resends, pairing checks, and user consent. Owns a `LoopbackTunnel` and a `DeviceLink`. |
| `LocSim/Device/LoopbackTunnel.swift` | Loads/saves the app's `NETunnelProviderManager`, starts/stops the provider, watches status, handles user-approved takeover/configuration creation, and sends heartbeat messages. |
| `LocSimTunnel/PacketTunnelProvider.swift` | Configures the packet tunnel, reads packets, reflects eligible packets, and shuts down after heartbeat loss. |
| `Packages/LocSimCore/Sources/LocSimCore/TunnelAddress.swift` | Defines the fixed local tunnel addresses and heartbeat timings. |
| `Packages/LocSimCore/Sources/LocSimCore/LoopbackPacket.swift` | Pure packet filter/reflection logic used by the provider and suitable for unit tests. |
| `LocSim/Device/DeviceLink.swift` | Uses the pairing data and idevice/RPPairing APIs to connect to Apple's developer services and operate DVT location simulation. |

## Current network configuration

The provider creates `NEPacketTunnelNetworkSettings` with:

- Tunnel remote address: `10.7.0.0` (`TunnelAddress.device`).
- IPv4 interface address: `10.7.0.0`.
- Host mask: `255.255.255.255`.
- Included route: only `10.7.0.1/32` (`TunnelAddress.peer`).
- Excluded route: the IPv4 default route.
- No DNS settings are configured in the inspected provider.
- The inspected implementation handles IPv4 packets only; it filters for TCP and ignores other address families/protocols.

The README's diagram labels the local peer endpoint as `10.7.0.1:<port>`. The source constants clarify that `10.7.0.0` is the device/interface address and `10.7.0.1` is the peer/route address.

## Packet behavior

1. `PacketTunnelProvider.readPackets()` continuously reads from `packetFlow`.
2. It considers only packets whose protocol family is `AF_INET`.
3. `LoopbackPacket.reflected(_:) ` accepts only IPv4 TCP packets with source `10.7.0.0` and destination `10.7.0.1`.
4. For accepted packets, it swaps the IPv4 source and destination addresses and writes the reflected packet back to the packet flow.
5. Other packets are discarded by this provider's read loop.

The core helper documents that swapping the addresses preserves the IP and TCP checksums for this narrowly scoped reflection operation. This is not a general packet router or internet VPN.

## Lifecycle and heartbeat

- The app starts its own `NETunnelProviderManager` configuration only after the relevant user notice/consent path.
- The manager has on-demand disabled. The app explicitly starts and stops it.
- The app sends the provider message `alive` as a heartbeat.
- Heartbeat interval: 85 seconds; tolerance: 5 seconds; provider timeout: 120 seconds.
- Each received heartbeat reschedules the provider watchdog.
- If heartbeats stop, the provider cancels the tunnel. The source comments explain this handles the case where iOS keeps the extension alive after the app closes or is suspended.
- The app watches VPN status and handles unexpected drops/reconnects through `SimulationSession`.

## Location-service path

The packet tunnel is only one part of the connection. `DeviceLink` separately uses the imported pairing data and idevice/RPPairing interfaces to establish the remote pairing tunnel, query/mount the Developer Disk Image when needed, connect to the DVT remote server, and call the location simulation service. The location is resent by the session as needed. Closing the DVT channel resets the simulated location, as documented in the source.

## Important constraints for a future WireGuard design

These are design implications, not implemented features:

- The current provider is intentionally a narrow local loopback mechanism. Replacing its default route or changing its packet behavior could break LocSim.
- A WireGuard integration must preserve the local LocSim route and ensure that packets to the local peer are not accidentally routed into the remote VPN.
- A combined implementation should have one coordinated iOS packet-tunnel provider, with explicit route selection between local LocSim traffic and WireGuard traffic.
- A full-tunnel VPN would need deliberate handling for IPv4, IPv6, DNS, MTU, route exclusions, and packet-flow lifecycle. None of those behaviors should be inferred from the current IPv4-only loopback implementation.
- The existing heartbeat timeout and stop behavior must remain reliable when an additional VPN engine is present.
- No private key or peer configuration should be stored in source control or emitted in logs.

## What has not yet been verified

- No WireGuard engine has been integrated.
- No combined packet routing has been implemented.
- No iPhone runtime test has been performed for a modified build.
- This source inspection does not prove behavior under every iOS version, network type, or device configuration.
- The existing CI test/build workflow has not yet been run for this branch.

## Next validation steps

1. Run the existing `LocSimCore` unit tests and record the result.
2. Inspect the unit tests covering `LoopbackPacket`, `TunnelAddress`, and related helpers.
3. Trigger the repository's pull-request CI for this documentation-only branch.
4. Only after baseline checks pass, propose a small test-only change before any production tunnel refactor.
