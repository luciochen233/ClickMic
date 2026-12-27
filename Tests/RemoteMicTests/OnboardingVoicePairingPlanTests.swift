import Foundation
import Testing
@testable import RemoteMic

@Suite("Onboarding 输入工具与控制来源配对")
struct OnboardingVoicePairingPlanTests {
    @Test func theRemotePictureFollowsTheChosenModel() {
        func picture(
            _ source: OnboardingControlSource,
            chosen: OnboardingXiaomiRemoteModel? = nil,
            connected: XiaomiRemoteModel? = nil
        ) -> OnboardingRemotePictureKind {
            .resolve(source: source, selectedModel: connected, onboardingXiaomiModel: chosen)
        }
        #expect(picture(.xiaomiRemote, chosen: .rc001) == .model(.rc001))
        #expect(picture(.xiaomiRemote, chosen: .rc003) == .model(.rc003))
        #expect(picture(.xiaomiRemote, chosen: .rc001, connected: .rc003) == .model(.rc001))
        #expect(picture(.xiaomiRemote, connected: .rc001) == .model(.rc001))
        // Nothing is chosen, or the remote is not recognized: no picture of a remote that it may not be.
        #expect(picture(.xiaomiRemote) == .placeholder)
        #expect(picture(.xiaomiRemote, connected: .unknown) == .placeholder)
        #expect(picture(.unselected, connected: .rc003) == .placeholder)
    }

    @Test func verifiedBindingWinsDuringOnboardingRerun() throws {
        let suiteName = "RemoteMicTests.Onboarding.VerifiedBindingPriority.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let learned = VoiceToolUserBinding(
            tool: .vokie,
            shortcut: .rightCommand,
            gestureMode: .hold,
            source: .userLearned,
            validationState: .verified,
            verifiedAt: Date(timeIntervalSince1970: 1)
        )
        settings.setOnboardingVoiceTool(.vokie)
        settings.setOnboardingControlSource(.xiaomiRemote)

        let learnedPlan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: settings.onboardingVoiceTool,
            controlSource: settings.onboardingControlSource,
            userBinding: learned
        ))
        settings.beginOnboardingVoiceTrial(learnedPlan)
        settings.verifyOnboardingVoiceBinding(at: Date(timeIntervalSince1970: 2))

        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: settings.onboardingVoiceTool,
            controlSource: settings.onboardingControlSource,
            userBinding: settings.verifiedVoiceToolBinding
        ))
        #expect(plan.binding.shortcut == .rightCommand)
        #expect(plan.binding.source == .userLearned)
    }

    @Test func documentedDefaultsMatchTheCapabilityMatrix() throws {
        #expect(VoiceToolAdapterProfile.profile(for: .typeless).supportedModes == [.toggle])
        #expect(VoiceToolAdapterProfile.profile(for: .vokie).supportedModes == [.hold, .toggle])
        let genericProfile = VoiceToolAdapterProfile.profile(for: .other)
        #expect(genericProfile.supportedModes == [.hold])
        #expect(genericProfile.recommendedMode == .hold)
    }

    @Test func holdOnlyRemoteUsesNativeHoldWherePossibleAndFnConversionForToggleOnlyTools() throws {
        for tool in [OnboardingVoiceTool.other, .vokie, .typeless] {
            let plan = try #require(OnboardingVoicePairingPlan.resolveForOnboarding(
                tool: tool,
                controlSource: .xiaomiRemote
            ))
            #expect(plan.binding.gestureMode == (tool == .typeless ? .toggle : .hold))
            #expect(plan.binding.shortcut == .function)
            #expect(plan.fnTapModeEnabled == (tool == .typeless))
        }
        #expect(OnboardingVoicePairingPlan.resolveForOnboarding(
            tool: .vokie,
            controlSource: .xiaomiRemote,
            preferredGesture: .toggle
        )?.fnTapModeEnabled == true)
    }

    @Test func incompatibleBindingsAreRejected() {
        let learned = VoiceToolUserBinding(
            tool: .vokie,
            shortcut: .rightCommand,
            gestureMode: .toggle,
            source: .userLearned,
            validationState: .verified,
            verifiedAt: Date(timeIntervalSince1970: 1)
        )
        #expect(OnboardingVoicePairingPlan.resolve(
            tool: .vokie,
            controlSource: .xiaomiRemote,
            userBinding: learned
        ) == nil)

        let legacyToggle = VoiceToolUserBinding(
            tool: .other,
            shortcut: .function,
            gestureMode: .toggle,
            source: .userLearned,
            validationState: .verified,
            verifiedAt: Date(timeIntervalSince1970: 1)
        )
        #expect(OnboardingVoicePairingPlan.resolve(
            tool: .other,
            controlSource: .xiaomiRemote,
            userBinding: legacyToggle
        ) == nil)
    }

    @Test func restartDoesNotOverwriteExistingVoiceConfiguration() throws {
        let suiteName = "RemoteMicTests.Onboarding.BindingRestart.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.voiceKeyMode = .rightOption
        settings.voiceFnTapModeEnabled = false
        settings.restartOnboarding()

        #expect(settings.voiceKeyMode == .rightOption)
        #expect(!settings.voiceFnTapModeEnabled)
    }

    @Test func stagedBindingRestoresOnFailureAndCommitsOnlyAfterVerification() throws {
        let suiteName = "RemoteMicTests.Onboarding.BindingTransaction.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.voiceKeyMode = .rightOption
        settings.voiceFnTapModeEnabled = false
        settings.setOnboardingVoiceTool(.typeless)
        settings.setOnboardingControlSource(.xiaomiRemote)
        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .typeless,
            controlSource: .xiaomiRemote
        ))
        settings.beginOnboardingVoiceTrial(plan)
        #expect(settings.voiceKeyMode == .function)
        #expect(settings.voiceFnTapModeEnabled)
        #expect(settings.verifiedVoiceToolBinding == nil)

        settings.discardOnboardingVoiceTrial()
        #expect(settings.voiceKeyMode == .rightOption)
        #expect(!settings.voiceFnTapModeEnabled)

        settings.beginOnboardingVoiceTrial(plan)
        settings.verifyOnboardingVoiceBinding(at: Date(timeIntervalSince1970: 2))
        #expect(settings.verifiedVoiceToolBinding?.validationState == .verified)
        #expect(settings.voiceKeyMode == .function)
        #expect(settings.voiceFnTapModeEnabled)

        let resumed = AppSettings(defaults: defaults)
        #expect(resumed.verifiedVoiceToolBinding?.tool == .typeless)
        #expect(resumed.voiceKeyMode == .function)
        #expect(resumed.voiceFnTapModeEnabled)
    }

    @Test func storedBindingWithAnUnknownSourceKeepsTheUserBinding() throws {
        let learned = VoiceToolUserBinding(
            tool: .vokie,
            shortcut: .rightCommand,
            gestureMode: .hold,
            source: .userLearned,
            validationState: .verified,
            verifiedAt: nil
        )
        let encoded = String(decoding: try JSONEncoder().encode(learned), as: UTF8.self)
        #expect(encoded.contains("\"user_learned\""))
        for source in ["deeplink_configured", "manually_confirmed"] {
            let stored = encoded.replacingOccurrences(of: "user_learned", with: source)
            let decoded = try JSONDecoder().decode(
                VoiceToolUserBinding.self,
                from: Data(stored.utf8)
            )
            #expect(decoded == learned)
        }
    }
}
