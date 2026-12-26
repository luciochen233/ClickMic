import AppKit
import Foundation
import Testing
@testable import RemoteMic

@Suite("Unified button configuration", .serialized)
struct ButtonBindingConfigurationTests {
    private func settings() -> AppSettings {
        AppSettings(defaults: TestUserDefaults(suiteName: "UnifiedButtons.\(UUID().uuidString)")!)
    }

    @Test func mouseMoveDistancePersistsAndDefaultsToTwenty() {
        let settings = settings()
        let configured = ConfiguredButtonAction(
            action: .mouseMoveRight,
            shortcut: nil,
            mouseMoveDistance: 75
        )
        let profileID = settings.selectedRemoteProfileID
        #expect(settings.writeBaseBinding(
            configured,
            for: .right,
            trigger: .singleClick,
            profileID: profileID
        ))
        #expect(settings.buttonMouseMoveDistances[.right] == 75)
        #expect(settings.configuredBaseAction(
            for: .right,
            trigger: .singleClick
        ).resolvedMouseMoveDistance == 75)

        let legacy = ConfiguredButtonAction(
            action: .mouseMoveUp,
            shortcut: nil,
            mouseMoveDistance: nil
        )
        #expect(legacy.resolvedMouseMoveDistance == 20)
        #expect(ConfiguredButtonAction(
            action: .mouseMoveUp,
            shortcut: nil,
            mouseMoveDistance: 0
        ).resolvedMouseMoveDistance == 1)
        #expect(ConfiguredButtonAction(
            action: .mouseMoveUp,
            shortcut: nil,
            mouseMoveDistance: 101
        ).resolvedMouseMoveDistance == 100)
    }

    @Test func mouseClickOnOKDefaultsOffAndSurvivesExport() throws {
        let sourceSuite = "MouseClickOnOK.\(UUID().uuidString)"
        let targetSuite = "MouseClickOnOK-target.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: sourceSuite))
        let targetDefaults = try #require(TestUserDefaults(suiteName: targetSuite))
        defer {
            defaults.removePersistentDomain(forName: sourceSuite)
            targetDefaults.removePersistentDomain(forName: targetSuite)
        }
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.mouseClickOnOKEnabled)
        settings.mouseClickOnOKEnabled = true

        let reopened = AppSettings(defaults: defaults)
        #expect(reopened.mouseClickOnOKEnabled)

        let target = AppSettings(defaults: targetDefaults)
        try target.importConfiguration(from: settings.exportedConfigurationData())
        #expect(target.mouseClickOnOKEnabled)
    }

    @Test func mouseMoveDistanceSurvivesActionSwitch() {
        let settings = settings()
        let profileID = settings.selectedRemoteProfileID
        #expect(settings.writeBaseBinding(
            ConfiguredButtonAction(action: .mouseMoveRight, shortcut: nil, mouseMoveDistance: 42),
            for: .right,
            trigger: .singleClick,
            profileID: profileID
        ))
        #expect(settings.writeBaseBinding(
            ConfiguredButtonAction(action: .returnKey, shortcut: nil),
            for: .right,
            trigger: .singleClick,
            profileID: profileID
        ))
        #expect(settings.writeBaseBinding(
            ConfiguredButtonAction(action: .mouseMoveRight, shortcut: nil),
            for: .right,
            trigger: .singleClick,
            profileID: profileID
        ))
        #expect(settings.configuredBaseAction(
            for: .right,
            trigger: .singleClick
        ).resolvedMouseMoveDistance == 42)
    }

    @Test func mouseMoveDistanceSurvivesShortcutEdit() {
        let settings = settings()
        let configured = ConfiguredButtonAction(
            action: .mouseMoveLeft,
            shortcut: nil,
            mouseMoveDistance: 60
        )
        let profileID = settings.selectedRemoteProfileID
        #expect(settings.writeBaseBinding(
            configured,
            for: .left,
            trigger: .longPress,
            profileID: profileID
        ))
        settings.setShortcut(
            CustomKeyboardShortcut(keyCode: 1, modifierFlags: .command, keyLabel: "S"),
            for: .left,
            trigger: .longPress
        )
        #expect(settings.configuredBaseAction(
            for: .left,
            trigger: .longPress
        ).resolvedMouseMoveDistance == 60)
    }

    @Test func mouseMoveDistanceSurvivesBackupRoundTrip() throws {
        let source = settings()
        let configured = ConfiguredButtonAction(
            action: .mouseMoveDown,
            shortcut: nil,
            mouseMoveDistance: 42
        )
        #expect(source.writeBaseBinding(
            configured,
            for: .down,
            trigger: .singleClick,
            profileID: nil
        ))
        let data = try source.exportedConfigurationData()
        let target = settings()
        try target.importConfiguration(from: data)
        let imported = try #require(target.unifiedBaseBindings.first {
            $0.button == .down && $0.trigger == .singleClick
        })
        #expect(imported.configured.resolvedMouseMoveDistance == 42)
    }

    @Test func invalidMouseMoveDistanceRejectsImport() throws {
        let source = settings()
        let configured = ConfiguredButtonAction(
            action: .mouseMoveRight,
            shortcut: nil,
            mouseMoveDistance: 25
        )
        #expect(source.writeBaseBinding(
            configured,
            for: .right,
            trigger: .singleClick,
            profileID: nil
        ))
        let data = try source.exportedConfigurationData()
        var object = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        var bindings = try #require(object["unifiedBaseBindings"] as? [[String: Any]])
        guard let index = bindings.firstIndex(where: {
            ($0["button"] as? String) == RemoteButton.right.rawValue &&
                ($0["trigger"] as? String) == ButtonTrigger.singleClick.rawValue
        }) else {
            Issue.record("expected the right-button unified binding")
            return
        }
        var binding = bindings[index]
        var action = try #require(binding["configured"] as? [String: Any])
        action["mouseMoveDistance"] = 0
        binding["configured"] = action
        bindings[index] = binding
        object["unifiedBaseBindings"] = bindings
        let invalid = try JSONSerialization.data(withJSONObject: object)
        let target = settings()
        #expect(throws: (any Error).self) {
            try target.importConfiguration(from: invalid)
        }
    }

    @Test(arguments: [true, false]) func saveRecoveryDoesNotReloadConfirmedSuccess(success: Bool) {
        var reloads = 0
        var reads = 0
        let result = ButtonMappingWriteRecovery.perform(write: { success }, reload: { reloads += 1; return true }, matches: { reads += 1; return false })
        #expect(result == (success ? .saved : .failed))
        #expect(reloads == (success ? 0 : 1))
        #expect(reads == (success ? 0 : 1))
    }

    @Test func reloadFailureRemainsUnknownWithoutComparingStaleValue() {
        var compared = false
        let result = ButtonMappingWriteRecovery.perform(write: { false }, reload: { false }, matches: { compared = true; return true })
        #expect(result == .unknown)
        #expect(!compared)
    }

    @Test func staleSuccessReceiptCannotClearNewFailure() {
        let target = ButtonMappingSaveTarget(deviceID: UUID(), button: .back, trigger: .singleClick)
        var state = ButtonMappingSaveState()
        state.record(.saved, retry: .action(.disabled), target: target)
        let receipt = state.receipt
        state.record(.failed, retry: .action(.disabled), target: target)
        state.clearSuccess(receipt)
        #expect(state.outcome == .failed)
        #expect(state.retry != nil)
        #expect(state.target == target)
        state.record(.saved, retry: .action(.disabled), target: target)
        state.clearSuccess(state.receipt)
        #expect(state.outcome == nil)
        #expect(state.retry == nil)
    }

    @Test func actionChangeHoldFeedbackOutlivesTheSuccessReceipt() {
        let target = ButtonMappingSaveTarget(deviceID: UUID(), button: .back, trigger: .singleClick)
        var state = ButtonMappingSaveState()
        state.record(.saved, retry: .action(.disabled), target: target)
        state.holdClearedByActionChange = true
        state.clearSuccess(state.receipt)
        #expect(state.outcome == nil)
        #expect(!state.holdClearedByActionChange)

        state.record(.saved, retry: .action(.disabled), target: target)
        state.holdClearFailedByActionChange = true
        state.clearSuccess(state.receipt)
        #expect(state.outcome == nil)
        #expect(state.holdClearFailedByActionChange)

        state.record(.saved, retry: .action(.disabled), target: target)
        #expect(!state.holdClearFailedByActionChange)
        #expect(!state.holdClearedByActionChange)
    }

    @Test func baseDirectEditPersistsDisabledEscapeAndHoldAcrossRestart() throws {
        let defaults = try #require(TestUserDefaults(suiteName: "Autosave.\(UUID().uuidString)"))
        let source = AppSettings(defaults: defaults)
        let device = source.selectedRemoteProfileID
        #expect(source.writeBaseBinding(.disabled, for: .back, trigger: .singleClick, profileID: device))
        #expect(source.configuredBaseAction(for: .back, trigger: .singleClick).action == .disabled)
        #expect(source.writeBaseBinding(.init(action: .escape, shortcut: nil), for: .back, trigger: .singleClick, profileID: device))
        #expect(source.writeHoldMode(.once, for: .back, profileID: device))
        let reopened = AppSettings(defaults: defaults)
        #expect(reopened.configuredBaseAction(for: .back, trigger: .singleClick).action == .escape)
        #expect(reopened.interactionSettings.modes[RemoteButton.back.rawValue] == "once")
        #expect(!source.writeHoldMode(.repeatSingle, for: .back, profileID: UUID()))
        #expect(source.writeHoldMode(.singleHold, for: .right, profileID: device))
        #expect(source.reloadBaseHoldModes())
        #expect(source.interactionSettings.mode(for: .right) == .singleHold)
        #expect(!source.writeHoldMode(.longHold, for: .up, profileID: device))
        #expect(source.interactionSettings.mode(for: .up) == .once)
    }

    @Test(arguments: ["saved", "recovered", "failed", "unknown"])
    func writeRecoveryReportsWhatWasActuallyStored(mode: String) {
        let result = ButtonMappingWriteRecovery.perform(write: { mode == "saved" },
            reload: { mode != "unknown" }, matches: { mode == "recovered" })
        #expect(result == (mode == "unknown" ? .unknown : mode == "failed" ? .failed : .saved))
    }

    @Test func holdReconciliationRunsOnlyAfterConfirmedAction() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let saveStart = try #require(source.range(of: "private func saveMappingBinding("))
        let saveEnd = try #require(source.range(
            of: "private func setMappingAction(",
            range: saveStart.upperBound..<source.endIndex
        ))
        let saveSource = source[saveStart.lowerBound..<saveEnd.lowerBound]
        #expect(saveSource.contains("ButtonMappingWriteRecovery.perform {"))
        #expect(saveSource.contains("if outcome == .saved {\n            reconcileHoldAfterActionChange("))
        #expect(source.components(separatedBy: "reconcileHoldAfterActionChange(").count - 1 == 2)
    }

    @Test func holdFailureRetryWritesOnlyHoldAndRejectsAnotherTarget() {
        let target = ButtonMappingSaveTarget(deviceID: UUID(), button: .ok, trigger: nil)
        let other = ButtonMappingSaveTarget(deviceID: UUID(), button: .ok, trigger: nil)
        var state = ButtonMappingSaveState()
        state.record(.failed, retry: .hold(.repeatSingle), target: target)
        var actions = 0
        var holds = 0
        #expect(!state.performRetry(target: other, writeAction: { _ in actions += 1 }, writeHold: { _ in holds += 1 }))
        var retriedMode: RemoteButtonHoldMode?
        let accepted = state.performRetry(target: target, writeAction: { _ in actions += 1 }, writeHold: { mode in
            retriedMode = mode
            holds += 1
        })
        #expect(accepted)
        #expect(retriedMode == .repeatSingle)
        #expect(actions == 0)
        #expect(holds == 1)
        state = .init()
        #expect(!state.performRetry(target: target, writeAction: { _ in actions += 1 }, writeHold: { _ in holds += 1 }))
        #expect(holds == 1)
    }

    @Test func devicesAndTriggersRemainIndependent() {
        let settings = settings()
        let first = UUID(), second = UUID()
        settings.setBaseBinding(ConfiguredButtonAction(action: .commandCopy, shortcut: nil),
                                for: .home, trigger: .singleClick, profileID: first)
        settings.setBaseBinding(.disabled, for: .home, trigger: .doubleClick, profileID: first)
        settings.setBaseBinding(ConfiguredButtonAction(action: .returnKey, shortcut: nil),
                                for: .home, trigger: .singleClick, profileID: second)
        #expect(settings.action(for: .home, profileID: first) == .commandCopy)
        #expect(settings.action(for: .home, profileID: second) == .returnKey)
        #expect(settings.configuredAction(for: .home, trigger: .doubleClick, profileID: first) == .disabled)
    }

    @Test func selectedProfileKeepsShortcutMappingsAfterReload() throws {
        let suite = "UnifiedButtons.SelectedProfile.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let profileID = settings.registerHIDRemote(fingerprint: "rc001-mapping")
        settings.selectRemoteProfile(profileID)
        let shortcut = CustomKeyboardShortcut(keyCode: 48, modifierFlags: .command, keyLabel: "Tab")
        let configured = ConfiguredButtonAction(action: .customShortcut, shortcut: shortcut)

        for button in [RemoteButton.tv, .home, .menu, .volumeDown] {
            settings.setBaseBinding(configured, for: button, trigger: .singleClick, profileID: profileID)
        }

        let profile = try #require(settings.remoteDeviceProfiles.first { $0.id == profileID })
        #expect(profile.mappings.parsedButtonBindings[.tv] == .customShortcut)
        #expect(profile.mappings.parsedButtonShortcuts[.tv] == shortcut)
        #expect(profile.mappings.parsedButtonShortcuts[.home] == shortcut)
        #expect(profile.mappings.parsedButtonShortcuts[.menu] == shortcut)
        #expect(profile.mappings.parsedButtonShortcuts[.volumeDown] == shortcut)

        let reopened = AppSettings(defaults: defaults)
        reopened.selectRemoteProfile(profileID)
        for button in [RemoteButton.tv, .home, .menu, .volumeDown] {
            #expect(reopened.configuredAction(for: button, trigger: .singleClick, profileID: profileID) == configured)
        }
    }

    @Test func versionTwoBackupRetainsShortcutParameters() throws {
        let source = settings(), target = settings()
        let shortcut = CustomKeyboardShortcut(keyCode: 0, modifierFlags: .command, keyLabel: "A")
        let binding = ConfiguredButtonAction(action: .customShortcut, shortcut: shortcut)
        source.setBaseBinding(binding, for: .home, trigger: .singleClick, profileID: nil)
        let data = try source.exportedConfigurationData()
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["formatVersion"] as? Int == 2)
        try target.importConfiguration(from: data)
        #expect(target.unifiedBaseBindings.first?.configured == binding)
    }

    @Test func resettingOneDeviceShadowsAnUnscopedBinding() throws {
        let settings = settings()
        let first = settings.registerBluetoothRemote(identifier: UUID())
        let second = settings.registerBluetoothRemote(identifier: UUID())
        let shared = ConfiguredButtonAction(action: .openCodex, shortcut: nil)
        settings.setBaseBinding(shared, for: .home, trigger: .singleClick, profileID: nil)
        settings.selectRemoteProfile(first)
        settings.resetBindings()
        #expect(settings.configuredBaseAction(for: .home, trigger: .singleClick, profileID: first).action == AppSettings.defaultBindings[.home])
        #expect(settings.configuredBaseAction(for: .home, trigger: .singleClick, profileID: second) == shared)
    }

}
