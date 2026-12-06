import LocSimCore
import NetworkExtension

/// Connects LocSim to this device's own services. It routes nothing but the peer address,
/// talks to no server and ends itself shortly after LocSim stops sending its heartbeat.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let queue = DispatchQueue(label: "locsim.tunnel.heartbeat")
    // WireGuard is not started yet. An empty AllowedIPs list keeps this provider in its
    // existing local-only mode while using the future combined-tunnel routing seam.
    private let routingPolicy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: [])
    // Uptime instead of the wall clock, which jumps when the time or time zone changes.
    private var lastHeartbeat = ProcessInfo.processInfo.systemUptime
    private var watchdog: DispatchSourceTimer?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: TunnelAddress.device)
        let ipv4 = NEIPv4Settings(addresses: [TunnelAddress.device], subnetMasks: [TunnelAddress.hostMask])
        ipv4.includedRoutes = [NEIPv4Route(destinationAddress: TunnelAddress.peer, subnetMask: TunnelAddress.hostMask)]
        ipv4.excludedRoutes = [.default()]
        settings.ipv4Settings = ipv4

        setTunnelNetworkSettings(settings) { error in
            guard error == nil else { return completionHandler(error) }
            self.startWatchdog()
            self.readPackets()
            completionHandler(nil)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        queue.async {
            self.watchdog?.cancel()
            self.watchdog = nil
        }
        completionHandler()
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        if messageData == TunnelAddress.heartbeat {
            queue.async {
                self.lastHeartbeat = ProcessInfo.processInfo.systemUptime
                // Moved on with every beat, so it never fires while LocSim keeps beating.
                self.watchdog?.schedule(deadline: .now() + TunnelAddress.heartbeatTimeout, leeway: .seconds(10))
            }
        }
        completionHandler?(nil)
    }

    private func readPackets() {
        packetFlow.readPackets { [weak self] packets, protocols in
            guard let self else { return }
            var reflected: [Data] = []
            var families: [NSNumber] = []

            for (packet, family) in zip(packets, protocols) {
                // The currently configured local-only tunnel routes IPv4 to LocSim's peer.
                // The future WireGuard mode will add IPv6 routes and a real backend dispatcher.
                guard family.int32Value == AF_INET else { continue }

                switch routingPolicy.disposition(for: packet) {
                case .loopback(let response):
                    reflected.append(response)
                    families.append(family)
                case .wireGuard:
                    // Fail closed until a WireGuard engine is active in this same provider.
                    break
                case .drop:
                    break
                }
            }

            if !reflected.isEmpty {
                self.packetFlow.writePackets(reflected, withProtocols: families)
            }
            self.readPackets()
        }
    }

    // iOS keeps a tunnel running after its app was closed or suspended.
    private func startWatchdog() {
        queue.async { [weak self] in
            guard let self else { return }
            lastHeartbeat = ProcessInfo.processInfo.systemUptime
            let timer = DispatchSource.makeTimerSource(queue: queue)
            // One shot, moved on by each heartbeat: it only fires once the beats stop.
            timer.schedule(deadline: .now() + TunnelAddress.heartbeatTimeout, leeway: .seconds(10))
            timer.setEventHandler { [weak self] in self?.checkHeartbeat() }
            timer.resume()
            watchdog = timer
        }
    }

    // Runs on `queue`. The deadline already follows the last beat; this check is a safety net.
    private func checkHeartbeat() {
        let left = TunnelAddress.heartbeatTimeout - (ProcessInfo.processInfo.systemUptime - lastHeartbeat)
        if left > 0 {
            watchdog?.schedule(deadline: .now() + left + 1, leeway: .seconds(10))
            return
        }
        watchdog?.cancel()
        watchdog = nil
        // Not on `queue`, which stopTunnel uses.
        DispatchQueue.global().async { [weak self] in self?.cancelTunnelWithError(nil) }
    }
}
