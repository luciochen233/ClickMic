#if canImport(RemoteMic)
@testable import RemoteMic
#endif
import AppKit
import Foundation
import Testing

/// Setup for someone who only uses this Mac's microphone, and how it leads back to the remote path.
@Suite(.serialized)
struct OnboardingWithoutRemoteTests {
    // MARK: - Pages

    @Test func theRemoteAndTheVoiceToolDecideWhichPagesAppear() {
        for tool in [OnboardingVoiceTool.other, .vokie, .typeless, .unselected] {
            #expect(OnboardingPath.path(for: .noRemote, voiceTool: tool).steps == [
                .welcome, .remoteAvailability, .permissions, .voiceTool, .audio, .complete,
            ])
            for remote in [OnboardingRemoteAvailability.hasRemote, .unselected] {
                #expect(OnboardingPath.path(for: remote, voiceTool: tool).steps == [
                    .welcome, .remoteAvailability, .permissions, .remote, .voiceTool, .audio,
                    .voiceTest, .controls, .complete,
                ])
            }
        }
        // ClickMic's own voice typing needs no virtual microphone.
        #expect(OnboardingPath.path(for: .hasRemote, voiceTool: .builtIn).steps == [
            .welcome, .remoteAvailability, .permissions, .remote, .voiceTool, .voiceTest, .controls, .complete,
        ])
        #expect(OnboardingPath.path(for: .noRemote, voiceTool: .builtIn).steps == [
            .welcome, .remoteAvailability, .permissions, .voiceTool, .complete,
        ])
        // Without a language there is nothing to test.
        #expect(OnboardingPath.path(for: .hasRemote, voiceTool: .builtIn, skipsVoiceTest: true).steps == [
            .welcome, .remoteAvailability, .permissions, .remote, .voiceTool, .controls, .complete,
        ])
    }

    @Test func nextBackProgressAndPhasesAgreeWithEveryPath() {
        for remote in [OnboardingRemoteAvailability.hasRemote, .noRemote] {
            for tool in [OnboardingVoiceTool.builtIn, .other] {
                let path = OnboardingPath.path(for: remote, voiceTool: tool)
                let last = path.steps.count - 1
                for (index, step) in path.steps.enumerated() {
                    #expect(path.previous(before: step) == (index == 0 ? nil : path.steps[index - 1]))
                    #expect(path.next(after: step) == (index == last ? nil : path.steps[index + 1]))
                    #expect(path.progress(at: step) == Double(index) / Double(last))
                }
                for missing in OnboardingStep.allCases where !path.steps.contains(missing) {
                    #expect(path.previous(before: missing) == nil)
                    #expect(path.next(after: missing) == nil)
                }
            }
        }
        #expect(OnboardingPath.path(for: .noRemote, voiceTool: .other).steps.map(OnboardingPhase.phase(for:)) == [
            .prepare, .prepare, .setup, .setup, .setup, .tryIt,
        ])
    }

    @Test func aPageThatThePathDoesNotHaveResumesAtTheOneBeforeIt() {
        let withoutRemote = OnboardingPath.path(for: .noRemote, voiceTool: .other)
        #expect(withoutRemote.resumeStep(from: .remote, voiceTool: .other) == .permissions)
        #expect(withoutRemote.resumeStep(from: .voiceTest, voiceTool: .other) == .audio)
        #expect(withoutRemote.resumeStep(from: .controls, voiceTool: .other) == .audio)

        let builtIn = OnboardingPath.path(for: .hasRemote, voiceTool: .builtIn)
        #expect(builtIn.resumeStep(from: .audio, voiceTool: .builtIn) == .voiceTool)
        let withoutLanguage = OnboardingPath.path(for: .hasRemote, voiceTool: .builtIn, skipsVoiceTest: true)
        #expect(withoutLanguage.resumeStep(from: .voiceTest, voiceTool: .builtIn) == .voiceTool)

        for remote in [OnboardingRemoteAvailability.hasRemote, .noRemote] {
            for tool in [OnboardingVoiceTool.builtIn, .other] {
                let path = OnboardingPath.path(for: remote, voiceTool: tool)
                for step in path.steps { #expect(path.resumeStep(from: step, voiceTool: tool) == step) }
            }
        }
    }

    /// Older versions asked for the voice tool after the virtual microphone, or never.
    @Test func withoutAVoiceToolNobodyResumesBehindItsPage() {
        for remote in [OnboardingRemoteAvailability.hasRemote, .noRemote] {
            let path = OnboardingPath.path(for: remote, voiceTool: .unselected)
            for step in [OnboardingStep.voiceTool, .audio, .voiceTest, .controls, .complete] {
                #expect(path.resumeStep(from: step, voiceTool: .unselected) == .voiceTool)
            }
            for step in [OnboardingStep.welcome, .remoteAvailability, .permissions] {
                #expect(path.resumeStep(from: step, voiceTool: .unselected) == step)
            }
        }
    }

    // MARK: - Conditions

    @Test func aChoiceIsNeededButNotARemote() {
        #expect(OnboardingControlSourceSelectionPolicy.isComplete(
            remoteAvailability: .noRemote, source: .unselected, xiaomiModel: nil
        ))
        #expect(!OnboardingControlSourceSelectionPolicy.isComplete(
            remoteAvailability: .unselected, source: .unselected, xiaomiModel: nil
        ))
        #expect(!OnboardingControlSourceSelectionPolicy.isComplete(
            remoteAvailability: .hasRemote, source: .xiaomiRemote, xiaomiModel: nil
        ))
    }

    @Test func onlyWhatIsUsedIsRequiredWithoutARemote() {
        let without = OnboardingPermissionRequirements.required(
            remoteAvailability: .noRemote, controlMethod: .unselected
        )
        #expect(without == .init(bluetooth: false, inputMonitoring: true, accessibility: false))
        // ClickMic types the text itself then.
        #expect(OnboardingPermissionRequirements.required(
            remoteAvailability: .noRemote, controlMethod: .unselected, voiceTool: .builtIn
        ) == .init(bluetooth: false, inputMonitoring: true, accessibility: true))
        let with = OnboardingPermissionRequirements.required(
            remoteAvailability: .hasRemote, controlMethod: .physicalRemote
        )
        #expect(with == .init(bluetooth: true, inputMonitoring: true, accessibility: true))

        var capabilities = OnboardingCapabilities()
        #expect(!canContinue(from: .permissions, capabilities))
        #expect(failure(at: .permissions, capabilities) == .inputMonitoringPermissionDenied)
        capabilities.inputMonitoringGranted = true
        #expect(canContinue(from: .permissions, capabilities))
        #expect(failure(at: .permissions, capabilities) == nil)
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .permissions, voiceTool: .other, capabilities: capabilities
        ))
    }

    @Test func audioNeedsAChosenAndWorkingVirtualMicrophone() {
        var capabilities = OnboardingCapabilities()
        #expect(!canContinue(from: .audio, capabilities))
        capabilities.audioOutputSelected = true
        #expect(!canContinue(from: .audio, capabilities))
        capabilities.audioReady = true
        #expect(canContinue(from: .audio, capabilities))
        capabilities.audioOutputSelected = false
        #expect(!canContinue(from: .audio, capabilities))
    }

    @Test func completionAsksForWhatStaysTrueWithoutARemote() {
        var capabilities = OnboardingCapabilities()
        capabilities.inputMonitoringGranted = true
        capabilities.audioOutputSelected = true
        // Nothing keeps the output engine running between uses, so it is not asked for here.
        #expect(!capabilities.audioReady && !capabilities.remoteConnected)
        #expect(canContinue(from: .complete, capabilities))
        #expect(failure(at: .complete, capabilities) == nil)
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .complete, voiceTool: .other, capabilities: capabilities
        ))

        capabilities.audioOutputSelected = false
        #expect(!canContinue(from: .complete, capabilities))
        #expect(recoveryStep(capabilities) == .audio)
        capabilities.audioOutputSelected = true
        capabilities.inputMonitoringGranted = false
        #expect(!canContinue(from: .complete, capabilities))
        #expect(recoveryStep(capabilities) == .permissions)

        // ClickMic's own voice typing needs no virtual microphone, but it types the text itself.
        capabilities = OnboardingCapabilities()
        capabilities.inputMonitoringGranted = true
        #expect(!canContinue(from: .complete, capabilities, voiceTool: .builtIn))
        #expect(recoveryStep(capabilities, voiceTool: .builtIn) == .permissions)
        #expect(failure(at: .complete, capabilities, voiceTool: .builtIn) == .completeRuntimeRegressed)
        capabilities.accessibilityGranted = true
        #expect(canContinue(from: .complete, capabilities, voiceTool: .builtIn))
        #expect(recoveryStep(capabilities, voiceTool: .builtIn) == nil)
        #expect(failure(at: .complete, capabilities, voiceTool: .builtIn) == nil)

        // A remote's path still wants its engine.
        #expect(!OnboardingAudioReadinessPolicy.isSatisfiedAtCompletion(
            remoteAvailability: .hasRemote, audioOutputSelected: true, audioReady: false
        ))
    }

    @Test func anUpdateOnlyRepairsPermissionsThatAreUsed() {
        func opens(
            _ availability: OnboardingRemoteAvailability, input: Bool, voiceTool: OnboardingVoiceTool = .other
        ) -> Bool {
            CompletedUpdatePermissionRepairPolicy.shouldOpenPermissions(
                isOnboardingComplete: true,
                completedUpdate: true,
                remoteAvailability: availability,
                voiceTool: voiceTool,
                bluetoothGranted: false,
                inputMonitoringGranted: input,
                accessibilityGranted: false
            )
        }
        #expect(!opens(.noRemote, input: true))
        #expect(opens(.noRemote, input: true, voiceTool: .builtIn))
        #expect(opens(.noRemote, input: false))
        #expect(opens(.hasRemote, input: true))
        #expect(opens(.unselected, input: true))
    }

    @Test func theLastPageExplainsTheModeThatIsReallySet() {
        func guide(_ microphone: Bool, _ mode: BackupMicrophoneMode) -> OnboardingMacMicrophoneGuide {
            .resolve(hasMicrophone: microphone, backupMode: mode, gesture: .toggle)
        }
        #expect(guide(true, .manual) == .voiceKey(.toggle))
        #expect(guide(true, .onDemand) == .automatic)
        #expect(guide(true, .alwaysOn) == .automatic)
        for mode in BackupMicrophoneMode.allCases { #expect(guide(false, mode) == .noMicrophone) }
    }

    // MARK: - Bluetooth

    @Test func bluetoothStartsByItselfOnlyWhenThereMayBeARemote() {
        func starts(
            _ availability: OnboardingRemoteAvailability,
            before: OnboardingRemoteAvailability? = nil,
            known: Bool = false
        ) -> Bool {
            RemoteBluetoothStartPolicy.mayStartAutomatically(
                remoteAvailability: availability,
                availabilityBeforeRerun: before,
                hasKnownRemote: known
            )
        }
        #expect(!starts(.noRemote))
        #expect(starts(.noRemote, known: true))
        #expect(starts(.hasRemote))
        #expect(starts(.hasRemote, before: .noRemote))
        #expect(starts(.unselected))
        #expect(starts(.unselected, before: .hasRemote))
        #expect(!starts(.unselected, before: .noRemote))
    }

    @Test func everyAutomaticBluetoothStartFollowsTheChoice() throws {
        let source = try sourceText("Sources/RemoteMic/BridgeAppModel.swift")
        #expect(source.contains("""
                            if self.settings.mayStartBluetoothAutomatically {
                                self.startBluetoothConnections()
        """))
        #expect(source.contains("guard started, settings.mayStartBluetoothAutomatically else { return }"))
        #expect(source.contains("if targets.isEmpty, !settings.mayStartBluetoothAutomatically {"))
        // The remote chosen later and the user's own search are not held back.
        let chosen = try #require(source.range(of: "func startBluetoothForChosenRemote() {"))
        #expect(!source[chosen.upperBound...].prefix(420).contains("mayStartBluetoothAutomatically"))
        let view = try sourceText("Sources/RemoteMic/OnboardingView.swift")
        #expect(view.contains("""
                if step == .permissions, requiredPermissions.bluetooth {
                    model.startBluetoothForChosenRemote()
        """))
    }

    // MARK: - Stored state

    @Test func theChoiceSurvivesARelaunchOnEveryPage() throws {
        for tool in [OnboardingVoiceTool.builtIn, .other] {
            for step in OnboardingPath.path(for: .noRemote, voiceTool: tool).steps.dropFirst() {
                try withDefaults { defaults in
                    let settings = AppSettings(defaults: defaults)
                    settings.setOnboardingWithoutRemote()
                    settings.setOnboardingVoiceTool(tool)
                    settings.setOnboardingStep(step)

                    let relaunched = AppSettings(defaults: defaults)
                    #expect(relaunched.onboardingStep == step)
                    #expect(relaunched.onboardingVoiceTool == tool)
                    #expect(relaunched.onboardingRemoteAvailability == .noRemote)
                    #expect(relaunched.onboardingControlSource == .unselected)
                    #expect(relaunched.onboardingControlMethod == .unselected)
                    #expect(relaunched.onboardingXiaomiRemoteModel == nil)
                    #expect(!relaunched.isOnboardingComplete)
                    #expect(!relaunched.mayStartBluetoothAutomatically)
                }
            }
        }
    }

    @Test func goingOnWithoutALanguageSurvivesARelaunchAndEndsWithAnotherTool() throws {
        try withDefaults { defaults in
            let settings = AppSettings(defaults: defaults)
            settings.setOnboardingControlSource(.xiaomiRemote)
            settings.setOnboardingVoiceTool(.builtIn)
            settings.onboardingSkipsVoiceTest = true
            settings.setOnboardingStep(.voiceTest)
            #expect(AppSettings(defaults: defaults).onboardingStep == .voiceTool)
            settings.setOnboardingStep(.controls)
            #expect(AppSettings(defaults: defaults).onboardingStep == .controls)
            #expect(AppSettings(defaults: defaults).onboardingSkipsVoiceTest)

            settings.setOnboardingVoiceTool(.other)
            #expect(!settings.onboardingSkipsVoiceTest)
            settings.onboardingSkipsVoiceTest = true
            settings.completeOnboarding()
            settings.restartOnboarding()
            #expect(!settings.onboardingSkipsVoiceTest)
        }
    }

    @Test func aFinishedSetupStaysOnItsLastPage() throws {
        try withDefaults { defaults in
            defaults.set(AppSettings.currentOnboardingVersion, forKey: "onboarding.completedVersion")
            defaults.set(OnboardingStep.complete.rawValue, forKey: "onboarding.step")
            #expect(AppSettings(defaults: defaults).onboardingStep == .complete)
        }
    }

    @Test func contradictingStoredValuesFollowTheChoice() throws {
        try withDefaults { defaults in
            defaults.set("no_remote", forKey: "onboarding.remoteAvailability")
            defaults.set(OnboardingStep.voiceTest.rawValue, forKey: "onboarding.step")
            defaults.set(OnboardingControlMethod.physicalRemote.rawValue, forKey: "onboarding.controlMethod")
            defaults.set(OnboardingControlSource.xiaomiRemote.rawValue, forKey: "onboarding.controlSource")
            let settings = AppSettings(defaults: defaults)
            #expect(settings.onboardingStep == .voiceTool)
            #expect(settings.onboardingControlMethod == .unselected)
            #expect(settings.onboardingControlSource == .unselected)
        }
    }

    @Test func valuesStoredBeforeThisChoiceExistedKeepTheRemotePath() throws {
        for step in OnboardingStep.allCases {
            try withDefaults { defaults in
                defaults.set(step.rawValue, forKey: "onboarding.step")
                defaults.set(OnboardingVoiceTool.other.rawValue, forKey: "onboarding.voiceTool")
                defaults.set("has_remote", forKey: "onboarding.remoteAvailability")
                defaults.set(OnboardingControlMethod.physicalRemote.rawValue, forKey: "onboarding.controlMethod")
                defaults.set(OnboardingControlSource.xiaomiRemote.rawValue, forKey: "onboarding.controlSource")
                let settings = AppSettings(defaults: defaults)
                #expect(settings.onboardingStep == step)
                #expect(settings.onboardingRemoteAvailability == .hasRemote)
                #expect(settings.onboardingControlSource == .xiaomiRemote)
                #expect(settings.mayStartBluetoothAutomatically)
                #expect(!settings.isUsedWithoutRemote)
            }
        }
        try withDefaults { defaults in
            let fresh = AppSettings(defaults: defaults)
            #expect(fresh.onboardingRemoteAvailability == .unselected)
            #expect(fresh.mayStartBluetoothAutomatically)
        }
    }

    @Test func pickingARemoteAfterAllRestoresTheFullPath() throws {
        try withDefaults { defaults in
            let settings = AppSettings(defaults: defaults)
            settings.setOnboardingControlSource(.xiaomiRemote)
            settings.setOnboardingXiaomiRemoteModel(.rc001)
            settings.setOnboardingPreferredGesture(.hold)
            settings.setOnboardingWithoutRemote()
            #expect(settings.onboardingXiaomiRemoteModel == nil)
            #expect(settings.onboardingPreferredGesture == nil)
            #expect(settings.isUsedWithoutRemote)

            settings.setOnboardingControlSource(.xiaomiRemote)
            settings.setOnboardingXiaomiRemoteModel(.rc003)
            #expect(settings.onboardingRemoteAvailability == .hasRemote)
            #expect(settings.onboardingControlMethod == .physicalRemote)
            #expect(OnboardingPath.path(for: settings.onboardingRemoteAvailability, voiceTool: .other).steps.contains(.controls))
            #expect(!settings.isUsedWithoutRemote)
            #expect(settings.mayStartBluetoothAutomatically)
        }
    }

    @Test func addingARemoteLaterRunsTheFullPathAndCancellingKeepsTheChoice() throws {
        try withDefaults { defaults in
            let settings = AppSettings(defaults: defaults)
            settings.setOnboardingWithoutRemote()
            settings.setOnboardingStep(.complete)
            settings.completeOnboarding()
            #expect(settings.isOnboardingComplete)
            #expect(settings.isUsedWithoutRemote)
            #expect(!settings.customMappingEnabled)

            settings.restartOnboarding(returnDestination: .connection)
            #expect(settings.onboardingStep == .welcome)
            #expect(settings.onboardingRemoteAvailability == .unselected)
            #expect(settings.canCancelOnboardingRerun)
            // Nothing has been chosen again, also after quitting here.
            #expect(!settings.mayStartBluetoothAutomatically)
            #expect(!AppSettings(defaults: defaults).mayStartBluetoothAutomatically)

            settings.setOnboardingControlSource(.xiaomiRemote)
            settings.setOnboardingXiaomiRemoteModel(.rc003)
            #expect(settings.mayStartBluetoothAutomatically)
            #expect(OnboardingPath.path(for: settings.onboardingRemoteAvailability, voiceTool: .other).steps.contains(.controls))

            #expect(settings.cancelOnboardingRerun())
            #expect(settings.isOnboardingComplete)
            #expect(settings.onboardingRemoteAvailability == .noRemote)
            #expect(settings.onboardingControlSource == .unselected)
            #expect(!settings.mayStartBluetoothAutomatically)
        }
    }

    /// The first remote connects, then the user closes the guide on a later page.
    @Test func closingTheGuideAfterTheFirstRemoteConnectedKeepsItWithItsButtonsOn() throws {
        try withDefaults { defaults in
            let settings = AppSettings(defaults: defaults)
            settings.setOnboardingWithoutRemote()
            settings.setOnboardingStep(.complete)
            settings.completeOnboarding()
            settings.restartOnboarding(returnDestination: .connection)
            settings.setOnboardingControlSource(.xiaomiRemote)
            settings.setOnboardingXiaomiRemoteModel(.rc003)
            settings.setOnboardingStep(.audio)
            _ = settings.registerBluetoothRemote(identifier: UUID())
            #expect(settings.hasKnownRemote)

            #expect(settings.cancelOnboardingRerun())
            for settings in [settings, AppSettings(defaults: defaults)] {
                #expect(settings.isOnboardingComplete)
                #expect(settings.onboardingRemoteAvailability == .hasRemote)
                #expect(settings.onboardingControlSource == .xiaomiRemote)
                #expect(settings.onboardingXiaomiRemoteModel == .rc003)
                #expect(settings.customMappingEnabled)
                #expect(settings.mayStartBluetoothAutomatically)
            }
        }
    }

    /// Custom buttons that were switched off stay off when someone with a remote closes the guide.
    @Test func closingTheGuideDoesNotSwitchButtonsOnForExistingRemotes() throws {
        try withDefaults { defaults in
            let settings = AppSettings(defaults: defaults)
            settings.setOnboardingControlSource(.xiaomiRemote)
            settings.setOnboardingXiaomiRemoteModel(.rc003)
            _ = settings.registerBluetoothRemote(identifier: UUID())
            settings.setOnboardingStep(.complete)
            settings.completeOnboarding()
            settings.customMappingEnabled = false
            settings.restartOnboarding(returnDestination: .settings)
            settings.setOnboardingControlSource(.xiaomiRemote)
            settings.customMappingEnabled = true
            #expect(settings.cancelOnboardingRerun())
            #expect(!settings.customMappingEnabled)
        }
    }

    @Test func accessibilityIsNeededOnlyForButtonsAndReflections() throws {
        try withDefaults { defaults in
            let settings = AppSettings(defaults: defaults)
            settings.setOnboardingWithoutRemote()
            settings.voiceKeyMode = .rightCommand
            #expect(!settings.needsAccessibility)
            settings.localTranscriptHistoryEnabled = true
            #expect(settings.needsAccessibility)
            settings.localTranscriptHistoryEnabled = false
            settings.customMappingEnabled = true
            #expect(settings.needsAccessibility)
            settings.customMappingEnabled = false
            _ = settings.registerBluetoothRemote(identifier: UUID())
            #expect(settings.needsAccessibility)
        }
    }

    @Test func aRemoteThatConnectedOnceCountsAsKnown() throws {
        for (identifier, fingerprint) in [(UUID(), nil), (nil, "test-hid")] as [(UUID?, String?)] {
            try withDefaults { defaults in
                let profile = RemoteDeviceProfile(
                    id: UUID(),
                    model: .rc003,
                    bluetoothIdentifier: identifier,
                    hidFingerprint: fingerprint,
                    mappings: RemoteDeviceMappings(
                        buttonBindings: AppSettings.defaultBindings,
                        buttonShortcuts: [:],
                        secondaryButtonBindings: [:]
                    )
                )
                defaults.set(try JSONEncoder().encode([profile]), forKey: "remoteDeviceProfiles")
                let settings = AppSettings(defaults: defaults)
                settings.setOnboardingWithoutRemote()
                #expect(settings.hasKnownRemote)
                #expect(!settings.isUsedWithoutRemote)
                #expect(settings.mayStartBluetoothAutomatically)
            }
        }
    }

    // MARK: - Pages in use

    @Test @MainActor func setupCanBeFinishedWithoutARemote() async throws {
        let microphone = AudioDeviceInfo(id: 3, uid: "test-mic", name: "Test Microphone")
        let fixture = try OnboardingOffscreenFixture(
            step: .remoteAvailability,
            selectedAudioDeviceUID: VirtualMicrophonePolicy.deviceUID,
            readyAudioStatus: LocalizedMessage(
                "audio.output.current_format", arguments: [VirtualMicrophonePolicy.deviceName]
            ),
            macMicrophones: [microphone],
            completeRuntimeReady: nil,
            permissions: .init(bluetooth: .notDetermined, inputMonitoring: true, accessibility: false)
        )
        defer { fixture.close() }
        let actions = { Set(fixture.probe.actions.keys) }

        // Nothing is chosen yet, so Continue must not move on.
        fixture.probe.invoke("continue")
        #expect(fixture.settings.onboardingStep == .remoteAvailability)
        #expect(actions().contains("control-source.no_remote"))
        fixture.probe.invoke("control-source.no_remote")
        #expect(fixture.settings.onboardingRemoteAvailability == .noRemote)
        fixture.settleLayout()
        fixture.probe.invoke("continue")
        #expect(fixture.settings.onboardingStep == .permissions)
        try await fixture.continueUntil(.voiceTool)
        #expect(fixture.settings.onboardingStep == .voiceTool)
        fixture.probe.invoke("voice-tool.other")
        try await fixture.continueUntil(.audio)
        #expect(fixture.settings.onboardingStep == .audio)
        #expect(!fixture.settings.customMappingEnabled)
        // The steps for the Fn key are there for people who use it.
        #expect(fixture.settings.voiceKeyMode == .function)
        fixture.settleLayout()
        fixture.probe.invoke("continue")
        #expect(fixture.settings.onboardingStep == .audio)
        for index in 0...3 { fixture.probe.invoke("input-guide.\(index)") }
        try await fixture.continueUntil(.complete)
        #expect(fixture.settings.onboardingStep == .complete)
        fixture.settleLayout()
        fixture.probe.invoke("continue")
        #expect(fixture.settings.isOnboardingComplete)
        #expect(fixture.settings.isUsedWithoutRemote)
    }

    @Test @MainActor func clickMicAloneIsEnoughWithoutARemote() async throws {
        let microphone = AudioDeviceInfo(id: 3, uid: "test-mic", name: "Test Microphone")
        let fixture = try OnboardingOffscreenFixture(
            step: .permissions,
            remoteAvailability: .noRemote,
            voiceTool: .unselected,
            speechLanguages: .empty,
            macMicrophones: [microphone],
            completeRuntimeReady: nil,
            permissions: .init(bluetooth: .notDetermined, inputMonitoring: true, accessibility: true)
        )
        defer { fixture.close() }
        // Nothing is chosen yet, but the page says already what ClickMic's own voice typing needs.
        let rows = Set(fixture.probe.actions.keys.filter { $0.hasPrefix("permission.") })
        #expect(rows == ["permission.input-monitoring", "permission.accessibility"])
        #expect(fixture.settings.voiceInputTool == .other)

        try await fixture.continueUntil(.voiceTool)
        fixture.settleLayout()
        #expect(fixture.settings.onboardingVoiceTool == .builtIn)
        #expect(fixture.model.usesBuiltInVoiceTyping)
        #expect(fixture.probe.actions.keys.filter { $0.hasPrefix("input-guide.") }.isEmpty)

        // Continue waits for a language; without internet the person goes on without one.
        fixture.probe.invoke("continue")
        #expect(fixture.settings.onboardingStep == .voiceTool)
        fixture.probe.invoke("voice-tool.languages.skip")
        #expect(fixture.settings.onboardingStep == .complete)
        fixture.settleLayout()
        fixture.probe.invoke("continue")
        #expect(fixture.settings.isOnboardingComplete)
        #expect(fixture.settings.voiceInputTool == .builtIn)
        // The page where the language can be added opens next.
        #expect(fixture.settings.lastOnboardingExitDestination == .voiceTyping)
    }

    @Test @MainActor func permissionsPageAsksOnlyForInputMonitoring() throws {
        let fixture = try OnboardingOffscreenFixture(
            step: .permissions,
            remoteAvailability: .noRemote,
            permissions: .init(bluetooth: .notDetermined, inputMonitoring: false, accessibility: false)
        )
        defer { fixture.close() }
        fixture.settleLayout()
        let rows = Set(fixture.probe.actions.keys.filter { $0.hasPrefix("permission.") })
        #expect(rows == ["permission.input-monitoring"])
        fixture.probe.invoke("continue")
        #expect(fixture.settings.onboardingStep == .permissions)
        fixture.probe.invoke("back")
        #expect(fixture.settings.onboardingStep == .remoteAvailability)
        #expect(fixture.settings.onboardingRemoteAvailability == .noRemote)
    }

    @Test @MainActor func audioPageDoesNotContinueWithoutAWorkingVirtualMicrophone() throws {
        for selected in ["", VirtualMicrophonePolicy.deviceUID] {
            let fixture = try OnboardingOffscreenFixture(
                step: .audio,
                remoteAvailability: .noRemote,
                selectedAudioDeviceUID: selected,
                permissions: .init(bluetooth: .notDetermined, inputMonitoring: true, accessibility: false)
            )
            defer { fixture.close() }
            fixture.probe.invoke("continue")
            #expect(fixture.settings.onboardingStep == .audio)
        }
    }

    @Test @MainActor func goingBackToPickARemoteAsksForItsPermissionsAndPages() async throws {
        let fixture = try OnboardingOffscreenFixture(
            step: .permissions,
            remoteAvailability: .noRemote,
            permissions: .init(bluetooth: .allowedAlways, inputMonitoring: true, accessibility: true)
        )
        defer { fixture.close() }
        fixture.probe.invoke("back")
        fixture.settleLayout()
        fixture.probe.invoke("control-source.xiaomi_remote.rc001")
        #expect(fixture.settings.onboardingRemoteAvailability == .hasRemote)
        fixture.settleLayout()
        fixture.probe.invoke("continue")
        #expect(fixture.settings.onboardingStep == .permissions)
        fixture.settleLayout()
        for id in ["permission.bluetooth", "permission.input-monitoring", "permission.accessibility"] {
            #expect(fixture.probe.actions[id] != nil, "missing \(id)")
        }
        try await fixture.continueUntil(.remote)
        #expect(fixture.settings.onboardingStep == .remote)
    }

    // MARK: - After setup

    @Test func settingsPagesDoNotTreatTheMissingRemoteAsAProblem() throws {
        #expect(VoiceInputReadiness.resolve(.init(isUsedWithoutRemote: true)) == .macMicrophoneOff)
        #expect(!VoiceInputReadiness.macMicrophoneOff.isProblem)
        #expect(VoiceInputReadiness.resolve(.init(isUsedWithoutRemote: true, macMicrophone: .on))
            == .ready(usesMacMicrophone: true))
        #expect(VoiceInputReadiness.resolve(.init()) == .remoteDisconnected)
        let settings = try sourceText("Sources/RemoteMic/SettingsView.swift")
        #expect(settings.contains("return settings.isUsedWithoutRemote ? .notNeeded : .pending"))
        // Adding a remote runs setup, so that its permissions, voice test and button test follow.
        let button = try #require(settings.range(of: "Button(\"connection.no_remote.add\") {"))
        #expect(settings[button.upperBound...].prefix(120).contains("restartSetupForNewRemote("))
        let restart = try #require(settings.range(of: "private func restartSetupForNewRemote("))
        #expect(settings[restart.upperBound...].prefix(300)
            .contains("settings.restartOnboarding(returnDestination: .connection)"))
    }

    // MARK: - Texts

    @Test func textsExistAndPromiseNothingAboutARemote() throws {
        let keys = [
            "onboarding.control_source.no_remote.title",
            "onboarding.control_source.no_remote.detail",
            "onboarding.permissions.no_remote.title",
            "onboarding.permissions.no_remote.detail",
            "onboarding.permissions.input.no_remote.detail",
            "onboarding.complete.no_microphone.title",
            "onboarding.complete.no_microphone.detail",
            "onboarding.complete.no_remote.detail",
            "onboarding.complete.no_remote.voice_app",
            "onboarding.complete.no_remote.turn_on",
            "onboarding.complete.no_remote.voice_key.hold",
            "onboarding.complete.no_remote.voice_key.toggle",
            "onboarding.complete.no_remote.built_in.voice_key",
            "onboarding.permissions.no_remote.built_in.title",
            "onboarding.complete.no_remote.automatic",
            "onboarding.complete.no_remote.add_remote",
            "onboarding.welcome.feature.no_remote",
            "onboarding.permissions.allow",
            "onboarding.permissions.help",
            "connection.no_remote.detail",
            "connection.no_remote.add",
            "permission.status.not_needed",
            "voice_input.capability.mac_microphone.title",
            "voice_input.capability.mac_microphone.detail",
            "voice_input.readiness.ready.mac_microphone",
        ]
        let texts = try englishTexts()
        for key in keys { #expect(texts[key] != nil, "\(key)") }
        // The last page of this path must not claim what only the remote's path tests.
        let view = try sourceText("Sources/RemoteMic/OnboardingView.swift")
        let start = try #require(view.range(of: "private var macMicrophoneGuideContent"))
        let end = try #require(view.range(of: "private func recoveryCard", range: start.upperBound..<view.endIndex))
        let page = view[start.lowerBound..<end.lowerBound]
        #expect(page.contains("onboarding.complete.no_remote."))
        for claim in ["onboarding.complete.voice", "onboarding.complete.controls", "state: .done"] {
            #expect(!page.contains(claim), "\(claim)")
        }
        // Two of the keys above are built from these values.
        #expect(VoiceGestureMode.hold.rawValue == "hold")
        #expect(VoiceGestureMode.toggle.rawValue == "toggle")
    }

    // MARK: - Helpers

    private func canContinue(
        from step: OnboardingStep,
        _ capabilities: OnboardingCapabilities,
        voiceTool: OnboardingVoiceTool = .unselected
    ) -> Bool {
        OnboardingFlowPolicy.canContinue(
            from: step,
            voiceTool: voiceTool,
            remoteAvailability: .noRemote,
            controlMethod: .unselected,
            capabilities: capabilities
        )
    }

    private func failure(
        at step: OnboardingStep,
        _ capabilities: OnboardingCapabilities,
        voiceTool: OnboardingVoiceTool = .other
    ) -> FirstUseFailureReason? {
        FirstUseDiagnosticContext(
            step: step,
            remoteAvailability: .noRemote,
            controlMethod: .unselected,
            voiceTool: voiceTool,
            capabilities: capabilities,
            hasSelectedAudioUID: true
        ).failureReason
    }

    private func recoveryStep(
        _ capabilities: OnboardingCapabilities,
        voiceTool: OnboardingVoiceTool = .other
    ) -> OnboardingStep? {
        OnboardingFlowPolicy.recoveryStep(
            voiceTool: voiceTool,
            remoteAvailability: .noRemote,
            controlMethod: .unselected,
            capabilities: capabilities
        )
    }

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suiteName = "RemoteMicTests.OnboardingWithoutRemote.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        try body(defaults)
    }

    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func sourceText(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}
