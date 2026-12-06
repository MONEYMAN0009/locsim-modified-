import Foundation
import Security

/// Shared Keychain storage for the app and its packet-tunnel extension.
/// The raw WireGuard UAPI configuration contains private keys and is never persisted in
/// NETunnelProviderProtocol.providerConfiguration or ordinary app preferences.
enum WireGuardProfileKeychain {
    private static let appGroupID = "group.com.moneyman0009.locsim"

    private static var service: String {
        var identifier = Bundle.main.bundleIdentifier ?? "com.moneyman0009.locsim"
        if identifier.hasSuffix(".tunnel") {
            identifier.removeLast(".tunnel".count)
        }
        return identifier
    }

    /// Stores one profile as a Keychain generic-password item and returns its persistent ref.
    static func store(_ configuration: String) -> Data? {
        guard let value = configuration.data(using: .utf8) else { return nil }

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrLabel: "LocSim WireGuard Profile",
            kSecAttrAccount: "WireGuard: " + UUID().uuidString,
            kSecAttrService: service,
            kSecAttrAccessGroup: appGroupID,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData: value,
            kSecReturnPersistentRef: true
        ]

        var result: CFTypeRef?
        guard SecItemAdd(query as CFDictionary, &result) == errSecSuccess,
              let reference = result as? Data else {
            return nil
        }
        return reference
    }

    /// Opens a previously stored profile from its Keychain persistent reference.
    static func load(_ reference: Data) -> String? {
        let query: [CFString: Any] = [
            kSecValuePersistentRef: reference,
            kSecReturnData: true
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Deletes a stored profile after its VPN preference no longer references it.
    static func remove(_ reference: Data) {
        let query: [CFString: Any] = [kSecValuePersistentRef: reference]
        _ = SecItemDelete(query as CFDictionary)
    }
}
