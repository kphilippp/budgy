import Foundation
import Security

/// Minimal Keychain wrapper. Items stay on this iPhone (never synced or backed up to another
/// device) and are readable after the first unlock, so background refreshes still work.
enum Keychain {
    private static let service = "com.budgy.app"

    static func save(_ value: String, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func read(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: key, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: String) {
        save("", for: key)
    }
}

// MARK: - Settings keys

enum SettingsKeys {
    static let faceIDEnabled = "faceIDEnabled"
    static let notificationsEnabled = "notificationsEnabled"
    static let hasSeededSampleData = "hasSeededSampleData"
    static let lastSync = "lastPlaidSync"
    static let demoBankEnabled = "demoBankEnabled"
    static let appearance = "appearance"
    /// Whether Today and Budget show groups in two columns.
    static let groupColumns = "groupColumns"
    static let theme = "colorTheme"
    static let liquidGlass = "liquidGlass"
    static let rothLimit = "rothAnnualLimit"
    static let onboarded = "hasCompletedOnboarding"
    /// The last card payment whose note was closed on Today.
    static let cardPaidSeen = "cardPaidSeen"
    /// Alerts about charges and paychecks that were waved off on Today, separated by commas.
    static let alertsSeen = "alertsSeen"
    /// Setup was skipped before choosing what to keep, so a paycheck found later starts at nothing.
    static let skippedSavings = "skippedSavings"
}
