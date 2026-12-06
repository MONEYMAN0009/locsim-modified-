# WireGuard integration research for LocSim

**Research status:** verified against the official WireGuard for Apple sources inspected on 6 December 2026. No WireGuard engine has been added to this repository yet.

## Official implementation

The official Apple implementation is `WireGuardKit` from the `WireGuard/wireguard-apple` project. Its license is MIT. It includes a Swift API and the WireGuard Go backend bridge.

The official repository documents two important integration requirements:

1. `WireGuardKit` can be added to an Xcode project as a Swift package.
2. The `wireguard-go-bridge` library is not built automatically by Swift Package Manager. Its README instructs Xcode projects to add an external build-system target that runs `make` in the checked-out `Sources/WireGuardKitGo` directory, then link the `WireGuardKit` product into the Network Extension target (and the containing app where applicable).

This means adding a single `packages:` entry to LocSim's `project.yml` is not sufficient. The project generator and CI build must also build and link the Go bridge for the correct iOS SDK and architecture.

## The key integration obstacle

The official `WireGuardAdapter.start(tunnelConfiguration:completionHandler:)` does more than expose a packet-processing function:

- It generates and applies the packet-tunnel network settings with `setTunnelNetworkSettings`.
- It locates the iOS utun file descriptor associated with the packet tunnel provider.
- It starts the WireGuard Go backend on that descriptor.
- Its stop path shuts down the WireGuard backend and its network-path monitor.

LocSim's current `PacketTunnelProvider` also owns that same Network Extension packet-flow boundary: it installs a narrow local route, calls `packetFlow.readPackets`, reflects matching TCP packets, and writes the reflected packets back.

Consequently, simply constructing a `WireGuardAdapter` inside the existing provider and keeping LocSim's current packet read loop would be unsafe. Both designs expect to own packet I/O on the same tunnel interface. The official adapter does not expose a documented public per-packet callback that lets LocSim intercept its special local packets before the Go engine consumes the utun traffic.

The other important point is network settings ownership. The existing LocSim settings route only `10.7.0.1/32` and exclude the IPv4 default route. WireGuard's generated settings install routes from its AllowedIPs. Combining those settings without an explicit routing design risks sending the LocSim peer packet into WireGuard or routing unrelated traffic incorrectly.

## Viable direction to investigate

The most promising direction is a single packet-flow dispatcher and a WireGuard engine that can operate behind a custom TUN device:

1. Keep one `NEPacketTunnelProvider` and one `packetFlow`.
2. Read packets once at the provider boundary.
3. Reserve LocSim's `10.7.0.1/32` peer path and apply the existing `LoopbackPacket.reflected` behavior to valid LocSim TCP packets.
4. Send only packets selected by the WireGuard AllowedIPs policy to a WireGuard userspace TUN adapter.
5. Write packets returned by WireGuard back through the same packet-flow boundary.
6. Define explicit handling for IPv4, IPv6, DNS, MTU, fragmentation, endpoint reachability, network changes, backpressure, cancellation, and provider shutdown.

WireGuard Go has an interface-based TUN abstraction in its core, so a custom TUN implementation is conceptually possible. However, implementing and exposing such a device across the Go/Swift boundary is a substantive engineering task. It is not supplied by the stock `WireGuardAdapter` API. It requires an isolated prototype, careful review of upstream changes and licenses, and a real iOS build/test environment.

A second independent iOS packet-tunnel extension is not the proposed solution. The target architecture remains one provider with one packet I/O owner.

## Implemented preparation in this branch

The following pure Swift core helper has been added:

- `TunnelRoutePrefix` represents IPv4 or IPv6 CIDR prefixes as network-order bytes.
- `TunnelPacketRoutingPolicy` inspects IPv4/IPv6 destination addresses and makes one of three decisions: reflect LocSim traffic, forward a packet to WireGuard, or drop it.
- The LocSim peer is reserved ahead of WireGuard AllowedIPs. Invalid or unexpected traffic to that peer is dropped rather than handed to a VPN peer, even when WireGuard has a default route.
- IPv4 parsing checks the header length and total length before reading the destination. IPv6 parsing validates the fixed header and leaves extension-header handling to the WireGuard backend.

Tests cover LocSim precedence over a VPN default route, reserved-peer leakage prevention, IPv4 default and split routes, IPv6 default and prefix routes, partial-byte prefix matching, invalid prefixes, and malformed packets.

**Validation performed:** the new routing source and its ten tests were compiled and run successfully in a temporary minimal Linux Swift package using the same `LoopbackPacket` and `TunnelAddress` helper implementations. Result: 10 tests passed, 0 failures. This is an isolated compile/test of the new helper; it is not a successful run of the entire repository's `swift test --package-path Packages/LocSimCore` suite.

The new routing policy is now called by `PacketTunnelProvider` in local-only mode with an empty WireGuard AllowedIPs list. In that mode, the existing LocSim peer packet is reflected through the same core helper, while all other packets remain dropped. The packet route settings and heartbeat lifecycle are unchanged. No WireGuard engine is started, no ordinary internet packets are forwarded, and this does not add a VPN feature yet.

## Isolated custom-TUN experiment

A separate branch (`experiment/wireguard-socket-tun`) now contains a Go prototype that implements WireGuard Go's `tun.Device` over a connected Unix datagram socketpair. The Go engine would consume IP datagrams from the socket and write decrypted datagrams back to Swift, leaving Swift as the only owner of `NEPacketTunnelFlow`. The C ABI supports start/stop, UAPI configuration replacement, UDP socket rebinding after a network-path change, and retrieval of non-secret error text. The device validates that the socket is a connected AF_UNIX SOCK_DGRAM socket and shuts down its blocking reader with `shutdown` before closing the file.

The experiment includes a Go test suite and GitHub Actions to run race-enabled Linux tests, vet, a host C-archive build, and a macOS iOS arm64 C-archive build. **Verified CI result:** Go 1.23.12 on Ubuntu 24.04 passed `gofmt`, `go test -race ./...`, `go vet ./...`, and `make build-host`. macOS 15 with Xcode 16.4 / iOS SDK 18.5 successfully built and uploaded the unsigned iOS arm64 Go C archive plus generated header. The resulting artifact is 1.21 MB. This verifies compilation of the isolated Go bridge only; it does not link it into LocSim or prove Network Extension runtime behavior. The experiment is not linked into LocSim and does not provide an active VPN.

## Work required before connecting this helper to the app

- Establish a full repository CI run for the added core files.
- Prototype and test a custom WireGuard Go TUN bridge independently.
- Confirm the bridge can preserve packet ordering, wakeups, MTU, and cancellation under realistic packet load.
- Integrate the dispatcher only after that prototype is independently sound.
- Add combined network settings and lifecycle handling in one provider.
- Validate the resulting extension on a physical iPhone with the required Network Extension entitlement and provisioning.

## Official references

- WireGuard for Apple README and its integration/build instructions: https://github.com/WireGuard/wireguard-apple/blob/master/README.md
- WireGuardKit Swift package manifest: https://github.com/WireGuard/wireguard-apple/blob/master/Package.swift
- WireGuardAdapter implementation: https://github.com/WireGuard/wireguard-apple/blob/master/Sources/WireGuardKit/WireGuardAdapter.swift
- WireGuard Go TUN interface: https://github.com/WireGuard/wireguard-go/tree/master/tun
