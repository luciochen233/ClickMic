import Foundation

/// Local policy for Reflections. The feature is off unless the user enables it and
/// explicitly allows at least one application.
struct TranscriptAccessPolicy: Equatable {
    /// Apps that are never saved, even if the user picks them. A name matches anywhere
    /// in the app's bundle identifier.
    static let excludedNames = ["qq", "tencent", "wechat", "weixin", "wetype", "workbuddy", "wxchat"]

    let isEnabled: Bool
    let isRecordingEnabled: Bool
    let allowedBundleIdentifiers: Set<String>
    /// ClickMic writes the text itself. It then has the text and the sound without reading anything from an app, so
    /// both are saved, and nobody has to choose apps.
    var coversEveryApplication = false

    /// Whether anything can be saved at all.
    var savesText: Bool { isEnabled && (coversEveryApplication || !allowedBundleIdentifiers.isEmpty) }
    var savesRecordings: Bool { savesText && (coversEveryApplication || isRecordingEnabled) }

    static func isExcluded(bundleIdentifier: String) -> Bool {
        let normalized = normalizedIdentifier(bundleIdentifier)
        return normalized.isEmpty || excludedNames.contains(where: normalized.contains)
    }

    private static func normalizedIdentifier(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func isAllowed(bundleIdentifier: String) -> Bool {
        guard isEnabled else { return false }
        if coversEveryApplication { return true }
        let identifier = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty,
              allowedBundleIdentifiers.contains(identifier)
        else { return false }
        return !Self.isExcluded(bundleIdentifier: identifier)
    }

    func canRecord(bundleIdentifier: String) -> Bool {
        savesRecordings && isAllowed(bundleIdentifier: bundleIdentifier)
    }

    static func sanitizedAllowedBundleIdentifiers(_ identifiers: [String]) -> [String] {
        var seen = Set<String>()
        return identifiers.compactMap { rawIdentifier in
            let identifier = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !identifier.isEmpty,
                  identifier.count <= 500,
                  !isExcluded(bundleIdentifier: identifier),
                  seen.insert(identifier).inserted
            else { return nil }
            return identifier
        }
        .sorted()
    }
}
