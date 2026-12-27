import Foundation
import Testing
@testable import RemoteMic

@Suite("Bridge app model action regression", .serialized)
@MainActor
struct BridgeAppModelActionRegressionTests {
    private static func profile() -> CustomApplicationProfile {
        CustomApplicationProfile(
            displayName: "Example Agent",
            bundleIdentifier: "com.example.agent",
            applicationPath: "/Applications/Example Agent.app",
            focusStrategy: .recordedAccessibility
        )
    }

    private func makeSettings() throws -> (AppSettings, UserDefaults, String) {
        let suiteName = "BridgeAppModelActionRegression.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .english
        // Action feedback is off by default; these tests cover the enabled path.
        settings.showActionFeedback = true
        settings.showActionSuccessFeedback = true
        return (settings, defaults, suiteName)
    }

    private func waitForFeedback() async throws {
        try await Task.sleep(nanoseconds: 30_000_000)
    }

    @Test func customApplicationOpensThroughBridgeAndShowsSuccess() async throws {
        let (settings, defaults, suiteName) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let profile = Self.profile()
        settings.addCustomApplicationProfile(profile)
        var sent: [(ButtonAction, UUID?)] = []
        let model = BridgeAppModel(
            settings: settings,
            actionSender: { action, _, _, applicationProfile, completion in
                sent.append((action, applicationProfile?.id))
                completion(true)
                return true
            },
            customApplicationURLResolver: { _ in
                URL(fileURLWithPath: "/Applications/Example Agent.app")
            }
        )
        ActionFeedbackCenter.shared.resetMergeStateForTesting()

        let handled = model.performConfiguredAction(ConfiguredButtonAction(
            action: .openCustomApplication,
            shortcut: nil,
            applicationProfileID: profile.id
        ))

        #expect(handled)
        #expect(sent.count == 1)
        #expect(sent.first?.0 == .openCustomApplication)
        #expect(sent.first?.1 == profile.id)
        try await waitForFeedback()
        #expect(ActionFeedbackCenter.shared.presentation?.kind == .success)
        #expect(ActionFeedbackCenter.shared.presentation?.title.contains("Example Agent") == true)
        ActionFeedbackCenter.shared.dismiss()
    }

    @Test func missingApplicationThroughBridgeReturnsFailureAndShowsNotice() async throws {
        let (settings, defaults, suiteName) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let profile = Self.profile()
        settings.addCustomApplicationProfile(profile)
        var sentCount = 0
        let model = BridgeAppModel(
            settings: settings,
            actionSender: { _, _, _, _, completion in
                sentCount += 1
                completion(true)
                return true
            },
            customApplicationURLResolver: { _ in nil }
        )
        ActionFeedbackCenter.shared.resetMergeStateForTesting()

        let handled = model.performConfiguredAction(ConfiguredButtonAction(
            action: .openCustomApplication,
            shortcut: nil,
            applicationProfileID: profile.id
        ))

        #expect(!handled)
        #expect(sentCount == 0)
        try await waitForFeedback()
        #expect(ActionFeedbackCenter.shared.presentation?.kind == .failure)
        #expect(ActionFeedbackCenter.shared.presentation?.context == text("action_feedback.failure.target_missing.context"))
        #expect(ActionFeedbackCenter.shared.presentation?.title.contains("Example Agent") == true)
        ActionFeedbackCenter.shared.dismiss()
    }

    @Test func actionSenderFailureThroughBridgeShowsNotice() async throws {
        let (settings, defaults, suiteName) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let profile = Self.profile()
        settings.addCustomApplicationProfile(profile)
        let model = BridgeAppModel(
            settings: settings,
            actionSender: { _, _, _, _, completion in
                completion(false)
                return false
            },
            customApplicationURLResolver: { _ in
                URL(fileURLWithPath: "/Applications/Example Agent.app")
            }
        )
        ActionFeedbackCenter.shared.resetMergeStateForTesting()

        let handled = model.performConfiguredAction(ConfiguredButtonAction(
            action: .openCustomApplication,
            shortcut: nil,
            applicationProfileID: profile.id
        ))

        #expect(!handled)
        try await waitForFeedback()
        #expect(ActionFeedbackCenter.shared.presentation?.kind == .failure)
        #expect(ActionFeedbackCenter.shared.presentation?.context == text("action_feedback.failure.target_unavailable.context"))
        ActionFeedbackCenter.shared.dismiss()
    }

    @Test func toggleDarkModeReportsAutomationPermissionAndExecutionOutcomes() async throws {
        let (settings, defaults, suiteName) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var outcomes: [SystemAppearanceToggleOutcome] = []
        var openedAutomationSettings = false
        let model = BridgeAppModel(
            settings: settings,
            appearanceToggle: { _, completion in
                completion(outcomes.removeFirst())
            }
        )
        ActionFeedbackCenter.shared.resetMergeStateForTesting()
        ActionFeedbackCenter.shared.configureStandardActions(
            openSystemSettings: {},
            openAutomationSettings: { openedAutomationSettings = true },
            reselectAction: {}
        )
        let configured = ConfiguredButtonAction(action: .toggleDarkMode, shortcut: nil)

        outcomes = [.toggled(isDark: true)]
        #expect(model.performConfiguredAction(configured))
        try await waitForFeedback()
        #expect(ActionFeedbackCenter.shared.presentation?.kind == .success)
        ActionFeedbackCenter.shared.dismiss()

        outcomes = [.permissionDenied]
        #expect(model.performConfiguredAction(configured))
        try await waitForFeedback()
        let permissionFailure = ActionFeedbackCenter.shared.presentation
        #expect(permissionFailure?.kind == .failure)
        let failure = "action_feedback.failure.automation_permission_denied"
        #expect(permissionFailure?.context == text("\(failure).context"))
        #expect(permissionFailure?.detail == text("\(failure).detail"))
        #expect(permissionFailure?.action == .openAutomationSettings)
        ActionFeedbackCenter.shared.perform(.openAutomationSettings)
        #expect(openedAutomationSettings)
        ActionFeedbackCenter.shared.dismiss()

        outcomes = [.failed]
        #expect(model.performConfiguredAction(configured))
        try await waitForFeedback()
        #expect(ActionFeedbackCenter.shared.presentation?.kind == .failure)
        #expect(ActionFeedbackCenter.shared.presentation?.context == text("action_feedback.failure.execution_failed.context"))
        ActionFeedbackCenter.shared.dismiss()

        outcomes = [.timedOut]
        #expect(model.performConfiguredAction(configured))
        try await waitForFeedback()
        #expect(ActionFeedbackCenter.shared.presentation?.kind == .failure)
        #expect(ActionFeedbackCenter.shared.presentation?.context == text("action_feedback.failure.execution_failed.context"))
        ActionFeedbackCenter.shared.dismiss()
    }

    @Test func selectingToggleDarkModeRequestsAutomationAuthorizationBeforeUse() throws {
        let (settings, defaults, suiteName) = try makeSettings()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var requestedOperationID: String?
        var authorizationOutcome: SystemAppearanceAuthorizationOutcome?
        var toggleCalls = 0
        let model = BridgeAppModel(
            settings: settings,
            appearanceToggle: { _, _ in toggleCalls += 1 },
            appearanceAuthorizationRequest: { operationID, completion in
                requestedOperationID = operationID
                completion(.authorized(isDark: true))
            }
        )

        model.requestSystemAppearanceAuthorization { outcome in
            authorizationOutcome = outcome
        }

        #expect(requestedOperationID?.isEmpty == false)
        #expect(authorizationOutcome == .authorized(isDark: true))
        #expect(toggleCalls == 0)
    }
}
