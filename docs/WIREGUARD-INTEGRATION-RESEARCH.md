# WireGuard integration research and implementation notes

**Research checked:** 6 December 2026.  
**Implementation branch:** `experiment/wireguard-socket-tun`.

## Why the stock adapter is not inserted beside LocSim

The official WireGuard Apple adapter applies its own packet-tunnel network settings and starts WireGuard Go against the packet tunnel's utun descriptor. LocSim's existing `PacketTunnelProvider` also owns `NEPacketTunnelFlow` to reflect the special local DVT traffic.

Running the stock adapter beside a separate LocSim packet reader would give two components competing ownership of the same tunnel packet I/O. The implementation therefore uses one provider and one Swift packet-flow dispatcher.

## Implemented design

The current branch contains a custom WireGuard Go TUN bridge:

1. Swift creates one connected AF_UNIX `SOCK_DGRAM` socketpair.
2. Swift keeps one endpoint. The Go TUN device duplicates the other endpoint.
3. The existing packet-tunnel provider remains the only reader of `NEPacketTunnelFlow`.
4. Valid LocSim packets for the reserved `10.7.0.1/32` peer are reflected locally before VPN selection.
5. Packets matching WireGuard AllowedIPs are passed to the Go socket TUN device.
6. WireGuard Go encrypts outbound packets through its UDP bind and writes decrypted inbound packets back through the same socket.
7. Swift reads those decrypted datagrams and writes them back through `packetFlow.writePackets`.
8. The provider stops the Go handle and closes the socket during tunnel shutdown; the network-path monitor asks WireGuard to rebind sockets when the path changes.

This keeps a single packet-flow owner and does not add a second packet-tunnel extension.

## Project integration

- `WireGuardBridge/` contains the pinned WireGuard Go dependency, custom socket TUN device, C ABI, Go tests, Makefile and CI workflow.
- `LocSimTunnel/WireGuardPacketBridge.swift` implements the Swift endpoint and packet dispatch.
- `LocSimTunnel/PacketTunnelProvider.swift` handles LocSim/WireGuard precedence and creates the network settings for the combined tunnel.
- `project.yml` runs the iOS Go-archive build for the tunnel target and links the generated static library.
- `.github/actions/prepare-ios/action.yml` installs the pinned Go 1.23.12 toolchain on the macOS CI runner.
- `Packages/LocSimCore/WireGuardProfile.swift` parses and validates the supported WireGuard profile format.
- `LocSim/Views/WireGuardSettingsView.swift` adds profile import and management.
- `LocSim/Device/WireGuardProfileStore.swift` stores non-secret routing settings in VPN preferences and private UAPI text through the shared Keychain.
- `Shared/WireGuardProfileKeychain.swift` is compiled into the app and extension; the tunnel extension has the same app-group entitlement as the app.

## Routing behavior

- LocSim's reserved IPv4 peer is checked before WireGuard AllowedIPs.
- Only packets accepted by the original LocSim loopback rules are reflected.
- Unexpected/malformed traffic to the reserved peer is dropped rather than sent to the VPN.
- IPv4 and IPv6 destinations are matched against CIDR AllowedIPs.
- A packet not in AllowedIPs is not passed into WireGuard. Split-tunnel traffic therefore remains outside the tunnel according to the network routes installed by iOS.
- IPv4/IPv6 interface addresses, routes, endpoint exclusions, DNS and MTU are set from the imported profile.
- The importer rejects DNS servers not covered by AllowedIPs and IPv6 routes without an IPv6 interface address.

## Profile import and supported settings

Supported Interface values: `PrivateKey`, `Address`, `DNS`, `MTU`, `ListenPort`, `FwMark`.

Supported Peer values: `PublicKey`, `PresharedKey`, `Endpoint`, `AllowedIPs`, `PersistentKeepalive`.

The parser supports multiple peers, IPv4/IPv6 CIDRs and bracketed IPv6 endpoints. Endpoint hostnames are resolved when the profile is imported. Unsupported directives such as `PreUp`, `PostUp`, `PreDown`, `PostDown`, `SaveConfig` and other shell/system configuration directives are rejected rather than ignored. DNS values must be numeric IP addresses. If an endpoint hostname changes its address, re-import the profile.

The UAPI configuration is secret material. It is not written to the repository, ordinary app preferences or diagnostics. It is stored in an app-group Keychain item and the iOS VPN configuration receives only the persistent Keychain reference.

## Automated verification

On the latest checked integration run before the final profile validation update:

- 118 Swift package tests passed, 0 failed.
- Go formatting, race-enabled tests, vet and host C archive passed.
- macOS/Xcode built the unsigned iOS arm64 Go archive.
- The full LocSim iOS app and packet-tunnel extension compiled and linked against that archive.
- The Xcode bundle check passed for packet-tunnel extension, widget extension, privacy manifests and localizations.

After tightening DNS/IPv6 validation and covering ephemeral `ListenPort = 0`, the full LocSim test suite passed again: **120 tests, 0 failures**. A matching unsigned iOS app/extension build and Go bridge run is being checked on the latest commit.

## What the checks do not prove

CI compilation and unit tests are not a VPN runtime test. They do not prove:

- Apple has granted the Network Extension entitlement to the App ID or that a signed provisioning profile contains it.
- The modified app can be installed on the user's iPhone.
- The Go engine completes a handshake with a real endpoint.
- Internet packets, DNS queries or IPv6 flows pass successfully on a physical device.
- LocSim pairing/DVT/location updates remain stable while real VPN traffic is flowing.

Those checks require the correctly signed app/extension, a real WireGuard profile/server, and a physical iPhone. The project owner currently has Windows but no Mac or paid Apple Developer membership. Hosted GitHub CI can build unsigned artifacts; it cannot grant Apple's entitlement or perform a real device test.

## Upstream references

- WireGuard for Apple: https://github.com/WireGuard/wireguard-apple
- WireGuard Go: https://github.com/WireGuard/wireguard-go
- WireGuard Go TUN API: https://github.com/WireGuard/wireguard-go/tree/master/tun
