import Darwin
import Foundation
import LocSimCore
import NetworkExtension

/// Stores only the active, parsed profile in iOS's VPN provider configuration. The .conf file
/// itself is never copied into Documents, UserDefaults, logs, or the Git repository.
enum WireGuardProfileStore {
    private static var providerIdentifier: String {
        (Bundle.main.bundleIdentifier ?? "com.rockykln.locsim") + ".tunnel"
    }

    private enum Key {
        static let uapi = "locsim.wg.uapi"
        static let addresses = "locsim.wg.addresses"
        static let allowedIPs = "locsim.wg.allowedIPs"
        static let dns = "locsim.wg.dns"
        static let endpointIPs = "locsim.wg.endpointIPs"
        static let mtu = "locsim.wg.mtu"
    }

    static func makeProviderConfiguration(from data: Data) throws -> [String: Any] {
        guard let text = String(data: data, encoding: .utf8) else {
            throw WireGuardProfile.ProfileError.invalidSyntax
        }
        let profile = try WireGuardProfile.parse(text)
        let resolvedEndpoints = try profile.endpoints.map { try resolve(host: $0.host) }
        let uapi = try profile.makeUAPI(resolvedEndpointAddresses: resolvedEndpoints)

        // This dictionary is handed directly to NETunnelProviderManager. Never persist it in
        // UserDefaults or include it in diagnostics; the UAPI string contains private-key bytes.
        return [
            Key.uapi: uapi,
            Key.addresses: profile.addresses,
            Key.allowedIPs: profile.allowedIPs,
            Key.dns: profile.dnsServers,
            Key.endpointIPs: resolvedEndpoints,
            Key.mtu: NSNumber(value: profile.mtu)
        ]
    }

    static func save(_ providerConfiguration: [String: Any]) async throws {
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        let own = managers.first { manager in
            (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerIdentifier
        }
        let manager = own ?? NETunnelProviderManager()
        let tunnelProtocol = (manager.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        tunnelProtocol.providerBundleIdentifier = providerIdentifier
        tunnelProtocol.serverAddress = "This iPhone"
        tunnelProtocol.providerConfiguration = providerConfiguration
        manager.protocolConfiguration = tunnelProtocol
        manager.localizedDescription = "LocSim"
        manager.isOnDemandEnabled = false
        manager.isEnabled = true

        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()
    }

    static func remove() async throws {
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        guard let manager = managers.first(where: { manager in
            (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerIdentifier
        }) else { return }
        guard let tunnelProtocol = manager.protocolConfiguration as? NETunnelProviderProtocol else { return }
        tunnelProtocol.providerConfiguration = nil
        manager.protocolConfiguration = tunnelProtocol
        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()
    }

    static func isInstalled() async -> Bool {
        let managers = try? await NETunnelProviderManager.loadAllFromPreferences()
        guard let manager = managers?.first(where: { manager in
            (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerIdentifier
        }) else { return false }
        let configuration = (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        return configuration?[Key.uapi] is String
    }

    private static func resolve(host: String) throws -> String {
        if WireGuardProfile.isIPAddress(host, family: AF_INET)
            || WireGuardProfile.isIPAddress(host, family: AF_INET6) {
            return host
        }

        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_protocol = IPPROTO_UDP

        var result: UnsafeMutablePointer<addrinfo>?
        let status = host.withCString { getaddrinfo($0, nil, &hints, &result) }
        guard status == 0, let first = result else {
            throw WireGuardProfile.ProfileError.unresolvedEndpoint(host)
        }
        defer { freeaddrinfo(first) }

        var resolved: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor?.pointee {
            if entry.ai_family == AF_INET, let socketAddress = entry.ai_addr {
                var address = UnsafeRawPointer(socketAddress)
                    .assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &address, &buffer, socklen_t(buffer.count)) != nil {
                    let value = String(cString: buffer)
                    if !resolved.contains(value) { resolved.append(value) }
                }
            } else if entry.ai_family == AF_INET6, let socketAddress = entry.ai_addr {
                var address = UnsafeRawPointer(socketAddress)
                    .assumingMemoryBound(to: sockaddr_in6.self).pointee.sin6_addr
                var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                if inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count)) != nil {
                    let value = String(cString: buffer)
                    if !resolved.contains(value) { resolved.append(value) }
                }
            }
            cursor = entry.ai_next
        }

        guard let firstAddress = resolved.first else {
            throw WireGuardProfile.ProfileError.unresolvedEndpoint(host)
        }
        return firstAddress
    }
}
