import SwiftUI

struct WireGuardFreeSetupView: View {
    var body: some View {
        Form {
            Section {
                Link(destination: URL(string: "https://protonvpn.com/free-vpn")!) {
                    Label("Visit Proton VPN Free", systemImage: "arrow.up.right.square")
                }
                Link(destination: URL(string: "https://account.protonvpn.com/downloads")!) {
                    Label("Open WireGuard configuration generator", systemImage: "arrow.up.right.square")
                }
            } header: {
                Text("Free provider")
            } footer: {
                Text("Proton's official documentation says free-plan users can generate WireGuard configuration files. The free plan has fewer configuration options; VPN Accelerator is the only VPN option listed for free accounts.")
            }

            Section {
                LabeledContent("1", value: "Create a free Proton VPN account.")
                LabeledContent("2", value: "Sign in and open Downloads → WireGuard configuration.")
                LabeledContent("3", value: "Create a configuration and download the .conf file.")
                LabeledContent("4", value: "Return to LocSim → Settings → VPN → WireGuard VPN.")
                LabeledContent("5", value: "Choose Import WireGuard Profile and select your .conf file.")
                LabeledContent("6", value: "Approve the iOS VPN configuration prompt when it appears.")
            } header: {
                Text("Setup steps")
            } footer: {
                Text("You must create your own profile. Server availability and options are controlled by Proton and may depend on its free-plan limits.")
            }

            Section {
                Text("The .conf file contains private VPN key material. Keep it private, do not send it to anyone or upload it to GitHub, and do not share it with other app users. LocSim stores the secret configuration in the iOS Keychain after import.")
                    .font(.footnote)
            } header: {
                Text("Keep your profile private")
            }

            Section {
                Text("iOS only allows one active VPN connection at a time. Disconnect Proton's app or any other VPN before testing the combined LocSim tunnel. This app does not provide VPN servers or a free shared connection.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Important")
            }
        }
        .navigationTitle("Free VPN Setup")
        .navigationBarTitleDisplayMode(.inline)
    }
}
