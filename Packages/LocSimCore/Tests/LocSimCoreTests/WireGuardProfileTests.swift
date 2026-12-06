import Foundation
import XCTest
@testable import LocSimCore

final class TunnelIPAddressTests: XCTestCase {
    func testIPv4ParsingAndCanonicalOutput() throws {
        let address = try TunnelIPAddress("192.0.2.1")
        XCTAssertEqual(address.family, .ipv4)
        XCTAssertEqual(address.bytes, [192, 0, 2, 1])
        XCTAssertEqual(address.addressString, "192.0.2.1")
    }

    func testIPv6CompressedAndExpandedParsing() throws {
        let compressed = try TunnelIPAddress("2001:db8::1")
        let expanded = try TunnelIPAddress("2001:0db8:0000:0000:0000:0000:0000:0001")
        XCTAssertEqual(compressed, expanded)
        XCTAssertEqual(compressed.family, .ipv6)
        XCTAssertEqual(compressed.addressString, "2001:0db8:0000:0000:0000:0000:0000:0001")
        XCTAssertEqual(try TunnelIPAddress("::").bytes, [UInt8](repeating: 0, count: 16))
    }

    func testIPv4EmbeddedIPv6Parsing() throws {
        let address = try TunnelIPAddress("::ffff:192.0.2.1")
        XCTAssertEqual(address.bytes, [
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 192, 0, 2, 1
        ])
    }

    func testInvalidAddressesAreRejected() {
        for value in [
            "", "  ", "300.1.2.3", "1.2.3", "1.2.3.4.5",
            "2001::db8::1", "2001:db8:1", "gggg::1", "fe80::1%en0"
        ] {
            XCTAssertThrowsError(try TunnelIPAddress(value), "Expected invalid address: \(value)")
        }
    }

    func testInterfaceCIDRAndIPv4SubnetMask() throws {
        let address = try TunnelInterfaceAddress(cidr: "10.7.0.0/32")
        XCTAssertEqual(address.cidr, "10.7.0.0/32")
        XCTAssertEqual(address.ipv4SubnetMask, "255.255.255.255")

        let v6 = try TunnelInterfaceAddress(cidr: "2001:db8::2/64")
        XCTAssertEqual(v6.address.family, .ipv6)
        XCTAssertNil(v6.ipv4SubnetMask)
    }

    func testInvalidInterfacePrefixesAreRejected() {
        XCTAssertThrowsError(try TunnelInterfaceAddress(cidr: "10.0.0.1"))
        XCTAssertThrowsError(try TunnelInterfaceAddress(cidr: "10.0.0.1/33"))
        XCTAssertThrowsError(try TunnelInterfaceAddress(cidr: "2001:db8::1/129"))
        XCTAssertThrowsError(try TunnelInterfaceAddress(cidr: "nope/24"))
    }
}

final class WireGuardProfileTests: XCTestCase {
    private let keyA = Data(repeating: 0x11, count: 32).base64EncodedString()
    private let keyB = Data(repeating: 0x22, count: 32).base64EncodedString()
    private let keyC = Data(repeating: 0x33, count: 32).base64EncodedString()

    func testFullTunnelProfileProducesSafeRoutingMetadataAndUAPI() throws {
        let profile = try WireGuardProfile(configuration: """
        [Interface]
        PrivateKey = \(keyA)
        Address = 10.8.0.2/32, 2001:db8:1::2/128
        DNS = 10.8.0.1, 2001:db8:1::1
        MTU = 1380

        [Peer]
        PublicKey = \(keyB)
        PresharedKey = \(keyC)
        Endpoint = vpn.example.test:51820
        AllowedIPs = 0.0.0.0/0, ::/0
        PersistentKeepalive = 25
        """)

        XCTAssertEqual(profile.interfaceAddresses.map(\.cidr), ["10.8.0.2/32", "2001:0db8:0001:0000:0000:0000:0000:0002/128"])
        XCTAssertEqual(profile.dnsServers.map(\.addressString), [
            "10.8.0.1", "2001:0db8:0001:0000:0000:0000:0000:0001"
        ])
        XCTAssertEqual(profile.allowedIPs.map(\.cidrString), ["0.0.0.0/0", "0000:0000:0000:0000:0000:0000:0000:0000/0"])
        XCTAssertEqual(profile.mtu, 1380)
        XCTAssertEqual(profile.peerCount, 1)
        XCTAssertEqual(profile.endpoints.first?.uapiValue, "vpn.example.test:51820")
        XCTAssertTrue(profile.uapiConfiguration.contains("private_key=" + String(repeating: "11", count: 32)))
        XCTAssertTrue(profile.uapiConfiguration.contains("public_key=" + String(repeating: "22", count: 32)))
        XCTAssertFalse(profile.uapiConfiguration.contains(keyA))
        XCTAssertFalse(profile.uapiConfiguration.contains(keyB))
        XCTAssertEqual(profile.providerConfiguration["locsim.wireguard.enabled"] as? Bool, true)
        XCTAssertEqual(profile.providerConfiguration["locsim.wireguard.peerCount"] as? Int, 1)
    }

    func testSplitTunnelProfileAcceptsOnlyRoutedDNS() throws {
        let valid = try WireGuardProfile(configuration: """
        [Interface]
        PrivateKey = \(keyA)
        Address = 10.20.0.2/32
        DNS = 10.20.0.53

        [Peer]
        PublicKey = \(keyB)
        Endpoint = 198.51.100.10:51820
        AllowedIPs = 10.20.0.0/16
        """)
        XCTAssertEqual(valid.allowedIPs.count, 1)
        XCTAssertEqual(valid.dnsServers.first?.addressString, "10.20.0.53")

        XCTAssertThrowsError(try WireGuardProfile(configuration: """
        [Interface]
        PrivateKey = \(keyA)
        Address = 10.20.0.2/32
        DNS = 8.8.8.8

        [Peer]
        PublicKey = \(keyB)
        AllowedIPs = 10.20.0.0/16
        """))
    }

    func testIPv6EndpointAndMultiplePeers() throws {
        let profile = try WireGuardProfile(configuration: """
        [Interface]
        PrivateKey = \(keyA)
        Address = 2001:db8:2::2/128

        [Peer]
        PublicKey = \(keyB)
        Endpoint = [2001:db8::10]:51820
        AllowedIPs = 2001:db8:2::/64

        [Peer]
        PublicKey = \(keyC)
        Endpoint = [2001:db8::20]:51820
        AllowedIPs = 2001:db8:3::/64
        """)
        XCTAssertEqual(profile.peerCount, 2)
        XCTAssertEqual(profile.endpoints.map(\.uapiValue), [
            "[2001:db8::10]:51820", "2001:db8::20:51820"
        ])
    }

    func testInvalidProfilesAreRejected() {
        let invalidProfiles = [
            "[Peer]\nPublicKey = \(keyB)\nAllowedIPs = 0.0.0.0/0",
            "[Interface]\nPrivateKey = \(keyA)",
            "[Interface]\nPrivateKey = invalid\nAddress = 10.0.0.2/32\n[Peer]\nPublicKey = \(keyB)\nAllowedIPs = 0.0.0.0/0",
            "[Interface]\nPrivateKey = \(keyA)\nAddress = 10.0.0.2/32\n[Peer]\nPublicKey = \(keyB)\nAllowedIPs = 0.0.0.0/0\nPostUp = echo nope",
            "[Interface]\nPrivateKey = \(keyA)\nAddress = 10.0.0.2/32\n[Peer]\nPublicKey = \(keyB)\nAllowedIPs = 0.0.0.0/0\nEndpoint = host:0",
            "[Interface]\nPrivateKey = \(keyA)\nAddress = 2001:db8::2/128\nMTU = 1200\n[Peer]\nPublicKey = \(keyB)\nAllowedIPs = ::/0"
        ]
        for configuration in invalidProfiles {
            XCTAssertThrowsError(try WireGuardProfile(configuration: configuration))
        }
    }

    func testDuplicateAndUntrustedSettingsAreRejected() {
        XCTAssertThrowsError(try WireGuardProfile(configuration: """
        [Interface]
        PrivateKey = \(keyA)
        PrivateKey = \(keyA)
        Address = 10.0.0.2/32
        [Peer]
        PublicKey = \(keyB)
        AllowedIPs = 0.0.0.0/0
        """))
        XCTAssertThrowsError(try WireGuardProfile(configuration: """
        [Interface]
        PrivateKey = \(keyA)
        Address = 10.0.0.2/32
        [Interface]
        PrivateKey = \(keyC)
        Address = 10.0.0.3/32
        [Peer]
        PublicKey = \(keyB)
        AllowedIPs = 0.0.0.0/0
        """))
    }
}
