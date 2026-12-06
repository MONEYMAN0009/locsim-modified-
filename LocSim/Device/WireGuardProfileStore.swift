import Darwin
import Foundation
import LocSimCore
import NetworkExtension

/// Imports a WireGuard profile, stores its secret UAPI in the shared Keychain, and saves only
/// non-secret routing metadata in iOS's VPN provider configuration. The .conf file is never
/// copied into Documents, UserDefaults, logs, or the Git repository.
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

        // The UAPI value is temporary import data. save() removes it and stores it in Keychain.
        return [
            Key.uapi: uapi,
            Key.addresses: profile.addresses,
            Key.allowedIPs: profile.allowedIPs,
            Key.dns: profile.dnsServers,
            Key.endpointIPs: resolvedEndpoints,
            Key.mtu: NSNumber(value: profile.mtu)
        ]
    }

    static func save(_ importedConfiguration: [String: Any]) async throws {
        var safeConfiguration = importedConfiguration
        guard let uapi = safeConfiguration.removeValue(forKey: Key.uapi) as? String, !uapi.isEmpty else {
            throw WireGuardProfile.ProfileError.invalidValue("Secure profile storage")
        }

        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        let own = managers.first { manager in
            (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerIdentifier
        }
        let manager = own ?? NETunnelProviderManager()
        let tunnelProtocol = (manager.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        let previousReference = tunnelProtocol.passwordReference
        guard let newReference = WireGuardProfileKeychain.store(uapi) else {
            throw WireGuardProfile.ProfileError.invalidValue("Secure profile storage")
        }

        tunnelProtocol.providerBundleIdentifier = providerIdentifier
        tunnelProtocol.serverAddress = "This iPhone"
        tunnelProtocol.passwordReference = newReference
        // Only non-secret route metadata is stored in providerConfiguration.
        tunnelProtocol.providerConfiguration = safeConfiguration
        manager.protocolConfiguration = tunnelProtocol
        manager.localizedDescription = "LocSim"
        manager.isOnDemandEnabled = false
        manager.isEnabled = true

        do {
            try await manager.saveToPreferences()
        } catch {
            WireGuardProfileKeychain.remove(newReference)
            throw error
        }

        if let previousReference, previousReference != newReference {
            WireGuardProfileKeychain.remove(previousReference)
        }
        try await manager.loadFromPreferences()
    }

    static func remove() async throws {
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        guard let manager = managers.first(where: { manager in
            (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerIdentifier
        }) else { return }
        guard let tunnelProtocol = manager.protocolConfiguration as? NETunnelProviderProtocol else { return }

        let previousReference = tunnelProtocol.passwordReference
        tunnelProtocol.passwordReference = nil
        tunnelProtocol.providerConfiguration = nil
        manager.protocolConfiguration = tunnelProtocol
        try await manager.saveToPreferences()
        if let previousReference {
            WireGuardProfileKeychain.remove(previousReference)
        }
        try await manager.loadFromPreferences()
    }

    static func isInstalled() async -> Bool {
        let managers = try? await NETunnelProviderManager.loadAllFromPreferences()
        guard let manager = managers?.first(where: { manager in
            (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerIdentifier
        }),
        let reference = (manager.protocolConfiguration as? NETunnelProviderProtocol)?.passwordReference else {
            return false
        }
        return WireGuardProfileKeychain.load(reference) != nil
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
