import Foundation

public enum TunnelAddressFamily: String, Equatable {
    case ipv4
    case ipv6

    public var bitCount: Int { self == .ipv4 ? 32 : 128 }
}

/// A numeric IPv4 or IPv6 address represented as network-order bytes.
/// Host names and IPv6 zone identifiers are deliberately not accepted here.
public struct TunnelIPAddress: Equatable {
    public let bytes: [UInt8]
    public let family: TunnelAddressFamily

    public enum ValidationError: Error, Equatable {
        case invalidAddress
    }

    public init(_ value: String) throws {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains("%") else {
            throw ValidationError.invalidAddress
        }

        if value.contains(".") && !value.contains(":") {
            let parsed = Self.parseIPv4(value)
            guard let parsed else { throw ValidationError.invalidAddress }
            bytes = parsed
            family = .ipv4
            return
        }

        let parsed = Self.parseIPv6(value)
        guard let parsed else { throw ValidationError.invalidAddress }
        bytes = parsed
        family = .ipv6
    }

    public init(bytes: [UInt8]) throws {
        guard bytes.count == 4 || bytes.count == 16 else {
            throw ValidationError.invalidAddress
        }
        self.bytes = bytes
        family = bytes.count == 4 ? .ipv4 : .ipv6
    }

    public var addressString: String {
        if family == .ipv4 {
            return bytes.map(String.init).joined(separator: ".")
        }

        let groups = stride(from: 0, to: 16, by: 2).map { index in
            (UInt16(bytes[index]) << 8) | UInt16(bytes[index + 1])
        }
        return groups.map { String(format: "%04x", $0) }.joined(separator: ":")
    }

    private static func parseIPv4(_ value: String) -> [UInt8]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }

        var result: [UInt8] = []
        result.reserveCapacity(4)
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = UInt16(part), number <= 255 else {
                return nil
            }
            result.append(UInt8(number))
        }
        return result
    }

    private static func parseIPv6(_ value: String) -> [UInt8]? {
        guard value.contains(":") else { return nil }

        let halves = value.components(separatedBy: "::")
        guard halves.count <= 2 else { return nil }

        let left = parseIPv6Side(halves[0], allowIPv4Tail: halves.count == 1)
        guard let left else { return nil }

        let right: [UInt16]
        if halves.count == 2 {
            guard !halves[1].contains(".") || !halves[0].contains(".") else { return nil }
            guard let parsed = parseIPv6Side(halves[1], allowIPv4Tail: true) else { return nil }
            right = parsed
            let missing = 8 - left.count - right.count
            guard missing >= 1 else { return nil }
            let groups = left + Array(repeating: 0, count: missing) + right
            guard groups.count == 8 else { return nil }
            return groups.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }
        }

        guard left.count == 8 else { return nil }
        return left.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }
    }

    private static func parseIPv6Side(_ value: String, allowIPv4Tail: Bool) -> [UInt16]? {
        guard !value.isEmpty else { return [] }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard !parts.contains(where: \.isEmpty) else { return nil }

        var groups: [UInt16] = []
        for (index, part) in parts.enumerated() {
            if part.contains(".") {
                guard allowIPv4Tail, index == parts.count - 1,
                      let bytes = parseIPv4(String(part)) else {
                    return nil
                }
                groups.append((UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
                groups.append((UInt16(bytes[2]) << 8) | UInt16(bytes[3]))
                continue
            }

            guard part.count <= 4, part.allSatisfy({ $0.isHexDigit }),
                  let group = UInt16(part, radix: 16) else {
                return nil
            }
            groups.append(group)
        }
        return groups.count <= 8 ? groups : nil
    }
}

/// An address assigned to the inner tunnel interface, for example 10.0.0.2/32.
public struct TunnelInterfaceAddress: Equatable {
    public let address: TunnelIPAddress
    public let prefixLength: Int

    public enum ValidationError: Error, Equatable {
        case invalidCIDR
        case invalidPrefixLength
    }

    public init(cidr: String) throws {
        let parts = cidr.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty,
              let prefix = Int(parts[1]) else {
            throw ValidationError.invalidCIDR
        }

        let address = try TunnelIPAddress(String(parts[0]))
        guard (0...address.family.bitCount).contains(prefix) else {
            throw ValidationError.invalidPrefixLength
        }
        self.address = address
        prefixLength = prefix
    }

    public var cidr: String { "\(address.addressString)/\(prefixLength)" }

    /// IPv4's contiguous network mask, used by NEIPv4Settings.
    public var ipv4SubnetMask: String? {
        guard address.family == .ipv4 else { return nil }
        let mask = (0..<4).map { index -> UInt8 in
            let remaining = prefixLength - index * 8
            if remaining >= 8 { return 255 }
            if remaining <= 0 { return 0 }
            return UInt8.max << (8 - remaining)
        }
        return mask.map(String.init).joined(separator: ".")
    }
}
