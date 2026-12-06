import Foundation

/// Synthetic routing examples for the in-app demo. These packets are never sent to the network.
public enum TunnelPacketDemoScenario: String, CaseIterable, Hashable, Identifiable {
    case locSimReservedPeer
    case ipv4FullTunnel
    case ipv4SplitIncluded
    case ipv4SplitExcluded
    case ipv6FullTunnel
    case invalidLocSimPeer

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .locSimReservedPeer: return "LocSim local peer"
        case .ipv4FullTunnel: return "IPv4 full tunnel"
        case .ipv4SplitIncluded: return "IPv4 included in split tunnel"
        case .ipv4SplitExcluded: return "IPv4 outside split tunnel"
        case .ipv6FullTunnel: return "IPv6 full tunnel"
        case .invalidLocSimPeer: return "Unexpected LocSim-peer traffic"
        }
    }

    public var explanation: String {
        switch self {
        case .locSimReservedPeer:
            return "The reserved 10.7.0.1 peer is checked before the WireGuard default route, so valid LocSim TCP traffic stays local."
        case .ipv4FullTunnel:
            return "The destination matches 0.0.0.0/0, so this IPv4 packet is selected for WireGuard."
        case .ipv4SplitIncluded:
            return "The destination belongs to 10.42.0.0/16, so this packet is selected for WireGuard."
        case .ipv4SplitExcluded:
            return "The destination is outside 10.0.0.0/8. It is not sent to WireGuard; a packet that unexpectedly reaches the provider boundary is dropped."
        case .ipv6FullTunnel:
            return "The destination matches ::/0, so this IPv6 packet is selected for WireGuard."
        case .invalidLocSimPeer:
            return "Traffic to the reserved LocSim peer that does not match LocSim's TCP reflection rules is dropped, even when WireGuard has a default route."
        }
    }

    public var sourceAddress: String {
        switch self {
        case .locSimReservedPeer, .invalidLocSimPeer: return "10.7.0.0"
        case .ipv6FullTunnel: return "2001:db8::2"
        case .ipv4FullTunnel, .ipv4SplitIncluded, .ipv4SplitExcluded: return "192.0.2.10"
        }
    }

    public var destinationAddress: String {
        switch self {
        case .locSimReservedPeer, .invalidLocSimPeer: return "10.7.0.1"
        case .ipv4FullTunnel, .ipv4SplitExcluded: return "8.8.8.8"
        case .ipv4SplitIncluded: return "10.42.5.6"
        case .ipv6FullTunnel: return "2606:4700:4700::1111"
        }
    }

    public var allowedIPs: [String] {
        switch self {
        case .locSimReservedPeer, .invalidLocSimPeer, .ipv4FullTunnel:
            return ["0.0.0.0/0", "::/0"]
        case .ipv4SplitIncluded, .ipv4SplitExcluded:
            return ["10.0.0.0/8"]
        case .ipv6FullTunnel:
            return ["::/0"]
        }
    }
}

/// Result from applying the production packet-routing policy to one synthetic example packet.
public struct TunnelPacketDemoResult {
    public let scenario: TunnelPacketDemoScenario
    public let disposition: TunnelPacketDisposition

    public var outcomeTitle: String {
        switch disposition {
        case .loopback:
            return "Handled locally by LocSim"
        case .wireGuard:
            return "Forwarded to WireGuard"
        case .drop:
            return "Blocked at the tunnel boundary"
        }
    }

    public var outcomeDetail: String {
        switch disposition {
        case .loopback:
            return "The packet is reflected to the local LocSim peer. It is not encrypted or sent to a VPN server."
        case .wireGuard:
            return "The packet is handed to the WireGuard engine for encryption and transmission to the configured peer."
        case .drop:
            return "The packet is not forwarded to WireGuard. This fail-closed rule prevents unexpected traffic from leaking through the wrong path."
        }
    }
}

/// Runs the same routing policy used by PacketTunnelProvider, with fixed synthetic packets.
public enum TunnelPacketDemo {
    public static func evaluate(_ scenario: TunnelPacketDemoScenario) throws -> TunnelPacketDemoResult {
        let packet: Data
        let routes: [TunnelRoutePrefix]

        switch scenario {
        case .locSimReservedPeer:
            packet = ipv4Packet(source: [10, 7, 0, 0], destination: [10, 7, 0, 1], protocolNumber: 6)
            routes = [try TunnelRoutePrefix(address: [0, 0, 0, 0], prefixLength: 0),
                      try TunnelRoutePrefix(address: [UInt8](repeating: 0, count: 16), prefixLength: 0)]

        case .ipv4FullTunnel:
            packet = ipv4Packet(source: [192, 0, 2, 10], destination: [8, 8, 8, 8], protocolNumber: 6)
            routes = [try TunnelRoutePrefix(address: [0, 0, 0, 0], prefixLength: 0)]

        case .ipv4SplitIncluded:
            packet = ipv4Packet(source: [192, 0, 2, 10], destination: [10, 42, 5, 6], protocolNumber: 6)
            routes = [try TunnelRoutePrefix(address: [10, 0, 0, 0], prefixLength: 8)]

        case .ipv4SplitExcluded:
            packet = ipv4Packet(source: [192, 0, 2, 10], destination: [8, 8, 8, 8], protocolNumber: 6)
            routes = [try TunnelRoutePrefix(address: [10, 0, 0, 0], prefixLength: 8)]

        case .ipv6FullTunnel:
            packet = ipv6Packet(
                source: [0x20, 0x01, 0x0D, 0xB8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2],
                destination: [0x26, 0x06, 0x47, 0, 0x47, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x11, 0x11]
            )
            routes = [try TunnelRoutePrefix(address: [UInt8](repeating: 0, count: 16), prefixLength: 0)]

        case .invalidLocSimPeer:
            packet = ipv4Packet(source: [10, 7, 0, 0], destination: [10, 7, 0, 1], protocolNumber: 17)
            routes = [try TunnelRoutePrefix(address: [0, 0, 0, 0], prefixLength: 0)]
        }

        let policy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: routes)
        return TunnelPacketDemoResult(scenario: scenario, disposition: policy.disposition(for: packet))
    }

    private static func ipv4Packet(source: [UInt8], destination: [UInt8], protocolNumber: UInt8) -> Data {
        var bytes = [UInt8](repeating: 0, count: 40)
        bytes[0] = 0x45
        bytes[2] = 0
        bytes[3] = UInt8(bytes.count)
        bytes[8] = 64
        bytes[9] = protocolNumber
        bytes.replaceSubrange(12..<16, with: source)
        bytes.replaceSubrange(16..<20, with: destination)
        return Data(bytes)
    }

    private static func ipv6Packet(source: [UInt8], destination: [UInt8]) -> Data {
        var bytes = [UInt8](repeating: 0, count: 48)
        bytes[0] = 0x60
        bytes[4] = 0
        bytes[5] = 8
        bytes[6] = 17
        bytes[7] = 64
        bytes.replaceSubrange(8..<24, with: source)
        bytes.replaceSubrange(24..<40, with: destination)
        return Data(bytes)
    }
}
