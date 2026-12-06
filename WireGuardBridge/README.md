# WireGuard Go bridge for LocSim

**Status:** integrated into the experimental `experiment/wireguard-socket-tun` branch and linked into the LocSim packet-tunnel extension. The unsigned app/extension build passes CI. A signed physical-iPhone VPN/GPS runtime test has not yet been possible.

## Purpose

LocSim already owns one iOS `NEPacketTunnelProvider` to reflect a small local packet flow used by its DVT location-simulation connection. The WireGuard engine must not create a competing packet reader. This bridge lets the Swift provider remain the sole owner of `NEPacketTunnelFlow` while WireGuard Go uses a custom TUN device over a connected Unix datagram socketpair.

## Packet path

1. Swift creates an AF_UNIX `SOCK_DGRAM` socketpair.
2. The Swift endpoint stays nonblocking and is managed by dispatch read/write sources.
3. The Go bridge duplicates the other endpoint and exposes it as WireGuard Go's `tun.Device`.
4. The provider reads each packet once from `NEPacketTunnelFlow` and applies `TunnelPacketRoutingPolicy`.
5. Valid LocSim packets for the reserved peer are reflected locally. Unexpected packets to that peer are dropped.
6. Packets matching WireGuard AllowedIPs are sent through the socketpair to WireGuard Go.
7. Decrypted inbound packets return over the socketpair and are written through `packetFlow.writePackets`.

This design keeps one provider and one packet-flow owner.

## Files

- `internal/packetflowtun/device.go`: validates a connected Unix datagram socket, duplicates its descriptor, preserves packet boundaries/offsets and handles shutdown.
- `cmd/bridge/main.go`: C ABI for start, stop, network rebind/keepalive, UAPI updates and sanitized non-secret errors.
- `patches/goruntime-boottime-over-monotonic.diff`: upstream Darwin runtime adjustment to use continuous time across device sleep.
- `Makefile`: host C archive and unsigned iOS arm64 C archive build.
- `.github/workflows/wireguard-bridge.yml`: Go tests/vet/host archive and macOS iOS archive CI.

Swift integration is in `LocSimTunnel/WireGuardPacketBridge.swift` and `LocSimTunnel/PacketTunnelProvider.swift`. The XcodeGen project invokes `make build-ios` for the tunnel target and links the generated static archive.

## C ABI

The generated header is produced by `go build -buildmode=c-archive`.

| Function | Purpose |
| --- | --- |
| `locsimWGStart(settings, settingsLength, socketFD, mtu)` | Starts WireGuard using bounded WireGuard UAPI text and one endpoint of a connected Unix datagram socketpair. Returns a positive handle or a negative error code. |
| `locsimWGStop(handle)` | Stops and releases the engine instance. |
| `locsimWGBumpSockets(handle)` | Rebinds UDP sockets after a network-path change and sends keepalives. |
| `locsimWGSetConfiguration(handle, settings, settingsLength)` | Applies a UAPI update. This operation is not transactional if the UAPI parser partially applies a rejected update; profile replacement currently saves a new Keychain-backed configuration and restarts the tunnel instead. |
| `locsimWGCopyLastError()` | Returns a newly allocated C string with sanitized, non-secret error text. |
| `locsimWGFreeString(value)` | Releases a string returned by `locsimWGCopyLastError`. |

The UAPI argument is not a raw `.conf` file. Its explicit length is limited to 64 KiB and embedded NUL bytes are rejected. It contains private-key material in memory. Do not log it, persist it outside the shared Keychain, commit it, add it to diagnostics, or paste it into chat/Copilot. The Go logger is discarded and configuration parser errors are sanitized.

## Build and test

On a machine with Go 1.23.12:

~~~sh
cd WireGuardBridge
gofmt -w .
go test -race ./...
go vet ./...
make build-host
~~~

On macOS with Xcode command-line tools and the iOS SDK:

~~~sh
cd WireGuardBridge
make build-ios
~~~

This produces:

- `out/liblocsim-wg-bridge-ios.a`
- `out/liblocsim-wg-bridge-ios.h`

The iOS build copies the Go toolchain into a private build directory and applies the Darwin continuous-time patch. The copied toolchain and build output are not committed.

The main LocSim XcodeGen project calls this Makefile automatically in the packet-tunnel target. GitHub Actions also runs the iOS archive job on a hosted macOS runner.

## Verification and limitations

The current branch has passed:

- Full Swift package tests: **120 tests, 0 failures**.
- Go formatting, race-enabled tests, `go vet` and host C archive.
- Unsigned iOS arm64 Go C archive and generated header.
- Full Xcode build/link of the LocSim app and packet-tunnel extension.
- Xcode bundle checks for packet-tunnel/widget extension IDs, privacy manifests and localized resources.

These are source, unit-test, static-link and bundle-structure results. They do not prove that Apple has provisioned the Network Extension entitlement, that the modified app can be installed on an iPhone, that a real WireGuard handshake completes, or that LocSim GPS simulation remains stable under live VPN traffic.

Before day-to-day use, perform signed physical-device tests for the real WireGuard endpoint, bidirectional traffic, DNS, IPv4/IPv6, MTU, full/split tunnel routes, LocSim pairing/DVT/location updates, background/resume, network changes, stop/restart and sustained packet load.

The Go bridge itself does not contain a VPN endpoint or account. A valid profile for a reachable WireGuard server/provider is required. No private keys, pairing files, signing certificates or profiles are included in the repository.

## Upstream code and license

- WireGuard Go module is pinned to commit `1e2c3e5a3c14` and is licensed under MIT.
- The Darwin runtime patch is derived from the WireGuard Apple integration (MIT).
- The Go support modules are pinned in `go.mod`; their BSD/MIT notices are recorded in `THIRD_PARTY_LICENSES.md`.

Upstream references:

- https://github.com/WireGuard/wireguard-go
- https://github.com/WireGuard/wireguard-apple
