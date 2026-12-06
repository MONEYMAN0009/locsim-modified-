import LocSimCore
import SwiftUI

struct WireGuardDemoView: View {
    @State private var scenario: TunnelPacketDemoScenario = .locSimReservedPeer

    private var result: TunnelPacketDemoResult? {
        try? TunnelPacketDemo.evaluate(scenario)
    }

    var body: some View {
        Form {
            Section {
                Picker("Example", selection: $scenario) {
                    ForEach(TunnelPacketDemoScenario.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                Text(scenario.explanation)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Choose a routing example")
            }

            if let result {
                Section("Synthetic packet") {
                    LabeledContent("Source", value: scenario.sourceAddress)
                    LabeledContent("Destination", value: scenario.destinationAddress)
                    LabeledContent("AllowedIPs", value: scenario.allowedIPs.joined(separator: ", "))
                }

                Section("Routing result") {
                    Label(result.outcomeTitle, systemImage: outcomeSymbol(result.disposition))
                        .font(.headline)
                        .foregroundStyle(outcomeColor(result.disposition))
                    Text(result.outcomeDetail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Text("This example could not be evaluated.")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Label("No VPN connection is started", systemImage: "wifi.slash")
                Label("No packets leave this device", systemImage: "lock.shield")
                Label("No GPS or public IP address is changed", systemImage: "location.slash")
            } header: {
                Text("Demo only")
            } footer: {
                Text("These examples use synthetic packets and the same pure routing policy as the packet-tunnel provider. They do not test a live WireGuard server or the iPhone network extension.")
            }
        }
        .navigationTitle("Routing Demo")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func outcomeSymbol(_ disposition: TunnelPacketDisposition) -> String {
        switch disposition {
        case .loopback: return "location.fill"
        case .wireGuard: return "arrow.up.right.circle.fill"
        case .drop: return "hand.raised.fill"
        }
    }

    private func outcomeColor(_ disposition: TunnelPacketDisposition) -> Color {
        switch disposition {
        case .loopback: return .blue
        case .wireGuard: return .green
        case .drop: return .orange
        }
    }
}
