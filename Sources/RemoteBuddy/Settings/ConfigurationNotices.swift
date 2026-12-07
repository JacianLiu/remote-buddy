import Foundation

/// Formats `AppSettings.persistenceFailedSettingKeys` into the inline warning shown on the
/// button mapping page when saving settings fails. Storage keys are collapsed onto labels
/// a user recognizes, while unrecognized keys still fall back to a generic item.
enum PersistenceFailureNotice {
    static let titleKey = "settings.persistence_failed.title"
    static let summaryKey = "settings.persistence_failed.summary"
    static let detailKey = "settings.persistence_failed.detail"
    static let separatorKey = "settings.notice.separator"
    static let buttonMappingItemKey = "settings.notice.item.button_mapping"
    static let customApplicationItemKey = "settings.notice.item.custom_application"
    static let remoteDeviceItemKey = "settings.notice.item.remote_device"
    static let otherItemKey = "settings.notice.item.other"

    private static let itemKeyOrder = [
        buttonMappingItemKey,
        customApplicationItemKey,
        remoteDeviceItemKey,
        otherItemKey,
    ]

    private static let itemKeysByStorageKey: [String: String] = [
        AppSettings.Keys.buttonMappings: buttonMappingItemKey,
        "customApplicationProfiles": customApplicationItemKey,
        "remoteGainDB": otherItemKey,
        "remoteDeviceProfiles": remoteDeviceItemKey,
    ]

    /// Deduplicated, order-stable localization keys naming what could not be saved.
    static func affectedItemKeys(for storageKeys: [String]) -> [String] {
        let matched = Set(storageKeys.map { itemKeysByStorageKey[$0] ?? otherItemKey })
        return itemKeyOrder.filter(matched.contains)
    }

    static func summary(
        for storageKeys: [String],
        localize: (String) -> String
    ) -> String? {
        let itemKeys = affectedItemKeys(for: storageKeys)
        guard !itemKeys.isEmpty else { return nil }
        let list = itemKeys.map(localize).joined(separator: localize(separatorKey))
        return String(format: localize(summaryKey), list)
    }

    static func visibleSummary(
        for storageKeys: [String],
        dismissed: Bool,
        localize: (String) -> String
    ) -> String? {
        guard !dismissed else { return nil }
        return summary(for: storageKeys, localize: localize)
    }
}
