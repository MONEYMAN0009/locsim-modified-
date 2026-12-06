# Existing LocSim tunnel and combined WireGuard implementation

**Scope:** source inventory and current experimental implementation on `experiment/wireguard-socket-tun`. The original LocSim location-simulation path is preserved; the branch adds an optional WireGuard engine to the same packet-tunnel provider.

## Components and responsibilities

| Component | Current responsibility |
| --- | --- |
| `LocSim/Session/SimulationSession.swift` | Coordinates the location-simulation session, reconnects, pairing checks, user consent, and the LocSim tunnel/device link. |
| `LocSim/Device/LoopbackTunnel.swift` | Manages the LocSim `NETunnelProviderManager`, starts/stops the provider, watches status and sends heartbeat messages. |
| `LocSimTunnel/PacketTunnelProvider.swift` | Owns `NEPacketTunnelFlow` once; applies LocSim/WireGuard routing, sets network/DNS/MTU configuration, dispatches packets and manages heartbeat/network-path lifecycle. |
| `LocSimTunnel/WireGuardPacketBridge.swift` | Owns the Swift side of the Unix datagram socketpair, sends selected packets to Go, receives decrypted packets and writes them back to the packet flow. |
| `Shared/WireGuardProfileKeychain.swift` | Stores and opens the WireGuard UAPI configuration in an app-group Keychain item shared by app and extension. |
| `LocSim/Device/WireGuardProfileStore.swift` | Imports a profile, resolves endpoint names, saves the Keychain reference and non-secret route settings in iOS VPN preferences. |
| `LocSim/Views/WireGuardSettingsView.swift` | Offers profile import, confirmation, status, replacement and removal from the app's Settings screen. |
| `Packages/LocSimCore/Sources/LocSimCore/TunnelPacketRouting.swift` | Pure routing policy for IPv4/IPv6 CIDR matching, reserved LocSim peer precedence, WireGuard selection and fail-closed drops. |
| `Packages/LocSimCore/Sources/LocSimCore/WireGuardProfile.swift` | Validates the supported WireGuard profile format and builds the UAPI configuration without logging secrets. |
| `WireGuardBridge/internal/packetflowtun/device.go` | Implements WireGuard Go's TUN interface on the Go side of a connected Unix datagram socketpair. |
| `WireGuardBridge/cmd/bridge/main.go` | Exposes start/stop, network rebind, configuration update and sanitized error functions to Swift. |

## Existing LocSim network behavior

The original provider uses a narrow local route for the iPhone's developer-service peer:

- Tunnel remote/interface address: `10.7.0.0`.
- IPv4 interface host mask: `255.255.255.255`.
- Reserved peer route: `10.7.0.1/32`.
- When no WireGuard profile is installed, the IPv4 default route remains excluded, so ordinary internet traffic is not captured by LocSim.
- The existing heartbeat lifecycle remains active; when the app stops beating, the provider cancels the tunnel.
- The pairing/device-link flow continues to use the original DVT/Apple developer-services path.

## Combined packet ownership

There is still one packet-flow reader:

1. The provider reads an outbound packet once from `packetFlow`.
2. `TunnelPacketRoutingPolicy` checks the destination address.
3. Valid packets for `10.7.0.1` are reflected using the existing `LoopbackPacket.reflected` logic.
4. Unexpected traffic to `10.7.0.1` is dropped even if a WireGuard profile contains a default route.
5. Other packets are sent to WireGuard only when the destination matches one of the profile's AllowedIPs.
6. Unmatched packets are dropped at this packet-flow boundary; the corresponding system routes remain outside the tunnel for split-tunnel profiles.
7. WireGuard Go sends decrypted inbound IP packets back over the socketpair. Swift calls `packetFlow.writePackets` with the family inferred from the packet header.

The Go engine never reads the Network Extension packet flow directly. The Swift provider is its single dispatcher and packet-flow owner.

## Network settings

When WireGuard is configured, the provider combines:

- The reserved LocSim IPv4 peer host route.
- IPv4 routes derived from IPv4 AllowedIPs.
- IPv6 routes derived from IPv6 AllowedIPs when the profile has an IPv6 interface address.
- Endpoint host routes excluded from the tunnel, preventing UDP packets to the WireGuard server from looping back into WireGuard.
- DNS servers from the profile, configured with a match-all domain so DNS traffic uses the tunnel.
- Profile MTU.

The profile parser requires each DNS server to be covered by one of the AllowedIPs routes, and requires an IPv6 interface address if IPv6 AllowedIPs are present. Profiles without WireGuard configuration keep the previous LocSim-only network settings.

## Profile import and secret handling

The Settings page accepts a WireGuard `.conf` file. The parser supports standard Interface/Peer values for keys, addresses, DNS, MTU, ListenPort, FwMark, endpoints, AllowedIPs and PersistentKeepalive. Unsupported directives such as shell hooks are rejected.

The generated UAPI text contains private and preshared key material. It is stored as a generic-password item in the shared app-group Keychain. The iOS VPN preference stores only a persistent Keychain reference and non-secret address/route/DNS/MTU metadata. Never add real profiles or keys to the repository.

A valid server/provider profile is required. The repository does not include VPN servers or credentials.

## Verification recorded on this branch

- Full LocSim core suite: **120 tests passed, 0 failures** on the latest test workflow.
- WireGuard Go bridge: formatting, race-enabled tests, vet, host C archive and unsigned iOS arm64 archive build pass.
- Unsigned iOS app build: Xcode build plus bundle check pass on the prior integrated source commit.
- Latest build including the DNS/IPv6 profile validation changes is being rechecked before this document is finalized.

These results validate source, tests, static linking and bundle structure. They do not prove signed installation, successful WireGuard handshake, packet forwarding, DNS behavior or continued GPS simulation on a physical iPhone.

## Outstanding physical-device checks

- Sign the app and extension with Apple's approved Network Extension entitlement and provisioning.
- Import a real WireGuard profile and approve the iOS VPN configuration.
- Confirm the peer handshake and bidirectional traffic.
- Verify LocSim pairing/DVT/location updates remain functional while WireGuard is active.
- Exercise full-tunnel and split-tunnel profiles, IPv4/IPv6, DNS, MTU, background/resume, network changes, stop/restart, failure handling and sustained packet load.

The project owner currently has a Windows PC, no Mac and no paid Apple Developer membership. A hosted unsigned CI build cannot grant the entitlement or replace a signed physical-device test.

## Android

Android is a later, separate native effort. Android mock-location permissions/APIs and `VpnService` are distinct from iOS DVT and Network Extension.
