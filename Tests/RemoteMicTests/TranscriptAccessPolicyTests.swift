import Foundation
import Testing
@testable import RemoteMic

@Suite("Transcript access policy")
struct TranscriptAccessPolicyTests {
    @Test func disabledOrEmptyPolicyAllowsNothing() {
        let disabled = TranscriptAccessPolicy(
            isEnabled: false,
            isRecordingEnabled: true,
            allowedBundleIdentifiers: ["com.example.allowed"]
        )
        #expect(!disabled.isAllowed(bundleIdentifier: "com.example.allowed"))
        #expect(!disabled.canRecord(bundleIdentifier: "com.example.allowed"))

        let empty = TranscriptAccessPolicy(
            isEnabled: true,
            isRecordingEnabled: true,
            allowedBundleIdentifiers: []
        )
        #expect(!empty.isAllowed(bundleIdentifier: "com.example.allowed"))
        #expect(!empty.canRecord(bundleIdentifier: "com.example.allowed"))
    }

    @Test func requiresExactTrimmedApplicationIdentifier() {
        let policy = TranscriptAccessPolicy(
            isEnabled: true,
            isRecordingEnabled: false,
            allowedBundleIdentifiers: ["com.example.allowed"]
        )
        #expect(policy.isAllowed(bundleIdentifier: "com.example.allowed"))
        #expect(policy.isAllowed(bundleIdentifier: " com.example.allowed "))
        #expect(!policy.isAllowed(bundleIdentifier: "com.example.Allowed"))
        #expect(!policy.isAllowed(bundleIdentifier: "com.example.allowed.helper"))
        #expect(!policy.isAllowed(bundleIdentifier: ""))
    }

    @Test func recordingRequiresBothMasterAndRecordingSwitches() {
        let allowed = "com.example.allowed"
        let recordingOff = TranscriptAccessPolicy(
            isEnabled: true,
            isRecordingEnabled: false,
            allowedBundleIdentifiers: [allowed]
        )
        #expect(recordingOff.isAllowed(bundleIdentifier: allowed))
        #expect(!recordingOff.canRecord(bundleIdentifier: allowed))

        let recordingOn = TranscriptAccessPolicy(
            isEnabled: true,
            isRecordingEnabled: true,
            allowedBundleIdentifiers: [allowed]
        )
        #expect(recordingOn.canRecord(bundleIdentifier: allowed))
        #expect(!recordingOn.canRecord(bundleIdentifier: "com.example.other"))
    }

    @Test(arguments: ["com.example.notes", "com.tencent.xinWeChat", ""])
    func ownVoiceTypingIsSavedInEveryAppWithItsSound(bundleIdentifier: String) {
        var policy = TranscriptAccessPolicy(
            isEnabled: true, isRecordingEnabled: false, allowedBundleIdentifiers: [], coversEveryApplication: true
        )
        #expect(policy.isAllowed(bundleIdentifier: bundleIdentifier))
        #expect(policy.canRecord(bundleIdentifier: bundleIdentifier))
        #expect(policy.savesRecordings)
        policy = TranscriptAccessPolicy(
            isEnabled: false, isRecordingEnabled: true, allowedBundleIdentifiers: [], coversEveryApplication: true
        )
        #expect(!policy.isAllowed(bundleIdentifier: bundleIdentifier))
        #expect(!policy.canRecord(bundleIdentifier: bundleIdentifier))
        #expect(!policy.savesRecordings)
    }

    @Test func anotherVoiceTypingAppOnlyCountsInTheChosenApps() throws {
        let suiteName = "RemoteMicTests.TranscriptAccessPolicy.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.localTranscriptHistoryEnabled = true
        settings.voiceInputTool = .builtIn
        #expect(settings.transcriptAccessPolicy.canRecord(bundleIdentifier: "com.example.notes"))
        let other = try #require(VoiceInputTool.allCases.first { $0 != .builtIn })
        settings.voiceInputTool = other
        #expect(!settings.transcriptAccessPolicy.isAllowed(bundleIdentifier: "com.example.notes"))
        #expect(!settings.transcriptAccessPolicy.savesRecordings)
    }

    @Test func excludedIdentifierMatchingIsCaseInsensitiveAndHandlesEmptyInput() {
        #expect(TranscriptAccessPolicy.isExcluded(bundleIdentifier: "com.tencent.xinWeChat"))
        #expect(TranscriptAccessPolicy.isExcluded(bundleIdentifier: " COM.TENCENT.QQ "))
        #expect(TranscriptAccessPolicy.isExcluded(bundleIdentifier: "  "))
        #expect(!TranscriptAccessPolicy.isExcluded(bundleIdentifier: "com.apple.Notes"))
    }

    @Test(arguments: ["qq", "tencent", "wechat", "weixin", "wetype", "workbuddy", "wxchat"])
    func excludedNameIsRefusedEvenWhenTheUserAllowedIt(name: String) {
        let mixedCase = "\(name.prefix(1).uppercased())\(name.dropFirst().dropLast())\(name.suffix(1).uppercased())"
        for identifier in [
            name,
            mixedCase,
            "com.example.\(name)",
            "com.example.my\(mixedCase)helper.mac",
        ] {
            let policy = TranscriptAccessPolicy(
                isEnabled: true,
                isRecordingEnabled: true,
                allowedBundleIdentifiers: [identifier]
            )
            #expect(TranscriptAccessPolicy.isExcluded(bundleIdentifier: identifier))
            #expect(!policy.isAllowed(bundleIdentifier: identifier))
            #expect(!policy.canRecord(bundleIdentifier: identifier))
            #expect(TranscriptAccessPolicy.sanitizedAllowedBundleIdentifiers([identifier]).isEmpty)
        }
    }

    @Test func sanitizationTrimsDeduplicatesSortsAndDropsInvalidIdentifiers() {
        let overlong = String(repeating: "a", count: 501)
        let sanitized = TranscriptAccessPolicy.sanitizedAllowedBundleIdentifiers([
            " com.example.beta ",
            "com.example.alpha",
            "com.example.alpha",
            "",
            "   ",
            overlong,
        ])
        #expect(sanitized == ["com.example.alpha", "com.example.beta"])
    }

    @Test func freshSettingsDefaultOffAndMigrateToCurrentPolicyVersion() throws {
        let suiteName = "RemoteMicTests.TranscriptAccessPolicyFresh.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(!settings.localTranscriptHistoryEnabled)
        #expect(!settings.localOriginalAudioRecordingEnabled)
        #expect(settings.localTranscriptAllowedBundleIdentifiers.isEmpty)
        #expect(defaults.integer(forKey: "localTranscript.policyVersion")
            == AppSettings.currentLocalTranscriptPolicyVersion)
    }

    @Test func existingSettingsAreForcedOffOnce() throws {
        let suiteName = "RemoteMicTests.TranscriptAccessPolicyMigration.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: "localTranscriptHistoryEnabled")
        defaults.set(true, forKey: "localOriginalAudioRecordingEnabled")
        defaults.set(["com.example.previously-allowed"],
            forKey: "localTranscript.allowedBundleIdentifiers")

        let migrated = AppSettings(defaults: defaults)
        #expect(!migrated.localTranscriptHistoryEnabled)
        #expect(!migrated.localOriginalAudioRecordingEnabled)
        #expect(migrated.localTranscriptAllowedBundleIdentifiers.isEmpty)
        #expect(defaults.integer(forKey: "localTranscript.policyVersion")
            == AppSettings.currentLocalTranscriptPolicyVersion)

        migrated.localTranscriptHistoryEnabled = true
        migrated.addAllowedTranscriptApplications(["com.example.allowed"])
        let restored = AppSettings(defaults: defaults)
        #expect(restored.localTranscriptHistoryEnabled)
        #expect(restored.localTranscriptAllowedBundleIdentifiers == ["com.example.allowed"])
    }

    @Test func turningMasterOffAlsoTurnsRecordingOff() throws {
        let suiteName = "RemoteMicTests.TranscriptAccessPolicyRecording.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.localTranscriptHistoryEnabled = true
        settings.localOriginalAudioRecordingEnabled = true

        settings.localTranscriptHistoryEnabled = false
        #expect(!settings.localOriginalAudioRecordingEnabled)

        let restored = AppSettings(defaults: defaults)
        #expect(!restored.localTranscriptHistoryEnabled)
        #expect(!restored.localOriginalAudioRecordingEnabled)
    }
}
