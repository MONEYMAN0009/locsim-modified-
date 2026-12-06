# LocSim WireGuard socket-TUN prototype

**Status: isolated prototype. Not linked into the LocSim app and not ready for daily use.**

This directory explores how WireGuard Go could run behind a single packet dispatcher owned by LocSim's existing iOS Network Extension packet-tunnel provider.

## Why a socket TUN bridge?

LocSim's existing provider reads packets from NEPacketTunnelFlow and reflects a small, special IPv4 TCP flow to Apple's developer services. WireGuard also needs to read and write IP packets. Running two independent readers against the same Network Extension packet-flow boundary would create competing packet ownership and could break location simulation.

The prototype gives packet ownership to Swift:

1. The Swift packet-tunnel provider remains the only reader of packetFlow.
2. Swift sends packets selected by the LocSim routing policy to a connected AF_UNIX SOCK_DGRAM socketpair.
3. packetflowtun.Device adapts the Go side of the socketpair to WireGuard Go's tun.Device interface.
4. WireGuard Go reads outbound IP packets from that device and writes decrypted inbound IP packets back to it.
5. Swift receives returned packets from the other socketpair endpoint and writes them through packetFlow.writePackets.
6. Valid LocSim loopback packets bypass this socketpair and continue to use the existing reflection behavior.

Datagram sockets preserve packet boundaries. The Go adapter duplicates the descriptor it receives, so Swift remains responsible for closing its original descriptor.

## What is implemented here

- A Go module pinned to WireGuard Go commit 1e2c3e5a3c14 (module version v0.0.0-20230209153558-1e2c3e5a3c14).
- internal/packetflowtun: a custom Go TUN device backed by a connected Unix datagram socket.
- Validation for socket type, local address family, connection state and MTU.
- Packet read/write methods that preserve datagram boundaries and honor WireGuard's buffer offsets.
- Shutdown handling that closes the read descriptor and event stream.
- A small C ABI in cmd/bridge to start and stop the WireGuard Go device and report non-secret errors.
- A Makefile for Linux/macOS host checks and an iOS arm64 C archive build.

## C ABI

The generated header is produced by go build -buildmode=c-archive.

| Function | Purpose |
| --- | --- |
| locsimWGStart(settings, settingsLength, socketFD, mtu) | Start WireGuard using a bounded WireGuard UAPI byte string and one endpoint of a connected Unix datagram socketpair. Returns a positive handle or a negative error code. |
| locsimWGStop(handle) | Stop and release that WireGuard instance. |
| locsimWGBumpSockets(handle) | Rebind the WireGuard UDP sockets after an iOS network-path change and send keepalives using existing keys. |
| locsimWGSetConfiguration(handle, settings, settingsLength) | Apply a bounded UAPI update to a running instance. The update is not transactional if the parser rejects a partially applied update. |
| locsimWGCopyLastError() | Return a newly allocated C string containing the last non-secret error. |
| locsimWGFreeString(value) | Free a string returned by locsimWGCopyLastError. |

The settings argument is WireGuard's UAPI text, **not** a raw .conf file. Its explicit length is limited to 64 KiB and embedded NUL bytes are rejected. It contains private-key material in memory. Never log it, write it to disk, put it into GitHub, include it in diagnostics, or paste it into Copilot/chat. The bridge intentionally discards WireGuard's internal logs and sanitizes errors from UAPI parsing so configuration values are not echoed back.

The Swift caller must create and manage the socketpair, route packets, set Network Extension settings, handle DNS and MTU consistently, and call stop during provider shutdown. Those Swift integration steps are not implemented yet.

## Build and test

On a machine with Go 1.23 or later:

~~~sh
cd WireGuardBridge
go test -race ./...
go vet ./...
~~~

On macOS with Xcode command-line tools and Go installed:

~~~sh
cd WireGuardBridge
make build-ios
~~~

This creates:

- out/liblocsim-wg-bridge-ios.a
- out/liblocsim-wg-bridge-ios.h

The iOS build copies the Go toolchain into a private build directory and applies the upstream WireGuard Apple runtime patch that uses continuous time on Darwin. That matters for timers across device sleep. The copied toolchain is not committed.

The GitHub workflow runs Linux Go tests/vet and attempts an unsigned iOS arm64 C-archive build on a macOS runner. Producing this archive does not sign the LocSim app or grant Apple's Network Extension entitlement.

## Important limitations

- This is not yet integrated into project.yml or PacketTunnelProvider.swift.
- The current provider still uses the local-only routing policy with an empty WireGuard AllowedIPs list.
- This prototype does not create NEPacketTunnelNetworkSettings, install routes or DNS, parse user WireGuard configuration, create a socketpair from Swift, or dispatch packets from NEPacketTunnelFlow.
- The C ABI exposes a rebind operation for a Swift network-path monitor, but no Swift network-change monitor calls it yet.
- The Go socket bridge is not a complete proof of correct packet scheduling/backpressure under real mobile traffic. Those tests are still required.
- No physical-iPhone test has been performed.

Do not enable this in the working LocSim app until the bridge builds, its packet-flow dispatcher is implemented and tested, and the whole extension passes signed device testing.

## Source and licenses

The WireGuard Go engine is imported from the official WireGuard Go module and is distributed under its upstream MIT license. The Darwin continuous-time patch is copied from the official WireGuard Apple integration under MIT terms.

- WireGuard Apple integration: https://github.com/WireGuard/wireguard-apple
- WireGuard Go: https://github.com/WireGuard/wireguard-go
