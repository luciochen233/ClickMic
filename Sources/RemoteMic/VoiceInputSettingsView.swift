import AppKit
import SwiftUI

private struct VoiceToolActionFeedback: Equatable {
    let tool: VoiceInputTool
    let outcome: VoiceInputToolActionOutcome
}

private struct VoiceInputSwitchHintCopy {
    let title: String
    let text: String
    let steps: [String]
    let openTool: VoiceInputTool?
}

/// The content of the Voice Input page: whether speaking works, a field to try it,
/// and the voice tool and key.
///
/// It only sends public shortcuts through the existing Fn-tap session; it never
/// reads or edits a third-party app.
struct VoiceInputSettingsView: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    let onOpenConnection: () -> Void
    @EnvironmentObject private var localization: LocalizationStore

    @State private var installation: [VoiceInputTool: VoiceInputToolInstallationState] = [:]
    @State private var runningTools: Set<VoiceInputTool> = []
    @State private var didEnsureFnTapMode = false
    @State private var accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
    @State private var toolActionFeedback: VoiceToolActionFeedback?
    @State private var availableInputSources: [SystemInputSource] = []
    @State private var currentInputSourceID: String?
    @State private var isInputSourceListExpanded = false
    /// Counts the times the page itself opened the input-source options.
    @State private var inputSourceOptionsOpenings = 0
    /// The tool picked while the page is open. Its setup steps are shown at once.
    @State private var newlyPickedTool: VoiceInputTool?
    @State private var switchHintState = VoiceInputSwitchHintState()
    @State private var didApplyScreenshotFixture = false
    @State private var voiceTestText = ""
    @FocusState private var isVoiceTestFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            readinessCard
            toolAndKeyCard
            optionsCard
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onAppear {
            refreshSystemState(trigger: "appear")
            applyScreenshotFixtureIfNeeded()
            model.applyAutomaticInputSourceSwitchDefaultIfNeeded(
                currentInputSourceID: currentInputSourceID,
                availableInputSourceIDs: Set(availableInputSources.map(\.id))
            )
            normalizeLegacyVoiceInputModeIfNeeded()
            openInputSourceOptionsIfNeeded()
            if !didEnsureFnTapMode {
                didEnsureFnTapMode = true
                if settings.voiceInputTool.requiresFunctionTap,
                   settings.voiceKeyMode == .function,
                   !settings.voiceFnTapModeEnabled,
                   !model.isStreaming {
                    model.setVoiceInputTool(settings.voiceInputTool)
                }
            }
            DispatchQueue.main.async {
                isVoiceTestFieldFocused = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemState(trigger: "foreground")
            normalizeLegacyVoiceInputModeIfNeeded()
            ensureFnTapModeIfAccessibilityGranted()
        }
        .onReceive(DistributedNotificationCenter.default().publisher(
            for: SystemInputSourceCatalog.enabledInputSourcesDidChangeNotification
        ).receive(on: RunLoop.main)) { _ in
            refreshInputSources(trigger: "enabled_sources_changed")
        }
        .onReceive(DistributedNotificationCenter.default().publisher(
            for: SystemInputSourceCatalog.selectedInputSourceDidChangeNotification
        ).receive(on: RunLoop.main)) { _ in
            refreshCurrentInputSource()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(
            for: NSWorkspace.didLaunchApplicationNotification
        )) { _ in
            refreshRunningTools()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(
            for: NSWorkspace.didTerminateApplicationNotification
        )) { _ in
            refreshRunningToolsAfterTermination()
        }
        .onChange(of: automaticInputSourceNeedsAttention) { _ in
            openInputSourceOptionsIfNeeded()
        }
        .onChange(of: settings.voiceInputTool) { _ in
            isInputSourceListExpanded = false
            if settings.voiceInputTool != .other {
                switchHintState.clearTargetHint()
            }
        }
        .onChange(of: settings.voiceKeyMode) { _ in
            accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        }
        .onChange(of: model.isVoiceTriggerShortcutEditingBlocked) { _ in
            normalizeLegacyVoiceInputModeIfNeeded()
        }
        .onChange(of: settings.automaticInputSourceSwitchEnabled) { _ in
            refreshInputSources(trigger: "auto_switch_toggle")
            if !settings.automaticInputSourceSwitchEnabled {
                isInputSourceListExpanded = false
                switchHintState.clearTargetHint()
            }
        }
    }

    private var visibleTools: [VoiceInputTool] {
        VoiceInputTool.pageTools()
    }

    private func installationState(for tool: VoiceInputTool) -> VoiceInputToolInstallationState {
        if let cached = installation[tool] {
            return cached
        }
        let state = VoiceInputToolActionService.availability(for: tool)
        return state
    }

    private func refreshRunningTools() {
        runningTools = Set(VoiceInputTool.allCases.filter { VoiceInputToolActionService.isRunning($0) })
    }

    private func refreshRunningToolsAfterTermination() {
        refreshRunningTools()
        if let feedback = toolActionFeedback,
           feedback.outcome == .applicationOpened,
           !runningTools.contains(feedback.tool) {
            toolActionFeedback = nil
        }
    }

    /// The custom trigger module is no longer shown; old configurations fall back
    /// to the standard Fn dictation mode when the voice-input page opens.
    private func normalizeLegacyVoiceInputModeIfNeeded() {
        guard settings.voiceInputTool == .typeless,
              settings.voiceInputMode == .custom,
              !model.isStreaming,
              !model.isVoiceTriggerShortcutEditingBlocked else { return }
        model.setVoiceInputMode(.dictation)
    }

    /// Re-applies Typeless' automatic Fn-tap setting after the user grants
    /// accessibility from System Settings while the page stays open.
    private func ensureFnTapModeIfAccessibilityGranted() {
        guard settings.voiceInputTool.requiresFunctionTap,
              settings.voiceKeyMode == .function,
              !settings.voiceFnTapModeEnabled,
              !model.isStreaming,
              KeyboardInjector.isAccessibilityTrusted else { return }
        model.setVoiceInputTool(settings.voiceInputTool)
    }

    private func refreshSystemState(trigger: String) {
        var updated: [VoiceInputTool: VoiceInputToolInstallationState] = [:]
        for tool in VoiceInputTool.allCases {
            updated[tool] = VoiceInputToolActionService.availability(for: tool)
        }
        installation = updated
        refreshRunningTools()
        accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        refreshInputSources(trigger: trigger)
    }

    private func refreshInputSources(trigger: String) {
        let fixture = VoiceInputSettingsScreenshotFixture.current
        let sources = fixture?.inputSources ?? SystemInputSourceCatalog.selectableKeyboardSources()
        availableInputSources = sources
        if let fixtureID = fixture?.currentInputSourceID {
            currentInputSourceID = fixtureID
        } else if fixture?.inputSources == nil {
            currentInputSourceID = OnboardingInputSourceSwitcher.currentInputSourceID()
        }
        let targetAvailable: String
        if let targetID = settings.automaticInputSourceTargetID {
            targetAvailable = sources.contains { $0.id == targetID } ? "true" : "false"
        } else {
            targetAvailable = "none"
        }
        AppLogger.shared.write(
            "VOICE INPUT source_catalog refresh trigger=\(trigger) count=\(sources.count) " +
                "target_configured=\(settings.automaticInputSourceTargetID != nil) " +
                "target_available=\(targetAvailable)"
        )
    }

    private func refreshCurrentInputSource() {
        if let fixtureID = VoiceInputSettingsScreenshotFixture.current?.currentInputSourceID {
            currentInputSourceID = fixtureID
        } else {
            currentInputSourceID = OnboardingInputSourceSwitcher.currentInputSourceID()
        }
    }

    private func toggleAutomaticInputSourceSwitch() {
        if settings.automaticInputSourceSwitchEnabled {
            model.setAutomaticInputSourceSwitchEnabled(false)
            return
        }
        refreshInputSources(trigger: "auto_switch_prefill")
        model.setAutomaticInputSourceSwitchEnabled(
            true,
            currentInputSourceID: currentInputSourceID,
            availableInputSourceIDs: Set(availableInputSources.map(\.id))
        )
    }

    private var selectedRemoteProfile: RemoteDeviceProfile? {
        settings.selectedRemoteProfile
    }

    private var selectedRemoteConnected: Bool {
        guard let profile = selectedRemoteProfile else { return false }
        return model.isRemoteConnected(profile.id)
    }

    private var selectedToolName: String {
        localizedName(settings.voiceInputTool)
    }

    private func shortKeyName(_ mode: VoiceKeyMode) -> String {
        localization.text(mode.shortLocalizationKey)
    }

    private var currentShortKeyName: String {
        shortKeyName(settings.voiceKeyMode)
    }

    private var selectedToolInstalled: Bool {
        let state = installationState(for: settings.voiceInputTool)
        return state == .installed || (settings.voiceInputTool == .other && state == .manual)
    }

    private var needsAccessibilityPermission: Bool {
        settings.needsAccessibility && !accessibilityGranted &&
            (settings.voiceKeyMode.requiresAccessibility || settings.voiceInputTool.requiresFunctionTap)
    }

    /// The same check as the voice part of the remote's card on the Connection page.
    private var hasVoiceOutput: Bool {
        !settings.selectedAudioDeviceUID.isEmpty &&
            !model.audioStatus.key.contains("failed") &&
            !model.audioStatus.key.contains("unavailable")
    }

    private var macMicrophone: VoiceInputReadiness.MacMicrophone {
        guard settings.backupMicrophoneMode != .manual else {
            return model.macMicrophoneEnabled ? .on : .off
        }
        switch model.backupMicrophoneStatus {
        case .failed, .unsupported: return .failed
        default: return .on
        }
    }

    private var readiness: VoiceInputReadiness {
        let tool = settings.voiceInputTool
        let remoteStatus = selectedRemoteProfile.map { model.remoteCardStatus(for: $0) }
        return .resolve(.init(
            isToolInstalled: selectedToolInstalled,
            isToolRunning: tool.isApplication ? runningTools.contains(tool) : nil,
            needsFunctionKey: tool.requiresFunctionTap && settings.voiceKeyMode != .function,
            needsAccessibility: needsAccessibilityPermission,
            isUsedWithoutRemote: settings.isUsedWithoutRemote,
            isRemoteConnected: selectedRemoteConnected,
            hasRemoteVoiceFailed: remoteStatus == .voiceFailed || remoteStatus == .deviceFailed,
            macMicrophone: macMicrophone,
            hasVoiceOutput: hasVoiceOutput,
            isInputSourceUnavailable: tool == .other && automaticInputSourceNeedsAttention
        ))
    }

    private func openInputSourceOptionsIfNeeded() {
        guard automaticInputSourceNeedsAttention else { return }
        inputSourceOptionsOpenings += 1
    }

    private func selectTool(_ tool: VoiceInputTool) {
        guard !model.isVoiceTriggerShortcutEditingBlocked else { return }
        let previousTool = settings.voiceInputTool
        model.setVoiceInputTool(tool)
        guard settings.voiceInputTool == tool, previousTool != tool else { return }
        newlyPickedTool = tool
        toolActionFeedback = nil
        presentSwitchHint(.tool(previous: previousTool, current: tool))
    }

    private func presentSwitchHint(_ hint: VoiceInputSwitchHint) {
        if switchHintState.present(hint) {
            logSwitchHint(hint, phase: "presented")
        } else {
            logSwitchHint(hint, phase: "suppressed", reason: "already_dismissed")
        }
    }

    private func toggleSwitchHintExpansion(_ hint: VoiceInputSwitchHint) {
        guard let expanded = switchHintState.toggleExpanded() else { return }
        logSwitchHint(hint, phase: expanded ? "expanded" : "collapsed")
    }

    private func dismissSwitchHint(_ hint: VoiceInputSwitchHint) {
        guard switchHintState.dismiss() != nil else { return }
        logSwitchHint(hint, phase: "dismissed", reason: "close")
    }

    private func logSwitchHint(
        _ hint: VoiceInputSwitchHint,
        phase: String,
        reason: String? = nil
    ) {
        var line = "VOICE INPUT switch_hint phase=\(phase) kind=\(hint.logKind)"
        if let previous = hint.previousTool {
            line += " previous_tool=\(previous.rawValue)"
        }
        if let current = hint.currentTool {
            line += " current_tool=\(current.rawValue)"
        }
        if let reason {
            line += " reason=\(reason)"
        }
        AppLogger.shared.write(line)
    }

    private func switchHintCopy(for hint: VoiceInputSwitchHint) -> VoiceInputSwitchHintCopy {
        let keyName = currentShortKeyName
        switch hint {
        case let .tool(previous, _):
            switch previous {
            case .vokie:
                return VoiceInputSwitchHintCopy(
                    title: localization.text("voice_input.switch_hint.vokie.title"),
                    text: String(
                        format: localization.text("voice_input.switch_hint.vokie.text"),
                        keyName
                    ),
                    steps: [
                        localization.text("voice_input.switch_hint.vokie.step1"),
                        String(
                            format: localization.text("voice_input.switch_hint.vokie.step2"),
                            keyName
                        )
                    ],
                    openTool: .vokie
                )
            case .typeless:
                return VoiceInputSwitchHintCopy(
                    title: localization.text("voice_input.switch_hint.typeless.title"),
                    text: String(
                        format: localization.text("voice_input.switch_hint.typeless.text"),
                        keyName
                    ),
                    steps: [
                        localization.text("voice_input.switch_hint.typeless.step1"),
                        String(
                            format: localization.text("voice_input.switch_hint.typeless.step2"),
                            keyName
                        ),
                        localization.text("voice_input.switch_hint.typeless.step3")
                    ],
                    openTool: .typeless
                )
            default:
                return VoiceInputSwitchHintCopy(
                    title: localization.text("voice_input.switch_hint.other.title"),
                    text: String(
                        format: localization.text("voice_input.switch_hint.other.text"),
                        keyName
                    ),
                    steps: [
                        localization.text("voice_input.switch_hint.other.step1"),
                        String(
                            format: localization.text("voice_input.switch_hint.other.step2"),
                            keyName
                        )
                    ],
                    openTool: nil
                )
            }
        case let .targetInputSource(_, _, previousName):
            return VoiceInputSwitchHintCopy(
                title: String(
                    format: localization.text("voice_input.switch_hint.target.title"),
                    previousName
                ),
                text: String(
                    format: localization.text("voice_input.switch_hint.target.text"),
                    previousName,
                    keyName
                ),
                steps: [
                    String(
                        format: localization.text("voice_input.switch_hint.target.step1"),
                        previousName
                    ),
                    String(
                        format: localization.text("voice_input.switch_hint.target.step2"),
                        keyName
                    )
                ],
                openTool: nil
            )
        }
    }

    private func applyScreenshotFixtureIfNeeded() {
        guard !didApplyScreenshotFixture,
              let fixture = VoiceInputSettingsScreenshotFixture.current else { return }
        didApplyScreenshotFixture = true
        if let previousTool = fixture.previousToolForHint,
           previousTool != settings.voiceInputTool {
            let hint = VoiceInputSwitchHint.tool(
                previous: previousTool,
                current: settings.voiceInputTool
            )
            if switchHintState.present(hint), fixture.expandsHint {
                _ = switchHintState.toggleExpanded()
            }
        } else if let previousTargetName = fixture.previousTargetNameForHint {
            let hint = VoiceInputSwitchHint.targetInputSource(
                previousID: fixture.currentInputSourceID ?? "screenshot.source.previous",
                currentID: fixture.targetInputSourceID ?? "screenshot.source.current",
                previousName: previousTargetName
            )
            if switchHintState.present(hint), fixture.expandsHint {
                _ = switchHintState.toggleExpanded()
            }
        }
        if fixture.expandsInputSourceList {
            refreshInputSources(trigger: "menu_open")
            isInputSourceListExpanded = true
            inputSourceOptionsOpenings += 1
        }
    }

    // MARK: - Is it working?

    private var readinessCard: some View {
        let readiness = readiness
        let isListening = model.isStreaming
        let tint: Color = isListening ? .accentColor
            : readiness.isProblem ? .orange
            : readiness == .macMicrophoneOff ? .accentColor : .green
        let symbol = isListening ? "waveform"
            : readiness.isProblem ? "exclamationmark"
            : readiness == .macMicrophoneOff ? "mic" : "checkmark"
        return ContentCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 34, height: 34)
                        .background(tint.opacity(0.14), in: Circle())
                        .accessibilityHidden(true)
                    CardHeading(
                        title: isListening
                            ? localization.text("voice_input.readiness.listening")
                            : readinessTitle(readiness),
                        detail: readinessDetail(readiness)
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    readinessAction(readiness)
                }
                voiceTestField
            }
        }
    }

    private func readinessTitle(_ readiness: VoiceInputReadiness) -> String {
        switch readiness {
        case .ready: return localization.text("voice_input.readiness.ready.title")
        case .toolMissing:
            return String(format: localization.text("voice_input.tool.unavailable.title"), selectedToolName)
        case .functionKeyNeeded: return localization.text("voice_input.voice_key.fn_required.title")
        case .accessibilityNeeded: return localization.text("voice_input.permission.title")
        case .remoteDisconnected: return localization.text("voice_input.capability.no_remote.title")
        case .remoteVoiceFailed: return localization.text("voice_input.readiness.remote_voice.title")
        case .macMicrophoneOff: return localization.text("voice_input.capability.mac_microphone.title")
        case .macMicrophoneFailed: return localization.text("voice_input.readiness.mac_microphone_failed.title")
        case .voiceOutputMissing: return localization.text("voice_input.readiness.output_missing.title")
        case .inputSourceUnavailable: return autoSwitchStatusText
        case .toolClosed:
            return String(format: localization.text("voice_input.readiness.tool_closed.title"), selectedToolName)
        }
    }

    private func readinessDetail(_ readiness: VoiceInputReadiness) -> String? {
        switch readiness {
        case let .ready(usesMacMicrophone):
            return localization.text(usesMacMicrophone
                ? "voice_input.readiness.ready.mac_microphone"
                : "voice_input.readiness.ready.detail")
        case .toolMissing: return localization.text("voice_input.tool.unavailable.app_detail")
        case .functionKeyNeeded: return localization.text("voice_input.voice_key.fn_required.detail")
        case .accessibilityNeeded:
            return localization.text(settings.voiceInputTool.requiresFunctionTap
                ? "voice_input.permission.fn_tap_detail"
                : "voice_input.permission.detail")
        case .remoteDisconnected: return localization.text("voice_input.capability.no_remote.detail")
        case .remoteVoiceFailed: return localization.text("voice_input.readiness.remote_voice.detail")
        case .macMicrophoneOff: return localization.text("voice_input.capability.mac_microphone.detail")
        case .macMicrophoneFailed: return localization.text(model.backupMicrophoneStatus.statusKey)
        case .voiceOutputMissing: return localization.text("voice_input.readiness.output_missing.detail")
        case .inputSourceUnavailable: return nil
        case .toolClosed:
            return toolActivationFailureText ?? localization.text("voice_input.readiness.tool_closed.detail")
        }
    }

    private var toolActivationFailureText: String? {
        guard let feedback = toolActionFeedback, feedback.tool == settings.voiceInputTool,
              feedback.outcome == .failed || feedback.outcome == .unavailable else { return nil }
        return String(
            format: localization.text(
                feedback.outcome == .failed
                    ? "voice_input.tool.activate.failed"
                    : "voice_input.tool.activate.unavailable"
            ),
            selectedToolName
        )
    }

    /// The one action that fixes what the card says.
    @ViewBuilder
    private func readinessAction(_ readiness: VoiceInputReadiness) -> some View {
        switch readiness {
        case .ready:
            EmptyView()
        case .toolMissing:
            if let website = settings.voiceInputTool.websiteURL {
                readinessButton("voice_input.tool.install") { NSWorkspace.shared.open(website) }
            }
        case .functionKeyNeeded:
            readinessButton("voice_input.voice_key.fn_required.action") { model.setVoiceKeyMode(.function) }
                .disabled(model.isVoiceTriggerShortcutEditingBlocked)
        case .accessibilityNeeded:
            readinessButton("voice_input.permission.action") {
                model.requestAccessibilityPermission(source: .settings)
                accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
            }
        case .remoteDisconnected, .remoteVoiceFailed, .macMicrophoneOff, .macMicrophoneFailed, .voiceOutputMissing:
            readinessButton("voice_input.readiness.open_connection", action: onOpenConnection)
        case .inputSourceUnavailable:
            readinessButton("voice_input.auto_switch.placeholder") {
                refreshInputSources(trigger: "menu_open")
                isInputSourceListExpanded = true
                inputSourceOptionsOpenings += 1
            }
        case .toolClosed:
            openToolButton(settings.voiceInputTool)
                .compatibilityButtonStyle(.prominent)
        }
    }

    private func readinessButton(_ key: String, action: @escaping () -> Void) -> some View {
        Button(localization.text(key), action: action)
            .compatibilityButtonStyle(.prominent)
            .fixedSize()
    }

    private func openToolButton(_ tool: VoiceInputTool) -> some View {
        Button(String(format: localization.text("voice_input.settings.open_app"), localizedName(tool))) {
            activateTool(tool)
        }
        .fixedSize()
    }

    private var voiceTestField: some View {
        TextField(
            "",
            text: $voiceTestText,
            prompt: Text("voice_input.test.placeholder"),
            axis: .vertical
        )
        .textFieldStyle(.plain)
        .font(.system(size: 13))
        .lineLimit(1...3)
        .focused($isVoiceTestFieldFocused)
        .padding(.leading, 12)
        .padding(.trailing, voiceTestText.isEmpty ? 12 : 34)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(
                    isVoiceTestFieldFocused ? Color.accentColor.opacity(0.65) : Color(nsColor: .separatorColor),
                    lineWidth: isVoiceTestFieldFocused ? 1.5 : 1
                )
        }
        .accessibilityLabel(Text("voice_input.test.field_label"))
        .overlay(alignment: .trailing) {
            if !voiceTestText.isEmpty {
                Button {
                    voiceTestText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
                .help(Text("voice_input.test.clear"))
                .accessibilityLabel(Text("voice_input.test.clear"))
            }
        }
    }

    // MARK: - Tool and key

    private var toolAndKeyCard: some View {
        ContentCard {
            VStack(alignment: .leading, spacing: 18) {
                choice("voice_input.tool.title") {
                    HStack(spacing: 8) {
                        ForEach(visibleTools) { tool in
                            toolButton(tool)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                choice("voice_input.voice_key.title", detail: "voice_input.voice_key.detail") {
                    voiceKeyStrip
                }
                if settings.voiceInputTool == .typeless, selectedToolInstalled {
                    choice("voice_input.mode.title") {
                        typelessModeButtons
                    }
                }
                switchHintCard
            }
        }
    }

    private func choice<Options: View>(
        _ titleKey: LocalizedStringKey,
        detail: LocalizedStringKey? = nil,
        @ViewBuilder options: () -> Options
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(titleKey)
                    .font(.system(size: 13, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            options()
        }
    }

    /// One thing to pick from a row, in the same look for tools, keys and modes.
    private func choiceButton<Label: View>(
        selected: Bool,
        enabled: Bool = true,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        let isEnabled = enabled && !model.isVoiceTriggerShortcutEditingBlocked
        return Button(action: action) {
            label()
                .background(
                    selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 10)
                )
                .contentShape(RoundedRectangle(cornerRadius: 10))
                .opacity(isEnabled ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func toolButton(_ tool: VoiceInputTool) -> some View {
        let selected = settings.voiceInputTool == tool
        return choiceButton(selected: selected) {
            selectTool(tool)
        } label: {
            HStack(spacing: 10) {
                toolIcon(tool)
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(tool.titleKey))
                        .font(.system(size: 13, weight: .semibold))
                    toolStatusLine(tool, selected: selected)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if selected { selectionMark }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private var selectionMark: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 15))
            .foregroundStyle(Color.accentColor)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func toolIcon(_ tool: VoiceInputTool) -> some View {
        if installationState(for: tool) == .installed,
           let bundleIdentifier = tool.applicationBundleIdentifier,
           let icon = TranscriptApplicationIconCache.icon(for: bundleIdentifier) {
            Image(nsImage: icon)
                .resizable()
                .scaledToFit()
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
        } else {
            Image(systemName: tool.isApplication ? "arrow.down.app" : "waveform")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func toolStatusLine(_ tool: VoiceInputTool, selected: Bool) -> some View {
        switch installationState(for: tool) {
        case .notInstalled:
            Text("voice_input.tool.status.not_installed")
        case .installed where selected:
            let isRunning = runningTools.contains(tool)
            HStack(spacing: 5) {
                Circle()
                    .fill(isRunning ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)
                Text(isRunning ? "voice_input.tool.status.opened" : "voice_input.tool.status.not_opened")
            }
        default:
            Text(LocalizedStringKey(tool.detailKey))
        }
    }

    /// The keys in the order of the bottom row of a Mac keyboard, so left and right are easy to tell apart.
    private var voiceKeyStrip: some View {
        HStack(spacing: 6) {
            voiceKeyButton(.function)
            voiceKeyButton(.leftOption)
            voiceKeyButton(.leftCommand)
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(0.025))
                .frame(minWidth: 40, maxWidth: .infinity)
                .accessibilityHidden(true)
            voiceKeyButton(.rightCommand)
            voiceKeyButton(.rightOption)
        }
        .frame(height: 50)
    }

    private func voiceKeyButton(_ mode: VoiceKeyMode) -> some View {
        let selected = settings.voiceKeyMode == mode
        return choiceButton(selected: selected) {
            model.setVoiceKeyMode(mode)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: mode.triggerSymbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
                Text(LocalizedStringKey(mode.shortLocalizationKey))
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
            .padding(.horizontal, 10)
            .frame(minWidth: 84, maxHeight: .infinity)
        }
    }

    private var typelessModeButtons: some View {
        HStack(spacing: 8) {
            ForEach([VoiceInputMode.dictation, .translate, .ask]) { mode in
                typelessModeButton(mode)
            }
        }
    }

    private func typelessModeButton(_ mode: VoiceInputMode) -> some View {
        let selected = settings.voiceInputMode == mode
        return choiceButton(selected: selected, enabled: fnTapReadyForVoiceInput) {
            model.setVoiceInputMode(mode)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: mode.symbolName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(mode.titleKey))
                        .font(.system(size: 13, weight: .semibold))
                    Text(modeSubtitle(mode))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if selected { selectionMark }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var fnTapReadyForVoiceInput: Bool {
        settings.voiceKeyMode == .function && settings.voiceFnTapModeEnabled
    }

    private func modeSubtitle(_ mode: VoiceInputMode) -> String {
        switch mode {
        case .dictation:
            return String(format: localization.text("voice_input.mode.dictation.subtitle_key"), currentShortKeyName)
        case .translate:
            return String(format: localization.text("voice_input.mode.translate.subtitle_key"), currentShortKeyName)
        case .ask:
            return String(format: localization.text("voice_input.mode.ask.subtitle_key"), currentShortKeyName)
        case .custom:
            return settings.voiceTriggerShortcut?.displayName(using: localization)
                ?? localization.text("voice_input.mode.custom.subtitle")
        }
    }

    /// After a change of tool, the previous one may still react to the same key.
    @ViewBuilder
    private var switchHintCard: some View {
        if let hint = switchHintState.activeHint {
            let copy = switchHintCopy(for: hint)
            let expanded = switchHintState.isExpanded
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(copy.title)
                            .font(.system(size: 13, weight: .medium))
                        Text(copy.text)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let openTool = copy.openTool, installationState(for: openTool) == .installed {
                        openToolButton(openTool)
                            .compatibilityButtonStyle(.standard)
                    }
                    Button(localization.text(
                        expanded
                            ? "voice_input.switch_hint.hide_steps"
                            : "voice_input.switch_hint.show_steps"
                    )) {
                        toggleSwitchHintExpansion(hint)
                    }
                    .compatibilityButtonStyle(.standard)
                    .fixedSize()
                    Button {
                        dismissSwitchHint(hint)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(Text("voice_input.switch_hint.close"))
                    .accessibilityLabel(Text("voice_input.switch_hint.close"))
                }
                if expanded {
                    instructionSection(steps: copy.steps)
                        .padding(.leading, 34)
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: - Options most people set once

    @ViewBuilder
    private var optionsCard: some View {
        if selectedToolInstalled {
            ContentCard {
                VStack(alignment: .leading, spacing: 14) {
                    if settings.voiceInputTool == .other {
                        MoreOptions(
                            localization.text("voice_input.auto_switch.title"),
                            summary: automaticInputSourceSummary,
                            isOpen: inputSourceOptionsOpenings > 0
                        ) {
                            automaticInputSourceOptions
                        }
                        .id(inputSourceOptionsOpenings)
                        Divider()
                    }
                    MoreOptions(
                        localization.text("voice_input.setup.title"),
                        summary: localization.text("voice_input.setup.summary"),
                        isOpen: newlyPickedTool == settings.voiceInputTool
                    ) {
                        setupInstructions
                    }
                    .id(settings.voiceInputTool)
                }
            }
        }
    }

    private var setupInstructions: some View {
        let tool = settings.voiceInputTool
        return VStack(alignment: .leading, spacing: 12) {
            instructionSection(steps: setupSteps)
            if tool.isApplication {
                HStack(spacing: 12) {
                    openToolButton(tool)
                        .compatibilityButtonStyle(.standard)
                    if let website = tool.websiteURL {
                        Link("voice_input.website", destination: website)
                            .font(.system(size: 13))
                    }
                    if tool.settingsDestination == .applicationOnly {
                        Text(String(
                            format: localization.text("voice_input.settings.app_only_hint"),
                            localizedName(tool)
                        ))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    }
                }
                if let toolActivationFailureText {
                    Text(toolActivationFailureText)
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.leading, 19)
    }

    private func instructionSection(steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "\(index + 1).")
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Text(attributedInstruction(step))
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var automaticInputSourceTargetName: String? {
        guard let id = settings.automaticInputSourceTargetID else { return nil }
        return availableInputSources.first(where: { $0.id == id })?.name
    }

    private var selectedVoiceInputMethodName: String {
        if settings.automaticInputSourceSwitchEnabled,
           let name = automaticInputSourceTargetName {
            return name
        }
        return localization.text("voice_input.auto_switch.target_label")
    }

    private var automaticInputSourceShortcutHint: String {
        let targetName: String
        if let name = automaticInputSourceTargetName {
            targetName = name
        } else if settings.automaticInputSourceTargetID == nil {
            targetName = localization.text("voice_input.auto_switch.target_label")
        } else {
            targetName = localization.text("voice_input.auto_switch.shortcut_hint_unavailable_target")
        }
        let keyName = currentShortKeyName
        return String(
            format: localization.text("voice_input.auto_switch.shortcut_hint"),
            targetName,
            keyName,
            keyName
        )
    }

    private var automaticInputSourceSummary: String {
        guard settings.automaticInputSourceSwitchEnabled else {
            return localization.text("voice_input.auto_switch.summary_off")
        }
        return automaticInputSourceTargetName ?? autoSwitchStatusText
    }

    private var currentInputSourceDisplayName: String {
        if let override = VoiceInputSettingsScreenshotFixture.current?.currentInputSourceNameOverride {
            return override
        }
        guard let id = currentInputSourceID,
              let source = availableInputSources.first(where: { $0.id == id })
        else {
            return localization.text("voice_input.auto_switch.current_unknown")
        }
        return source.name
    }

    private func selectInputSource(_ source: SystemInputSource) {
        let previousID = settings.automaticInputSourceTargetID
        let previousName = automaticInputSourceTargetName
        model.setAutomaticInputSourceTargetID(source.id)
        isInputSourceListExpanded = false
        guard let previousID, previousID != source.id else { return }
        let fallbackName = localization.text("voice_input.switch_hint.target.fallback_name")
        presentSwitchHint(.targetInputSource(
            previousID: previousID,
            currentID: source.id,
            previousName: previousName ?? fallbackName
        ))
    }

    private var automaticInputSourceTargetAvailable: Bool {
        guard let id = settings.automaticInputSourceTargetID else { return false }
        return availableInputSources.contains(where: { $0.id == id })
    }

    private var automaticInputSourceOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(
                get: { settings.automaticInputSourceSwitchEnabled },
                set: { _ in toggleAutomaticInputSourceSwitch() }
            )) {
                Text("voice_input.auto_switch.enable")
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            HStack(alignment: .top, spacing: 12) {
                Text("voice_input.auto_switch.current")
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(currentInputSourceDisplayName)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
            }
            .accessibilityElement(children: .combine)

            if settings.automaticInputSourceSwitchEnabled {
                HStack(alignment: .top, spacing: 12) {
                    Text("voice_input.auto_switch.target_label")
                        .font(.system(size: 13))
                        .padding(.top, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    inputSourcePicker
                        .frame(width: 300)
                }

                Toggle(isOn: Binding(
                    get: { settings.restorePreviousInputSourceEnabled },
                    set: { model.setRestorePreviousInputSourceEnabled($0) }
                )) {
                    Text("voice_input.auto_switch.restore")
                        .font(.system(size: 13))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                if automaticInputSourceNeedsAttention, readiness != .inputSourceUnavailable {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Text(autoSwitchStatusText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 12))
                }
            }

            Text(attributedInstruction(automaticInputSourceShortcutHint))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 19)
        .opacity(model.isVoiceTriggerShortcutEditingBlocked ? 0.55 : 1)
        .disabled(model.isVoiceTriggerShortcutEditingBlocked)
    }

    private var inputSourcePicker: some View {
        let isChosenOneMissing = settings.automaticInputSourceTargetID != nil && !automaticInputSourceTargetAvailable
        let name = automaticInputSourceTargetName
            ?? localization.text(isChosenOneMissing
                ? "voice_input.auto_switch.unavailable"
                : "voice_input.auto_switch.placeholder")
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                if !isInputSourceListExpanded {
                    refreshInputSources(trigger: "menu_open")
                }
                isInputSourceListExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text(name)
                        .font(.system(size: 13))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isInputSourceListExpanded ? 180 : 0))
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(
                    isChosenOneMissing ? Color.orange.opacity(0.16) : Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 7)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(localization.text("voice_input.auto_switch.target_label"))
            .accessibilityValue(name)
            .accessibilityAddTraits(isInputSourceListExpanded ? .isSelected : [])

            if isInputSourceListExpanded {
                inputSourceDropdownList
            }
        }
    }

    private var inputSourceDropdownList: some View {
        VStack(alignment: .leading, spacing: 1) {
            if availableInputSources.isEmpty {
                Text("voice_input.auto_switch.empty")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                ForEach(availableInputSources) { source in
                    let selected = source.id == settings.automaticInputSourceTargetID
                    Button {
                        selectInputSource(source)
                    } label: {
                        HStack(spacing: 8) {
                            Text(emphasizedText(source.name))
                                .font(.system(size: 13))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 24)
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            selected ? Color.accentColor.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
    }

    private var automaticInputSourceNeedsAttention: Bool {
        settings.automaticInputSourceSwitchEnabled &&
            (!automaticInputSourceTargetAvailable || model.automaticInputSourceSwitchFailed)
    }

    private var autoSwitchStatusText: String {
        if settings.automaticInputSourceTargetID == nil {
            return localization.text("voice_input.auto_switch.no_target")
        }
        if !automaticInputSourceTargetAvailable {
            return localization.text("voice_input.auto_switch.unavailable_hint")
        }
        if model.automaticInputSourceSwitchFailed {
            return localization.text("voice_input.auto_switch.failed_hint_target_label")
        }
        return localization.text("voice_input.auto_switch.ready")
    }

    private func activateTool(_ tool: VoiceInputTool) {
        VoiceInputToolActionService.activate(tool: tool) { outcome in
            toolActionFeedback = VoiceToolActionFeedback(tool: tool, outcome: outcome)
            refreshSystemState(trigger: "tool_activation")
            if outcome == .applicationOpened {
                runningTools.insert(tool)
            }
        }
    }

    private func localizedName(_ tool: VoiceInputTool) -> String {
        localization.text(tool.nameKey)
    }

    private func attributedInstruction(_ text: String) -> AttributedString {
        var result = AttributedString()
        for (index, part) in text.components(separatedBy: "**").enumerated() {
            var segment = AttributedString(part)
            if index.isMultiple(of: 2) == false {
                segment.inlinePresentationIntent = .stronglyEmphasized
            }
            result.append(segment)
        }
        return result
    }

    private func emphasizedText(_ text: String) -> AttributedString {
        var segment = AttributedString(text)
        segment.inlinePresentationIntent = .stronglyEmphasized
        return segment
    }

    /// What to check in the voice tool itself. ClickMic cannot read or change those settings.
    private var setupSteps: [String] {
        guard let toolName = localizedToolName else { return [] }
        let mic = String(
            format: localization.text("voice_input.steps.microphone"),
            toolName
        )
        let keyName = currentShortKeyName
        switch settings.voiceInputTool {
        case .typeless:
            let typelessKeyName = shortKeyName(.function)
            switch settings.voiceInputMode {
            case .dictation:
                return [mic, String(format: localization.text("voice_input.steps.typeless_keep_key"), typelessKeyName)]
            case .translate:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.typeless_translate_shortcut_key"), typelessKeyName),
                ]
            case .ask:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.typeless_ask_shortcut_key"), typelessKeyName),
                ]
            case .custom:
                return [mic, String(format: localization.text("voice_input.steps.custom_shortcut"), toolName)]
            }
        case .builtIn:
            return []
        case .other:
            return [
                localization.text("voice_input.steps.microphone.other"),
                String(format: localization.text("voice_input.steps.hold_shortcut"), selectedVoiceInputMethodName),
                String(format: localization.text("voice_input.steps.hold_align_key"), keyName),
            ]
        case .vokie:
            return [
                mic,
                String(format: localization.text("voice_input.steps.hold_shortcut"), toolName),
                String(format: localization.text("voice_input.steps.hold_align_key"), keyName),
            ]
        }
    }

    private var localizedToolName: String? {
        let key = settings.voiceInputTool.nameKey
        let name = localization.text(key)
        return name == key ? nil : name
    }

}

private extension VoiceKeyMode {
    var triggerSymbolName: String {
        switch self {
        case .function: return "globe"
        case .leftCommand, .rightCommand: return "command"
        case .leftOption, .rightOption: return "option"
        }
    }

    var shortLocalizationKey: String {
        "voice_input.trigger.key.short.\(rawValue)"
    }
}

private extension VoiceInputMode {
    var symbolName: String {
        switch self {
        case .dictation, .custom: return "waveform"
        case .translate: return "character.bubble"
        case .ask: return "questionmark.bubble"
        }
    }
}
