import Foundation
import XCTest
@testable import LocSimCore

final class TunnelPacketRoutingTests: XCTestCase {
    private func prefix(_ address: [UInt8], _ length: Int) throws -> TunnelRoutePrefix {
        try TunnelRoutePrefix(address: address, prefixLength: length)
    }

    private func ipv4Packet(
        from source: [UInt8] = [192, 0, 2, 10],
        to destination: [UInt8],
        protocol number: UInt8 = 6
    ) -> Data {
        var bytes = [UInt8](repeating: 0, count: 28)
        bytes[0] = 0x45
        bytes[2] = 0
        bytes[3] = UInt8(bytes.count)
        bytes[9] = number
        bytes.replaceSubrange(12..<16, with: source)
        bytes.replaceSubrange(16..<20, with: destination)
        return Data(bytes)
    }

    private func ipv6Packet(to destination: [UInt8]) -> Data {
        var bytes = [UInt8](repeating: 0, count: 48)
        bytes[0] = 0x60
        bytes[4] = 0
        bytes[5] = 8
        bytes[6] = 17 // UDP; routing is based on the IP destination, not transport protocol.
        bytes[7] = 64
        bytes.replaceSubrange(24..<40, with: destination)
        return Data(bytes)
    }

    func testLocSimLoopbackWinsOverWireGuardDefaultRoute() throws {
        let packet = ipv4Packet(
            from: [10, 7, 0, 0],
            to: [10, 7, 0, 1]
        )
        let expected = ipv4Packet(
            from: [10, 7, 0, 1],
            to: [10, 7, 0, 0]
        )
        let policy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: [
            try prefix([0, 0, 0, 0], 0)
        ])

        XCTAssertEqual(policy.disposition(for: packet), .loopback(expected))
    }

    func testUnexpectedTrafficToReservedLocSimPeerIsDropped() throws {
        let udpPacket = ipv4Packet(
            from: [10, 7, 0, 0],
            to: [10, 7, 0, 1],
            protocol: 17
        )
        let wrongSource = ipv4Packet(
            from: [10, 7, 0, 9],
            to: [10, 7, 0, 1]
        )
        let policy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: [
            try prefix([0, 0, 0, 0], 0)
        ])

        XCTAssertEqual(policy.disposition(for: udpPacket), .drop)
        XCTAssertEqual(policy.disposition(for: wrongSource), .drop)
    }

    func testEmptyAllowedIPsPreservesLocalOnlyMode() {
        let localPacket = ipv4Packet(
            from: [10, 7, 0, 0],
            to: [10, 7, 0, 1]
        )
        let internetPacket = ipv4Packet(to: [8, 8, 8, 8])
        let ipv6Packet = self.ipv6Packet(to: [
            0x26, 0x06, 0x47, 0x00, 0x47, 0x00, 0, 0,
            0, 0, 0, 0, 0, 0, 0x11, 0x11
        ])
        let expectedLocalReply = ipv4Packet(
            from: [10, 7, 0, 1],
            to: [10, 7, 0, 0]
        )
        let policy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: [])

        XCTAssertEqual(policy.disposition(for: localPacket), .loopback(expectedLocalReply))
        XCTAssertEqual(policy.disposition(for: internetPacket), .drop)
        XCTAssertEqual(policy.disposition(for: ipv6Packet), .drop)
    }

    func testIPv4DefaultRouteGoesToWireGuard() throws {
        let packet = ipv4Packet(to: [8, 8, 8, 8])
        let policy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: [
            try prefix([0, 0, 0, 0], 0)
        ])

        XCTAssertEqual(policy.disposition(for: packet), .wireGuard(packet))
    }

    func testIPv4SplitTunnelDropsDestinationsOutsideAllowedIPs() throws {
        let included = ipv4Packet(to: [10, 42, 1, 7])
        let excluded = ipv4Packet(to: [8, 8, 8, 8])
        let policy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: [
            try prefix([10, 0, 0, 0], 8)
        ])

        XCTAssertEqual(policy.disposition(for: included), .wireGuard(included))
        XCTAssertEqual(policy.disposition(for: excluded), .drop)
    }

    func testIPv6DefaultRouteGoesToWireGuard() throws {
        let destination: [UInt8] = [
            0x26, 0x06, 0x47, 0x00, 0x47, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x11, 0x11
        ]
        let packet = ipv6Packet(to: destination)
        let policy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: [
            try prefix([UInt8](repeating: 0, count: 16), 0)
        ])

        XCTAssertEqual(policy.disposition(for: packet), .wireGuard(packet))
    }

    func testIPv6PrefixMatchesOnlyItsNetwork() throws {
        let network = try prefix([
            0x20, 0x01, 0x0D, 0xB8, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0
        ], 32)
        let included = ipv6Packet(to: [
            0x20, 0x01, 0x0D, 0xB8, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 1
        ])
        let excluded = ipv6Packet(to: [
            0x20, 0x01, 0x0D, 0xB9, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 1
        ])
        let policy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: [network])

        XCTAssertEqual(policy.disposition(for: included), .wireGuard(included))
        XCTAssertEqual(policy.disposition(for: excluded), .drop)
    }

    func testPartialBytePrefixMatching() throws {
        let network = try prefix([10, 40, 0, 0], 13)
        XCTAssertTrue(network.contains([10, 47, 255, 255]))
        XCTAssertFalse(network.contains([10, 48, 0, 0]))
        XCTAssertFalse(network.contains([10, 40, 0]))
    }

    func testInvalidPrefixesAreRejected() {
        XCTAssertThrowsError(try TunnelRoutePrefix(address: [1, 2, 3], prefixLength: 8))
        XCTAssertThrowsError(try TunnelRoutePrefix(address: [1, 2, 3, 4], prefixLength: -1))
        XCTAssertThrowsError(try TunnelRoutePrefix(address: [1, 2, 3, 4], prefixLength: 33))
        XCTAssertThrowsError(try TunnelRoutePrefix(address: [UInt8](repeating: 0, count: 16), prefixLength: 129))
    }

    func testMalformedPacketsAreDropped() throws {
        let policy = TunnelPacketRoutingPolicy(wireGuardAllowedIPs: [
            try prefix([0, 0, 0, 0], 0),
            try prefix([UInt8](repeating: 0, count: 16), 0)
        ])

        XCTAssertEqual(policy.disposition(for: Data()), .drop)
        XCTAssertEqual(policy.disposition(for: Data(repeating: 0x45, count: 10)), .drop)

        var badHeaderLength = [UInt8](ipv4Packet(to: [8, 8, 8, 8]))
        badHeaderLength[0] = 0x44
        XCTAssertEqual(policy.disposition(for: Data(badHeaderLength)), .drop)

        var badTotalLength = [UInt8](ipv4Packet(to: [8, 8, 8, 8]))
        badTotalLength[2] = 0
        badTotalLength[3] = 8
        XCTAssertEqual(policy.disposition(for: Data(badTotalLength)), .drop)

        XCTAssertEqual(policy.disposition(for: Data(repeating: 0x60, count: 39)), .drop)
    }
}
