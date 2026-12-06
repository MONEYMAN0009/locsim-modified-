import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// A parsed personal WireGuard profile. Private-key fields are kept private and are never
/// included in descriptions or diagnostics. This parser intentionally supports the standard
/// [Interface]/[Peer] subset needed by LocSim; it rejects hooks and unknown directives.
public struct WireGuardProfile {
    public struct Endpoint {
        public let host: String
        public let port: UInt16

        public func formatted(address: String) -> String {
            let isIPv6 = WireGuardProfile.isIPAddress(address, family: AF_INET6)
            return isIPv6 ? "[\(address)]:\(port)" : "\(address):\(port)"
        }
    }

    public let addresses: [String]
    public let dnsServers: [String]
    public let allowedIPs: [String]
    public let endpoints: [Endpoint]
    public let mtu: Int

    private let privateKeyHex: String
    private let listenPort: UInt16?
    private let fwmark: UInt32?
    private let peers: [Peer]

    private struct Peer {
        let publicKeyHex: String
        let presharedKeyHex: String?
        let endpoint: Endpoint
        let allowedIPs: [String]
        let persistentKeepalive: UInt16?
    }

    public enum ProfileError: Error, Equatable, LocalizedError {
        case invalidSyntax
        case unknownDirective(String)
        case missingValue(String)
        case invalidValue(String)
        case unresolvedEndpoint(String)

        public var errorDescription: String? {
            switch self {
            case .invalidSyntax:
                return "The WireGuard profile has invalid section or key syntax."
            case .unknownDirective(let key):
                return "The WireGuard setting '\(key)' is not supported by this profile importer."
            case .missingValue(let key):
                return "The WireGuard profile is missing \(key)."
            case .invalidValue(let key):
                return "The WireGuard value for \(key) is invalid."
            case .unresolvedEndpoint(let host):
                return "The WireGuard endpoint '\(host)' could not be resolved. Check the hostname or network connection."
            }
        }
    }

    /// Parses one WireGuard .conf file without logging or echoing key material.
    public static func parse(_ text: String) throws -> WireGuardProfile {
        guard text.utf8.count <= 64 * 1024 else { throw ProfileError.invalidValue("Profile size") }
        enum Section {
            case none
            case interface
            case peer(Int)
        }

        var section = Section.none
        var interfaceValues: [String: [String]] = [:]
        var peerValues: [[String: [String]]] = []

        let interfaceKeys: Set<String> = [
            "privatekey", "address", "dns", "mtu", "listenport", "fwmark"
        ]
        let peerKeys: Set<String> = [
            "publickey", "presharedkey", "allowedips", "endpoint", "persistentkeepalive"
        ]
        let repeatedKeys: Set<String> = ["address", "dns", "allowedips"]

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }

            if line.hasPrefix("[") && line.hasSuffix("]") {
                let name = line.dropFirst().dropLast().trimmingCharacters(in: .whitespaces).lowercased()
                if name == "interface" {
                    guard case .none = section, interfaceValues.isEmpty, peerValues.isEmpty else {
                        throw ProfileError.invalidSyntax
                    }
                    section = .interface
                } else if name == "peer" {
                    guard case .interface = section else { throw ProfileError.invalidSyntax }
                    peerValues.append([:])
                    section = .peer(peerValues.count - 1)
                } else {
                    throw ProfileError.invalidSyntax
                }
                continue
            }

            guard let separator = line.firstIndex(of: "=") else {
                throw ProfileError.invalidSyntax
            }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !value.isEmpty else { throw ProfileError.invalidSyntax }

            switch section {
            case .none:
                throw ProfileError.invalidSyntax
            case .interface:
                guard interfaceKeys.contains(key) else { throw ProfileError.unknownDirective(key) }
                if !repeatedKeys.contains(key), interfaceValues[key] != nil {
                    throw ProfileError.invalidValue(key)
                }
                interfaceValues[key, default: []].append(contentsOf: repeatedKeys.contains(key) ? value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } : [value])
            case .peer(let index):
                guard peerKeys.contains(key) else { throw ProfileError.unknownDirective(key) }
                if !repeatedKeys.contains(key), peerValues[index][key] != nil {
                    throw ProfileError.invalidValue(key)
                }
                peerValues[index][key, default: []].append(contentsOf: repeatedKeys.contains(key) ? value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } : [value])
            }
        }

        guard !interfaceValues.isEmpty, !peerValues.isEmpty else { throw ProfileError.invalidSyntax }
        guard let privateKey = interfaceValues["privatekey"]?.first else { throw ProfileError.missingValue("PrivateKey") }
        let privateKeyHex = try keyHex(privateKey, field: "PrivateKey")

        let addresses = interfaceValues["address"] ?? []
        guard !addresses.isEmpty else { throw ProfileError.missingValue("Address") }
        for address in addresses where !isValidPrefix(address) {
            throw ProfileError.invalidValue("Address")
        }

        let dns = interfaceValues["dns"] ?? []
        for server in dns where !isIPAddress(server, family: AF_INET) && !isIPAddress(server, family: AF_INET6) {
            throw ProfileError.invalidValue("DNS")
        }

        let mtu = try interfaceValues["mtu"]?.first.map { value -> Int in
            guard let number = Int(value), (576...65_535).contains(number) else {
                throw ProfileError.invalidValue("MTU")
            }
            return number
        } ?? 1280

        let listenPort = try interfaceValues["listenport"]?.first.map { value -> UInt16 in
            guard let number = UInt16(value) else { throw ProfileError.invalidValue("ListenPort") }
            return number
        }
        let fwmark = try interfaceValues["fwmark"]?.first.map { value -> UInt32 in
            let number: UInt64?
            if value.lowercased().hasPrefix("0x") {
                number = UInt64(value.dropFirst(2), radix: 16)
            } else {
                number = UInt64(value)
            }
            guard let number, number <= UInt32.max else { throw ProfileError.invalidValue("FwMark") }
            return UInt32(number)
        }

        var peers: [Peer] = []
        for values in peerValues {
            guard let publicKey = values["publickey"]?.first else { throw ProfileError.missingValue("PublicKey") }
            let publicKeyHex = try keyHex(publicKey, field: "PublicKey")
            let preshared = try values["presharedkey"]?.first.map { try keyHex($0, field: "PresharedKey") }
            guard let endpointValue = values["endpoint"]?.first else { throw ProfileError.missingValue("Endpoint") }
            let endpoint = try parseEndpoint(endpointValue)
            let allowed = values["allowedips"] ?? []
            guard !allowed.isEmpty else { throw ProfileError.missingValue("AllowedIPs") }
            for prefix in allowed where !isValidPrefix(prefix) {
                throw ProfileError.invalidValue("AllowedIPs")
            }
            let keepalive = try values["persistentkeepalive"]?.first.map { value -> UInt16 in
                guard let number = UInt16(value) else { throw ProfileError.invalidValue("PersistentKeepalive") }
                return number
            }
            peers.append(Peer(
                publicKeyHex: publicKeyHex,
                presharedKeyHex: preshared,
                endpoint: endpoint,
                allowedIPs: allowed,
                persistentKeepalive: keepalive
            ))
        }

        let allowedIPValues = peers.flatMap(\\.allowedIPs)
        let allowedPrefixes = try allowedIPValues.map(parsePrefix)
        for server in dns {
            guard let serverAddress = addressBytes(server),
                  allowedPrefixes.contains(where: { $0.contains(serverAddress) }) else {
                throw ProfileError.invalidValue("DNS server must be covered by AllowedIPs")
            }
        }
        let hasIPv6Route = allowedPrefixes.contains { $0.networkAddress.count == 16 }
        let hasIPv6Address = addresses.contains {
            guard let slash = $0.lastIndex(of: "/") else { return false }
            return addressBytes(String($0[..<slash]))?.count == 16
        }
        guard !hasIPv6Route || hasIPv6Address else {
            throw ProfileError.invalidValue("IPv6 AllowedIPs requires an IPv6 interface Address")
        }

        return WireGuardProfile(
            addresses: addresses,
            dnsServers: dns,
            allowedIPs: allowedIPValues,
            endpoints: peers.map(\\.endpoint),
            mtu: mtu,
            privateKeyHex: privateKeyHex,
            listenPort: listenPort,
            fwmark: fwmark,
            peers: peers
        )
    }

    /// Builds WireGuard Go's UAPI text using one resolved numeric IP per peer endpoint.
    /// The resulting string contains private-key material and must only be passed to the
    /// Network Extension/Go bridge; never log it or store it in ordinary app preferences.
    public func makeUAPI(resolvedEndpointAddresses: [String]) throws -> String {
        guard resolvedEndpointAddresses.count == peers.count else {
            throw ProfileError.invalidValue("Endpoint resolution")
        }

        var lines = ["private_key=\(privateKeyHex)"]
        if let listenPort { lines.append("listen_port=\(listenPort)") }
        if let fwmark, fwmark != 0 { lines.append("fwmark=\(fwmark)") }
        lines.append("replace_peers=true")

        for (peer, address) in zip(peers, resolvedEndpointAddresses) {
            guard Self.isIPAddress(address, family: AF_INET) || Self.isIPAddress(address, family: AF_INET6) else {
                throw ProfileError.unresolvedEndpoint(peer.endpoint.host)
            }
            lines.append("public_key=\(peer.publicKeyHex)")
            if let preshared = peer.presharedKeyHex { lines.append("preshared_key=\(preshared)") }
            lines.append("endpoint=\(peer.endpoint.formatted(address: address))")
            lines.append("replace_allowed_ips=true")
            lines.append(contentsOf: peer.allowedIPs.map { "allowed_ip=\($0)" })
            if let keepalive = peer.persistentKeepalive {
                lines.append("persistent_keepalive_interval=\(keepalive)")
            }
        }
        let result = lines.joined(separator: "\n") + "\n\n"
        guard result.utf8.count <= 64 * 1024 else { throw ProfileError.invalidValue("Profile size") }
        return result
    }

    /// Checks whether a string is an IPv4 or IPv6 literal.
    public static func isIPAddress(_ value: String, family: Int32) -> Bool {
        var v4 = in_addr()
        var v6 = in6_addr()
        if family == AF_INET {
            return value.withCString { inet_pton(AF_INET, $0, &v4) == 1 }
        }
        if family == AF_INET6 {
            return value.withCString { inet_pton(AF_INET6, $0, &v6) == 1 }
        }
        return false
    }

    private static func keyHex(_ value: String, field: String) throws -> String {
        guard let data = Data(base64Encoded: value), data.count == 32 else {
            throw ProfileError.invalidValue(field)
        }
        return data.map { String(format: "%02x", $0) }.joined()
    }

    private static func parseEndpoint(_ value: String) throws -> Endpoint {
        let host: String
        let portText: Substring
        if value.hasPrefix("[") {
            guard let closing = value.firstIndex(of: "]"),
                  value.index(after: closing) < value.endIndex,
                  value[value.index(after: closing)] == ":" else {
                throw ProfileError.invalidValue("Endpoint")
            }
            host = String(value[value.index(after: value.startIndex)..<closing])
            portText = value[value.index(closing, offsetBy: 2)...]
        } else {
            guard let separator = value.lastIndex(of: ":"), !value[..<separator].contains(":") else {
                throw ProfileError.invalidValue("Endpoint")
            }
            host = String(value[..<separator])
            portText = value[value.index(after: separator)...]
        }
        guard !host.isEmpty, let port = UInt16(portText), port > 0 else {
            throw ProfileError.invalidValue("Endpoint")
        }
        return Endpoint(host: host, port: port)
    }

    private static func parsePrefix(_ value: String) throws -> TunnelRoutePrefix {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let prefixLength = Int(parts[1]),
              let address = addressBytes(String(parts[0])) else {
            throw ProfileError.invalidValue("AllowedIPs")
        }
        do {
            return try TunnelRoutePrefix(address: address, prefixLength: prefixLength)
        } catch {
            throw ProfileError.invalidValue("AllowedIPs")
        }
    }

    private static func addressBytes(_ value: String) -> [UInt8]? {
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
    private static func isValidPrefix(_ value: String) -> Bool {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let prefix = Int(parts[1]) else { return false }
        if isIPAddress(String(parts[0]), family: AF_INET) { return (0...32).contains(prefix) }
        if isIPAddress(String(parts[0]), family: AF_INET6) { return (0...128).contains(prefix) }
        return false
    }
}
