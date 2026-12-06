import Foundation

/// A validated WireGuard .conf profile converted to the WireGuard Go UAPI consumed by the bridge.
///
/// The UAPI string includes private-key material. Callers must keep it in memory only as long as
/// necessary, must never log it, and must never place it in source control or diagnostics.
public struct WireGuardProfile {
    public enum ValidationError: Error, Equatable, LocalizedError {
        case missingInterfaceSection
        case duplicateInterfaceSection
        case peerBeforeInterface
        case missingValue(String)
        case duplicateValue(String)
        case unsupportedSection
        case unsupportedSetting(String)
        case invalidKey
        case invalidNumber(String)
        case invalidAddress(String)
        case invalidEndpoint
        case peerHasNoAllowedIPs
        case noPeers
        case noInterfaceAddresses
        case routeFamilyMissingAddress
        case dnsServerOutsideAllowedIPs

        public var errorDescription: String? {
            switch self {
            case .missingInterfaceSection: return "The profile needs one [Interface] section."
            case .duplicateInterfaceSection: return "The profile must contain only one [Interface] section."
            case .peerBeforeInterface: return "The [Interface] section must come before every [Peer] section."
            case .missingValue(let key): return "A required WireGuard setting is missing: \(key)."
            case .duplicateValue(let key): return "A WireGuard setting appears more than once: \(key)."
            case .unsupportedSection: return "The profile contains an unsupported section."
            case .unsupportedSetting(let key): return "This profile uses an unsupported setting: \(key)."
            case .invalidKey: return "A WireGuard key is invalid. Keys must be base64-encoded 32-byte values."
            case .invalidNumber(let key): return "A numeric WireGuard setting is invalid: \(key)."
            case .invalidAddress(let value): return "An IP address or CIDR value is invalid: \(value)."
            case .invalidEndpoint: return "A peer endpoint must be a valid host and UDP port."
            case .peerHasNoAllowedIPs: return "Every [Peer] section needs at least one AllowedIPs entry."
            case .noPeers: return "The profile needs at least one [Peer] section."
            case .noInterfaceAddresses: return "The [Interface] section needs at least one Address."
            case .routeFamilyMissingAddress: return "Each IP family in AllowedIPs also needs an Address in [Interface]."
            case .dnsServerOutsideAllowedIPs: return "Each DNS server must be covered by a peer's AllowedIPs route."
            }
        }
    }

    public struct Endpoint: Equatable {
        public let host: String
        public let port: UInt16

        public var uapiValue: String {
            let formattedHost = host.contains(":") ? "[\(host)]" : host
            return "\(formattedHost):\(port)"
        }
    }

    public let interfaceAddresses: [TunnelInterfaceAddress]
    public let dnsServers: [TunnelIPAddress]
    public let allowedIPs: [TunnelRoutePrefix]
    public let endpoints: [Endpoint]
    public let mtu: Int
    public let peerCount: Int
    public let uapiConfiguration: String

    /// Parses common WireGuard configuration fields. Script hooks such as PostUp are rejected.
    public init(configuration: String) throws {
        struct Section {
            let name: String
            var values: [String: [String]] = [:]
        }

        var sections: [Section] = []
        var currentSection: Int?

        for rawLine in configuration.components(separatedBy: .newlines) {
            let lineWithoutComment = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let line = lineWithoutComment.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix(";") { continue }

            if line.hasPrefix("[") && line.hasSuffix("]") {
                let name = line.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard name == "interface" || name == "peer" else {
                    throw ValidationError.unsupportedSection
                }
                if name == "interface" {
                    guard sections.isEmpty else { throw ValidationError.duplicateInterfaceSection }
                    sections.append(Section(name: name))
                    currentSection = sections.count - 1
                } else {
                    guard sections.first?.name == "interface" else {
                        throw ValidationError.peerBeforeInterface
                    }
                    sections.append(Section(name: name))
                    currentSection = sections.count - 1
                }
                continue
            }

            guard let index = currentSection,
                  let separator = line.firstIndex(of: "=") else {
                throw ValidationError.unsupportedSetting("line")
            }
            let key = line[..<separator].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !value.isEmpty else {
                throw ValidationError.invalidNumber(key.isEmpty ? "setting" : key)
            }
            sections[index].values[key, default: []].append(value)
        }

        guard let interfaceIndex = sections.firstIndex(where: { $0.name == "interface" }) else {
            throw ValidationError.missingInterfaceSection
        }
        let interface = sections[interfaceIndex]
        let peers = sections.filter { $0.name == "peer" }
        guard !peers.isEmpty else { throw ValidationError.noPeers }

        let interfaceKeys: Set<String> = [
            "privatekey", "address", "dns", "mtu", "listenport", "fwmark", "table", "saveconfig"
        ]
        let peerKeys: Set<String> = [
            "publickey", "presharedkey", "allowedips", "endpoint", "persistentkeepalive"
        ]
        for (index, section) in sections.enumerated() {
            let allowed = index == interfaceIndex ? interfaceKeys : peerKeys
            for key in section.values.keys where !allowed.contains(key) {
                throw ValidationError.unsupportedSetting(key)
            }
        }

        func single(_ key: String, in section: Section, required: Bool = false) throws -> String? {
            let values = section.values[key] ?? []
            guard values.count <= 1 else { throw ValidationError.duplicateValue(key) }
            guard let value = values.first else {
                if required { throw ValidationError.missingValue(key) }
                return nil
            }
            return value
        }

        func list(_ key: String, in section: Section) -> [String] {
            (section.values[key] ?? []).flatMap { value in
                value.split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        }

        func keyHex(_ value: String) throws -> String {
            guard let data = Data(base64Encoded: value), data.count == 32 else {
                throw ValidationError.invalidKey
            }
            return data.map { String(format: "%02x", $0) }.joined()
        }

        func parseInteger(_ value: String, key: String, range: ClosedRange<Int>) throws -> Int {
            guard let result = Int(value), range.contains(result) else {
                throw ValidationError.invalidNumber(key)
            }
            return result
        }

        let privateKey = try keyHex(single("privatekey", in: interface, required: true)!)
        var uapiLines = ["private_key=\(privateKey)"]

        if let listenPort = try single("listenport", in: interface) {
            let port = try parseInteger(listenPort, key: "ListenPort", range: 0...65535)
            if port > 0 { uapiLines.append("listen_port=\(port)") }
        }
        if let fwmark = try single("fwmark", in: interface) {
            let value: UInt32?
            if fwmark.lowercased().hasPrefix("0x") {
                value = UInt32(fwmark.dropFirst(2), radix: 16)
            } else {
                value = UInt32(fwmark)
            }
            guard let value else { throw ValidationError.invalidNumber("FwMark") }
            uapiLines.append("fwmark=\(value)")
        }
        if let table = try single("table", in: interface), !["auto", "off"].contains(table.lowercased()) {
            throw ValidationError.unsupportedSetting("Table")
        }
        if let saveConfig = try single("saveconfig", in: interface), saveConfig.lowercased() != "false" {
            throw ValidationError.unsupportedSetting("SaveConfig")
        }

        let addressStrings = list("address", in: interface)
        guard !addressStrings.isEmpty else { throw ValidationError.noInterfaceAddresses }
        var addresses: [TunnelInterfaceAddress] = []
        for value in addressStrings {
            do {
                addresses.append(try TunnelInterfaceAddress(cidr: value))
            } catch {
                throw ValidationError.invalidAddress(value)
            }
        }
        guard Set(addresses.map(\.cidr)).count == addresses.count else {
            throw ValidationError.invalidAddress("duplicate interface address")
        }

        let dnsStrings = list("dns", in: interface)
        var dnsServers: [TunnelIPAddress] = []
        for value in dnsStrings {
            do {
                dnsServers.append(try TunnelIPAddress(value))
            } catch {
                throw ValidationError.invalidAddress(value)
            }
        }

        let mtu: Int
        if let mtuValue = try single("mtu", in: interface) {
            mtu = try parseInteger(mtuValue, key: "MTU", range: 576...65535)
        } else {
            mtu = 1280
        }

        uapiLines.append("replace_peers=true")
        var routePrefixes: [TunnelRoutePrefix] = []
        var endpoints: [Endpoint] = []

        for peer in peers {
            let publicKey = try keyHex(single("publickey", in: peer, required: true)!)
            uapiLines.append("public_key=\(publicKey)")

            if let preshared = try single("presharedkey", in: peer) {
                uapiLines.append("preshared_key=\(try keyHex(preshared))")
            }
            if let endpointValue = try single("endpoint", in: peer) {
                let endpoint = try Self.parseEndpoint(endpointValue)
                endpoints.append(endpoint)
                uapiLines.append("endpoint=\(endpoint.uapiValue)")
            }
            if let keepaliveValue = try single("persistentkeepalive", in: peer) {
                let keepalive = try parseInteger(keepaliveValue, key: "PersistentKeepalive", range: 0...65535)
                uapiLines.append("persistent_keepalive_interval=\(keepalive)")
            }

            let allowedStrings = list("allowedips", in: peer)
            guard !allowedStrings.isEmpty else { throw ValidationError.peerHasNoAllowedIPs }
            uapiLines.append("replace_allowed_ips=true")
            for value in allowedStrings {
                let prefix: TunnelRoutePrefix
                do {
                    prefix = try TunnelRoutePrefix(cidr: value)
                } catch {
                    throw ValidationError.invalidAddress(value)
                }
                if !routePrefixes.contains(prefix) { routePrefixes.append(prefix) }
                uapiLines.append("allowed_ip=\(prefix.cidrString)")
            }
        }

        let interfaceFamilies = Set(addresses.map { $0.address.family })
        guard routePrefixes.allSatisfy({ interfaceFamilies.contains($0.addressFamily) }) else {
            throw ValidationError.routeFamilyMissingAddress
        }
        for dns in dnsServers {
            guard routePrefixes.contains(where: { $0.addressFamily == dns.family && $0.contains(dns.bytes) }) else {
                throw ValidationError.dnsServerOutsideAllowedIPs
            }
        }

        if routePrefixes.contains(where: { $0.addressFamily == .ipv6 }), mtu < 1280 {
            throw ValidationError.invalidNumber("MTU")
        }

        interfaceAddresses = addresses
        self.dnsServers = dnsServers
        allowedIPs = routePrefixes
        self.endpoints = endpoints
        self.mtu = mtu
        peerCount = peers.count
        uapiConfiguration = uapiLines.joined(separator: "\n") + "\n"
    }

    /// Plist-safe values stored on the existing LocSim VPN configuration. The UAPI string contains
    /// the private key; it is deliberately not included in logs, user-facing summaries or Git.
    public var providerConfiguration: [String: Any] {
        [
            "locsim.wireguard.enabled": true,
            "locsim.wireguard.uapi": uapiConfiguration,
            "locsim.wireguard.addresses": interfaceAddresses.map(\.cidr),
            "locsim.wireguard.allowedIPs": allowedIPs.map(\.cidrString),
            "locsim.wireguard.dnsServers": dnsServers.map(\.addressString),
            "locsim.wireguard.endpoints": endpoints.map(\.uapiValue),
            "locsim.wireguard.mtu": mtu,
            "locsim.wireguard.peerCount": peerCount
        ]
    }

    private static func parseEndpoint(_ value: String) throws -> Endpoint {
        let host: String
        let portValue: Substring

        if value.hasPrefix("[") {
            guard let closing = value.firstIndex(of: "]"),
                  value.index(after: closing) < value.endIndex,
                  value[value.index(after: closing)] == ":" else {
                throw ValidationError.invalidEndpoint
            }
            host = String(value[value.index(after: value.startIndex)..<closing])
            portValue = value[value.index(closing, offsetBy: 2)...]
            guard let address = try? TunnelIPAddress(host), address.family == .ipv6 else {
                throw ValidationError.invalidEndpoint
            }
        } else {
            guard let separator = value.lastIndex(of: ":"),
                  value[..<separator].contains(":") == false else {
                throw ValidationError.invalidEndpoint
            }
            host = String(value[..<separator])
            portValue = value[value.index(after: separator)...]
            guard isValidHost(host) else { throw ValidationError.invalidEndpoint }
        }

        guard let port = UInt16(portValue), port > 0 else {
            throw ValidationError.invalidEndpoint
        }
        return Endpoint(host: host, port: port)
    }

    private static func isValidHost(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        if (try? TunnelIPAddress(value)) != nil { return true }
        guard value.utf8.count <= 253 else { return false }
        let labels = value.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty else { return false }
        return labels.allSatisfy { label in
            guard !label.isEmpty, label.count <= 63,
                  label.first != "-", label.last != "-" else {
                return false
            }
            return label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}
