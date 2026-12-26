import Foundation
import Testing
@testable import RemoteMic

@Suite("Complete macOS configuration backup")
struct CompleteConfigurationBackupTests {
    private func settings() throws -> (AppSettings, UserDefaults, String) {
        let name = "ClickMic.CompleteBackup.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        return (AppSettings(defaults: defaults), defaults, name)
    }

    @Test func exportsAndRestoresEveryDeviceAndUnreferencedAppConfiguration() throws {
        let (source, defaults, name) = try settings()
        defer { defaults.removePersistentDomain(forName: name) }
        let first = source.registerBluetoothRemote(identifier: UUID())
        let second = source.registerBluetoothRemote(identifier: UUID())
        source.selectRemoteProfile(first)
        source.buttonShortcuts[.home] = .init(keyCode: 8, modifierFlags: .command, keyLabel: "C")
        source.setBaseBinding(.init(action: .commandCopy, shortcut: nil),
            for: .home, trigger: .doubleClick, profileID: first)
        source.selectRemoteProfile(second)
        source.buttonShortcuts[.menu] = .init(keyCode: 9, modifierFlags: .command, keyLabel: "V")
        source.setBaseBinding(.init(action: .commandPaste, shortcut: nil),
            for: .menu, trigger: .longPress, profileID: second)
        let app = CustomApplicationProfile(displayName: "Unused app", bundleIdentifier: "com.example.unused", applicationPath: "")
        source.addCustomApplicationProfile(app)
        source.gainDB = 17
        source.setOnboardingVoiceTool(.other)
        source.localTranscriptHistoryEnabled = true
        source.localOriginalAudioRecordingEnabled = true
        source.addAllowedTranscriptApplications([
            " com.example.unused ",
            "com.example.unused",
            "",
        ])
        source.mouseCursorIndicatorEnabled = false
        source.voiceInputTool = .typeless
        source.voiceKeyMode = .function
        source.voiceFnTapModeEnabled = true
        source.voiceInputMode = .custom
        source.automaticInputSourceSwitchEnabled = true
        source.automaticInputSourceTargetID = "com.apple.keylayout.ABC"
        source.restorePreviousInputSourceEnabled = false
        source.voiceTriggerShortcut = CustomKeyboardShortcut(
            keyCode: 63,
            modifierFlags: [.function, .shift],
            keyLabel: "Fn"
        )
        let data = try MacConfigurationBackup(configuration: source.completeConfigurationSnapshot())
            .encoded(version: "1.0.0", build: "45")
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["platform"] as? String == "macOS")
        #expect(root["product"] as? String == "ClickMic")
        #expect((root["source"] as? [String: String])?["build"] == "45")
        #expect(!String(decoding: data, as: UTF8.self).contains("bluetoothIdentifier"))
        let backup = try MacConfigurationBackup.decode(data)
        let (destination, targetDefaults, targetName) = try settings()
        defer { targetDefaults.removePersistentDomain(forName: targetName) }
        let validated = try destination.validatedCompleteConfigurationSnapshot(backup.configuration)
        try destination.applySettingsSnapshot(validated)
        #expect(destination.remoteDeviceProfiles.map(\.id) == source.remoteDeviceProfiles.map(\.id))
        #expect(destination.selectedRemoteProfileID == second)
        #expect(destination.unifiedBaseBindings == source.unifiedBaseBindings)
        #expect(destination.customApplicationProfiles.map(\.id) == [app.id])
        #expect(destination.gainDB == 17)
        #expect(destination.onboardingVoiceTool == .other)
        #expect(destination.localTranscriptHistoryEnabled)
        #expect(destination.localOriginalAudioRecordingEnabled)
        #expect(destination.localTranscriptAllowedBundleIdentifiers == ["com.example.unused"])
        #expect(!destination.mouseCursorIndicatorEnabled)
        #expect(destination.effectiveVoiceInputTriggerPlan.startShortcut?.isModifierChord == true)
        #expect(destination.voiceInputTool == .typeless)
        #expect(destination.voiceInputMode == .custom)
        #expect(destination.voiceFnTapModeEnabled)
        #expect(destination.voiceTriggerShortcut == source.voiceTriggerShortcut)
        #expect(destination.automaticInputSourceSwitchEnabled)
        #expect(destination.automaticInputSourceTargetID == "com.apple.keylayout.ABC")
        #expect(!destination.restorePreviousInputSourceEnabled)
        destination.selectRemoteProfile(first)
        #expect(destination.buttonShortcuts[.home]?.keyCode == 8)
        destination.selectRemoteProfile(second)
        #expect(destination.buttonShortcuts[.menu]?.keyCode == 9)
        let restarted = AppSettings(defaults: targetDefaults)
        #expect(restarted.remoteDeviceProfiles == destination.remoteDeviceProfiles)
        #expect(restarted.unifiedBaseBindings == source.unifiedBaseBindings)
        #expect(restarted.customApplicationProfiles.map(\.id) == [app.id])
        #expect(restarted.voiceTriggerShortcut == source.voiceTriggerShortcut)
        #expect(restarted.voiceInputTool == .typeless)
        #expect(restarted.voiceInputMode == .custom)
        #expect(restarted.voiceFnTapModeEnabled)
    }

    @Test func restoringLegacyBackupDisablesFnTapForHoldTool() throws {
        let (source, sourceDefaults, sourceName) = try settings()
        defer { sourceDefaults.removePersistentDomain(forName: sourceName) }
        source.voiceInputTool = .other
        source.voiceKeyMode = .function
        source.voiceFnTapModeEnabled = true
        var json = try #require(
            JSONSerialization.jsonObject(with: source.settingsSnapshot()) as? [String: Any]
        )
        var configuration = try #require(json["configuration"] as? [String: Any])
        configuration.removeValue(forKey: "voiceInputTool")
        configuration.removeValue(forKey: "voiceInputMode")
        configuration["voiceFnTapModeEnabled"] = true
        json["configuration"] = configuration
        if var preferences = json["preferences"] as? [String: Any] {
            preferences.removeValue(forKey: "voiceInputTool")
            preferences.removeValue(forKey: "voiceInputMode")
            json["preferences"] = preferences
        }
        let (destination, targetDefaults, targetName) = try settings()
        defer { targetDefaults.removePersistentDomain(forName: targetName) }
        try destination.applySettingsSnapshot(JSONSerialization.data(withJSONObject: json))
        #expect(destination.voiceInputTool == .other)
        #expect(!destination.voiceFnTapModeEnabled)
    }

    @Test func restoringConfigurationWithoutPreferencesCarriesToolAndMode() throws {
        let (source, sourceDefaults, sourceName) = try settings()
        defer { sourceDefaults.removePersistentDomain(forName: sourceName) }
        source.voiceInputTool = .typeless
        source.voiceInputMode = .translate
        source.voiceKeyMode = .function
        source.voiceFnTapModeEnabled = true
        let (destination, targetDefaults, targetName) = try settings()
        defer { targetDefaults.removePersistentDomain(forName: targetName) }
        var envelope = try #require(
            JSONSerialization.jsonObject(with: source.settingsSnapshot()) as? [String: Any]
        )
        envelope.removeValue(forKey: "preferences")
        envelope["selectedRemoteProfileID"] = destination.selectedRemoteProfileID?.uuidString ?? ""
        try destination.applySettingsSnapshot(JSONSerialization.data(withJSONObject: envelope))
        #expect(destination.voiceInputTool == .typeless)
        #expect(destination.voiceInputMode == .translate)
        #expect(destination.voiceFnTapModeEnabled)
    }

    @Test func rejectsOtherFormatsPlatformsAndNewerVersionsBeforeWriting() throws {
        let (settings, defaults, name) = try settings()
        defer { defaults.removePersistentDomain(forName: name) }
        let data = try MacConfigurationBackup(configuration: settings.completeConfigurationSnapshot())
            .encoded(version: "1.0.0", build: "45")
        let before = try settings.settingsSnapshot()
        let original = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for (key, value) in [
            ("format", "other-configuration"), ("platform", "Windows"), ("product", "Other"), ("type", "other"),
        ] {
            var json = original
            json[key] = value
            let changed = try JSONSerialization.data(withJSONObject: json)
            #expect(throws: (any Error).self) { try MacConfigurationBackup.decode(changed) }
        }
        var newer = original
        newer["schemaVersion"] = 2
        let newerData = try JSONSerialization.data(withJSONObject: newer)
        #expect(throws: (any Error).self) { try MacConfigurationBackup.decode(newerData) }
        #expect(try settings.settingsSnapshot() == before)
    }

    @Test func acceptsBackupsAndPlainExportsButNothingElse() throws {
        let (settings, defaults, name) = try settings()
        defer { defaults.removePersistentDomain(forName: name) }
        let backup = try MacConfigurationBackup(configuration: settings.completeConfigurationSnapshot())
            .encoded(version: "1.0.0", build: "1")
        #expect(throws: Never.self) { try ConfigurationFileInspector.validate(backup) }
        #expect(throws: (any Error).self) { try ConfigurationFileInspector.validate(Data("broken".utf8)) }

        var plain: [String: Any] = [
            "formatVersion": 1, "gainDB": 7, "selectedAudioDeviceUID": "synthetic",
            "customMappingEnabled": true, "buttonBindings": [String: Any](),
            "buttonShortcuts": [String: Any](), "secondaryButtonBindings": [String: Any](),
            "applicationLanguage": "system", "showDockIcon": true,
        ]
        let valid = try JSONSerialization.data(withJSONObject: plain)
        #expect(throws: Never.self) { try ConfigurationFileInspector.validate(valid) }
        plain["formatVersion"] = 3
        let unknownVersion = try JSONSerialization.data(withJSONObject: plain)
        #expect(throws: (any Error).self) { try ConfigurationFileInspector.validate(unknownVersion) }
        plain["formatVersion"] = 1
        plain.removeValue(forKey: "buttonBindings")
        let incomplete = try JSONSerialization.data(withJSONObject: plain)
        #expect(throws: (any Error).self) { try ConfigurationFileInspector.validate(incomplete) }
    }

    @Test func backupWithAnUnknownEntryStillRestoresApplications() throws {
        let (source, defaults, name) = try settings()
        defer { defaults.removePersistentDomain(forName: name) }
        let app = CustomApplicationProfile(displayName: "Recorded app", bundleIdentifier: "com.example.recorded",
            applicationPath: "", focusStrategy: .recordedAccessibility)
        source.addCustomApplicationProfile(app)
        var envelope = try #require(
            JSONSerialization.jsonObject(with: source.completeConfigurationSnapshot()) as? [String: Any]
        )
        #expect(envelope["pendingApplications"] == nil)
        envelope["pendingApplications"] = [app.id.uuidString]
        let (destination, targetDefaults, targetName) = try settings()
        defer { targetDefaults.removePersistentDomain(forName: targetName) }
        let validated = try destination.validatedCompleteConfigurationSnapshot(
            JSONSerialization.data(withJSONObject: envelope)
        )
        try destination.applySettingsSnapshot(validated)
        #expect(destination.customApplicationProfiles.map(\.id) == [app.id])
        #expect(destination.customApplicationProfiles.first?.focusStrategy == .recordedAccessibility)
    }

    @Test func settingsImportPersistsNewMappingsInsteadOfOldDeviceSnapshot() throws {
        let (settings, defaults, name) = try settings()
        defer { defaults.removePersistentDomain(forName: name) }
        var envelope = try #require(JSONSerialization.jsonObject(with: settings.settingsSnapshot()) as? [String: Any])
        var configuration = try #require(envelope["configuration"] as? [String: Any])
        var bindings = try #require(configuration["buttonBindings"] as? [String: String])
        bindings[RemoteButton.home.rawValue] = ButtonAction.commandCopy.rawValue
        configuration["buttonBindings"] = bindings
        envelope["configuration"] = configuration
        try settings.applySettingsSnapshot(JSONSerialization.data(withJSONObject: envelope))
        let restarted = AppSettings(defaults: defaults)
        #expect(restarted.buttonBindings[.home] == .commandCopy)
        #expect(restarted.selectedRemoteProfile?.mappings.buttonBindings[RemoteButton.home.rawValue] == .commandCopy)
    }
}
