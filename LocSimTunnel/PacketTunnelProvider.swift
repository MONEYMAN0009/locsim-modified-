import Darwin
import LocSimCore
import Network
import NetworkExtension

/// One packet-flow owner for both LocSim's reserved loopback flow and WireGuard.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let heartbeatQueue = DispatchQueue(label: "locsim.tunnel.heartbeat")
    private let packetQueue = DispatchQueue(label: "locsim.tunnel.packet-flow")

    private var routingPolicy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: [])
    private var wireGuardBridge: WireGuardPacketBridge?
    private var networkMonitor: NWPathMonitor?
    private var stopping = false

    // Uptime instead of wall time, which changes when the time or time zone changes.
    private var lastHeartbeat = ProcessInfo.processInfo.systemUptime
    private var watchdog: DispatchSourceTimer?

    private enum ConfigurationKey {
        static let addresses = "locsim.wg.addresses"
        static let allowedIPs = "locsim.wg.allowedIPs"
        static let dns = "locsim.wg.dns"
        static let endpointIPs = "locsim.wg.endpointIPs"
        static let mtu = "locsim.wg.mtu"
    }

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        stopping = false
        let tunnelProtocol = protocolConfiguration as? NETunnelProviderProtocol
        let providerConfiguration = tunnelProtocol?.providerConfiguration ?? [:]

        let uapi: String?
        if let reference = tunnelProtocol?.passwordReference {
            guard let storedConfiguration = WireGuardProfileKeychain.load(reference) else {
                completionHandler(Self.configurationError("The saved WireGuard profile could not be opened from Keychain. Re-import the profile."))
                return
            }
            uapi = storedConfiguration
        } else {
            uapi = nil
        }
        let addresses = providerConfiguration[ConfigurationKey.addresses] as? [String] ?? []
        let allowedIPStrings = providerConfiguration[ConfigurationKey.allowedIPs] as? [String] ?? []
        let dns = providerConfiguration[ConfigurationKey.dns] as? [String] ?? []
        let endpointIPs = providerConfiguration[ConfigurationKey.endpointIPs] as? [String] ?? []
        let mtu = (providerConfiguration[ConfigurationKey.mtu] as? NSNumber)?.intValue ?? 1280

        do {
            if let uapi {
                guard !uapi.isEmpty, !allowedIPStrings.isEmpty else {
                    throw Self.configurationError("WireGuard profile is incomplete.")
                }
                let prefixes = try allowedIPStrings.map(parsePrefix)
                routingPolicy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: prefixes)
            } else {
                // An absent profile preserves LocSim's original local-only behavior.
                routingPolicy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: [])
            }

            let settings = try makeNetworkSettings(
                hasWireGuard: uapi != nil,
                addresses: addresses,
                allowedIPs: allowedIPStrings,
                dns: dns,
                endpointIPs: endpointIPs,
                mtu: mtu
            )

            setTunnelNetworkSettings(settings) { [weak self] error in
                guard let self else { return completionHandler(self.Self.configurationError("Tunnel provider stopped during startup.")) }
                guard error == nil else { return completionHandler(error) }

                self.packetQueue.async {
                    guard !self.stopping else {
                        completionHandler(self.Self.configurationError("Tunnel provider stopped during startup."))
                        return
                    }
                    do {
                        if let uapi {
                            self.wireGuardBridge = try WireGuardPacketBridge(
                                uapiConfiguration: uapi,
                                mtu: mtu,
                                packetFlow: self.packetFlow,
                                queue: self.packetQueue,
                                onFailure: { [weak self] failure in
                                    guard let self else { return }
                                    self.cancelTunnelWithError(failure)
                                }
                            )
                            self.startNetworkMonitor()
                        }
                        self.startWatchdog()
                        self.readPackets()
                        completionHandler(nil)
                    } catch {
                        self.wireGuardBridge?.stop()
                        self.wireGuardBridge = nil
                        completionHandler(error)
                    }
                }
            }
        } catch {
            completionHandler(error)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        heartbeatQueue.async {
            self.watchdog?.cancel()
            self.watchdog = nil
        }
        packetQueue.async {
            self.stopping = true
            self.networkMonitor?.cancel()
            self.networkMonitor = nil
            self.wireGuardBridge?.stop()
            self.wireGuardBridge = nil
            completionHandler()
        }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        if messageData == TunnelAddress.heartbeat {
            heartbeatQueue.async {
                self.lastHeartbeat = ProcessInfo.processInfo.systemUptime
                // Moved on with every beat, so it never fires while LocSim keeps beating.
                self.watchdog?.schedule(
                    deadline: .now() + TunnelAddress.heartbeatTimeout,
                    leeway: .seconds(10)
                )
            }
        }
        completionHandler?(nil)
    }

    private func readPackets() {
        guard !stopping else { return }
        packetFlow.readPackets { [weak self] packets, protocols in
            guard let self else { return }
            self.packetQueue.async {
                guard !self.stopping else { return }
                var reflected: [Data] = []
                var reflectedFamilies: [NSNumber] = []

                for (packet, family) in zip(packets, protocols) {
                    let packetFamily = family.int32Value
                    guard packetFamily == AF_INET || packetFamily == AF_INET6 else { continue }

                    switch self.routingPolicy.disposition(for: packet) {
                    case .loopback(let response):
                        // LocSim's reserved IPv4 peer always wins, even over a VPN default route.
                        reflected.append(response)
                        reflectedFamilies.append(NSNumber(value: AF_INET))
                    case .wireGuard(let original):
                        // The Go engine is absent in local-only mode, in which AllowedIPs is empty.
                        self.wireGuardBridge?.send(original)
                    case .drop:
                        break
                    }
                }

                if !reflected.isEmpty {
                    self.packetFlow.writePackets(reflected, withProtocols: reflectedFamilies)
                }
                self.readPackets()
            }
        }
    }

    private func startNetworkMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            self?.packetQueue.async {
                guard let self, !self.stopping else { return }
                self.wireGuardBridge?.networkPathChanged()
            }
        }
        monitor.start(queue: packetQueue)
        networkMonitor = monitor
    }

    // Builds the routes for the one active packet tunnel. LocSim's /32 route is retained
    // regardless of WireGuard AllowedIPs; endpoint host routes bypass the tunnel to avoid loops.
    private func makeNetworkSettings(
        hasWireGuard: Bool,
        addresses: [String],
        allowedIPs: [String],
        dns: [String],
        endpointIPs: [String],
        mtu: Int
    ) throws -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: TunnelAddress.device)

        let v4Addresses = try addresses.map { try parseAddressPrefix($0) }.filter { $0.bytes.count == 4 }
        let v6Addresses = try addresses.map { try parseAddressPrefix($0) }.filter { $0.bytes.count == 16 }
        let v4Routes = try allowedIPs.map(parsePrefix).filter { $0.networkAddress.count == 4 }
        let v6Routes = try allowedIPs.map(parsePrefix).filter { $0.networkAddress.count == 16 }

        let allIPv4Addresses = [(TunnelAddress.device, 32)] + v4Addresses.map { (addressString($0.bytes), $0.prefixLength) }
        let ipv4 = NEIPv4Settings(
            addresses: allIPv4Addresses.map { $0.0 },
            subnetMasks: allIPv4Addresses.map { subnetMask($0.1, addressBytes: 4) }
        )
        let locSimRoute = NEIPv4Route(destinationAddress: TunnelAddress.peer, subnetMask: TunnelAddress.hostMask)
        ipv4.includedRoutes = [locSimRoute] + v4Routes.map {
            NEIPv4Route(destinationAddress: addressString(canonicalNetworkAddress($0)), subnetMask: subnetMask($0.prefixLength, addressBytes: 4))
        }
        let v4EndpointExclusions = endpointIPs.compactMap(parseIPAddress).filter { $0.count == 4 }
        ipv4.excludedRoutes = v4EndpointExclusions.map {
            NEIPv4Route(destinationAddress: addressString($0), subnetMask: "255.255.255.255")
        }
        if !hasWireGuard {
            // This is the exact original LocSim-only policy: everything except the peer stays outside.
            ipv4.excludedRoutes = [.default()]
        }
        settings.ipv4Settings = ipv4

        if hasWireGuard && !v6Routes.isEmpty && v6Addresses.isEmpty {
            throw Self.configurationError("The profile routes IPv6 traffic but has no IPv6 interface address.")
        }
        if hasWireGuard && (!v6Addresses.isEmpty || !v6Routes.isEmpty) {
            let ipv6 = NEIPv6Settings(
                addresses: v6Addresses.map { addressString($0.bytes) },
                networkPrefixLengths: v6Addresses.map { NSNumber(value: $0.prefixLength) }
            )
            ipv6.includedRoutes = v6Routes.map {
                NEIPv6Route(destinationAddress: addressString(canonicalNetworkAddress($0)), networkPrefixLength: NSNumber(value: $0.prefixLength))
            }
            let v6EndpointExclusions = endpointIPs.compactMap(parseIPAddress).filter { $0.count == 16 }
            ipv6.excludedRoutes = v6EndpointExclusions.map {
                NEIPv6Route(destinationAddress: addressString($0), networkPrefixLength: 128)
            }
            settings.ipv6Settings = ipv6
        }

        if hasWireGuard && !dns.isEmpty {
            let dnsSettings = NEDNSSettings(servers: dns)
            dnsSettings.matchDomains = [""]
            dnsSettings.matchDomainsNoSearch = true
            settings.dnsSettings = dnsSettings
        }
        if hasWireGuard {
            guard (576...65_535).contains(mtu) else {
                throw Self.configurationError("WireGuard MTU must be between 576 and 65535.")
            }
            settings.mtu = NSNumber(value: mtu)
        }
        return settings
    }

    private struct ParsedPrefix {
        let bytes: [UInt8]
        let prefixLength: Int
    }

    private func parseAddressPrefix(_ value: String) throws -> ParsedPrefix {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let prefixLength = Int(parts[1]), let bytes = parseIPAddress(String(parts[0])) else {
            throw Self.configurationError("Invalid WireGuard IP prefix: \\(value)")
        }
        let maximum = bytes.count * 8
        guard (0...maximum).contains(prefixLength) else {
            throw Self.configurationError("Invalid WireGuard IP prefix length: \\(value)")
        }
        return ParsedPrefix(bytes: bytes, prefixLength: prefixLength)
    }

    private func parsePrefix(_ value: String) throws -> TunnelRoutePrefix {
        let parsed = try parseAddressPrefix(value)
        return try TunnelRoutePrefix(address: parsed.bytes, prefixLength: parsed.prefixLength)
    }
    private func parseIPAddress(_ value: String) -> [UInt8]? {
        var v4 = in_addr()
        if value.withCString({ inet_pton(AF_INET, $0, &v4) }) == 1 {
            return withUnsafeBytes(of: &v4) { Array($0.prefix(4)) }
        }
        var v6 = in6_addr()
        if value.withCString({ inet_pton(AF_INET6, $0, &v6) }) == 1 {
            return withUnsafeBytes(of: &v6) { Array($0.prefix(16)) }
        }
        return nil
    }

    private func canonicalNetworkAddress(_ prefix: TunnelRoutePrefix) -> [UInt8] {
        prefix.networkAddress.enumerated().map { index, byte in
            let bits = prefix.prefixLength - index * 8
            if bits >= 8 { return byte }
            if bits <= 0 { return 0 }
            return byte & UInt8(0xFF << (8 - bits))
        }
    }

    private func addressString(_ bytes: [UInt8]) -> String {
        var buffer = [CChar](repeating: 0, count: bytes.count == 4 ? Int(INET_ADDRSTRLEN) : Int(INET6_ADDRSTRLEN))
        let family = bytes.count == 4 ? AF_INET : AF_INET6
        let result = bytes.withUnsafeBytes { raw in
            inet_ntop(family, raw.baseAddress, &buffer, socklen_t(buffer.count))
        }
        return result == nil ? "" : String(cString: buffer)
    }

    private func subnetMask(_ prefixLength: Int, addressBytes: Int) -> String {
        let mask = (0..<addressBytes).map { index -> UInt8 in
            let bits = prefixLength - index * 8
            if bits >= 8 { return 255 }
            if bits <= 0 { return 0 }
            return UInt8(0xFF << (8 - bits))
        }
        return addressString(mask)
    }

    private static func configurationError(_ description: String) -> NSError {
        NSError(domain: "LocSimWireGuard", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
    }

    // iOS keeps a tunnel running after its app was closed or suspended.
    private func startWatchdog() {
        heartbeatQueue.async { [weak self] in
            guard let self else { return }
            lastHeartbeat = ProcessInfo.processInfo.systemUptime
            let timer = DispatchSource.makeTimerSource(queue: heartbeatQueue)
            timer.schedule(deadline: .now() + TunnelAddress.heartbeatTimeout, leeway: .seconds(10))
            timer.setEventHandler { [weak self] in self?.checkHeartbeat() }
            timer.resume()
            watchdog = timer
        }
    }

    // Runs on heartbeatQueue. The deadline already follows the last beat; this check is a safety net.
    private func checkHeartbeat() {
        let left = TunnelAddress.heartbeatTimeout - (ProcessInfo.processInfo.systemUptime - lastHeartbeat)
        if left > 0 {
            watchdog?.schedule(deadline: .now() + left + 1, leeway: .seconds(10))
            return
        }
        watchdog?.cancel()
        watchdog = nil
        DispatchQueue.global().async { [weak self] in self?.cancelTunnelWithError(nil) }
    }
}
