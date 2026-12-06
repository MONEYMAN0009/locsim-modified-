import SwiftUI
import UniformTypeIdentifiers

struct WireGuardSettingsView: View {
    @State private var importing = false
    @State private var profileInstalled = false
    @State private var isWorking = false
    @State private var showRemoveConfirmation = false
    @State private var activeAlert: ActiveAlert?
    @State private var pendingConfiguration: [String: Any]?
    @State private var message = ""

    private enum ActiveAlert: String, Identifiable {
        case addProfile
        case error

        var id: String { rawValue }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: profileInstalled ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                        .foregroundStyle(profileInstalled ? .green : .secondary)
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(profileInstalled ? "WireGuard Profile Installed" : "No WireGuard Profile")
                            .font(.headline)
                        Text(profileInstalled
                             ? "LocSim can start its combined tunnel with this profile."
                             : "Import a WireGuard configuration to use VPN routing alongside LocSim GPS simulation.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 5)

                Button {
                    importing = true
                } label: {
                    Label(profileInstalled ? "Replace WireGuard Profile" : "Import WireGuard Profile", systemImage: "square.and.arrow.down")
                }
                .disabled(isWorking)

                if profileInstalled {
                    Button(role: .destructive) {
                        showRemoveConfirmation = true
                    } label: {
                        Label("Remove WireGuard Profile", systemImage: "trash")
                    }
                    .disabled(isWorking)
                }
                if isWorking {
                    HStack {
                        ProgressView()
                        Text("Processing profile…")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("WireGuard")
            } footer: {
                Text("Choose a standard .conf file from Files. LocSim validates the profile and resolves endpoint hostnames before saving it to the iOS VPN configuration.")
            }

            Section {
                Label("One Network Extension tunnel", systemImage: "arrow.left.arrow.right")
                Label("LocSim's 10.7.0.1 peer remains local", systemImage: "location.fill")
                Label("WireGuard AllowedIPs control VPN routing", systemImage: "network")
                Label("IPv4, IPv6, DNS and MTU are applied from the profile", systemImage: "globe")
            } header: {
                Text("How the combined tunnel works")
            } footer: {
                Text("A WireGuard profile replaces the need to run Proton VPN at the same time. iOS allows only one active VPN connection at a time. This does not change the GPS location selected in LocSim.")
            }

            Section {
                Text("Your .conf file is read for import and is not copied into LocSim's Documents folder or UserDefaults. The private WireGuard configuration is stored in the shared iOS Keychain; the VPN preferences keep only a Keychain reference and non-secret routing settings. Never share your profile or commit it to GitHub.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Privacy and safety")
            }

            Section {
                Text("After importing or replacing a profile, stop any active LocSim simulation and start it again. The next tunnel start applies the new profile. Your existing LocSim GPS workflow remains unchanged when no WireGuard profile is installed.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Using the profile")
            }
        }
        .navigationTitle("WireGuard VPN")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: [.data, .plainText],
            allowsMultipleSelection: false
        ) { result in
            importResult(result)
        }
        .confirmationDialog(
            "Remove the WireGuard profile?",
            isPresented: $showRemoveConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove Profile", role: .destructive) {
                removeProfile()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The LocSim local GPS tunnel will remain available without WireGuard.")
        }
        .alert(item: $activeAlert) { alert in
            switch alert {
            case .addProfile:
                return Alert(
                    title: Text("Add WireGuard to LocSim?"),
                    message: Text("This saves the profile in LocSim's iOS VPN configuration. Only one VPN can be connected at a time; when you start LocSim, it may replace another active VPN. iOS may ask you to approve the VPN configuration."),
                    primaryButton: .default(Text("Add Profile"), action: savePendingProfile),
                    secondaryButton: .cancel {
                        pendingConfiguration = nil
                    }
                )
            case .error:
                return Alert(
                    title: Text("WireGuard"),
                    message: Text(message),
                    dismissButton: .default(Text("OK"))
                )
            }
        }
        .task {
            await refreshStatus()
        }
    }

    private func importResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            isWorking = true
            Task {
                defer { isWorking = false }
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                }
                do {
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    let configuration = try WireGuardProfileStore.makeProviderConfiguration(from: data)
                    pendingConfiguration = configuration
                    activeAlert = .addProfile
                } catch {
                    message = error.localizedDescription
                    activeAlert = .error
                }
            }
        case .failure(let error):
            message = error.localizedDescription
            activeAlert = .error
        }
    }

    private func savePendingProfile() {
        guard let configuration = pendingConfiguration else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await WireGuardProfileStore.save(configuration)
                profileInstalled = true
                pendingConfiguration = nil
                message = "Profile added. Stop any active LocSim simulation and reconnect to apply the WireGuard settings."
            } catch {
                message = error.localizedDescription
                activeAlert = .error
            }
        }
    }

    private func removeProfile() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await WireGuardProfileStore.remove()
                profileInstalled = false
            } catch {
                message = error.localizedDescription
                activeAlert = .error
            }
        }
    }

    private func refreshStatus() async {
        profileInstalled = await WireGuardProfileStore.isInstalled()
    }
}
