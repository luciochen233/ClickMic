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

    @Test func theChoiceDecidesWhichPagesAppear() {
        #expect(OnboardingPath.path(for: .noRemote).steps == [
            .welcome, .remoteAvailability, .permissions, .audio, .complete,
        ])
        let withRemote: [OnboardingStep] = [
            .welcome, .remoteAvailability, .permissions, .remote, .audio, .voiceTool,
            .voiceTest, .controls, .complete,
        ]
        #expect(OnboardingPath.path(for: .hasRemote).steps == withRemote)
        #expect(OnboardingPath.path(for: .unselected).steps == withRemote)
    }

    @Test func nextBackProgressAndPhasesAgreeWithTheShorterPath() {
        let path = OnboardingPath.withoutRemote
        for (index, step) in path.steps.enumerated() {
            #expect(path.previous(before: step) == (index == 0 ? nil : path.steps[index - 1]))
            #expect(path.next(after: step) == (index == 4 ? nil : path.steps[index + 1]))
            #expect(path.progress(at: step) == Double(index) / 4)
        }
        #expect(path.steps.map(OnboardingPhase.phase(for:)) == [
            .prepare, .prepare, .setup, .setup, .tryIt,
        ])
        for skipped in [OnboardingStep.remote, .voiceTool, .voiceTest, .controls] {
            #expect(path.previous(before: skipped) == nil)
            #expect(path.next(after: skipped) == nil)
        }
    }

    @Test func aPageThatThePathDoesNotHaveResumesAtTheOneBeforeIt() {
        let path = OnboardingPath.withoutRemote
        #expect(path.resumeStep(from: .remote) == .permissions)
        #expect(path.resumeStep(from: .voiceTool) == .audio)
        #expect(path.resumeStep(from: .voiceTest) == .audio)
        #expect(path.resumeStep(from: .controls) == .audio)
        for step in path.steps { #expect(path.resumeStep(from: step) == step) }
        for step in OnboardingStep.allCases {
            #expect(OnboardingPath.withRemote.resumeStep(from: step) == step)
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

    @Test func onlyInputMonitoringIsRequiredWithoutARemote() {
        let without = OnboardingPermissionRequirements.required(
            remoteAvailability: .noRemote, controlMethod: .unselected
        )
        #expect(without == .init(bluetooth: false, inputMonitoring: true, accessibility: false))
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

        // A remote's path still wants its engine.
        #expect(!OnboardingAudioReadinessPolicy.isSatisfiedAtCompletion(
            remoteAvailability: .hasRemote, audioOutputSelected: true, audioReady: false
        ))
    }

    @Test func anUpdateOnlyRepairsPermissionsThatAreUsed() {
        func opens(_ availability: OnboardingRemoteAvailability, input: Bool) -> Bool {
            CompletedUpdatePermissionRepairPolicy.shouldOpenPermissions(
                isOnboardingComplete: true,
                completedUpdate: true,
                remoteAvailability: availability,
                bluetoothGranted: false,
                inputMonitoringGranted: input,
                accessibilityGranted: false
            )
        }
        #expect(!opens(.noRemote, input: true))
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
        for step in OnboardingPath.withoutRemote.steps.dropFirst() {
            try withDefaults { defaults in
                let settings = AppSettings(defaults: defaults)
                settings.setOnboardingWithoutRemote()
                settings.setOnboardingStep(step)

                let relaunched = AppSettings(defaults: defaults)
                #expect(relaunched.onboardingStep == step)
                #expect(relaunched.onboardingRemoteAvailability == .noRemote)
                #expect(relaunched.onboardingControlSource == .unselected)
                #expect(relaunched.onboardingControlMethod == .unselected)
                #expect(relaunched.onboardingXiaomiRemoteModel == nil)
                #expect(!relaunched.isOnboardingComplete)
                #expect(!relaunched.mayStartBluetoothAutomatically)
            }
        }
    }

    @Test func contradictingStoredValuesFollowTheChoice() throws {
        try withDefaults { defaults in
            defaults.set("no_remote", forKey: "onboarding.remoteAvailability")
            defaults.set(OnboardingStep.voiceTest.rawValue, forKey: "onboarding.step")
            defaults.set(OnboardingControlMethod.physicalRemote.rawValue, forKey: "onboarding.controlMethod")
            defaults.set(OnboardingControlSource.xiaomiRemote.rawValue, forKey: "onboarding.controlSource")
            let settings = AppSettings(defaults: defaults)
            #expect(settings.onboardingStep == .audio)
            #expect(settings.onboardingControlMethod == .unselected)
            #expect(settings.onboardingControlSource == .unselected)
        }
    }

    @Test func valuesStoredBeforeThisChoiceExistedKeepTheRemotePath() throws {
        for step in OnboardingStep.allCases {
            try withDefaults { defaults in
                defaults.set(step.rawValue, forKey: "onboarding.step")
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
            #expect(OnboardingPath.path(for: settings.onboardingRemoteAvailability) == .withRemote)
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
            #expect(OnboardingPath.path(for: settings.onboardingRemoteAvailability) == .withRemote)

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
        try await fixture.continueUntil(.audio)
        #expect(fixture.settings.onboardingStep == .audio)
        #expect(!fixture.settings.customMappingEnabled)
        try await fixture.continueUntil(.complete)
        #expect(fixture.settings.onboardingStep == .complete)
        fixture.settleLayout()
        fixture.probe.invoke("continue")
        #expect(fixture.settings.isOnboardingComplete)
        #expect(fixture.settings.isUsedWithoutRemote)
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
        let voice = try sourceText("Sources/RemoteMic/VoiceInputSettingsView.swift")
        for name in ["private var stepsHint: String {", "private var voicePlan: VoicePlan {"] {
            let start = try #require(voice.range(of: name))
            let body = voice[start.upperBound...].prefix(1_200)
            let without = try #require(body.range(of: "if settings.isUsedWithoutRemote {"))
            let disconnected = try #require(body.range(of: "if !selectedRemoteConnected {"))
            #expect(without.lowerBound < disconnected.lowerBound)
        }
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

    @Test func textsExistInBothLanguagesAndPromiseNothingAboutARemote() throws {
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
            "onboarding.complete.no_remote.automatic",
            "onboarding.complete.no_remote.add_remote",
            "onboarding.recovery.permission.input_monitoring_denied.no_remote.title",
            "onboarding.recovery.permission.input_monitoring_denied.no_remote.detail",
            "onboarding.recovery.permission.input_monitoring_denied.no_remote.action",
            "connection.no_remote.detail",
            "connection.no_remote.add",
            "permission.status.not_needed",
            "voice_input.capability.mac_microphone.title",
            "voice_input.capability.mac_microphone.detail",
            "voice_input.steps.hint.mac_microphone",
        ]
        // The last page of this path must not claim what only the remote's path tests.
        let claims = ["button", "Bluetooth", "tested", "按键已", "蓝牙", "已通过"]
        for language in ["en", "zh-Hans"] {
            let table = try strings(language)
            for key in keys {
                #expect(table[key]?.isEmpty == false, "\(language) \(key)")
            }
            for (key, text) in table where key.hasPrefix("onboarding.complete.no_") {
                for claim in claims { #expect(!text.contains(claim), "\(language) \(key)") }
            }
        }
        #expect(try strings("en")["onboarding.control_source.no_remote.title"] == "I don’t have a remote yet")
        #expect(try strings("zh-Hans")["onboarding.control_source.no_remote.title"] == "我还没有遥控器")
        // Two of the keys above are built from these values.
        #expect(VoiceGestureMode.hold.rawValue == "hold")
        #expect(VoiceGestureMode.toggle.rawValue == "toggle")
    }

    // MARK: - Helpers

    private func canContinue(from step: OnboardingStep, _ capabilities: OnboardingCapabilities) -> Bool {
        OnboardingFlowPolicy.canContinue(
            from: step,
            voiceTool: .unselected,
            remoteAvailability: .noRemote,
            controlMethod: .unselected,
            capabilities: capabilities
        )
    }

    private func failure(
        at step: OnboardingStep,
        _ capabilities: OnboardingCapabilities
    ) -> FirstUseFailureReason? {
        FirstUseDiagnosticContext(
            step: step,
            remoteAvailability: .noRemote,
            controlMethod: .unselected,
            capabilities: capabilities,
            hasSelectedAudioUID: true
        ).failureReason
    }

    private func recoveryStep(_ capabilities: OnboardingCapabilities) -> OnboardingStep? {
        OnboardingFlowPolicy.recoveryStep(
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

    private func strings(_ language: String) throws -> [String: String] {
        let url = root.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }
}
