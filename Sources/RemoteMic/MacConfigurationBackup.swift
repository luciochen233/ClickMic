import Foundation

/// A complete personal backup of this Mac's settings.
/// Readers check its format before interpreting any configuration.
struct MacConfigurationBackup {
    static let format = "clickmic-configuration"
    static let fileExtension = "clickmic"
    static let maximumBytes = 32 * 1024 * 1024
    let configuration: Data

    func encoded(version: String, build: String) throws -> Data {
        let object: [String: Any] = [
            "format": Self.format, "schemaVersion": 1, "type": "personalBackup",
            "product": "ClickMic", "platform": "macOS",
            "source": ["version": version, "build": build],
            "configuration": try JSONSerialization.jsonObject(with: configuration)
        ]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        guard data.count <= Self.maximumBytes else { throw AppConfigurationError.invalidValues }
        return data
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumBytes,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["format"] as? String == format,
              object["schemaVersion"] as? Int == 1,
              object["type"] as? String == "personalBackup",
              object["product"] as? String == "ClickMic",
              object["platform"] as? String == "macOS",
              let source = object["source"] as? [String: String],
              source["version"]?.isEmpty == false, source["build"]?.isEmpty == false,
              let configuration = object["configuration"] as? [String: Any]
        else { throw AppConfigurationError.unsupportedVersion }
        return try .init(configuration: JSONSerialization.data(withJSONObject: configuration, options: [.sortedKeys]))
    }

    static func read(_ url: URL) throws -> Data {
        guard url.isFileURL,
              let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= maximumBytes else { throw AppConfigurationError.invalidValues }
        let data = try Data(contentsOf: url)
        guard data.count <= maximumBytes else { throw AppConfigurationError.invalidValues }
        return data
    }
}

/// Accepts a ClickMic backup or a plain JSON settings export before it reaches the importer.
enum ConfigurationFileInspector {
    static func validate(_ data: Data) throws {
        guard data.count <= MacConfigurationBackup.maximumBytes,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["format"] as? String == MacConfigurationBackup.format || isPlainConfiguration(object)
        else { throw AppConfigurationError.invalidValues }
    }

    private static func isPlainConfiguration(_ object: [String: Any]) -> Bool {
        guard let version = object["formatVersion"] as? Int, [1, 2].contains(version),
              object["gainDB"] is NSNumber,
              object["selectedAudioDeviceUID"] is String,
              object["customMappingEnabled"] is Bool,
              object["buttonBindings"] is [String: Any],
              object["buttonShortcuts"] is [String: Any],
              object["secondaryButtonBindings"] is [String: Any],
              object["applicationLanguage"] is String,
              object["showDockIcon"] is Bool
        else { return false }
        return true
    }
}

/// Explicit preference list. Pairing, history, permissions and diagnostic state are not settings.
struct CompleteConfigurationPreferences: Codable {
    var remoteDeviceProfiles: [RemoteDeviceProfile]
    var selectedRemoteProfileID: UUID?
    /// 旧备份没有该字段；缺失时保持当前值。
    var mouseCursorIndicatorEnabled: Bool?
    var localTranscriptHistoryEnabled: Bool
    var localOriginalAudioRecordingEnabled: Bool
    /// 旧备份没有该字段；导入时按空允许列表处理，保持默认拒绝。
    var localTranscriptAllowedBundleIdentifiers: [String]?
    var voiceTool: OnboardingVoiceTool?
    var voiceInputTool: String?
    var voiceInputMode: String?
}
