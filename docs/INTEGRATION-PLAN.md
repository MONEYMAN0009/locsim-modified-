# LocSim + WireGuard integration status

**Branch:** `experiment/wireguard-socket-tun`  
**Goal:** keep LocSim GPS simulation and WireGuard VPN connectivity inside one iOS packet-tunnel provider, with one owner of packet I/O.

## Current implementation status

The combined source implementation is now present on this branch:

- The existing `PacketTunnelProvider` remains the sole reader of `NEPacketTunnelFlow`.
- The existing LocSim peer `10.7.0.1/32` remains reserved and is handled before WireGuard AllowedIPs. Valid LocSim packets keep using the original reflection helper; unexpected traffic to that peer is dropped.
- A Swift socket dispatcher transfers only WireGuard-selected IP packets to the Go engine through an AF_UNIX datagram socketpair. Decrypted packets return through Swift to `packetFlow.writePackets`.
- The custom Go TUN device adapts that socket to WireGuard Go's `tun.Device` interface.
- The iOS network settings are assembled from the profile: IPv4/IPv6 interface addresses, AllowedIPs routes, endpoint host-route exclusions, DNS and MTU.
- A network-path monitor calls the WireGuard socket rebind/keepalive operation after a usable path change.
- Stop/failure paths stop the Go engine and close the packet socket; a bounded Swift send queue fails closed on overflow.
- A Settings screen imports a standard WireGuard `.conf` file. The parser validates keys, addresses, routes, DNS, MTU, endpoints and supported directives. Unsupported hooks/directives are rejected rather than ignored.
- The private WireGuard UAPI configuration is stored in a shared Keychain item. iOS VPN preferences contain only its persistent Keychain reference and non-secret route metadata.
- The project build compiles the WireGuard Go iOS arm64 archive and links it into the packet-tunnel extension.

This is integrated source code, not merely the earlier isolated Go prototype. The feature is still experimental until the extension is signed, installed and exercised on a physical iPhone with a real WireGuard peer.

## Automated verification

Latest checked workflow on this branch:

- `swift test --package-path Packages/LocSimCore`: **120 tests passed, 0 failures**.
- Go bridge CI: formatting, `go test -race ./...`, `go vet ./...`, host C-archive build and unsigned iOS arm64 C-archive build.
- iOS project CI: Xcode project preparation, full unsigned LocSim app/extension build, warnings check and bundle validation.
- The bundle check verifies the packet-tunnel and widget extension identifiers, privacy manifests and localized resources.

An unsigned build proves source compilation and linking. It does **not** prove Apple's Network Extension entitlement is provisioned, that the app can be installed on an iPhone, or that actual VPN packets/handshakes work on a device.

## Architecture

The intended data path is:

1. iOS delivers outbound IP packets to the one LocSim packet-tunnel provider.
2. Swift's routing policy inspects the destination.
3. A valid packet for LocSim's reserved peer is reflected locally by the existing LocSim logic.
4. A packet matching WireGuard AllowedIPs is sent over the datagram socket to WireGuard Go.
5. WireGuard Go encrypts and sends it to the configured peer through its UDP bind.
6. Decrypted inbound packets are sent back over the socket and written to the same packet flow.
7. Unmatched packets are not sent to the WireGuard peer. For split-tunnel profiles they follow the ordinary network route outside the tunnel.

A separate second packet-tunnel extension is not used. Running the stock WireGuard adapter beside the existing LocSim packet reader would create competing packet ownership.

## Profile format and constraints

The importer supports the standard `[Interface]` and `[Peer]` subset used by ordinary WireGuard configuration files, including:

- Interface: `PrivateKey`, `Address`, `DNS`, `MTU`, `ListenPort`, `FwMark`.
- Peer: `PublicKey`, `PresharedKey`, `Endpoint`, `AllowedIPs`, `PersistentKeepalive`.
- IPv4 and IPv6 CIDR routes, multiple peers, comma-separated address lists and bracketed IPv6 endpoints.

It deliberately rejects unsupported settings such as shell hooks rather than silently skipping them. DNS values must be IP literals and each DNS server must be covered by a peer AllowedIPs route because the provider sends configured DNS traffic through the tunnel. IPv6 AllowedIPs routes require an IPv6 interface address. Endpoint hostnames are resolved during import; re-import the profile if the endpoint hostname later changes its address.

A working VPN still needs a valid profile for a real WireGuard server or provider. The repository does not contain a VPN server, free VPN account, endpoint, or private key.

## Security and repository hygiene

- Do not commit `.conf` files, private keys, preshared keys, pairing files, certificates, provisioning profiles or device secrets.
- Do not paste a live profile into GitHub issues, Copilot prompts, logs or chat.
- The Go bridge discards WireGuard logs and returns sanitized error text.
- The private UAPI configuration is kept in a shared Keychain item, not in the app's ordinary preferences.
- The app confirms before adding/replacing the iOS VPN configuration and explains that another active VPN may be displaced.

## Remaining validation / external requirements

The source and unsigned builds are ready for the next validation stage, but these tasks cannot be completed by GitHub CI alone:

1. A signed app and packet-tunnel extension with Apple's approved Network Extension entitlement and matching provisioning.
2. Installation on the iPhone and acceptance of the iOS VPN configuration prompt.
3. Real handshake and bidirectional internet-traffic testing with a valid WireGuard peer.
4. LocSim regression testing while the VPN is connected: pairing, DVT connection, repeated location updates, background/resume, tunnel stop, network switching, DNS, IPv4/IPv6, MTU and failure recovery.
5. A measured packet-load/backpressure test on-device.

The project owner currently has a Windows PC, no Mac and no paid Apple Developer membership. CI can build the unsigned app on a hosted Mac runner, but it cannot grant the missing entitlement or verify real iPhone runtime behavior. The working LocSim/TestFlight installation is not modified by this experimental branch.

## Zero-dollar scope

The implementation uses the repository's existing open-source code, WireGuard Go, Swift, XcodeGen and GitHub Actions. No paid VPN service, hosted database, backend or subscription is added. A user-supplied WireGuard `.conf` from a reachable server is still required to establish a VPN connection.

## Next project track

Android is intentionally separate. It requires native Android mock-location support and `VpnService`; the iOS DVT and Network Extension code cannot be reused directly.
