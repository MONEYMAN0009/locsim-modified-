import XCTest
@testable import LocSimCore

final class TunnelPacketDemoTests: XCTestCase {
    func testAllSyntheticScenariosProduceExpectedRoutingDecisions() throws {
        for scenario in TunnelPacketDemoScenario.allCases {
            let result = try TunnelPacketDemo.evaluate(scenario)
            switch scenario {
            case .locSimReservedPeer:
                guard case .loopback = result.disposition else {
                    return XCTFail("LocSim's reserved peer must stay local")
                }
            case .ipv4FullTunnel, .ipv4SplitIncluded, .ipv6FullTunnel:
                guard case .wireGuard = result.disposition else {
                    return XCTFail("\(scenario.rawValue) should route to WireGuard")
                }
            case .ipv4SplitExcluded, .invalidLocSimPeer:
                XCTAssertEqual(result.disposition, .drop, scenario.rawValue)
            }
        }
    }

    func testDemoExplainsThatLocalLocSimTrafficIsNotEncrypted() throws {
        let result = try TunnelPacketDemo.evaluate(.locSimReservedPeer)
        XCTAssertTrue(result.outcomeTitle.contains("LocSim"))
        XCTAssertTrue(result.outcomeDetail.contains("not encrypted"))
    }

    func testDemoExplainsTheSplitTunnelBoundary() throws {
        let result = try TunnelPacketDemo.evaluate(.ipv4SplitExcluded)
        XCTAssertTrue(result.outcomeDetail.contains("not forwarded"))
    }
}
