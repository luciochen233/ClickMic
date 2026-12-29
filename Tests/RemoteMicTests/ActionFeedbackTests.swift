import AppKit
import Foundation
import Testing
@testable import RemoteMic

@Suite("Action feedback center", .serialized)
@MainActor
struct ActionFeedbackCenterTests {
    private final class TestClock {
        var date = Date(timeIntervalSince1970: 1_700_000_000)
    }

    private func makeLocalization(
        _ language: AppLanguage = .english
    ) throws -> (LocalizationStore, UserDefaults, String) {
        let name = "ActionFeedbackTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = language
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        return (localization, defaults, name)
    }

    private func makeCenter(
        clock: TestClock = TestClock(),
        successDuration: TimeInterval = 60,
        failureDuration: TimeInterval = 60,
        mergeWindow: TimeInterval = 2,
        copiedDuration: TimeInterval = 2,
        logs: @escaping (String) -> Void = { _ in },
        pasteboard: @escaping (String) -> Void = { _ in }
    ) -> ActionFeedbackCenter {
        ActionFeedbackCenter(
            now: { clock.date },
            successDuration: successDuration,
            failureDuration: failureDuration,
            mergeWindow: mergeWindow,
            copiedDuration: copiedDuration,
            log: logs,
            pasteboardWriter: pasteboard
        )
    }

    private func event(
        actionID: String = "open_app",
        name: String = "打开微信",
        result: ActionFeedbackResult = .success,
        presentsSuccess: Bool = true,
        presentsFailure: Bool = true,
        elapsed: Int = 128,
        at date: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> ActionFeedbackEvent {
        ActionFeedbackEvent(
            operationID: "operation-1",
            actionID: actionID,
            actionName: name,
            result: result,
            elapsedMilliseconds: elapsed,
            timestamp: date,
            presentsSuccess: presentsSuccess,
            presentsFailure: presentsFailure
        )
    }

    @Test func successUsesStandardTipBubbleTitle() throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        let center = makeCenter()
        center.record(event(), strings: ActionFeedbackStrings(localization: localization))

        #expect(center.presentation?.kind == .success)
        #expect(center.presentation?.title == text("action_feedback.success.title", "打开微信"))
        #expect(center.presentation?.context == nil)
        #expect(center.presentation?.detail == nil)
        #expect(center.presentation?.action == nil)
        center.dismiss()
    }

    @Test func successAutoDismisses() async throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        let center = makeCenter(successDuration: 0.04)
        center.record(event(), strings: ActionFeedbackStrings(localization: localization))
        #expect(center.presentation != nil)
        // All tests share the main queue, so time alone does not show that nothing happens.
        let deadline = Date().addingTimeInterval(3)
        var turns = 0
        while center.presentation != nil, turns < 60 || Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
            turns += 1
        }
        #expect(center.presentation == nil)
    }

    @Test func failurePresentationCanBeDisabledByTheMasterSwitch() throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        var logs: [String] = []
        let center = makeCenter(logs: { logs.append($0) })
        center.record(
            event(result: .failure(.executionFailed), presentsFailure: false),
            strings: ActionFeedbackStrings(localization: localization)
        )

        #expect(center.presentation == nil)
        #expect(logs.contains { $0.contains("presentation=disabled_failure") })
    }

    @Test func feedbackSwitchesPersistAndRoundTrip() throws {
        let name = "ActionFeedbackTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.showActionFeedback)
        #expect(settings.showActionSuccessFeedback)

        settings.showActionFeedback = false
        settings.showActionSuccessFeedback = false
        let reloaded = AppSettings(defaults: defaults)
        #expect(!reloaded.showActionFeedback)
        #expect(!reloaded.showActionSuccessFeedback)

        let data = try settings.exportedConfigurationData()
        let targetName = "ActionFeedbackTests.\(UUID().uuidString)"
        let targetDefaults = try #require(TestUserDefaults(suiteName: targetName))
        defer { targetDefaults.removePersistentDomain(forName: targetName) }
        let target = AppSettings(defaults: targetDefaults)
        try target.importConfiguration(from: data)
        #expect(!target.showActionFeedback)
        #expect(!target.showActionSuccessFeedback)
    }

    @Test func successDoesNotMergeAfterItsOwnLifetime() throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        let clock = TestClock()
        let center = makeCenter(clock: clock, successDuration: 1.3, mergeWindow: 2)
        let strings = ActionFeedbackStrings(localization: localization)

        center.record(event(), strings: strings)
        clock.date = clock.date.addingTimeInterval(1.5)
        center.record(event(), strings: strings)

        #expect(center.presentation?.count == 1)
        #expect(center.presentation?.title == text("action_feedback.success.title", "打开微信"))
    }

    @Test func sameSuccessMergesCountAndDifferentSuccessMergesActions() throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        let clock = TestClock()
        let center = makeCenter(clock: clock)
        let strings = ActionFeedbackStrings(localization: localization)

        center.record(event(actionID: "a", name: "打开微信"), strings: strings)
        clock.date = clock.date.addingTimeInterval(0.1)
        center.record(event(actionID: "a", name: "打开微信"), strings: strings)
        #expect(center.presentation?.count == 2)
        #expect(center.presentation?.title == text("action_feedback.success.repeat", "打开微信", "2"))

        clock.date = clock.date.addingTimeInterval(0.1)
        center.record(event(actionID: "b", name: "打开 Safari"), strings: strings)
        #expect(center.presentation?.count == 3)
        #expect(center.presentation?.title == text("action_feedback.success.multiple", "3"))
        center.dismiss()
    }

    @Test func failureReplacesSuccessAndSuccessCannotReplaceFailure() throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        let clock = TestClock()
        var logs: [String] = []
        let center = makeCenter(clock: clock, logs: { logs.append($0) })
        let strings = ActionFeedbackStrings(localization: localization)

        center.record(event(), strings: strings)
        #expect(center.presentation?.kind == .success)

        clock.date = clock.date.addingTimeInterval(0.1)
        center.record(
            event(
                actionID: "send",
                name: "发送到微信",
                result: .failure(.shortcutNotDelivered)
            ),
            strings: strings
        )
        #expect(center.presentation?.kind == .failure)
        #expect(center.presentation?.context == text("action_feedback.failure.shortcut_not_delivered.context"))

        clock.date = clock.date.addingTimeInterval(0.1)
        center.record(event(), strings: strings)
        #expect(center.presentation?.kind == .failure)
        #expect(logs.contains { $0.contains("presentation=suppressed_by_failure") })
        center.dismiss()
    }

    @Test func sameFailureMergesAndTimeoutStaysDistinct() throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        let clock = TestClock()
        let center = makeCenter(clock: clock)
        let strings = ActionFeedbackStrings(localization: localization)

        center.record(
            event(
                actionID: "send",
                name: "发送到微信",
                result: .failure(.shortcutNotDelivered)
            ),
            strings: strings
        )
        clock.date = clock.date.addingTimeInterval(0.1)
        center.record(
            event(
                actionID: "send",
                name: "发送到微信",
                result: .failure(.shortcutNotDelivered)
            ),
            strings: strings
        )
        #expect(center.presentation?.count == 2)
        #expect(center.presentation?.title.contains("×2") == true)

        clock.date = clock.date.addingTimeInterval(0.1)
        center.record(
            event(actionID: "send", name: "发送到微信", result: .timedOut),
            strings: strings
        )
        #expect(center.presentation?.count == 1)
        #expect(center.presentation?.title == text("action_feedback.timeout.title", "发送到微信"))
        #expect(center.presentation?.context == text("action_feedback.timeout.context"))
        center.dismiss()
    }

    @Test func disabledSuccessOnlyLogs() throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        var logs: [String] = []
        let center = makeCenter(logs: { logs.append($0) })
        center.record(
            event(presentsSuccess: false),
            strings: ActionFeedbackStrings(localization: localization)
        )
        #expect(center.presentation == nil)
        #expect(logs.contains { $0.contains("presentation=disabled_success") })
    }

    @Test func hoverPausesFailureDismissal() async throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        let center = makeCenter(failureDuration: 0.08)
        let strings = ActionFeedbackStrings(localization: localization)
        center.record(
            event(result: .failure(.executionFailed)),
            strings: strings
        )
        #expect(center.presentation != nil)

        center.setHovering(true)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(center.presentation != nil)

        center.setHovering(false)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(center.presentation == nil)
    }

    @Test func copyDiagnosticsIsSanitizedAndResetsCopiedState() async throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        var copied: String?
        let center = makeCenter(
            copiedDuration: 0.03,
            pasteboard: { copied = $0 }
        )
        let strings = ActionFeedbackStrings(localization: localization)
        center.record(
            event(
                actionID: "send",
                name: "Secret Action",
                result: .failure(.shortcutNotDelivered),
                elapsed: 128
            ),
            strings: strings
        )
        #expect(center.presentation?.kind == .failure)
        center.copyDiagnostics()

        let text = try #require(copied)
        #expect(text.contains("operation-1"))
        #expect(text.contains("shortcut_not_delivered"))
        #expect(text.contains("128 ms"))
        #expect(!text.contains("Secret Action"))
        #expect(center.copiedPresentationID != nil)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(center.copiedPresentationID == nil)
        center.dismiss()
    }

    @Test func availableActionIsShownAndPerformed() throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        let center = makeCenter()
        var performed: ActionFeedbackAction?
        center.configureStandardActions(
            openSystemSettings: {},
            openAutomationSettings: {},
            reselectAction: { performed = .reselectAction }
        )
        center.record(
            event(result: .failure(.targetMissing)),
            strings: ActionFeedbackStrings(localization: localization)
        )
        #expect(center.presentation?.action == .reselectAction)
        #expect(center.presentation?.actionTitle == text("action_feedback.action.reselect"))
        center.perform(.reselectAction)
        #expect(performed == .reselectAction)
        #expect(center.presentation == nil)
    }

    @Test func automationPermissionFailureOffersAutomationSettingsAction() throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        let center = makeCenter()
        var openedAutomationSettings = false
        center.configureStandardActions(
            openSystemSettings: {},
            openAutomationSettings: { openedAutomationSettings = true },
            reselectAction: {}
        )
        center.record(
            event(result: .failure(.automationPermissionDenied)),
            strings: ActionFeedbackStrings(localization: localization)
        )
        let failure = "action_feedback.failure.automation_permission_denied"
        #expect(center.presentation?.context == text("\(failure).context"))
        #expect(center.presentation?.detail == text("\(failure).detail"))
        #expect(center.presentation?.action == .openAutomationSettings)
        #expect(center.presentation?.actionTitle == text("notice.action.open_system_settings"))
        center.perform(.openAutomationSettings)
        #expect(openedAutomationSettings)
        #expect(center.presentation == nil)
    }

    @Test func retryActionRequiresEventHandler() throws {
        let (localization, defaults, name) = try makeLocalization()
        defer { defaults.removePersistentDomain(forName: name) }
        let center = makeCenter()
        var retried = false
        center.record(
            event(result: .failure(.shortcutNotDelivered)),
            strings: ActionFeedbackStrings(localization: localization)
        )
        #expect(center.presentation?.action == nil)

        center.dismiss()
        center.record(
            event(result: .failure(.shortcutNotDelivered)),
            strings: ActionFeedbackStrings(localization: localization),
            handlers: ActionFeedbackActionHandlers(retry: { retried = true })
        )
        #expect(center.presentation?.action == .retry)
        #expect(center.presentation?.actionTitle == text("notice.action.retry"))
        center.perform(.retry)
        #expect(retried)
        center.dismiss()
    }
}

@Suite("Action feedback classification")
struct ActionFeedbackClassificationTests {
    @Test func repeatableActionsDoNotShowSuccessFeedback() {
        #expect(!ConfiguredButtonAction(action: .arrowUp, shortcut: nil).showsActionSuccessFeedback)
        #expect(!ConfiguredButtonAction(action: .scrollDown, shortcut: nil).showsActionSuccessFeedback)
        #expect(!ConfiguredButtonAction(action: .volumeUp, shortcut: nil).showsActionSuccessFeedback)
        #expect(!ConfiguredButtonAction(action: .appSwitcher, shortcut: nil).showsActionSuccessFeedback)
        #expect(!ConfiguredButtonAction(action: .pageDown, shortcut: nil).showsActionSuccessFeedback)
        #expect(ConfiguredButtonAction(action: .commandCopy, shortcut: nil).showsActionSuccessFeedback)
        #expect(ConfiguredButtonAction(action: .openWeChat, shortcut: nil).showsActionSuccessFeedback)
        let direction = CustomKeyboardShortcut(
            keyCode: 126,
            modifierFlags: [],
            keyLabel: "↑"
        )
        #expect(!ConfiguredButtonAction(
            action: .customShortcut,
            shortcut: direction
        ).showsActionSuccessFeedback)
    }
}

@Suite("Action feedback layout")
struct ActionFeedbackLayoutTests {
    @Test func centersOnScreen() {
        let origin = ActionFeedbackLayout.origin(
            screenFrame: CGRect(x: 0, y: 0, width: 1_000, height: 800),
            panelSize: CGSize(width: 400, height: 200)
        )
        #expect(origin.x == 300)
        #expect(origin.y == 300)
    }

    @Test func centersOnOffsetScreen() {
        let origin = ActionFeedbackLayout.origin(
            screenFrame: CGRect(x: 10, y: 20, width: 200, height: 100),
            panelSize: CGSize(width: 40, height: 40)
        )
        #expect(origin.x == 90)
        #expect(origin.y == 50)
    }
}

@Suite("Action feedback localization")
@MainActor
struct ActionFeedbackLocalizationTests {
    private func setup(_ language: AppLanguage) throws -> (LocalizationStore, UserDefaults, String) {
        let name = "ActionFeedbackLocalization.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = language
        return (
            LocalizationStore(
                settings: settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
            ),
            defaults,
            name
        )
    }

    @Test func feedbackLevelKeepsUsingTheTwoStoredSwitches() throws {
        let (localization, defaults, name) = try setup(.english)
        _ = localization
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        for (level, shows, showsSuccess) in [
            (ActionFeedbackLevel.all, true, true), (.failures, true, false),
        ] {
            settings.actionFeedbackLevel = level
            #expect(settings.actionFeedbackLevel == level)
            #expect(settings.showActionFeedback == shows)
            #expect(settings.showActionSuccessFeedback == showsSuccess)
            // Turning everything off keeps the choice about successes.
            settings.actionFeedbackLevel = .off
            #expect(settings.actionFeedbackLevel == .off)
            #expect(!settings.showActionFeedback)
            #expect(settings.showActionSuccessFeedback == showsSuccess)
        }
    }

    @Test func everyFeedbackKeyExists() throws {
        let keys = [
            "action_feedback.success.title",
            "action_feedback.success.repeat",
            "action_feedback.success.multiple",
            "action_feedback.failure.title",
            "action_feedback.timeout.title",
            "action_feedback.timeout.context",
            "action_feedback.timeout.detail",
            "action_feedback.action.open_application",
            "action_feedback.action.reselect",
            "action_feedback.action.copy_diagnostics",
            "action_feedback.action.copied",
            "action_feedback.diagnostics.note",
            "action_feedback.open_application_name",
            "settings.general.action_feedback.title",
            "settings.general.action_feedback.help",
        ] + ActionFeedbackLevel.allCases.map(\.titleKey) + ActionFeedbackFailureKind.allCases.flatMap {
            [
                "action_feedback.failure.\($0.rawValue).context",
                "action_feedback.failure.\($0.rawValue).detail",
            ]
        }
        let texts = try englishTexts()
        for key in keys { #expect(texts[key] != nil, "\(key)") }
    }

    @Test func diagnosticsNeverContainActionName() throws {
        let (localization, defaults, name) = try setup(.english)
        defer { defaults.removePersistentDomain(forName: name) }
        let strings = ActionFeedbackStrings(localization: localization)
        let event = ActionFeedbackEvent(
            operationID: "op-123",
            actionID: "customShortcut",
            actionName: "Very Secret Shortcut",
            result: .failure(.shortcutNotDelivered),
            elapsedMilliseconds: 42,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let text = ActionFeedbackDiagnostics.text(
            event: event,
            strings: strings,
            bundle: Bundle.main,
            processInfo: .processInfo
        )
        #expect(text.contains("op-123"))
        #expect(text.contains("customShortcut"))
        #expect(text.contains("42 ms"))
        #expect(!text.contains("Very Secret Shortcut"))
        #expect(text.contains(strings.diagnosticsNote))
    }
}
