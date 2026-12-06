import XCTest
@testable import LocSimCore

final class WireGuardProfileTests: XCTestCase {
    private let privateKey = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
    private let publicKey = "AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE="
    private let sharedKey = "AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI="

    func testParsesProtonStyleGeneratedWireGuardConfigShape() throws {
        // This fixture uses synthetic keys and a documentation-only endpoint, not a real account profile.
        let text = """
        [Interface]
        # Example exported by a provider's WireGuard configuration generator
        PrivateKey = \(privateKey)
        Address = 10.2.0.2/32, fd00:2::2/128
        DNS = 10.2.0.1

        [Peer]
        PublicKey = \(publicKey)
        AllowedIPs = 0.0.0.0/0, ::/0
        Endpoint = 198.51.100.42:51820
        PersistentKeepalive = 25
        """

        let profile = try WireGuardProfile.parse(text)
        XCTAssertEqual(profile.addresses, ["10.2.0.2/32", "fd00:2::2/128"])
        XCTAssertEqual(profile.dnsServers, ["10.2.0.1"])
        XCTAssertEqual(profile.allowedIPs, ["0.0.0.0/0", "::/0"])
        XCTAssertEqual(profile.endpoints.first?.host, "198.51.100.42")
        XCTAssertEqual(profile.endpoints.first?.port, 51820)

        let uapi = try profile.makeUAPI(resolvedEndpointAddresses: ["198.51.100.42"])
        XCTAssertTrue(uapi.contains("allowed_ip=0.0.0.0/0"))
        XCTAssertTrue(uapi.contains("allowed_ip=::/0"))
        XCTAssertTrue(uapi.contains("endpoint=198.51.100.42:51820"))
        XCTAssertTrue(uapi.contains("persistent_keepalive_interval=25"))
    }

    func testParsesFullTunnelAndBuildsNumericUAPI() throws {
        let text = """
        [Interface]
        PrivateKey = \(privateKey)
        Address = 10.64.0.2/32, fd00::2/64
        DNS = 1.1.1.1, 2606:4700:4700::1111
        MTU = 1380
        ListenPort = 0

        [Peer]
        PublicKey = \(publicKey)
        PresharedKey = \(sharedKey)
        Endpoint = vpn.example.test:51820
        AllowedIPs = 0.0.0.0/0, ::/0
        PersistentKeepalive = 25
        """

        let profile = try WireGuardProfile.parse(text)
        XCTAssertEqual(profile.addresses, ["10.64.0.2/32", "fd00::2/64"])
        XCTAssertEqual(profile.dnsServers, ["1.1.1.1", "2606:4700:4700::1111"])
        XCTAssertEqual(profile.allowedIPs, ["0.0.0.0/0", "::/0"])
        XCTAssertEqual(profile.mtu, 1380)
        XCTAssertEqual(profile.endpoints.first?.host, "vpn.example.test")
        XCTAssertEqual(profile.endpoints.first?.port, 51820)

        let uapi = try profile.makeUAPI(resolvedEndpointAddresses: ["203.0.113.7"])
        XCTAssertTrue(uapi.contains("private_key=" + String(repeating: "00", count: 32)))
        XCTAssertTrue(uapi.contains("listen_port=0"))
        XCTAssertTrue(uapi.contains("public_key=" + String(repeating: "01", count: 32)))
        XCTAssertTrue(uapi.contains("preshared_key=" + String(repeating: "02", count: 32)))
        XCTAssertTrue(uapi.contains("endpoint=203.0.113.7:51820"))
        XCTAssertTrue(uapi.contains("allowed_ip=0.0.0.0/0"))
        XCTAssertTrue(uapi.contains("allowed_ip=::/0"))
        XCTAssertTrue(uapi.contains("persistent_keepalive_interval=25"))
        XCTAssertTrue(uapi.hasSuffix("\n\n"))
    }

    func testParsesSplitTunnelAndIPv6Endpoint() throws {
        let text = """
        [Interface]
        PrivateKey = \(privateKey)
        Address = 10.0.0.2/24, fd00::2/64
        DNS = 9.9.9.9

        [Peer]
        PublicKey = \(publicKey)
        Endpoint = [2001:db8::10]:443
        AllowedIPs = 10.20.0.0/16, fd00:abcd::/48, 9.9.9.9/32
        """

        let profile = try WireGuardProfile.parse(text)
        XCTAssertEqual(profile.addresses, ["10.0.0.2/24", "fd00::2/64"])
        XCTAssertEqual(profile.allowedIPs, ["10.20.0.0/16", "fd00:abcd::/48", "9.9.9.9/32"])
        XCTAssertEqual(profile.mtu, 1280)
        let uapi = try profile.makeUAPI(resolvedEndpointAddresses: ["2001:db8::10"])
        XCTAssertTrue(uapi.contains("endpoint=[2001:db8::10]:443"))
    }


    func testRejectsDNSOutsideAllowedIPs() {
        let text = """
        [Interface]
        PrivateKey = \(privateKey)
        Address = 10.0.0.2/32
        DNS = 1.1.1.1

        [Peer]
        PublicKey = \(publicKey)
        Endpoint = 203.0.113.8:51820
        AllowedIPs = 10.0.0.0/8
        """
        XCTAssertThrowsError(try WireGuardProfile.parse(text)) { error in
            XCTAssertEqual(
                error as? WireGuardProfile.ProfileError,
                .invalidValue("DNS server must be covered by AllowedIPs")
            )
        }
    }

    func testRejectsIPv6AllowedIPsWithoutIPv6InterfaceAddress() {
        let text = """
        [Interface]
        PrivateKey = \(privateKey)
        Address = 10.0.0.2/32

        [Peer]
        PublicKey = \(publicKey)
        Endpoint = 203.0.113.8:51820
        AllowedIPs = ::/0
        """
        XCTAssertThrowsError(try WireGuardProfile.parse(text)) { error in
            XCTAssertEqual(
                error as? WireGuardProfile.ProfileError,
                .invalidValue("IPv6 AllowedIPs requires an IPv6 interface Address")
            )
        }
    }

    func testRejectsUnsupportedCommandsRatherThanIgnoringThem() {
        let text = """
        [Interface]
        PrivateKey = \(privateKey)
        Address = 10.0.0.2/32
        PostUp = iptables -A OUTPUT

        [Peer]
        PublicKey = \(publicKey)
        Endpoint = 203.0.113.8:51820
        AllowedIPs = 0.0.0.0/0
        """
        XCTAssertThrowsError(try WireGuardProfile.parse(text)) { error in
            XCTAssertEqual(error as? WireGuardProfile.ProfileError, .unknownDirective("postup"))
        }
    }

    func testRejectsInvalidKeysAddressesDNSAndEndpoint() {
        let badKey = """
        [Interface]
        PrivateKey = not-a-key
        Address = 10.0.0.2/32
        [Peer]
        PublicKey = \(publicKey)
        Endpoint = 203.0.113.8:51820
        AllowedIPs = 0.0.0.0/0
        """
        XCTAssertThrowsError(try WireGuardProfile.parse(badKey))

        let badAddress = """
        [Interface]
        PrivateKey = \(privateKey)
        Address = 10.0.0.2/99
        [Peer]
        PublicKey = \(publicKey)
        Endpoint = 203.0.113.8:51820
        AllowedIPs = 0.0.0.0/0
        """
        XCTAssertThrowsError(try WireGuardProfile.parse(badAddress))

        let badDNS = """
        [Interface]
        PrivateKey = \(privateKey)
        Address = 10.0.0.2/32
        DNS = dns.example.test
        [Peer]
        PublicKey = \(publicKey)
        Endpoint = 203.0.113.8:51820
        AllowedIPs = 0.0.0.0/0
        """
        XCTAssertThrowsError(try WireGuardProfile.parse(badDNS))

        let badEndpoint = """
        [Interface]
        PrivateKey = \(privateKey)
        Address = 10.0.0.2/32
        [Peer]
        PublicKey = \(publicKey)
        Endpoint = [2001:db8::1:51820
        AllowedIPs = 0.0.0.0/0
        """
        XCTAssertThrowsError(try WireGuardProfile.parse(badEndpoint))
    }

    func testRejectsMissingPeerOrMissingAllowedIPs() {
        let noPeer = """
        [Interface]
        PrivateKey = \(privateKey)
        Address = 10.0.0.2/32
        """
        XCTAssertThrowsError(try WireGuardProfile.parse(noPeer))

        let noAllowedIPs = """
        [Interface]
        PrivateKey = \(privateKey)
        Address = 10.0.0.2/32
        [Peer]
        PublicKey = \(publicKey)
        Endpoint = 203.0.113.8:51820
        """
        XCTAssertThrowsError(try WireGuardProfile.parse(noAllowedIPs))
    }

    func testRejectsUnresolvedOrNonNumericOutputEndpoint() throws {
        let text = """
        [Interface]
        PrivateKey = \(privateKey)
        Address = 10.0.0.2/32
        [Peer]
        PublicKey = \(publicKey)
        Endpoint = vpn.example.test:51820
        AllowedIPs = 0.0.0.0/0
        """
        let profile = try WireGuardProfile.parse(text)
        XCTAssertThrowsError(try profile.makeUAPI(resolvedEndpointAddresses: ["not-an-ip"])) { error in
            XCTAssertEqual(error as? WireGuardProfile.ProfileError, .unresolvedEndpoint("vpn.example.test"))
        }
    }
}
