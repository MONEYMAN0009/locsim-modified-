import Foundation

/// A CIDR network used by the combined-tunnel routing policy.
///
/// The address is stored as network-order bytes: 4 bytes for IPv4 or 16 bytes for IPv6.
/// Host bits outside the prefix are ignored when matching destinations.
public struct TunnelRoutePrefix: Equatable {
    public enum ValidationError: Error, Equatable {
        case unsupportedAddressLength
        case invalidPrefixLength
        case invalidCIDR
    }

    public let networkAddress: [UInt8]
    public let prefixLength: Int

    public init(address: [UInt8], prefixLength: Int) throws {
        guard address.count == 4 || address.count == 16 else {
            throw ValidationError.unsupportedAddressLength
        }
        guard (0...(address.count * 8)).contains(prefixLength) else {
            throw ValidationError.invalidPrefixLength
        }
        self.networkAddress = address
        self.prefixLength = prefixLength
    }

    /// Creates a prefix from a numeric CIDR string such as 192.0.2.0/24 or 2001:db8::/32.
    public init(cidr: String) throws {
        let parts = cidr.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty,
              let prefix = Int(parts[1]) else {
            throw ValidationError.invalidCIDR
        }
        let address = try TunnelIPAddress(String(parts[0]))
        try self.init(address: address.bytes, prefixLength: prefix)
    }

    public var addressFamily: TunnelAddressFamily {
        networkAddress.count == 4 ? .ipv4 : .ipv6
    }

    /// The network address with every host bit cleared.
    public var networkAddressString: String {
        let bytes = canonicalNetworkAddress
        return (try? TunnelIPAddress(bytes: bytes).addressString) ?? ""
    }

    public var cidrString: String { "\(networkAddressString)/\(prefixLength)" }

    /// A dotted IPv4 mask for Network Extension's IPv4 route initializer.
    public var ipv4SubnetMask: String? {
        guard addressFamily == .ipv4 else { return nil }
        return (try? TunnelInterfaceAddress(cidr: "\(networkAddressString)/\(prefixLength)"))?.ipv4SubnetMask
    }

    /// Returns whether an IPv4 or IPv6 address belongs to this prefix.
    public func contains(_ address: [UInt8]) -> Bool {
        guard address.count == networkAddress.count else { return false }

        let wholeBytes = prefixLength / 8
        let remainingBits = prefixLength % 8

        for index in 0..<wholeBytes where address[index] != networkAddress[index] {
            return false
        }

        guard remainingBits > 0 else { return true }
        let mask = UInt8.max << (8 - remainingBits)
        return (address[wholeBytes] & mask) == (networkAddress[wholeBytes] & mask)
    }

    private var canonicalNetworkAddress: [UInt8] {
        var result = networkAddress
        let wholeBytes = prefixLength / 8
        let remainingBits = prefixLength % 8
        if remainingBits > 0 {
            let mask = UInt8.max << (8 - remainingBits)
            result[wholeBytes] &= mask
        }
        let firstHostByte = wholeBytes + (remainingBits > 0 ? 1 : 0)
        if firstHostByte < result.count {
            for index in firstHostByte..<result.count {
                result[index] = 0
            }
        }
        return result
    }
}

/// How the combined tunnel should handle a packet read from NEPacketTunnelFlow.
///
/// This is a pure routing decision. It does not start WireGuard or operate an iOS tunnel.
public enum TunnelPacketDisposition: Equatable {
    /// Reflect the special LocSim device-to-peer TCP packet back through the packet flow.
    case loopback(Data)
    /// Hand the original IP packet to the WireGuard backend.
    case wireGuard(Data)
    /// Do not forward the packet.
    case drop
}

/// Selects between LocSim's existing local loopback path and an optional WireGuard path.
///
/// The LocSim peer host route is reserved: packets to that address are reflected only when they
/// match LocSim's existing packet rules. Malformed or unexpected traffic to that address is
/// dropped rather than leaking into a WireGuard peer, even when the VPN has a default route.
public struct TunnelPacketRoutingPolicy {
    private static let locSimPeerIPv4: [UInt8] = [10, 7, 0, 1]

    private let wireGuardAllowedIPs: [TunnelRoutePrefix]

    public init(wireGuardAllowedIPs: [TunnelRoutePrefix]) {
        self.wireGuardAllowedIPs = wireGuardAllowedIPs
    }

    /// Makes a routing decision for one raw IPv4 or IPv6 packet.
    ///
    /// IPv4 header length and total length are checked before reading the destination.
    /// IPv6 requires the complete fixed header; extension headers do not affect the destination
    /// address offset, so they can be left for the WireGuard backend to process.
    public func disposition(for packet: Data) -> TunnelPacketDisposition {
        let bytes = [UInt8](packet)
        guard let destination = Self.destinationAddress(in: bytes) else { return .drop }

        // Preserve the exact existing LocSim behavior and reserve its peer address.
        if destination == Self.locSimPeerIPv4 {
            guard let reflected = LoopbackPacket.reflected(packet) else { return .drop }
            return .loopback(reflected)
        }

        guard wireGuardAllowedIPs.contains(where: { $0.contains(destination) }) else {
            return .drop
        }
        return .wireGuard(packet)
    }

    private static func destinationAddress(in packet: [UInt8]) -> [UInt8]? {
        guard let firstByte = packet.first else { return nil }

        switch firstByte >> 4 {
        case 4:
            guard packet.count >= 20 else { return nil }
            let headerLength = Int(firstByte & 0x0F) * 4
            guard headerLength >= 20, packet.count >= headerLength else { return nil }

            let totalLength = (Int(packet[2]) << 8) | Int(packet[3])
            guard totalLength >= headerLength, totalLength <= packet.count else { return nil }
            return Array(packet[16..<20])

        case 6:
            guard packet.count >= 40 else { return nil }
            return Array(packet[24..<40])

        default:
            return nil
        }
    }
}
