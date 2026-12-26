import AppKit
import Combine
import CoreBluetooth
import SwiftUI



private struct OnboardingInputMethodGuideStep: Identifiable {
    struct ScreenshotItem: Identifiable {
        let id: String
        let resourceName: String
        let labelKey: String
    }

    enum Content {
        case screenshot(String)
        case screenshotGroup([ScreenshotItem])
        case instruction(systemImage: String, detailKey: String)
        case systemFunctionKey
    }

    let id: Int
    let titleKey: String
    let content: Content
}

/// Onboarding 页面共用的间距与控件尺寸。
///
/// 所有页面使用同一套纵向节奏：标题与说明 6pt、主要区域 14pt、同组卡片 10pt；
/// 卡片统一 12pt 内边距与 12pt 圆角，左侧识别图标统一 32pt 圆角方底。
private enum OnboardingStyle {
    static let pageSpacing: CGFloat = 14
    static let headerSpacing: CGFloat = 6
    static let cardSpacing: CGFloat = 10
    static let cardPadding: CGFloat = 12
    static let cardCornerRadius: CGFloat = 12
    static let selectedBorderWidth: CGFloat = 1.5
    static let iconBadgeSize: CGFloat = 32
    static let iconBadgeCornerRadius: CGFloat = 9
    static let iconBadgeBackgroundOpacity: CGFloat = 0.10
    static let voiceToolColumnWidth: CGFloat = 380
    static let inputSourceListMaxVisibleRows = 6
}

/// 卡片左侧识别图标的统一容器。
///
/// 普通信息与等待状态统一使用系统强调色；只有警告/错误卡才改用橙色或红色。
/// 完成状态由卡片右侧的绿色勾选或文字表达，不改变左侧图标颜色。
private struct OnboardingIconBadge: View {
    let systemName: String
    var color: Color = .accentColor
    var size: CGFloat = OnboardingStyle.iconBadgeSize
    var cornerRadius: CGFloat = OnboardingStyle.iconBadgeCornerRadius

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(
                color.opacity(OnboardingStyle.iconBadgeBackgroundOpacity),
                in: RoundedRectangle(cornerRadius: cornerRadius)
            )
    }
}

/// 报告 SwiftUI 视图在窗口坐标系中的矩形，供输入法浮层的外部点击判断使用。
private struct OnboardingWindowRectReader: NSViewRepresentable {
    let onChange: (CGRect) -> Void

    func makeNSView(context: Context) -> RectReportingView {
        let view = RectReportingView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: RectReportingView, context: Context) {
        nsView.onChange = onChange
        nsView.report()
    }

    final class RectReportingView: NSView {
        var onChange: ((CGRect) -> Void)?
        private var lastReportedRect: CGRect = .null

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        override func layout() {
            super.layout()
            report()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            report()
        }

        override func setFrameOrigin(_ newOrigin: NSPoint) {
            super.setFrameOrigin(newOrigin)
            report()
        }

        func report() {
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                let rect = self.convert(self.bounds, to: nil)
                guard !rect.isEmpty, rect != self.lastReportedRect else { return }
                self.lastReportedRect = rect
                self.onChange?(rect)
            }
        }
    }
}

/// 进程内 Onboarding 回归使用的控件 action 注册表。
///
/// 它不参与正式用户流程，也不依赖屏幕坐标或辅助功能权限；测试可以在生产视图
/// 已经构建后直接触发同一组 Button/Toggle action。
@MainActor
final class OnboardingInteractionProbe {
    private(set) var actions: [String: () -> Void] = [:]
    private(set) var toggleValues: [String: Bool] = [:]
    private(set) var openedURLs: [URL] = []
    private(set) var launchedVoiceTools: [OnboardingVoiceTool] = []
    private(set) var invokedActions: [String] = []
    private(set) var stateEvents: [String] = []

    var openURL: (URL) -> Void

    init(openURL: ((URL) -> Void)? = nil) {
        self.openURL = openURL ?? { url in
            NSWorkspace.shared.open(url)
        }
    }

    func registerAction(_ id: String, action: @escaping () -> Void) {
        actions[id] = action
    }

    func registerToggle(
        _ id: String,
        value: Bool,
        set: @escaping (Bool) -> Void
    ) {
        toggleValues[id] = value
        actions[id] = { [weak self] in
            let current = self?.toggleValues[id] ?? value
            self?.toggleValues[id] = !current
            set(!current)
        }
    }

    func invoke(_ id: String) {
        invokedActions.append(id)
        actions[id]?()
    }

    /// 记录一次状态迁移，用于验证「点开后出现、关闭后消失」这类只能靠状态判断的行为。
    /// 控件注册表只增不减，无法用它证明某个控件已经卸载。
    func recordState(_ id: String, _ value: String?) {
        stateEvents.append("\(id)=\(value ?? "-")")
    }

    func recordOpenedURL(_ url: URL) {
        openedURLs.append(url)
        openURL(url)
    }

    func recordVoiceToolLaunch(_ tool: OnboardingVoiceTool) {
        launchedVoiceTools.append(tool)
    }
}

struct OnboardingView: View {
    /// 引导截图按资源名与明暗外观缓存，避免 body 重算时反复解码 PNG。
    private static let imageCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 16
        return cache
    }()

    static func clearImageCache() {
        imageCache.removeAllObjects()
    }

    @ObservedObject var model: BridgeAppModel
    @ObservedObject private var settings: AppSettings
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme
    private let completeRuntimeReadyOverride: Bool?
    private let systemFunctionKeyAvailableOverride: Bool?
    private let voiceToolAvailabilityOverride: [OnboardingVoiceTool: OnboardingVoiceToolAvailability]?
    private let remoteInputDiagnosticOverride: FirstUseRemoteInputDiagnostic?
    /// 离屏渲染等没有真实 HID 的宿主用它注入独占状态；生产路径保持 `nil`。
    private let hidStatusOverride: LocalizedMessage?
    /// 截图夹具用它呈现「设备已连接但 HID 被独占」的真实状态；生产路径保持 `nil`。
    private let remoteConnectedOverride: Bool?
    private let interactionProbe: OnboardingInteractionProbe?
    /// 离屏渲染等没有前台会话的宿主显式指定周期权限刷新行为；
    /// `nil` 表示跟随运行期的前后台状态。
    private let permissionRefreshInForegroundOverride: Bool?
    private let inputSourceSnapshotOverride: OnboardingInputSourceSnapshot?
    private let permissionProbe: PermissionStatusProbe

    // 构造视图时不查询 TCC；后台快照返回前保持权限门禁关闭。
    @State private var bluetoothAuthorization = CBManagerAuthorization.notDetermined
    @State private var inputMonitoringGranted = false
    @State private var accessibilityGranted = false
    @State private var observedRemoteButtons = Set<RemoteButton>()
    @State private var pendingRemoteButtons = Set<RemoteButton>()
    @State private var pendingRemoteButtonProfileID: UUID?
    @State private var remoteInputDiagnostic = FirstUseRemoteInputDiagnostic()
    @State private var requestedRemoteConnectionRecovery = false
    @State private var testedControlButtons = Set<RemoteButton>()
    @State private var voiceSessionStarted = false
    @State private var voiceSamplesReceived = false
    @State private var voiceSessionEnded = false
    @State private var transcript = ""
    @State private var transcriptCommitRequest = 0
    @State private var lastVoiceTranscriptCandidate = ""
    @State private var manualTranscriptInputObserved = false
    @State private var lastRecordedFailure: FirstUseFailureReason?
    @State private var voiceToolAvailability: [OnboardingVoiceTool: OnboardingVoiceToolAvailability] = [:]
    @State private var voiceToolRuntimeState: [OnboardingVoiceTool: OnboardingVoiceToolRuntimeState] = [:]
    @State private var systemFunctionKeyUsage = OnboardingSystemFunctionKeyUsage.current
    @State private var selectedInputMethodGuideStep: Int?
    @State private var completedInputMethodGuideSteps = Set<Int>()
    @State private var availableInputSources: [SystemInputSource] = []
    @State private var currentInputSourceID: String?
    @State private var isInputSourceListExpanded = false
    @State private var inputSourceDropdownWindowFrame: CGRect = .null
    @State private var inputSourceTargetWindowFrame: CGRect = .null
    @State private var inputSourceOutsideClickMonitor: Any?
    /// 右栏引导图的放大查看状态，存资源名而不是 `NSImage`：外观切换后按当前
    /// `colorScheme` 重新取图，避免大图停留在旧外观的位图上。
    @State private var zoomedGuideImageResourceName: String?
    @State private var transcriptFocusRequest = 0
    @State private var transcriptEditorMounted = false
    @State private var transcriptWindowKey = false
    @State private var transcriptFirstResponder = false
    @State private var voiceAttempt = FirstUseVoiceAttemptDiagnostic()
    @State private var voiceAttemptStartedAtUptime: TimeInterval?
    @State private var voiceTranscriptWaitStartedAtUptime: TimeInterval?
    @State private var activeFocusLossStartedAtUptime: TimeInterval?
    @State private var externalToolVoiceKeyConfirmed = false
    @State private var externalToolMicrophoneConfirmed = false
    @State private var inputMethodSwitchAcknowledged = false
    @State private var voiceTranscriptDeadlineToken = UUID()
    @State private var secureInputActive: Bool?
    @State private var secureInputWaitStartedAtUptime: TimeInterval?
    @State private var lastLoggedSecureInputState: Bool?
    @State private var isPermissionQueryPending = false

    // 权限轮询降频不改变运行状态检查的响应周期。
    private let runtimeRefreshTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private let permissionRefreshTimer = Timer.publish(
        every: OnboardingPermissionRefreshPolicy.permissionRefreshIntervalSeconds,
        on: .main,
        in: .common
    ).autoconnect()

    init(
        model: BridgeAppModel,
        completeRuntimeReadyOverride: Bool? = nil,
        systemFunctionKeyAvailableOverride: Bool? = nil,
        voiceToolAvailabilityOverride: [OnboardingVoiceTool: OnboardingVoiceToolAvailability]? = nil,
        initialInputMethodGuideStep: Int? = nil,
        initialGuideImageZoomResource: String? = nil,
        remoteInputDiagnosticOverride: FirstUseRemoteInputDiagnostic? = nil,
        hidStatusOverride: LocalizedMessage? = nil,
        remoteConnectedOverride: Bool? = nil,
        interactionProbe: OnboardingInteractionProbe? = nil,
        permissionRefreshInForegroundOverride: Bool? = nil,
        inputSourceSnapshotOverride: OnboardingInputSourceSnapshot? = nil,
        permissionProbe: PermissionStatusProbe = .shared,
        initialInputSourceListExpanded: Bool = false
    ) {
        self.model = model
        settings = model.settings
        self.completeRuntimeReadyOverride = completeRuntimeReadyOverride
        self.systemFunctionKeyAvailableOverride = systemFunctionKeyAvailableOverride
        self.voiceToolAvailabilityOverride = voiceToolAvailabilityOverride
        self.remoteInputDiagnosticOverride = remoteInputDiagnosticOverride
        self.hidStatusOverride = hidStatusOverride
        self.remoteConnectedOverride = remoteConnectedOverride
        self.interactionProbe = interactionProbe
        self.permissionRefreshInForegroundOverride = permissionRefreshInForegroundOverride
        self.inputSourceSnapshotOverride = inputSourceSnapshotOverride
        self.permissionProbe = permissionProbe
        _voiceToolAvailability = State(
            initialValue: voiceToolAvailabilityOverride ?? Self.detectVoiceToolAvailability()
        )
        _selectedInputMethodGuideStep = State(initialValue: initialInputMethodGuideStep)
        _zoomedGuideImageResourceName = State(initialValue: initialGuideImageZoomResource)
        _isInputSourceListExpanded = State(initialValue: initialInputSourceListExpanded)
    }

    var body: some View {
        onboardingBody
    }

    private var onboardingBody: some View {
        onboardingModelEvents
    }

    private var onboardingFrame: some View {
        VStack(spacing: 0) {
            phaseHeader
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    leftPane
                        .frame(width: max(520, proxy.size.width * 0.53))
                    rightPane
                }
            }
        }
    }

    private var onboardingStyledLayout: some View {
        onboardingFrame
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
            .environment(\.locale, localization.locale)
            .frame(minWidth: 980, minHeight: 732)
            // 引导图缩略图固定 220pt 高，竖版截图只剩几十 pt 宽。
            // 放大层盖住整窗，点击遮罩或右上角关闭按钮退出。
            .overlay {
                if let zoomedGuideImageResourceName {
                    onboardingGuideImageZoomOverlay(resourceName: zoomedGuideImageResourceName)
                }
            }
            .onChange(of: zoomedGuideImageResourceName) { resourceName in
                interactionProbe?.recordState("guide.screenshot.zoom", resourceName)
            }
            .onExitCommand {
                if isInputSourceListExpanded {
                    isInputSourceListExpanded = false
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            ) { _ in
                if isInputSourceListExpanded {
                    isInputSourceListExpanded = false
                }
            }
            .onAppear {
                syncInputSourceOutsideClickMonitor()
            }
            .onDisappear {
                removeInputSourceOutsideClickMonitor()
            }
            .onChange(of: isInputSourceListExpanded) { _ in
                syncInputSourceOutsideClickMonitor()
            }
    }

    private var onboardingLifecycleEvents: some View {
        onboardingStyledLayout
            .onAppear {
                refreshPermissionStates()
                refreshVoiceToolAvailability()
                prepareForStep(settings.onboardingStep)
                refreshSecureInputState()
            }
            .onDisappear {
                model.endOnboardingAudioPreparation(reason: "onboarding_view_disappeared")
            }
            .onChange(of: model.audioDevices.map(\.uid)) { _ in
                guard settings.onboardingStep == .audio, audioOutputSelected else { return }
                model.prepareOnboardingAudioOutput(reason: "onboarding_audio_devices_refreshed")
            }
            .onReceive(permissionRefreshTimer) { _ in
                // 权限查询要同步访问 tccd；App 在后台时没有任何用户可见收益，
                // 用户从系统设置改完权限回到前台时 didBecomeActive 会立即刷新一次。
                if shouldRefreshPermissionStates {
                    refreshPermissionStates()
                }
            }
            .onReceive(runtimeRefreshTimer) { _ in
                refreshSecureInputState()
                if settings.onboardingStep == .voiceTool {
                    refreshSystemFunctionKeyUsage()
                    refreshInputSourceState()
                }
                if settings.onboardingStep == .voiceTest {
                    refreshSelectedVoiceToolRuntimeState()
                    refreshInputSourceState()
                }
            }
    }

    private var onboardingNotificationEvents: some View {
        onboardingLifecycleEvents
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissionStates()
            switch settings.onboardingStep {
            case .voiceTool:
                refreshVoiceToolAvailability()
                refreshSystemFunctionKeyUsage()
                refreshInputSourceState()
            case .voiceTest:
                refreshInputSourceState()
                requestTranscriptFocus()
            case .remoteAvailability:
                routeConnectedPhysicalRemoteIfNeeded()
            case .remote:
                prepareSelectedControlConnection()
            case .audio:
                model.refreshAudioDevices()
                if audioOutputSelected {
                    model.prepareOnboardingAudioOutput(reason: "onboarding_audio_became_active")
                }
            case .complete:
                prepareSelectedControlConnection()
                model.refreshAudioDevices()
            default:
                break
            }
        }
    }

    private var onboardingModelEvents: some View {
        onboardingNotificationEvents
        .onReceive(model.$isConnected.removeDuplicates()) { isConnected in
            guard isConnected else { return }
            routeConnectedPhysicalRemoteIfNeeded()
        }
        .onReceive(model.$connectedRemoteProfileIDs.removeDuplicates()) { _ in
            selectSelectedXiaomiProfileIfNeeded()
        }
        .onChange(of: settings.remoteDeviceProfiles) { _ in
            reconcilePendingRemoteButtons()
            selectSelectedXiaomiProfileIfNeeded()
        }
        .onReceive(model.$activeRemoteButtons) { buttons in
            guard settings.onboardingControlMethod == .physicalRemote,
                  selectedPhysicalRemoteProfileMatchesSource,
                  !buttons.isEmpty else { return }
            if settings.onboardingStep == .remote {
                recordRemoteControlButtons(buttons)
                recoverRemoteConnectionIfNeeded()
            } else if settings.onboardingStep == .controls {
                testedControlButtons.formUnion(buttons)
            }
        }
        .onReceive(model.$lastRemoteButtonPress.compactMap { $0 }) { button in
            guard settings.onboardingControlMethod == .physicalRemote,
                  settings.onboardingControlSource == .xiaomiRemote else { return }
            handleXiaomiRemoteButton(button)
        }
        .onReceive(model.$isStreaming) { isStreaming in
            let action = OnboardingVoiceStreamPolicy.action(
                isStreaming: isStreaming,
                step: settings.onboardingStep,
                voiceSessionStarted: voiceSessionStarted,
                sourceAccepted: selectedControlAcceptsVoice(model.activeVoiceSource)
            )
            switch action {
            case .recordRemoteVoiceButtonPress:
                recordRemoteVoiceButtonPress()
            case .beginVoiceAttempt:
                beginVoiceAttempt(triggerPath: model.activeVoiceSource?.rawValue ?? "unknown")
            case .endVoiceAttempt:
                endVoiceAttempt()
            case .ignore:
                break
            }
        }
        .onReceive(model.$hasReceivedCurrentVoiceSamples.removeDuplicates()) { hasReceivedSamples in
            guard settings.onboardingStep == .voiceTest,
                  hasReceivedSamples,
                  selectedControlAcceptsVoice(model.activeVoiceSource) else { return }
            voiceSamplesReceived = true
            voiceAttempt.audioDelivery = model.voiceAudioDeliveryDiagnosticSnapshot()
            if voiceAttempt.firstSampleLatencyMilliseconds == nil,
               let voiceAttemptStartedAtUptime {
                voiceAttempt.firstSampleLatencyMilliseconds = elapsedMilliseconds(
                    sinceUptime: voiceAttemptStartedAtUptime
                )
            }
        }
        .onChange(of: settings.onboardingStep) { step in
            prepareForStep(step)
        }
        .onChange(of: settings.onboardingVoiceTool) { _ in
            inputMethodSwitchAcknowledged = false
            resetExternalToolVoiceKeyConfirmation(reason: "voice_tool_changed")
            resetExternalToolMicrophoneConfirmation(reason: "voice_tool_changed")
            refreshSelectedVoiceToolRuntimeState()
            if settings.onboardingVoiceTool == .other {
                refreshInputSourceState()
            } else {
                isInputSourceListExpanded = false
            }
        }
        .onChange(of: settings.automaticInputSourceSwitchEnabled) { enabled in
            refreshInputSourceState()
            if !enabled {
                isInputSourceListExpanded = false
            }
        }
        .onChange(of: resolvedVoiceGestureMode) { _ in
            resetExternalToolVoiceKeyConfirmation(reason: "voice_gesture_changed")
        }
        .onChange(of: settings.selectedAudioDeviceUID) { _ in
            resetExternalToolMicrophoneConfirmation(reason: "audio_device_changed")
        }
        .onChange(of: externalToolMicrophoneConfirmed) { confirmed in
            AppLogger.shared.write(
                "ONBOARDING EXTERNAL_MICROPHONE_CONFIRMATION source=user " +
                    "confirmed=\(confirmed) tool=\(settings.onboardingVoiceTool.rawValue) " +
                    "expected_device=\(selectedAudioDeviceDiagnosticKind.rawValue)"
            )
        }
        .onChange(of: externalToolVoiceKeyConfirmed) { confirmed in
            AppLogger.shared.write(
                "ONBOARDING EXTERNAL_VOICE_KEY_CONFIRMATION source=user " +
                    "confirmed=\(confirmed) tool=\(settings.onboardingVoiceTool.rawValue) " +
                    "expected=\(externalToolExpectedVoiceKeyDiagnosticValue)"
            )
        }
        .onChange(of: transcript) { updatedText in
            captureVoiceTranscriptCandidate(updatedText)
            guard settings.onboardingStep == .voiceTest,
                  !updatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            let currentEvent = NSApp.currentEvent
            let currentCGEvent = currentEvent?.cgEvent
            guard OnboardingTranscriptInputPolicy.isConfirmedPhysicalKeyboardInput(
                eventTypeRawValue: currentEvent?.type.rawValue,
                sourceStateID: currentCGEvent?.getIntegerValueField(.eventSourceStateID),
                sourceUnixProcessID: currentCGEvent?.getIntegerValueField(
                    .eventSourceUnixProcessID
                )
            ) else { return }
            manualTranscriptInputObserved = true
            AppLogger.shared.write("ONBOARDING TRANSCRIPT manual_keyboard_input=true")
            finishVoiceAttempt(result: .manualInput)
        }
        .onChange(of: transcriptionAppeared) { appeared in
            guard appeared,
                  voiceSessionEnded,
                  !manualTranscriptInputObserved else { return }
            refreshVoiceAttemptObservableState(atDeadline: false)
            if voiceAttempt.audioDelivery.result == .deliveredToSelectedDevice {
                finishVoiceAttempt(result: .passed)
            } else {
                scheduleVoiceCompletionEvaluation(attemptID: voiceAttempt.attemptID)
            }
        }
        .onChange(of: failureReason) { failure in
            recordFailureTransition(failure)
        }
    }

    private var phaseHeader: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 14) {
                HStack(spacing: 22) {
                    ForEach(Array(OnboardingPhase.allCases.enumerated()), id: \.element.rawValue) { index, phase in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        Text(localization.text(phase.localizationKey))
                            .font(.system(size: 14, weight: phase == currentPhase ? .semibold : .regular))
                            .foregroundStyle(phase == currentPhase ? Color.primary : Color.secondary)
                    }
                }
                .frame(maxWidth: .infinity)

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.09))
                        Capsule()
                            .fill(Color.primary)
                            .frame(width: proxy.size.width * path.progress(at: settings.onboardingStep))
                    }
                }
                .frame(height: 3)
                .padding(.horizontal, 28)
            }
            .padding(.top, 12)
            .frame(height: 76)

            // 已进入过主页面的用户从设置或连接页重新运行向导时，可以整体关闭并回到主页面。
            // 首次设置用户没有该入口，避免提供跳过必要检查的旁路。
            if settings.canCancelOnboardingRerun {
                onboardingActionButton(id: "close-onboarding", action: closeOnboardingRerun) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: localization.text("common.action.close")))
                .accessibilityIdentifier("onboarding.close")
                .padding(.top, 8)
                .padding(.trailing, 24)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 76)
    }

    private var leftPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let previous = previousStep {
                onboardingActionButton(id: "back") {
                    goBack(to: previous)
                } label: {
                    Label {
                        Text(verbatim: localization.text("onboarding.action.back"))
                    } icon: {
                        Image(systemName: "arrow.left")
                    }
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                .onboardingFocusEffectDisabled()
                .accessibilityIdentifier("onboarding.back")
                .padding(.bottom, 24)
            } else {
                Color.clear.frame(height: 40)
            }

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
                    stepContent
                    if let failureReason, shouldShowStandaloneRecoveryCard(failureReason) {
                        recoveryCard(for: failureReason)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .scrollIndicators(.hidden)

            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    if settings.onboardingStep == .voiceTool && !canContinue {
                        Text(verbatim: voiceToolContinueHint)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)

                onboardingActionButton(id: "continue", action: continueFlow) {
                    Text(localization.text(primaryActionKey))
                        .font(.system(size: 14, weight: .semibold))
                        .frame(minWidth: 118)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canContinue)
                .accessibilityIdentifier("onboarding.continue")
            }
            .padding(.top, 14)
        }
        .padding(.top, 28)
        .padding(.horizontal, 48)
        .padding(.bottom, 28)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var stepContent: some View {
        switch settings.onboardingStep {
        case .welcome:
            welcomeContent
        case .voiceTool:
            voiceToolContent
        case .remoteAvailability:
            remoteAvailabilityContent
        case .permissions:
            permissionsContent
        case .remote:
            physicalRemoteContent
        case .audio:
            audioContent
        case .voiceTest:
            voiceTestContent
        case .controls:
            controlsContent
        case .complete:
            completeContent
        }
    }

    private var welcomeContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.welcome.title",
                detailKey: "onboarding.welcome.detail"
            )

            VStack(alignment: .leading, spacing: OnboardingStyle.cardSpacing) {
                featureLine("waveform", "onboarding.welcome.feature.voice")
                featureLine("rectangle.and.hand.point.up.left", "onboarding.welcome.feature.controls")
                featureLine("checkmark.shield", "onboarding.welcome.feature.verify")
            }
        }
    }

    private func onboardingPageHeader(
        _ titleKey: String,
        detailKey: String
    ) -> some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.headerSpacing) {
            onboardingTitle(titleKey)
            Text(verbatim: localization.text(detailKey))
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var voiceToolContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.voice_tool.title",
                detailKey: "onboarding.voice_tool.detail"
            )

            if allRecognizedVoiceToolsUnavailable {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.orange)
                    Text(verbatim: localization.text("onboarding.voice_tool.none_detected"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(OnboardingStyle.cardPadding)
                .frame(width: OnboardingStyle.voiceToolColumnWidth, alignment: .leading)
                .background(
                    Color.orange.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                        .stroke(Color.orange.opacity(0.25), lineWidth: 1)
                }
            }

            VStack(spacing: OnboardingStyle.cardSpacing) {
                ForEach(visibleVoiceTools) { tool in
                    let showsAutoSwitch = tool == .other && settings.onboardingVoiceTool == .other
                    VStack(alignment: .leading, spacing: 8) {
                        voiceToolCard(for: tool)
                        if showsAutoSwitch {
                            automaticInputSourceCard
                        }
                    }
                    .zIndex(showsAutoSwitch ? 1 : 0)
                }
            }
            .frame(width: OnboardingStyle.voiceToolColumnWidth, alignment: .leading)
        }
    }

    private var remoteAvailabilityContent: some View {
        let physicalColumns = [GridItem(.flexible())]
        return VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.control_source.title",
                detailKey: "onboarding.control_source.detail"
            )

            Text(verbatim: localization.text("onboarding.control_source.hardware"))
                .font(.system(size: 13, weight: .semibold))

            LazyVGrid(
                columns: physicalColumns,
                spacing: 8
            ) {
                ForEach(OnboardingXiaomiRemoteModel.allCases) { remoteModel in
                    physicalRemoteCard(remoteModel)
                }
            }

            noRemoteCard
        }
    }

    private func physicalRemoteCard(_ remoteModel: OnboardingXiaomiRemoteModel) -> some View {
        remoteChoiceCard(
            id: "control-source.xiaomi_remote.\(remoteModel.rawValue)",
            titleKey: remoteModel.titleKey,
            detailKey: remoteModel.detailKey,
            isSelected: settings.onboardingControlSource == .xiaomiRemote &&
                settings.onboardingXiaomiRemoteModel == remoteModel,
            action: { selectXiaomiRemote(remoteModel) },
            thumbnail: { physicalCardThumbnail(remoteModel) }
        )
    }

    private var noRemoteCard: some View {
        remoteChoiceCard(
            id: "control-source.no_remote",
            titleKey: "onboarding.control_source.no_remote.title",
            detailKey: "onboarding.control_source.no_remote.detail",
            isSelected: usesNoRemote,
            action: selectNoRemote,
            thumbnail: {
                OnboardingIconBadge(systemName: "laptopcomputer", size: 36, cornerRadius: 10)
            }
        )
    }

    private func remoteChoiceCard<Thumbnail: View>(
        id: String,
        titleKey: String,
        detailKey: String,
        isSelected: Bool,
        action: @escaping () -> Void,
        @ViewBuilder thumbnail: () -> Thumbnail
    ) -> some View {
        let thumbnail = thumbnail()
        return onboardingActionButton(id: id, action: action) {
            HStack(alignment: .center, spacing: 12) {
                thumbnail
                VStack(alignment: .leading, spacing: 3) {
                    Text(localization.text(titleKey))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                    Text(localization.text(detailKey))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: isSelected
                    ? "checkmark.circle.fill"
                    : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(isSelected
                        ? Color.accentColor
                        : Color.secondary)
            }
            .padding(OnboardingStyle.cardPadding)
            .frame(
                maxWidth: .infinity,
                minHeight: 84,
                alignment: .center
            )
            .background(
                isSelected
                    ? Color.accentColor.opacity(0.09)
                    : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                    .stroke(
                        isSelected
                            ? Color.accentColor.opacity(0.65)
                            : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? OnboardingStyle.selectedBorderWidth : 1
                    )
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func physicalCardThumbnail(_ remoteModel: OnboardingXiaomiRemoteModel) -> some View {
        let photoKind = OnboardingRemotePhotoKind.resolve(
            source: .xiaomiRemote,
            selectedModel: nil,
            onboardingXiaomiModel: remoteModel
        )
        if case let .bundled(resourceName) = photoKind,
           let image = bundledRemoteImage(resourceName: resourceName) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: 36, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            OnboardingIconBadge(
                systemName: "appletvremote.gen4.fill",
                size: 34,
                cornerRadius: 10
            )
        }
    }

    @ViewBuilder
    private func voiceToolCard(for tool: OnboardingVoiceTool) -> some View {
        let isSelected = settings.onboardingVoiceTool == tool

        VStack(alignment: .leading, spacing: 4) {
            onboardingActionButton(id: "voice-tool.\(tool.rawValue)") {
                selectVoiceTool(tool)
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    OnboardingIconBadge(systemName: voiceToolIcon(tool))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(localization.text(tool.titleKey))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(localization.text(tool.detailKey))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if voiceToolAvailability[tool] == .notInstalled {
                            Text(verbatim: localization.text("onboarding.voice_tool.status.not_installed"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                }
                .padding(.horizontal, OnboardingStyle.cardPadding)
                .padding(.top, OnboardingStyle.cardPadding)
                .padding(.bottom, tool == .vokie ? 6 : OnboardingStyle.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius))
            }
            .buttonStyle(.plain)

            if tool == .vokie {
                onboardingLink(id: "voice-tool.vokie.website", destination: AppLinks.vokieWebsite) {
                    Text(verbatim: localization.text("onboarding.voice_tool.vokie.website"))
                }
                .font(.system(size: 12, weight: .semibold))
                .padding(.leading, OnboardingStyle.cardPadding + OnboardingStyle.iconBadgeSize + 12)
                .padding(.bottom, OnboardingStyle.cardPadding)
            }
        }
        .background(
            isSelected
                ? Color.accentColor.opacity(0.09)
                : Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .strokeBorder(
                    isSelected
                        ? Color.accentColor.opacity(0.65)
                        : Color.primary.opacity(0.08),
                    lineWidth: isSelected ? OnboardingStyle.selectedBorderWidth : 1
                )
        }
    }

    private var automaticInputSourceCard: some View {
        let blocked = model.isVoiceTriggerShortcutEditingBlocked
        let enabled = settings.automaticInputSourceSwitchEnabled
        let warningText = automaticInputSourceWarningText

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: localization.text("voice_input.auto_switch.title"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                onboardingActionButton(id: "voice-tool.auto-switch", action: toggleOnboardingAutomaticInputSourceSwitch) {
                    Capsule()
                        .fill(enabled ? Color.accentColor : Color.secondary.opacity(0.25))
                        .frame(width: 34, height: 20)
                        .overlay(alignment: enabled ? .trailing : .leading) {
                            Circle()
                                .fill(.white)
                                .frame(width: 16, height: 16)
                                .shadow(color: .black.opacity(0.16), radius: 1, y: 1)
                                .padding(2)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localization.text("voice_input.auto_switch.title"))
                .accessibilityValue(automaticInputSourceAccessibilityStatus)
                .disabled(blocked)
            }

            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: localization.text("onboarding.voice_tool.input_source.current"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.accentColor.opacity(0.8))
                        .frame(width: 5, height: 5)
                    Text(verbatim: currentInputSourceDisplayName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }

            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: localization.text("voice_input.auto_switch.target_label"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if enabled {
                    onboardingActionButton(id: "voice-tool.auto-target") {
                        isInputSourceListExpanded.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Text(verbatim: automaticInputSourceTargetDisplayText)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(automaticInputSourceTargetUnavailable ? Color.orange : Color.primary)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isInputSourceListExpanded ? 180 : 0))
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                        .background(
                            Color(nsColor: .textBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(
                                    automaticInputSourceTargetUnavailable
                                        ? Color.orange.opacity(0.55)
                                        : Color(nsColor: .separatorColor),
                                    lineWidth: 1
                                )
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(blocked)
                    .accessibilityLabel(localization.text("voice_input.auto_switch.target_label"))
                    .accessibilityValue(automaticInputSourceTargetDisplayText)
                    .accessibilityAddTraits(isInputSourceListExpanded ? .isSelected : [])
                    .background(
                        OnboardingWindowRectReader { frame in
                            if inputSourceTargetWindowFrame != frame {
                                inputSourceTargetWindowFrame = frame
                            }
                        }
                    )
                } else {
                    HStack(spacing: 5) {
                        Text(verbatim: localization.text("voice_input.auto_switch.disabled_target"))
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(height: 28)
            .overlay(alignment: .topLeading) {
                if enabled && isInputSourceListExpanded {
                    inputSourceDropdownList
                        .background(
                            OnboardingWindowRectReader { frame in
                                if inputSourceDropdownWindowFrame != frame {
                                    inputSourceDropdownWindowFrame = frame
                                }
                            }
                        )
                        .padding(.top, 32)
                }
            }
            .zIndex(2)

            if let warningText {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .medium))
                    Text(verbatim: warningText)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.orange)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.orange.opacity(0.28), lineWidth: 1)
                }
            }

            if enabled {
                onboardingToggle(
                    id: "voice-tool.auto-restore",
                    isOn: Binding(
                        get: { settings.restorePreviousInputSourceEnabled },
                        set: { model.setRestorePreviousInputSourceEnabled($0) }
                    )
                ) {
                    Text(verbatim: localization.text("voice_input.auto_switch.restore"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(blocked)
            }
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(width: OnboardingStyle.voiceToolColumnWidth, alignment: .leading)
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .opacity(blocked ? 0.55 : 1)
        .disabled(blocked)
        .zIndex(3)
        .onExitCommand {
            isInputSourceListExpanded = false
        }
    }

    private var inputSourceDropdownList: some View {
        let rowHeight: CGFloat = 28
        let rowSpacing: CGFloat = 2
        let maxRows = OnboardingStyle.inputSourceListMaxVisibleRows
        let maxScrollHeight = CGFloat(maxRows) * rowHeight + CGFloat(maxRows - 1) * rowSpacing

        return Group {
            if availableInputSources.isEmpty {
                Text(verbatim: localization.text("voice_input.auto_switch.empty"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(height: rowHeight)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let rows = VStack(spacing: rowSpacing) {
                    ForEach(Array(availableInputSources.enumerated()), id: \.element.id) { index, source in
                        let selected = source.id == settings.automaticInputSourceTargetID
                        onboardingActionButton(id: "voice-tool.auto-source.\(index)") {
                            selectAutomaticInputSource(source)
                        } label: {
                            HStack(spacing: 10) {
                                Text(verbatim: source.name)
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 12)
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: rowHeight)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                selected ? Color.accentColor.opacity(0.10) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                if availableInputSources.count > maxRows {
                    ScrollView(.vertical) {
                        rows
                    }
                    .frame(height: maxScrollHeight)
                    .scrollIndicators(.visible)
                } else {
                    rows
                }
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    private var automaticInputSourceTargetAvailable: Bool {
        guard let id = settings.automaticInputSourceTargetID else { return false }
        return availableInputSources.contains { $0.id == id }
    }

    private var automaticInputSourceTargetUnavailable: Bool {
        settings.automaticInputSourceTargetID != nil && !automaticInputSourceTargetAvailable
    }

    private var automaticInputSourceWarningText: String? {
        guard settings.onboardingVoiceTool == .other,
              settings.automaticInputSourceSwitchEnabled else { return nil }
        if settings.automaticInputSourceTargetID == nil {
            return localization.text("voice_input.auto_switch.no_target")
        }
        if !automaticInputSourceTargetAvailable {
            return localization.text("voice_input.auto_switch.unavailable_hint")
        }
        if model.automaticInputSourceSwitchFailed {
            return localization.text("voice_input.auto_switch.failed_hint_target_label")
        }
        return nil
    }

    private var automaticInputSourceConfigurationValid: Bool {
        automaticInputSourceWarningText == nil
    }

    private var voiceToolContinueHint: String {
        if settings.onboardingVoiceTool == .other,
           !automaticInputSourceConfigurationValid {
            return localization.text("onboarding.voice_tool.guide.input_source_hint")
        }
        return localization.text("onboarding.voice_tool.guide.continue_hint")
    }

    private var automaticInputSourceAccessibilityStatus: String {
        if let warningText = automaticInputSourceWarningText {
            return warningText
        }
        return localization.text(
            settings.automaticInputSourceSwitchEnabled
                ? "voice_input.auto_switch.ready"
                : "voice_input.auto_switch.off_hint"
        )
    }

    private var automaticInputSourceTargetDisplayText: String {
        guard let id = settings.automaticInputSourceTargetID else {
            return localization.text("voice_input.auto_switch.placeholder")
        }
        return availableInputSources.first(where: { $0.id == id })?.name
            ?? localization.text("voice_input.auto_switch.unavailable_short")
    }

    private var currentInputSourceDisplayName: String {
        guard let id = currentInputSourceID,
              let source = availableInputSources.first(where: { $0.id == id })
        else {
            return localization.text("onboarding.voice_tool.input_source.unknown")
        }
        return source.name
    }

    private func syncInputSourceOutsideClickMonitor() {
        if isInputSourceListExpanded {
            guard inputSourceOutsideClickMonitor == nil else { return }
            inputSourceOutsideClickMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { event in
                guard isInputSourceListExpanded else { return event }
                let location = event.locationInWindow
                if inputSourceDropdownWindowFrame.contains(location)
                    || inputSourceTargetWindowFrame.contains(location) {
                    return event
                }
                isInputSourceListExpanded = false
                return event
            }
        } else {
            removeInputSourceOutsideClickMonitor()
        }
    }

    private func removeInputSourceOutsideClickMonitor() {
        if let monitor = inputSourceOutsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            inputSourceOutsideClickMonitor = nil
        }
    }

    private func refreshInputSourceState() {
        let snapshot: OnboardingInputSourceSnapshot
        if let inputSourceSnapshotOverride {
            snapshot = inputSourceSnapshotOverride
        } else {
            snapshot = OnboardingInputSourceSnapshot(
                currentSourceID: OnboardingInputSourceSwitcher.currentInputSourceID(),
                selectableSources: SystemInputSourceCatalog.selectableKeyboardSources()
            )
        }
        if availableInputSources != snapshot.selectableSources {
            availableInputSources = snapshot.selectableSources
        }
        if currentInputSourceID != snapshot.currentSourceID {
            currentInputSourceID = snapshot.currentSourceID
        }
    }

    private func toggleOnboardingAutomaticInputSourceSwitch() {
        guard !model.isVoiceTriggerShortcutEditingBlocked else { return }
        if settings.automaticInputSourceSwitchEnabled {
            model.setAutomaticInputSourceSwitchEnabled(false)
            isInputSourceListExpanded = false
            return
        }

        refreshInputSourceState()
        model.setAutomaticInputSourceSwitchEnabled(
            true,
            currentInputSourceID: currentInputSourceID,
            availableInputSourceIDs: Set(availableInputSources.map(\.id))
        )
    }

    private func selectAutomaticInputSource(_ source: SystemInputSource) {
        model.resetAutomaticInputSourceSwitchFeedback()
        model.setAutomaticInputSourceTargetID(source.id)
        isInputSourceListExpanded = false
    }

    private func inputMethodGuide(for tool: OnboardingVoiceTool) -> some View {
        let steps = inputMethodGuideSteps(for: tool)
        let selectedIndex = selectedInputMethodGuideStep.flatMap { index in
            steps.indices.contains(index) ? index : nil
        }

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(localization.text("onboarding.voice_tool.guide.title"))
                    .font(.system(size: 15, weight: .semibold))
                Text(localization.text("onboarding.voice_tool.guide.detail"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8, alignment: .top),
                    GridItem(.flexible(), alignment: .top),
                ],
                spacing: 8
            ) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    let isCompleted = completedInputMethodGuideSteps.contains(step.id)
                    onboardingActionButton(id: "input-guide.\(index)") {
                        selectedInputMethodGuideStep = index
                        completedInputMethodGuideSteps.insert(step.id)
                    } label: {
                        HStack(alignment: .center, spacing: 8) {
                            Group {
                                if isCompleted {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                } else {
                                    Text("\(step.id)")
                                        .font(.system(size: 12, weight: .bold))
                                }
                            }
                                .frame(width: 22, height: 22)
                                .background(
                                    isCompleted
                                        ? Color.green
                                        : selectedIndex == index
                                        ? Color.accentColor
                                        : Color.primary.opacity(0.08),
                                    in: Circle()
                                )
                                .foregroundStyle(
                                    isCompleted || selectedIndex == index ? Color.white : Color.primary
                                )
                            Text(localization.text(step.titleKey))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxHeight: .infinity, alignment: .center)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 54)
                        .background(
                            selectedIndex == index
                                ? Color.accentColor.opacity(0.09)
                                : Color.primary.opacity(0.035),
                            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                                .stroke(
                                    selectedIndex == index
                                        ? Color.accentColor.opacity(0.55)
                                        : Color.primary.opacity(0.08),
                                    lineWidth: 1
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            if let selectedIndex {
                switch steps[selectedIndex].content {
                case let .screenshot(resourceName):
                    onboardingGuideScreenshot(resourceName: resourceName)
                case let .screenshotGroup(items):
                    onboardingGuideScreenshotGroup(items)
                case let .instruction(systemImage, detailKey):
                    onboardingGuideInstruction(systemImage: systemImage, detailKey: detailKey)
                case .systemFunctionKey:
                    systemFunctionKeyInstruction
                }
            } else {
                Text(verbatim: localization.text("onboarding.voice_tool.guide.select_step"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                    .background(
                        Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                    )
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private func onboardingGuideScreenshotGroup(
        _ items: [OnboardingInputMethodGuideStep.ScreenshotItem]
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(localization.text(item.labelKey))
                        .font(.system(size: 12, weight: .semibold))
                    onboardingGuideScreenshot(
                        resourceName: item.resourceName,
                        actionID: "guide.screenshot.zoom.\(item.id)",
                        maxHeight: 180
                    )
                }
            }
        }
    }

    private func onboardingGuideScreenshot(
        resourceName: String,
        actionID: String = "guide.screenshot.zoom",
        maxHeight: CGFloat = 220
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image = onboardingGuideImage(resourceName: resourceName) {
                onboardingActionButton(id: actionID) {
                    zoomedGuideImageResourceName = resourceName
                } label: {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: maxHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                        }
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(.black.opacity(0.55), in: Circle())
                                .padding(8)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localization.text("onboarding.voice_tool.guide.zoom"))
                .help(localization.text("onboarding.voice_tool.guide.zoom"))
            } else {
                Text(verbatim: localization.text("onboarding.voice_tool.guide.image_missing"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            }
            if localization.locale.language.languageCode?.identifier == "en" {
                Text(verbatim: localization.text(
                    "onboarding.voice_tool.guide.screenshot." +
                        resourceName.replacingOccurrences(of: "-", with: "_")
                ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 引导图放大层。遮罩铺满整窗，点击遮罩、右上角关闭按钮或按 Esc 都能退出；
    /// 卡片本身吞掉点击，避免看图时误关。
    private func onboardingGuideImageZoomOverlay(resourceName: String) -> some View {
        let image = onboardingGuideImage(resourceName: resourceName)

        return ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.70 : 0.50)
                .ignoresSafeArea()
                .onTapGesture {
                    zoomedGuideImageResourceName = nil
                }
                .accessibilityHidden(true)

            ZStack(alignment: .topTrailing) {
                Group {
                    if let image, image.size.height > image.size.width {
                        // 竖版长截图若同样按整卡等比缩放，
                        // 宽度只剩一半，放大了也读不清。改按接近原始宽度显示，
                        // 超出的高度在卡片内滚动。
                        ScrollView(.vertical) {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 480)
                                .frame(maxWidth: .infinity)
                                .padding(14)
                        }
                    } else if let image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(14)
                    } else {
                        Text(verbatim: localization.text("onboarding.voice_tool.guide.image_missing"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                onboardingActionButton(id: "guide.screenshot.zoom.close") {
                    zoomedGuideImageResourceName = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 26, height: 26)
                        .background(.thickMaterial, in: Circle())
                        .overlay {
                            Circle().stroke(Color.primary.opacity(0.12), lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(localization.text("common.action.close"))
                .help(localization.text("common.action.close"))
                .padding(10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.28), radius: 24, y: 8)
            // 吞掉点击的范围必须与卡片本体一致：放在 padding 之后会把卡片外侧的
            // 边距也吃掉，那圈就点不掉了。
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .onTapGesture {}
            .padding(.horizontal, 36)
            .padding(.vertical, 28)
        }
        .transition(.opacity)
    }

    private func onboardingGuideInstruction(
        systemImage: String,
        detailKey: String
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 34)
            Text(verbatim: localization.text(detailKey))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var systemFunctionKeyStatus: some View {
        HStack(alignment: .top, spacing: 12) {
            OnboardingIconBadge(
                systemName: systemFunctionKeyAvailable
                    ? "checkmark.circle.fill"
                    : "exclamationmark.triangle.fill",
                color: systemFunctionKeyAvailable ? .accentColor : .orange
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(localization.text(
                    systemFunctionKeyAvailable
                        ? "onboarding.voice_tool.system_fn.ready"
                        : "onboarding.voice_tool.system_fn.conflict"
                ))
                .font(.system(size: 14, weight: .semibold))
                Text(verbatim: localization.text("onboarding.voice_tool.system_fn.detail"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if systemFunctionKeyAvailable {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 19))
                    .foregroundStyle(Color.green)
            } else {
                onboardingActionButton(id: "keyboard-settings.open") {
                    openKeyboardSettings()
                } label: {
                    Text(verbatim: localization.text("onboarding.voice_tool.system_fn.open_settings"))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }

    private var systemFunctionKeyInstruction: some View {
        VStack(alignment: .leading, spacing: 12) {
            onboardingGuideScreenshot(resourceName: "system-fn")

            systemFunctionKeyStatus
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var permissionsContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                usesNoRemote ? "onboarding.permissions.no_remote.title" : "onboarding.permissions.title",
                detailKey: usesNoRemote
                    ? "onboarding.permissions.no_remote.detail"
                    : "onboarding.permissions.detail"
            )

            VStack(spacing: OnboardingStyle.cardSpacing) {
                if requiredPermissions.bluetooth {
                    permissionRow(
                        id: "permission.bluetooth",
                        icon: "antenna.radiowaves.left.and.right",
                        titleKey: "permission.bluetooth.title",
                        detailKey: "onboarding.permissions.bluetooth.detail",
                        granted: bluetoothAuthorization == .allowedAlways,
                        action: requestBluetoothPermission
                    )
                }
                if requiredPermissions.inputMonitoring {
                    permissionRow(
                        id: "permission.input-monitoring",
                        icon: "keyboard",
                        titleKey: "permission.input_monitoring.title",
                        detailKey: usesNoRemote
                            ? "onboarding.permissions.input.no_remote.detail"
                            : "onboarding.permissions.input.detail",
                        granted: inputMonitoringGranted,
                        action: requestInputMonitoringPermission
                    )
                }
                if requiredPermissions.accessibility {
                    permissionRow(
                        id: "permission.accessibility",
                        icon: "hand.point.up.left",
                        titleKey: "permission.accessibility.title",
                        detailKey: "onboarding.permissions.accessibility.detail",
                        granted: accessibilityGranted,
                        action: requestAccessibilityPermission
                    )
                }
            }

        }
    }

    private var physicalRemoteContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.remote.title",
                detailKey: "onboarding.remote.detail"
            )

            VStack(alignment: .leading, spacing: OnboardingStyle.cardSpacing) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(localization.text(physicalRemotePairingGuide.title))
                        .font(.system(size: 14, weight: .semibold))

                    // 序号按步骤数组生成，不写死 1/2/3，避免「加一步就得改视图」。
                    ForEach(Array(physicalRemotePairingGuide.steps.enumerated()), id: \.offset) { index, key in
                        Label {
                            Text(localization.text(key))
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "\(index + 1).circle.fill")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                .font(.system(size: 12))
                .padding(OnboardingStyle.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color.accentColor.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                        .stroke(Color.accentColor.opacity(0.18), lineWidth: 1)
                }

                statusCard(
                    icon: "dot.radiowaves.left.and.right",
                    title: physicalRemoteConnectionTitle,
                    detail: physicalRemoteConnectionDetail,
                    isComplete: selectedControlConnected
                )

                statusCard(
                    icon: remoteInputDiagnostic.shouldShowVoiceButtonCorrection
                        ? "exclamationmark.triangle.fill"
                        : "button.programmable",
                    title: localization.text(
                        remoteInputDiagnostic.shouldShowVoiceButtonCorrection
                            ? "onboarding.remote.voice_button_mistake.title"
                            : observedRemoteButtons.isEmpty
                                ? "onboarding.remote.button_waiting"
                                : "onboarding.remote.button_received"
                    ),
                    detail: physicalRemoteButtonStatusDetail,
                    isComplete: !observedRemoteButtons.isEmpty,
                    isWarning: remoteInputDiagnostic.shouldShowVoiceButtonCorrection
                )

                if shouldShowSecureInputWarning {
                    secureInputWarningCard
                }
            }

            if !selectedControlConnected {
                openBluetoothSettingsButton
            }
        }
    }

    private var physicalRemoteConnectionTitle: String {
        if selectedControlConnected {
            if let name = selectedXiaomiModelDisplayName {
                return LocalizedMessage(
                    "onboarding.control_source.connected_model",
                    arguments: [name]
                ).text(using: localization)
            }
            return localization.text("onboarding.remote.connected")
        }
        if !pendingRemoteButtons.isEmpty, let name = selectedXiaomiModelDisplayName {
            return LocalizedMessage(
                "onboarding.control_source.identifying_model",
                arguments: [name]
            ).text(using: localization)
        }
        if let name = selectedXiaomiModelDisplayName {
            return LocalizedMessage(
                "onboarding.control_source.searching_model",
                arguments: [name]
            ).text(using: localization)
        }
        return localization.text("onboarding.remote.searching")
    }

    private var physicalRemoteConnectionDetail: String {
        if selectedControlConnected {
            return localization.text("onboarding.remote.connected_detail")
        }
        if !pendingRemoteButtons.isEmpty {
            return localization.text("onboarding.control_source.identifying_model_detail")
        }
        return localization.text("onboarding.remote.searching_detail")
    }

    private var selectedXiaomiModelDisplayName: String? {
        guard settings.onboardingControlSource == .xiaomiRemote,
              let model = settings.onboardingXiaomiRemoteModel
        else { return nil }
        return localization.text(model.titleKey)
    }

    private var physicalRemoteButtonStatusDetail: String {
        let instructionKey = remoteInputDiagnostic.shouldShowVoiceButtonCorrection
            ? "onboarding.remote.voice_button_mistake.detail"
            : observedRemoteButtons.isEmpty
                ? "onboarding.remote.button_waiting_detail"
                : "onboarding.remote.button_detail"
        return localization.text(instructionKey)
    }

    private var effectiveHIDStatus: LocalizedMessage {
        hidStatusOverride ?? model.hidStatus
    }

    private var hidBusyWarning: OnboardingHIDBusyWarning? {
        OnboardingHIDBusyPolicy.warning(
            step: settings.onboardingStep,
            source: settings.onboardingControlSource,
            buttonObserved: !observedRemoteButtons.isEmpty,
            hidStatusKey: effectiveHIDStatus.key
        )
    }

    private var shouldShowSecureInputWarning: Bool {
        OnboardingSecureInputPolicy.shouldShowWarning(
            step: settings.onboardingStep,
            source: settings.onboardingControlSource,
            remoteConnected: selectedControlConnected,
            remoteButtonObserved: settings.onboardingStep == .controls
                ? !testedControlButtons.isEmpty
                : !observedRemoteButtons.isEmpty,
            secureInputActive: secureInputActive,
            waitStartedAtUptime: secureInputWaitStartedAtUptime,
            nowUptime: ProcessInfo.processInfo.systemUptime
        )
    }

    private var secureInputWarningCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                OnboardingIconBadge(
                    systemName: "lock.trianglebadge.exclamationmark.fill",
                    color: .orange
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: localization.text("onboarding.secure_input.title"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(verbatim: localization.text("onboarding.secure_input.detail"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                onboardingActionButton(id: "secure-input.recheck") {
                    recheckSecureInput()
                } label: {
                    Text(verbatim: localization.text("onboarding.secure_input.recheck"))
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)

                Text(verbatim: localization.text("onboarding.secure_input.help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.orange.opacity(0.07),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
        }
    }

    private var openBluetoothSettingsButton: some View {
        onboardingActionButton(id: "bluetooth.settings.open") {
            openBluetoothSettings()
        } label: {
            Text(verbatim: localization.text("onboarding.remote.open_bluetooth"))
        }
            .buttonStyle(.bordered)
    }

    private var audioContent: some View {
        // Every failure of this page, a missing device included, has its own recovery card.
        let showsStandaloneRecovery = failureReason != nil

        return VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.audio.title",
                detailKey: "onboarding.audio.detail"
            )

            VStack(alignment: .leading, spacing: OnboardingStyle.cardSpacing) {
                ForEach(supportedAudioDevices, id: \.uid) { device in
                    audioDeviceRow(device)
                }

                if !showsStandaloneRecovery {
                    statusCard(
                        icon: "speaker.wave.2",
                        title: selectedAudioDeviceTitle,
                        detail: model.audioStatus.text(using: localization),
                        isComplete: true
                    )
                }
            }
        }
    }

    private func audioDeviceRow(_ device: AudioDeviceInfo) -> some View {
        let isSelected = settings.selectedAudioDeviceUID == device.uid
        return onboardingActionButton(id: "audio.device.\(device.uid)") {
            settings.selectedAudioDeviceUID = device.uid
            model.prepareOnboardingAudioOutput(reason: "onboarding_audio_device_selected")
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(device.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, OnboardingStyle.cardPadding)
            .frame(minHeight: 56)
            .background(
                isSelected ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                    .stroke(
                        isSelected ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? OnboardingStyle.selectedBorderWidth : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius))
        }
        .buttonStyle(.plain)
    }

    private var voiceTestContent: some View {
        // 这一页是流程里块数最多的一页（标题、说明、语音键提示条、测试前核对卡、输入框、
        // 等待行、增益卡），在保持全页 14pt 区块间距的同时，卡片内部留白沿用紧凑值，
        // 确保 1020 × 772 首屏完整显示底部增益卡。
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.voice_test.title",
                detailKey: "onboarding.voice_test.detail"
            )

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "mic.fill")
                    .foregroundStyle(Color.accentColor)
                Text(voiceGestureInstruction)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, OnboardingStyle.cardPadding)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.accentColor.opacity(0.07),
                in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
            )

            // 「音频输出设备」是这一侧的状态，不是在语音工具里要核对的东西。放在核对卡
            // 外面单独一行：先说清声音从哪出去，再说对方要选哪个名字，两件事不要混在
            // 一个「在 X 里核对」的标题下面。
            externalToolAudioOutputRow

            externalToolConfigurationConfirmationCard

            OnboardingTranscriptEditor(
                text: $transcript,
                placeholder: localization.text("onboarding.voice_test.placeholder"),
                focusRequest: transcriptFocusRequest,
                isActive: settings.onboardingStep == .voiceTest,
                commitRequest: transcriptCommitRequest,
                onTextStateChanged: captureVoiceTranscriptCandidate
            ) { snapshot in
                updateTranscriptFocus(snapshot)
            }
            .onAppear {
                requestTranscriptFocus()
            }
            .background(
                Color(nsColor: .textBackgroundColor),
                in: RoundedRectangle(cornerRadius: 12)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(
                        transcriptFirstResponder
                            ? Color.accentColor
                            : Color.primary.opacity(0.12),
                        lineWidth: transcriptFirstResponder ? 1.5 : 1
                    )
            }
            .frame(minHeight: 84, maxHeight: 92)

            HStack(spacing: 12) {
                Image(systemName: inlineVoiceRecoveryReason != nil
                    ? "exclamationmark.triangle.fill"
                    : (voiceSamplesReceived ? "waveform.circle.fill" : "waveform"))
                    .font(.system(size: 24))
                    .foregroundStyle(inlineVoiceRecoveryReason != nil
                        ? Color.orange
                        : (voiceSamplesReceived ? Color.accentColor : Color.secondary))
                Text(voiceTestStatusText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let failure = inlineVoiceRecoveryReason {
                    Spacer(minLength: 0)
                    onboardingActionButton(id: "voice-test.audio-retry") {
                        performRecovery(for: failure)
                    } label: {
                        Text(localization.text("onboarding.recovery.\(failure.rawValue).action"))
                            .font(.system(size: 13, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isStreaming)
                    .help(recoveryDetailText(for: failure))

                    onboardingActionButton(id: "diagnostics.copy") {
                        copyDiagnosticSummary()
                    } label: {
                        Label(localization.text("onboarding.diagnostics.copy"), systemImage: "doc.on.doc")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 13))
                            .frame(width: 24, height: 28)
                    }
                    .buttonStyle(.borderless)
                    .help(localization.text("onboarding.diagnostics.copy"))
                }
            }

            onboardingGainCard
        }
    }

    private var onboardingGainCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label {
                Text(verbatim: localization.text("onboarding.voice_test.volume.title"))
                    .font(.system(size: 13, weight: .semibold))
            } icon: {
                Image(systemName: "waveform.path.ecg")
                    .foregroundStyle(Color.accentColor)
            }

            Text(verbatim: localization.text("onboarding.voice_test.volume.detail"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // 与连接页「语音设备」面板是同一个控件、同一个值，不在这里另做一套增益。
            OutputVolumeSlider(
                settings: settings,
                model: model,
                labelWidth: 44,
                spacing: 12,
                labelFont: .system(size: 12, weight: .medium),
                localizedTitle: localization.text("audio.volume.title"),
                accessibilityIdentifier: "onboarding.voice-test.gain",
                onEditingChanged: logOnboardingVolumeEditing
            )

        }
        .padding(.horizontal, OnboardingStyle.cardPadding)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.accentColor.opacity(0.07),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.accentColor.opacity(0.22), lineWidth: 1)
        }
        .onAppear {
            interactionProbe?.registerAction("voice-test.volume.set-400") {
                model.updateOutputVolumePercent(400)
            }
        }
    }

    private func logOnboardingVolumeEditing(_ isEditing: Bool) {
        AppLogger.shared.write(
            "ONBOARDING VOLUME editing=\(isEditing) value_percent=\(Int(settings.outputVolumePercent.rounded()))"
        )
    }

    private var externalToolConfigurationConfirmationCard: some View {
        // 卡内原先 spacing 4 + padding 8，标题、说明、音频输出行、分隔线、三条确认
        // 全挤在一起；改成 8 / 10，并把三条确认包成一组（组内 6），让它们读起来是「一组勾选项」。
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(
                    LocalizedMessage(
                        "onboarding.voice_test.configuration.title",
                        arguments: [localization.text(settings.onboardingVoiceTool.titleKey)]
                    ).text(using: localization)
                )
                    .font(.system(size: 13, weight: .semibold))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.orange)
            }

            if let automaticInputSourceWarningText {
                Label(automaticInputSourceWarningText, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(verbatim: localization.text("onboarding.voice_test.configuration.detail"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let runtimeStatus = selectedVoiceToolRuntimeStatusText {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: selectedVoiceToolRuntimeReady ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(selectedVoiceToolRuntimeReady ? Color.green : Color.red)
                    Text(runtimeStatus)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selectedVoiceToolRuntimeReady ? Color.secondary : Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                    if !selectedVoiceToolRuntimeReady {
                        onboardingActionButton(id: "voice-tool.reopen") {
                            openSelectedVoiceTool()
                        } label: {
                            Text(verbatim: localization.text("onboarding.voice_tool.runtime.reopen"))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                // 第一条勾选按当前手势出文案：遥控器和语音工具都可能是「按住说话」或
                // 「按一下开始、再按一下结束」，泛称一句「使用上方显示的操作方式」等于让
                // 用户自己去猜要去工具里改哪个开关。
                onboardingToggle(id: "voice-test.confirm.voice-key", isOn: $externalToolVoiceKeyConfirmed) {
                    Text(verbatim: voiceGestureConfirmationText)
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.checkbox)

                // 只有「遥控器只能按住、工具只能按一下」这组组合才会出现 fnTap 换算。
                // 此时两侧动作看着不一致，用户会怀疑自己设错了，必须当场说清楚。
                if bridgedGestureHintVisible {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "arrow.triangle.swap")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 1)
                        Text(verbatim: localization.text("onboarding.voice_test.configuration.gesture_bridged_hint"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 18)
                }

                onboardingToggle(id: "voice-test.confirm.microphone", isOn: $externalToolMicrophoneConfirmed) {
                    Text(
                        LocalizedMessage(
                            "onboarding.voice_test.microphone_confirmation.checkbox",
                            arguments: [
                                localization.text(settings.onboardingVoiceTool.titleKey),
                                selectedAudioDevice?.name ?? localization.text("onboarding.audio.select_required"),
                            ]
                        ).text(using: localization)
                    )
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.checkbox)

                if settings.onboardingVoiceTool == .other {
                    onboardingToggle(id: "voice-test.confirm.input-method", isOn: $inputMethodSwitchAcknowledged) {
                        Text(verbatim: localization.text(inputMethodConfirmationTextKey))
                            .font(.system(size: 12, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .toggleStyle(.checkbox)
                }
            }

            if voiceAttempt.result == .externalToolNoCommit {
                Label {
                    Text(verbatim: noCommitHintText)
                } icon: {
                    Image(systemName: "xmark.circle.fill")
                }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, OnboardingStyle.cardPadding)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.orange.opacity(0.08),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.orange.opacity(0.35), lineWidth: 1)
        }
    }

    /// 核对卡上方的一行：这一侧的音频输出状态。
    ///
    /// 它原来在卡内，和三条勾选排在一起，于是被「测试前在 X 里核对」的标题统辖，
    /// 读起来像是要去语音工具里核对「音频输出设备」——但这一行讲的是我们自己把声音
    /// 送到哪个设备，语音工具并不知道这行。移出卡片，作为前置状态单独一行。
    private var externalToolAudioOutputRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(verbatim: localization.text("onboarding.voice_test.configuration.app_audio_output"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Label(
                appAudioOutputConfigurationText,
                systemImage: onboardingAudioReady ? "checkmark.circle.fill" : "xmark.circle.fill"
            )
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(onboardingAudioReady ? Color.green : Color.red)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var controlsContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.controls.title",
                detailKey: "onboarding.controls.xiaomi.detail"
            )

            if shouldShowSecureInputWarning {
                secureInputWarningCard
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                spacing: OnboardingStyle.cardSpacing
            ) {
                ForEach(RemoteButton.xiaomiCases) { button in
                    let tested = testedControlButtons.contains(button)
                    HStack(spacing: 8) {
                        Image(systemName: tested ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(tested ? Color.green : Color.secondary)
                        Text(button.displayName(using: localization))
                            .font(.system(size: 12, weight: tested ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 38)
                    .background(
                        tested ? Color.green.opacity(0.10) : Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 9)
                    )
                }
            }

            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { index in
                    Image(systemName: testedControlButtons.count > index ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18))
                        .foregroundStyle(testedControlButtons.count > index ? Color.green : Color.secondary)
                }
                Text(verbatim: localization.text(
                    testedControlButtons.count >= 3
                        ? "onboarding.controls.ready"
                        : "onboarding.controls.waiting"
                ))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        }
    }

    /// 连接页左栏那张「首次连接…」步骤卡的文案来源。
    ///
    /// 用数组而不是固定字段：视图按数组渲染序号。
    struct PhysicalRemotePairingGuide: Equatable {
        let title: String
        let steps: [String]
    }

    private var physicalRemotePairingGuide: PhysicalRemotePairingGuide {
        Self.physicalRemotePairingGuide(xiaomiModel: settings.onboardingXiaomiRemoteModel)
    }

    static func physicalRemotePairingGuide(
        xiaomiModel: OnboardingXiaomiRemoteModel?
    ) -> PhysicalRemotePairingGuide {
        // 只有 2 Pro 有底部白灯；小米蓝牙遥控器 2 保留唤醒步骤，但不提示白灯。
        // 型号未知时也使用不带白灯的短文案，避免把 2 当成 2 Pro。
        let wakeKey = xiaomiModel == .rc003
            ? "onboarding.remote.first_pairing.wake"
            : "onboarding.remote.first_pairing.wake_without_light"
        return PhysicalRemotePairingGuide(
            title: "onboarding.remote.first_pairing.title",
            steps: [wakeKey, "onboarding.remote.first_pairing.pair"]
        )
    }

    private var completeContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 46))
                .foregroundStyle(Color.green)
            onboardingPageHeader(
                usesNoRemote && macMicrophoneGuide == .noMicrophone
                    ? "onboarding.complete.no_microphone.title"
                    : "onboarding.complete.title",
                detailKey: completeDetailKey
            )

            if usesNoRemote {
                macMicrophoneGuideContent
            } else {
                VStack(alignment: .leading, spacing: OnboardingStyle.cardSpacing) {
                    featureLine("mic.fill", "onboarding.complete.voice")
                    featureLine("button.programmable", "onboarding.complete.controls")
                    featureLine("gearshape", "onboarding.complete.settings")
                }
            }

            if !canContinue {
                recoveryCard(for: .completeRuntimeRegressed)
            }
        }
    }

    private var completeDetailKey: String {
        guard usesNoRemote else { return "onboarding.complete.detail" }
        return macMicrophoneGuide == .noMicrophone
            ? "onboarding.complete.no_microphone.detail"
            : "onboarding.complete.no_remote.detail"
    }

    private var macMicrophoneGuide: OnboardingMacMicrophoneGuide {
        .resolve(
            hasMicrophone: model.macMicrophoneSelectedDeviceIsReady,
            backupMode: settings.backupMicrophoneMode,
            gesture: model.macMicrophoneVoiceGesture
        )
    }

    /// How to use this Mac's microphone, with the names that the user will see in the app.
    private var macMicrophoneGuideContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.cardSpacing) {
            featureRow("waveform", LocalizedMessage(
                "onboarding.complete.no_remote.voice_app",
                arguments: [selectedAudioDevice?.name ?? VirtualMicrophonePolicy.deviceName]
            ).text(using: localization))
            switch macMicrophoneGuide {
            case .noMicrophone:
                EmptyView()
            case let .voiceKey(gesture):
                featureRow("mic.fill", LocalizedMessage(
                    "onboarding.complete.no_remote.turn_on",
                    arguments: [model.macMicrophoneButtonTitle(using: localization)]
                ).text(using: localization))
                featureRow("keyboard", LocalizedMessage(
                    "onboarding.complete.no_remote.voice_key.\(gesture.rawValue)",
                    arguments: [localization.text(settings.voiceKeyMode.localizationKey)]
                ).text(using: localization))
            case .automatic:
                featureLine("mic.fill", "onboarding.complete.no_remote.automatic")
            }
            featureLine("appletvremote.gen4", "onboarding.complete.no_remote.add_remote")
            if macMicrophoneGuide != .noMicrophone, settings.voiceKeyMode == .function,
               !systemFunctionKeyAvailable {
                systemFunctionKeyStatus
                    .padding(OnboardingStyle.cardPadding)
                    .background(
                        Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                    )
            }
        }
    }

    private func recoveryCard(for failure: FirstUseFailureReason) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                OnboardingIconBadge(
                    systemName: failure == .remoteButtonNotReady && hidBusyWarning != nil
                        ? "exclamationmark.triangle.fill"
                        : "wrench.and.screwdriver.fill",
                    color: .orange
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(recoveryTitleText(for: failure))
                        .font(.system(size: 14, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(recoveryDetailText(for: failure))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                onboardingActionButton(id: "recovery.\(failure.rawValue)") {
                    performRecovery(for: failure)
                } label: {
                    Text(localization.text("\(recoveryKeyPrefix(for: failure)).action"))
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)

                onboardingActionButton(id: "diagnostics.copy") {
                    copyDiagnosticSummary()
                } label: {
                    Text(verbatim: localization.text("onboarding.diagnostics.copy"))
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.orange.opacity(0.07),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
        }
    }

    private func shouldShowStandaloneRecoveryCard(_ failure: FirstUseFailureReason) -> Bool {
        if settings.onboardingStep == .voiceTest, inlineVoiceRecoveryReason == failure {
            return false
        }
        if settings.onboardingStep == .complete, failure == .completeRuntimeRegressed {
            return false
        }
        // The connection status card of that page already says it.
        return failure != .remoteNotFound
    }

    /// Input Monitoring reads the remote's buttons, or only the voice key when there is no remote.
    private func recoveryKeyPrefix(for failure: FirstUseFailureReason) -> String {
        let prefix = "onboarding.recovery.\(failure.rawValue)"
        return usesNoRemote && failure == .inputMonitoringPermissionDenied
            ? "\(prefix).no_remote"
            : prefix
    }

    private func recoveryTitleText(for failure: FirstUseFailureReason) -> String {
        if failure == .remoteButtonNotReady, let hidBusyWarning {
            return localization.text(hidBusyWarning.titleKey)
        }
        return localization.text("\(recoveryKeyPrefix(for: failure)).title")
    }

    private func recoveryDetailText(for failure: FirstUseFailureReason) -> String {
        switch failure {
        case .remoteButtonNotReady:
            if let hidBusyWarning {
                return localization.text(hidBusyWarning.detailKey)
            }
        case .voiceNoSamples:
            return LocalizedMessage(
                "onboarding.recovery.voice.no_samples.detail",
                arguments: [localization.text("onboarding.recovery.voice.gesture.hold")]
            ).text(using: localization)
        default:
            break
        }
        return localization.text("\(recoveryKeyPrefix(for: failure)).detail")
    }

    private var rightPane: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(
                    colors: rightPaneGradientColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                Circle()
                    .fill(rightPaneHighlightColor)
                    .frame(width: 360, height: 360)
                    .blur(radius: 10)
                    .offset(x: 110, y: -110)

                ScrollView(.vertical, showsIndicators: false) {
                    Group {
                        if settings.onboardingStep == .voiceTool,
                           settings.onboardingVoiceTool != .unselected {
                            inputMethodGuide(for: settings.onboardingVoiceTool)
                                .frame(maxWidth: 440)
                                .padding(.horizontal, 28)
                        } else if settings.onboardingStep == .welcome || settings.onboardingStep == .voiceTool {
                            welcomeIllustration
                        } else if settings.onboardingStep == .remoteAvailability {
                            selectedControlSourceIllustration
                        } else if settings.onboardingStep == .complete {
                            completeIllustration
                        } else {
                            remoteIllustration
                        }
                    }
                    .frame(
                        maxWidth: .infinity,
                        minHeight: max(0, proxy.size.height - 56),
                        alignment: .center
                    )
                    .padding(.vertical, 28)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var welcomeIllustration: some View {
        VStack(spacing: 24) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 118, height: 118)
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            Image(systemName: "waveform")
                .font(.system(size: 72, weight: .medium))
                .foregroundStyle(Color.accentColor)
                Text(verbatim: localization.text("onboarding.illustration.tagline"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var remoteIllustration: some View {
        VStack(spacing: 16) {
            if usesNoRemote {
                macMicrophoneIllustration
            } else {
                onboardingRemotePhoto
            }
            sideStatusPanel
        }
        .padding(28)
    }

    /// 连接页已经把连接与按键结果写在左栏状态卡里，右栏不再重复同一组检查。
    /// 去掉右栏面板后遥控器可以放大，配对步骤也能直接落在遥控器图上。
    private var remotePhotoDisplayWidth: CGFloat {
        settings.onboardingStep == .remote ? 300 : 190
    }

    private var shouldShowXiaomiHomeMenuHoldAnimation: Bool {
        settings.onboardingStep == .remote &&
            settings.onboardingControlSource == .xiaomiRemote &&
            !selectedControlConnected
    }

    @ViewBuilder
    private var selectedControlSourceIllustration: some View {
        switch settings.onboardingControlSource {
        case .xiaomiRemote:
            remoteIllustration
        case .unselected where usesNoRemote:
            remoteIllustration
        case .unselected:
            remoteAvailabilityIllustration
        }
    }

    private var macMicrophoneIllustration: some View {
        Image(systemName: "laptopcomputer")
            .font(.system(size: 170, weight: .light))
            .foregroundStyle(.secondary)
            .overlay {
                Image(systemName: "mic.fill")
                    .font(.system(size: 52, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .offset(y: -12)
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var onboardingRemotePhoto: some View {
        switch OnboardingRemotePhotoKind.resolve(
            source: settings.onboardingControlSource,
            selectedModel: settings.selectedRemoteProfile?.model,
            onboardingXiaomiModel: settings.onboardingXiaomiRemoteModel
        ) {
        case let .bundled(resourceName):
            if let image = bundledRemoteImage(resourceName: resourceName) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(
                        width: remotePhotoDisplayWidth,
                        height: remotePhotoDisplayWidth * 1.5
                    )
                    .shadow(color: .black.opacity(0.20), radius: 16, y: 10)
                    .overlay {
                        if shouldShowXiaomiHomeMenuHoldAnimation {
                            XiaomiHomeMenuHoldAnimation()
                        }
                    }
            } else {
                remotePhotoPlaceholder
            }
        case .placeholder:
            remotePhotoPlaceholder
        }
    }

    private var remotePhotoPlaceholder: some View {
        Image(systemName: "appletvremote.gen4.fill")
            .font(.system(size: 180))
            .foregroundStyle(.secondary)
    }

    private var remoteAvailabilityIllustration: some View {
        VStack(spacing: 24) {
            Image(systemName: "appletvremote.gen4.fill")
                .font(.system(size: 150, weight: .medium))
                .foregroundStyle(Color.accentColor)
                Text(verbatim: localization.text("onboarding.remote_availability.illustration"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var completeIllustration: some View {
        VStack(spacing: 22) {
            ZStack {
                Circle()
                    .fill(Color.green.opacity(0.14))
                    .frame(width: 170, height: 170)
                Image(systemName: "checkmark")
                    .font(.system(size: 74, weight: .bold))
                    .foregroundStyle(Color.green)
            }
                Text(verbatim: localization.text("onboarding.complete.illustration"))
                .font(.system(size: 18, weight: .semibold))
        }
    }

    @ViewBuilder
    private var sideStatusPanel: some View {
        switch settings.onboardingStep {
        case .permissions:
            sidePanel(titleKey: "onboarding.side.permissions") {
                if requiredPermissions.bluetooth {
                    sideCheck(
                        "permission.bluetooth.title",
                        isComplete: bluetoothAuthorization == .allowedAlways
                    )
                }
                if requiredPermissions.inputMonitoring {
                    sideCheck(
                        "permission.input_monitoring.title",
                        isComplete: inputMonitoringGranted
                    )
                }
                if requiredPermissions.accessibility {
                    sideCheck("permission.accessibility.title", isComplete: accessibilityGranted)
                }
            }
        // `.remote` 的连接与按键结果由左栏状态卡展示，右栏不再重复。
        case .audio:
            sidePanel(titleKey: "onboarding.side.audio") {
                sideCheck("onboarding.side.device_found", isComplete: !supportedAudioDevices.isEmpty)
                sideCheck("onboarding.side.device_selected", isComplete: audioOutputSelected)
                sideCheck("onboarding.side.audio_ready", isComplete: onboardingAudioReady)
            }
        case .voiceTest:
            sidePanel(titleKey: "onboarding.side.voice_test") {
                sideCheck("onboarding.side.voice_key", isComplete: voiceSessionStarted && voiceSessionEnded)
                sideCheck("onboarding.side.samples", isComplete: voiceSamplesReceived)
                sideCheck("onboarding.side.audio_ready", isComplete: onboardingAudioReady)
                sideCheck("onboarding.side.transcript", isComplete: verifiedTranscriptionAppeared)
            }
        case .controls:
            sidePanel(titleKey: "onboarding.side.controls") {
                sideCheck("onboarding.side.three_buttons", isComplete: testedControlButtons.count >= 3)
                sideCheck("onboarding.side.mapping_enabled", isComplete: settings.customMappingEnabled)
            }
        default:
            EmptyView()
        }
    }

    private func sidePanel<Content: View>(
        titleKey: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text(titleKey))
                .font(.system(size: 14, weight: .semibold))
            content()
        }
        .padding(16)
        .frame(maxWidth: 300, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        }
    }

    private func sideCheck(_ titleKey: String, isComplete: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: isComplete ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16))
                .foregroundStyle(isComplete ? Color.green : Color.secondary)
            Text(localization.text(titleKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
    }

    private func onboardingActionButton<Label: View>(
        id: String,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        let wrappedAction = {
            action()
        }
        interactionProbe?.registerAction(id, action: wrappedAction)
        return Button(action: wrappedAction, label: label)
    }

    fileprivate struct OnboardingFocusEffectDisabledModifier: ViewModifier {
        @ViewBuilder
        func body(content: Content) -> some View {
            if #available(macOS 14.0, *) {
                content.focusEffectDisabled()
            } else {
                content
            }
        }
    }

    private func onboardingLink<Label: View>(
        id: String,
        destination: URL,
        @ViewBuilder label: () -> Label
    ) -> some View {
        interactionProbe?.registerAction(id) {
            self.openOnboardingURL(destination)
        }
        return Link(destination: destination, label: label)
    }

    private func onboardingToggle<Label: View>(
        id: String,
        isOn: Binding<Bool>,
        @ViewBuilder label: () -> Label
    ) -> some View {
        interactionProbe?.registerToggle(
            id,
            value: isOn.wrappedValue,
            set: { isOn.wrappedValue = $0 }
        )
        return Toggle(isOn: isOn, label: label)
    }

    private var rightPaneGradientColors: [Color] {
        if colorScheme == .dark {
            return [
                Color(red: 0.10, green: 0.13, blue: 0.18),
                Color(red: 0.13, green: 0.15, blue: 0.20)
            ]
        }
        return [
            Color(red: 0.91, green: 0.96, blue: 1.0),
            Color(red: 0.97, green: 0.98, blue: 1.0)
        ]
    }

    private var rightPaneHighlightColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.55)
    }

    private func onboardingTitle(_ key: String) -> some View {
        Text(localization.text(key))
            .font(.system(size: 30, weight: .bold))
            .tracking(-0.5)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func featureLine(_ icon: String, _ titleKey: String) -> some View {
        featureRow(icon, localization.text(titleKey))
    }

    private func featureRow(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 26)
            Text(text)
                .font(.system(size: 14, weight: .medium))
        }
    }

    private func permissionRow(
        id: String,
        icon: String,
        titleKey: String,
        detailKey: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        onboardingActionButton(id: id, action: action) {
            HStack(spacing: 12) {
                OnboardingIconBadge(systemName: icon)
                VStack(alignment: .leading, spacing: 3) {
                    Text(localization.text(titleKey))
                        .font(.system(size: 14, weight: .semibold))
                    Text(localization.text(detailKey))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 10)
                Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundStyle(granted ? Color.green : Color.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(OnboardingStyle.cardPadding)
            .background(
                Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
            )
            .contentShape(RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius))
        }
        .buttonStyle(.plain)
    }

    private func statusCard(
        icon: String,
        title: String,
        detail: String,
        isComplete: Bool,
        isWarning: Bool = false
    ) -> some View {
        let accentColor = isWarning ? Color.orange : Color.accentColor
        return HStack(alignment: .center, spacing: 12) {
            OnboardingIconBadge(systemName: icon, color: accentColor)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if isComplete {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 19))
                    .foregroundStyle(Color.green)
            }
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isWarning ? Color.orange.opacity(0.07) : Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            if isWarning {
                RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                    .stroke(Color.orange.opacity(0.25), lineWidth: 1)
            }
        }
    }

    private var path: OnboardingPath {
        .path(for: settings.onboardingRemoteAvailability)
    }

    private var usesNoRemote: Bool {
        settings.onboardingRemoteAvailability == .noRemote
    }

    private var requiredPermissions: OnboardingPermissionRequirements {
        .required(
            remoteAvailability: settings.onboardingRemoteAvailability,
            controlMethod: settings.onboardingControlMethod
        )
    }

    private var currentPhase: OnboardingPhase {
        OnboardingPhase.phase(for: settings.onboardingStep)
    }

    private var capabilities: OnboardingCapabilities {
        OnboardingCapabilities(
            bluetoothGranted: bluetoothAuthorization == .allowedAlways,
            inputMonitoringGranted: inputMonitoringGranted,
            accessibilityGranted: accessibilityGranted,
            remoteConnected: selectedControlConnected,
            remoteButtonObserved: !observedRemoteButtons.isEmpty,
            audioReady: model.isAudioOutputReady,
            audioOutputSelected: audioOutputSelected,
            voiceSessionStarted: voiceSessionStarted,
            voiceSamplesReceived: voiceSamplesReceived,
            voiceSessionEnded: voiceSessionEnded,
            transcriptionAppeared: transcriptionAppeared,
            manualTranscriptInputObserved: manualTranscriptInputObserved,
            testedRemoteButtonCount: testedControlButtons.count
        )
    }

    private var canContinue: Bool {
        if settings.onboardingStep == .complete,
           let completeRuntimeReadyOverride {
            return completeRuntimeReadyOverride
        }
        let policyAllowsContinue = OnboardingFlowPolicy.canContinue(
            from: settings.onboardingStep,
            voiceTool: settings.onboardingVoiceTool,
            remoteAvailability: settings.onboardingRemoteAvailability,
            controlMethod: settings.onboardingControlMethod,
            capabilities: capabilities
        )
        if settings.onboardingStep == .voiceTest {
            return OnboardingVoiceTestCompletionPolicy.canContinue(
                policyAllowsContinue: policyAllowsContinue,
                configurationConfirmed: externalToolConfigurationConfirmed,
                requiresInputMethodAcknowledgment: settings.onboardingVoiceTool == .other,
                inputMethodAcknowledged: inputMethodSwitchAcknowledged,
                verifiedTranscriptionAppeared: verifiedTranscriptionAppeared,
                selectedVoiceToolRuntimeReady: selectedVoiceToolRuntimeReady,
                automaticInputSourceReady: automaticInputSourceConfigurationValid
            )
        }
        if settings.onboardingStep == .complete {
            return OnboardingCompletionConfigurationPolicy.canContinue(
                policyAllowsContinue: policyAllowsContinue,
                voiceConfigurationReady: completionVoiceConfigurationReady
            )
        }
        if settings.onboardingStep == .remoteAvailability {
            return OnboardingControlSourceSelectionPolicy.isComplete(
                remoteAvailability: settings.onboardingRemoteAvailability,
                source: settings.onboardingControlSource,
                xiaomiModel: settings.onboardingXiaomiRemoteModel
            )
        }
        return policyAllowsContinue &&
            (settings.onboardingStep != .voiceTool ||
                (voiceToolSelectionIsValid &&
                    proposedPairingPlan != nil &&
                    inputMethodGuideStepsCompleted &&
                    automaticInputSourceConfigurationValid))
    }

    private var inputMethodGuideStepsCompleted: Bool {
        let steps = inputMethodGuideSteps(for: settings.onboardingVoiceTool)
        return !steps.isEmpty && steps.allSatisfy {
            completedInputMethodGuideSteps.contains($0.id)
        }
    }

    private var visibleVoiceTools: [OnboardingVoiceTool] {
        OnboardingVoiceToolVisibilityPolicy.visibleTools(availability: voiceToolAvailability)
    }

    private var allRecognizedVoiceToolsUnavailable: Bool {
        [OnboardingVoiceTool.typeless, .vokie].allSatisfy {
            voiceToolAvailability[$0] == .notInstalled
        }
    }

    private var voiceToolSelectionIsValid: Bool {
        switch settings.onboardingVoiceTool {
        case .unselected:
            return false
        case .other:
            return true
        case .vokie:
            return true
        case .typeless:
            return voiceToolAvailability[settings.onboardingVoiceTool] == .available
        }
    }

    private var proposedPairingPlan: OnboardingVoicePairingPlan? {
        let selectedBinding: VoiceToolUserBinding?
        if let staged = settings.stagedVoiceToolBinding,
           staged.tool == settings.onboardingVoiceTool {
            selectedBinding = staged
        } else if let verified = settings.verifiedVoiceToolBinding,
                  verified.tool == settings.onboardingVoiceTool,
                  verified.validationState == .verified {
            // 重跑 Onboarding 时，已验证的用户 Binding 高于工具文档默认值。
            // 如果它与当前来源不兼容，resolveForOnboarding 会回退到可用的推荐路径。
            selectedBinding = verified
        } else {
            selectedBinding = nil
        }
        return OnboardingVoicePairingPlan.resolveForOnboarding(
            tool: settings.onboardingVoiceTool,
            controlSource: settings.onboardingControlSource,
            preferredGesture: settings.onboardingPreferredGesture,
            userBinding: selectedBinding
        )
    }

    private var diagnosticContext: FirstUseDiagnosticContext {
        return FirstUseDiagnosticContext(
            step: settings.onboardingStep,
            remoteAvailability: settings.onboardingRemoteAvailability,
            controlMethod: settings.onboardingControlMethod,
            capabilities: capabilities,
            hasSelectedAudioUID: !settings.selectedAudioDeviceUID.isEmpty,
            voiceAttempt: settings.onboardingStep == .voiceTest ? voiceAttempt : nil,
            remoteInput: remoteInputDiagnostic,
        )
    }

    private var failureReason: FirstUseFailureReason? {
        if settings.onboardingStep == .complete,
           let completeRuntimeReadyOverride,
           completeRuntimeReadyOverride {
            return nil
        }
        if settings.onboardingStep == .complete, !completionVoiceConfigurationReady {
            return .completeRuntimeRegressed
        }
        return diagnosticContext.failureReason
    }

    private var supportedAudioDevices: [AudioDeviceInfo] {
        model.audioDevices.filter { device in
            OnboardingAudioSelectionPolicy.isSupportedDevice(uid: device.uid, name: device.name)
        }
    }

    private var selectedAudioDevice: AudioDeviceInfo? {
        supportedAudioDevices.first { $0.uid == settings.selectedAudioDeviceUID }
    }

    private var selectedAudioDeviceDiagnosticKind: VirtualAudioDeviceDiagnosticKind {
        .classify(selectedAudioDevice)
    }

    private var audioOutputSelected: Bool {
        OnboardingAudioSelectionPolicy.isSupportedDeviceSelected(
            selectedUID: settings.selectedAudioDeviceUID,
            availableSupportedUIDs: supportedAudioDevices.lazy.map(\.uid)
        )
    }

    private var onboardingAudioReady: Bool {
        OnboardingAudioReadinessPolicy.isSatisfied(
            audioOutputSelected: audioOutputSelected,
            audioReady: model.isAudioOutputReady
        )
    }

    private var selectedAudioDeviceTitle: String {
        guard let selectedAudioDevice else {
            return localization.text("onboarding.audio.select_required")
        }
        return LocalizedMessage(
            "onboarding.audio.selected",
            arguments: [selectedAudioDevice.name]
        ).text(using: localization)
    }

    private var transcriptionAppeared: Bool {
        !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func captureVoiceTranscriptCandidate(_ text: String) {
        guard settings.onboardingStep == .voiceTest,
              voiceAttempt.phase == .recording || voiceAttempt.phase == .awaitingTranscript,
              !manualTranscriptInputObserved,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        lastVoiceTranscriptCandidate = text
    }

    private var verifiedTranscriptionAppeared: Bool {
        OnboardingVoiceTranscriptVerificationPolicy.isVerified(
            transcriptionAppeared: transcriptionAppeared,
            manualInputObserved: manualTranscriptInputObserved,
            attemptPhase: voiceAttempt.phase
        )
    }

    private var selectedControlConnected: Bool {
        settings.onboardingControlMethod == .physicalRemote &&
            OnboardingFlowPolicy.isPhysicalRemoteRecognized(
                at: settings.onboardingStep,
                voiceConnectionReady: remoteConnectedOverride
                    ?? model.isOnboardingControlSourceConnected(
                        settings.onboardingControlSource,
                        xiaomiModel: settings.onboardingXiaomiRemoteModel
                    ),
                validatedHIDButtonObserved: !observedRemoteButtons.isEmpty
            )
    }

    private var primaryActionKey: String {
        switch settings.onboardingStep {
        case .welcome: return "onboarding.action.start"
        case .complete: return "onboarding.action.open_app"
        default: return "onboarding.action.continue"
        }
    }

    private var externalToolExpectedVoiceKeyDiagnosticValue: String {
        guard let plan = proposedPairingPlan else { return "unresolved" }
        return "\(plan.binding.shortcut.rawValue)_\(plan.binding.gestureMode.rawValue)"
    }

    private var appVoiceKeyConfigurationReady: Bool {
        guard let plan = proposedPairingPlan else { return false }
        return settings.voiceKeyMode == plan.binding.shortcut &&
            settings.voiceFnTapModeEnabled == plan.fnTapModeEnabled
    }

    /// The voice key setup that was tested is the one the remote sends; without a remote there is none.
    private var completionVoiceConfigurationReady: Bool {
        usesNoRemote || appVoiceKeyConfigurationReady
    }

    /// 用户实际要执行的操作提示必须跟随控制设备的能力。
    /// 小米遥控器只支持按住，不能把工具侧 Fn 点按绑定显示成“按一下开始、再按一下结束”。
    private var voiceGestureInstruction: String {
        OnboardingVoiceGesturePrompt.text(locale: localization.locale)
    }

    private var appAudioOutputConfigurationText: String {
        guard let selectedAudioDevice else {
            return localization.text("onboarding.audio.select_required")
        }
        guard onboardingAudioReady else {
            return LocalizedMessage(
                "onboarding.voice_test.configuration.audio_output_not_ready",
                arguments: [selectedAudioDevice.name]
            ).text(using: localization)
        }
        return selectedAudioDevice.name
    }

    /// 第一条勾选确认的是语音工具内部的设置，不是用户在遥控器上的手势。
    /// 工具侧按一次、遥控器只能按住时，这里保留“按一下开始，再按一下结束”，
    /// 并由下方桥接说明解释 ClickMic 的 Fn 点按换算。
    private var resolvedVoiceGestureMode: VoiceGestureMode {
        proposedPairingPlan?.binding.gestureMode
            ?? settings.onboardingPreferredGesture
            ?? VoiceToolAdapterProfile.profile(for: settings.onboardingVoiceTool).recommendedMode
            ?? .hold
    }

    private var voiceGestureConfirmationText: String {
        if settings.onboardingVoiceTool == .other && resolvedVoiceGestureMode == .hold {
            return localization.text("onboarding.voice_test.configuration.other_hold_checkbox")
        }
        let key = resolvedVoiceGestureMode == .hold
            ? "onboarding.voice_test.configuration.gesture_checkbox.hold"
            : "onboarding.voice_test.configuration.gesture_checkbox.toggle"
        return LocalizedMessage(
            key,
            arguments: [localization.text(settings.onboardingVoiceTool.titleKey)]
        ).text(using: localization)
    }

    private var inputMethodConfirmationTextKey: String {
        if settings.automaticInputSourceSwitchEnabled,
           automaticInputSourceConfigurationValid {
            return "onboarding.voice_test.configuration.input_method_auto_switch_checkbox"
        }
        return "onboarding.voice_test.configuration.input_method_checkbox"
    }

    /// 只能按住的控制来源与按一次工具之间需要 Fn 点按换算时，提醒用户工具侧仍选“按一下”。
    private var bridgedGestureHintVisible: Bool {
        proposedPairingPlan?.fnTapModeEnabled == true
    }

    private var noCommitHintText: String {
        LocalizedMessage(
            "onboarding.voice_test.configuration.no_commit.no_global",
            arguments: [
                localization.text(settings.onboardingVoiceTool.titleKey),
                selectedAudioDevice?.name ?? localization.text("onboarding.audio.select_required"),
            ]
        ).text(using: localization)
    }

    private var externalToolConfigurationConfirmed: Bool {
        appVoiceKeyConfigurationReady &&
            onboardingAudioReady &&
            externalToolVoiceKeyConfirmed &&
            externalToolMicrophoneConfirmed
    }

    private var selectedVoiceToolRuntimeReady: Bool {
        let tool = settings.onboardingVoiceTool
        let runtimeState = voiceToolRuntimeState[tool] ?? .unknown
        return !OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(for: tool) ||
            runtimeState == .running
    }

    private var selectedVoiceToolRuntimeStatusText: String? {
        switch voiceToolRuntimeState[settings.onboardingVoiceTool] ?? .unknown {
        case .running, .notApplicable:
            return nil
        case .notRunning:
            return LocalizedMessage(
                "onboarding.voice_tool.runtime.not_running",
                arguments: [localization.text(settings.onboardingVoiceTool.titleKey)]
            ).text(using: localization)
        case .unknown:
            guard OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(
                for: settings.onboardingVoiceTool
            ) else { return nil }
            return LocalizedMessage(
                "onboarding.voice_tool.runtime.unknown",
                arguments: [localization.text(settings.onboardingVoiceTool.titleKey)]
            ).text(using: localization)
        }
    }

    private func openSelectedVoiceTool() {
        let tool = settings.onboardingVoiceTool
        if let interactionProbe {
            interactionProbe.recordVoiceToolLaunch(tool)
            refreshSelectedVoiceToolRuntimeState()
            return
        }
        _ = OnboardingInputSourceSwitcher.launchApplication(for: tool, activates: true) { success in
            DispatchQueue.main.async {
                AppLogger.shared.write(
                    "ONBOARDING VOICE_TOOL open tool=\(tool.rawValue) success=\(success)"
                )
                refreshSelectedVoiceToolRuntimeState()
            }
        }
    }

    private func ensureSelectedVoiceToolRunning() {
        let tool = settings.onboardingVoiceTool
        guard OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(for: tool),
              voiceToolRuntimeState[tool] != .running else { return }
        if let interactionProbe {
            interactionProbe.recordVoiceToolLaunch(tool)
            return
        }
        _ = OnboardingInputSourceSwitcher.launchApplication(for: tool, activates: false) { success in
            DispatchQueue.main.async {
                AppLogger.shared.write(
                    "ONBOARDING VOICE_TOOL auto_launch tool=\(tool.rawValue) success=\(success)"
                )
                refreshSelectedVoiceToolRuntimeState()
            }
        }
    }

    private var inlineVoiceRecoveryReason: FirstUseFailureReason? {
        switch failureReason {
        case .voiceNoSamples, .voiceAudioDeliveryFailed:
            return failureReason
        default:
            return nil
        }
    }

    private var voiceTestStatusText: String {
        if let failure = inlineVoiceRecoveryReason {
            return localization.text("onboarding.recovery.\(failure.rawValue).title")
        }
        if !selectedVoiceToolRuntimeReady {
            return localization.text("onboarding.voice_test.tool_not_running")
        }
        if manualTranscriptInputObserved {
            return localization.text("onboarding.voice_test.manual_input")
        }
        if verifiedTranscriptionAppeared, voiceSessionEnded {
            return localization.text("onboarding.voice_test.success")
        }
        if voiceSamplesReceived {
            return localization.text("onboarding.voice_test.waiting_text")
        }
        if voiceSessionStarted {
            return localization.text("onboarding.voice_test.receiving")
        }
        return localization.text("onboarding.voice_test.waiting_voice")
    }

    private func bundledRemoteImage(resourceName: String) -> NSImage? {
        let key = "remote:\(resourceName)" as NSString
        if let cached = Self.imageCache.object(forKey: key) {
            return cached
        }
        guard let url = RemoteMicResourceBundle.mainOrDevelopment.url(
            forResource: resourceName,
            withExtension: "png"
        ) else {
            return nil
        }
        guard let image = NSImage(contentsOf: url) else { return nil }
        Self.imageCache.setObject(image, forKey: key)
        return image
    }

    private func voiceToolIcon(_ tool: OnboardingVoiceTool) -> String {
        switch tool {
        case .typeless: return "waveform.badge.mic"
        case .vokie: return "sparkles.rectangle.stack.fill"
        case .other: return "ellipsis.circle.fill"
        case .unselected: return "circle"
        }
    }

    private var systemFunctionKeyAvailable: Bool {
        systemFunctionKeyAvailableOverride ?? (systemFunctionKeyUsage == .available)
    }

    private func inputMethodGuideSteps(
        for tool: OnboardingVoiceTool
    ) -> [OnboardingInputMethodGuideStep] {
        let toolSteps: [OnboardingInputMethodGuideStep]
        switch tool {
        case .vokie:
            toolSteps = [
                OnboardingInputMethodGuideStep(
                    id: 1,
                    titleKey: "onboarding.voice_tool.guide.open_vokie",
                    content: .screenshot("vokie-step-1")
                ),
                OnboardingInputMethodGuideStep(
                    id: 2,
                    titleKey: "onboarding.voice_tool.guide.configure_vokie",
                    content: .screenshot("vokie-step-2")
                ),
            ]
        case .typeless:
            toolSteps = [
                OnboardingInputMethodGuideStep(
                    id: 1,
                    titleKey: "onboarding.voice_tool.guide.open_typeless",
                    content: .instruction(
                        systemImage: "waveform.badge.mic",
                        detailKey: "onboarding.voice_tool.guide.open_typeless.detail"
                    )
                ),
                OnboardingInputMethodGuideStep(
                    id: 2,
                    titleKey: "onboarding.voice_tool.guide.configure_typeless",
                    content: .instruction(
                        systemImage: "hand.tap.fill",
                        detailKey: "onboarding.voice_tool.guide.configure_typeless.detail"
                    )
                ),
            ]
        case .other:
            toolSteps = [
                OnboardingInputMethodGuideStep(
                    id: 1,
                    titleKey: "onboarding.voice_tool.guide.open_other",
                    content: .instruction(
                        systemImage: "mic.fill",
                        detailKey: "onboarding.voice_tool.guide.open_other.detail"
                    )
                ),
                OnboardingInputMethodGuideStep(
                    id: 2,
                    titleKey: "onboarding.voice_tool.guide.configure_other",
                    content: .instruction(
                        systemImage: "globe",
                        detailKey: "onboarding.voice_tool.guide.configure_other.detail"
                    )
                ),
            ]
        case .unselected:
            return []
        }

        return toolSteps + [
            OnboardingInputMethodGuideStep(
                id: 3,
                titleKey: "onboarding.voice_tool.guide.release_system_fn",
                content: .systemFunctionKey
            ),
            OnboardingInputMethodGuideStep(
                id: 4,
                titleKey: "onboarding.voice_tool.guide.release_wechat_feishu_fn",
                content: .screenshotGroup([
                    .init(
                        id: "wechat",
                        resourceName: "wechat-app-shortcuts",
                        labelKey: "onboarding.voice_tool.guide.screenshot.wechat_app"
                    ),
                    .init(
                        id: "feishu",
                        resourceName: "feishu-settings-remove-shortcuts",
                        labelKey: "onboarding.voice_tool.guide.screenshot.feishu_app"
                    ),
                ])
            ),
        ]
    }

    private func onboardingGuideImage(resourceName: String) -> NSImage? {
        let appearance = colorScheme == .dark ? "dark" : "light"
        let key = "guide:\(resourceName)-\(appearance)" as NSString
        if let cached = Self.imageCache.object(forKey: key) {
            return cached
        }
        guard let url = RemoteMicResourceBundle.mainOrDevelopment.url(
            forResource: "\(resourceName)-\(appearance)",
            withExtension: "png",
            subdirectory: "Onboarding"
        ) else {
            return nil
        }
        guard let image = NSImage(contentsOf: url) else { return nil }
        Self.imageCache.setObject(image, forKey: key)
        return image
    }

    private func selectVoiceTool(_ tool: OnboardingVoiceTool) {
        guard !model.isVoiceTriggerShortcutEditingBlocked else { return }
        if settings.onboardingVoiceTool != tool {
            settings.setOnboardingVoiceTool(tool)
            model.resetAutomaticInputSourceSwitchFeedback()
        }
        isInputSourceListExpanded = false
        if tool == .other {
            refreshInputSourceState()
        }
        AppLogger.shared.write(
            "ONBOARDING VOICE_TOOL selected=\(tool.rawValue) binding_policy=function_key"
        )
        selectedInputMethodGuideStep = nil
        completedInputMethodGuideSteps.removeAll()
        refreshSystemFunctionKeyUsage()
    }

    private func stageCurrentDocumentedPairingPlanIfPossible() {
        guard let plan = proposedPairingPlan else { return }
        settings.beginOnboardingVoiceTrial(plan)
        model.setVoiceKeyMode(plan.binding.shortcut)
        model.setVoiceFnTapModeEnabled(plan.fnTapModeEnabled)
    }

    private func refreshVoiceToolAvailability() {
        if let voiceToolAvailabilityOverride {
            voiceToolAvailability = voiceToolAvailabilityOverride
            refreshSelectedVoiceToolRuntimeState()
            return
        }
        voiceToolAvailability = Self.detectVoiceToolAvailability()
        refreshSelectedVoiceToolRuntimeState()
    }

    private static func detectVoiceToolAvailability()
        -> [OnboardingVoiceTool: OnboardingVoiceToolAvailability] {
        var availability: [OnboardingVoiceTool: OnboardingVoiceToolAvailability] = [:]
        for tool in [
            OnboardingVoiceTool.typeless, .vokie, .other,
        ] {
            availability[tool] = OnboardingInputSourceSwitcher.availability(for: tool)
        }
        return availability
    }

    private func refreshSelectedVoiceToolRuntimeState() {
        let tool = settings.onboardingVoiceTool
        voiceToolRuntimeState[tool] = OnboardingInputSourceSwitcher.runtimeState(for: tool)
    }

    private func selectXiaomiRemote(_ model: OnboardingXiaomiRemoteModel) {
        settings.setOnboardingXiaomiRemoteModel(model)
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingPreferredGesture(.hold)
        resetRemoteObservations()
    }

    private func selectNoRemote() {
        settings.setOnboardingWithoutRemote()
        resetRemoteObservations()
    }

    private func resetRemoteObservations() {
        observedRemoteButtons.removeAll()
        pendingRemoteButtons.removeAll()
        pendingRemoteButtonProfileID = nil
        remoteInputDiagnostic = FirstUseRemoteInputDiagnostic()
        testedControlButtons.removeAll()
        secureInputActive = nil
        secureInputWaitStartedAtUptime = nil
        lastLoggedSecureInputState = nil
    }

    private func refreshSystemFunctionKeyUsage() {
        guard systemFunctionKeyAvailableOverride == nil else { return }
        systemFunctionKeyUsage = OnboardingSystemFunctionKeyUsage.current
    }

    /// 周期权限刷新是否应该执行。
    ///
    /// 默认跟随 App 的前后台状态：后台没有用户可见收益，却要付出同步 TCC IPC 的代价。
    /// 离屏渲染没有前台会话，由宿主通过 `permissionRefreshInForegroundOverride` 显式开启。
    private var shouldRefreshPermissionStates: Bool {
        switch permissionRefreshInForegroundOverride {
        case .some(true):
            return true
        case .some(false):
            return false
        case .none:
            return OnboardingPermissionRefreshPolicy.shouldRefreshPermissions(
                isApplicationActive: NSApplication.shared.isActive
            )
        }
    }

    /// 权限状态改到后台查询，主线程只负责回填。
    ///
    /// 三个查询都是同步 IPC 到 tccd，用户在系统设置里改权限的瞬间可能卡住数秒。它们原先
    /// 直接跑在每秒一次的定时器里（见 `permissionRefreshTimer`），把主线程钉死；主线程上
    /// 还挂着两条 active event tap，于是整个系统的输入队列一起停摆。
    private func refreshPermissionStates() {
        guard !isPermissionQueryPending else { return }
        isPermissionQueryPending = true
        permissionProbe.fetch { snapshot in
            isPermissionQueryPending = false
            guard snapshot.bluetooth != bluetoothAuthorization
                || snapshot.inputMonitoring != inputMonitoringGranted
                || snapshot.accessibility != accessibilityGranted
            else { return }
            bluetoothAuthorization = snapshot.bluetooth
            inputMonitoringGranted = snapshot.inputMonitoring
            accessibilityGranted = snapshot.accessibility
        }
    }

    private func refreshSecureInputState() {
        guard OnboardingSecureInputPolicy.shouldMonitor(
            step: settings.onboardingStep,
            source: settings.onboardingControlSource
        ) else {
            secureInputActive = nil
            secureInputWaitStartedAtUptime = nil
            lastLoggedSecureInputState = nil
            return
        }

        let active = SecureInputMonitor.isEnabled()
        secureInputActive = active
        if lastLoggedSecureInputState != active {
            AppLogger.shared.write(
                "ONBOARDING SECURE_INPUT phase=state_changed active=\(active)"
            )
            lastLoggedSecureInputState = active
        }

        let currentStepHasObservedButton = settings.onboardingStep == .controls
            ? !testedControlButtons.isEmpty
            : !observedRemoteButtons.isEmpty
        if selectedControlConnected && !currentStepHasObservedButton {
            if secureInputWaitStartedAtUptime == nil {
                secureInputWaitStartedAtUptime = ProcessInfo.processInfo.systemUptime
            }
        } else {
            secureInputWaitStartedAtUptime = nil
        }
    }

    private func recheckSecureInput() {
        AppLogger.shared.write("ONBOARDING SECURE_INPUT phase=recovery_requested")
        secureInputWaitStartedAtUptime = ProcessInfo.processInfo.systemUptime
        model.applyHIDSettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            refreshSecureInputState()
            let buttonReceived = settings.onboardingStep == .controls
                ? !testedControlButtons.isEmpty
                : !observedRemoteButtons.isEmpty
            let result = buttonReceived
                ? "button_received"
                : (shouldShowSecureInputWarning ? "retry_required" : "unknown")
            AppLogger.shared.write(
                "ONBOARDING SECURE_INPUT phase=recovery_completed result=\(result)"
            )
        }
    }

    private func reconcileOnboardingXiaomiModel() {
        guard settings.onboardingControlSource == .xiaomiRemote,
              settings.onboardingXiaomiRemoteModel == nil
        else { return }
        if let inferred = inferredOnboardingXiaomiModel() {
            settings.setOnboardingXiaomiRemoteModel(inferred, source: "runtime_inferred")
        }
    }

    private func selectSelectedXiaomiProfileIfNeeded() {
        guard settings.onboardingControlSource == .xiaomiRemote,
              let selectedModel = settings.onboardingXiaomiRemoteModel,
              let profileID = model.profileID(forXiaomiModel: selectedModel),
              model.isRemoteConnected(profileID),
              settings.selectedRemoteProfileID != profileID
        else { return }
        // 同型号可能有多只遥控器：当前选中的档案已经是所选型号时保持不变，
        // 不强制切回该型号的第一个档案，否则后续按键和语音会被判为来源不一致。
        if let current = settings.selectedRemoteProfile,
           current.model == selectedModel.model {
            return
        }
        model.selectRemoteProfile(profileID)
        AppLogger.shared.write(
            "ONBOARDING XIAOMI_CONNECT model=\(selectedModel.rawValue) " +
                "result=profile_selected_after_ready"
        )
    }

    private func inferredOnboardingXiaomiModel() -> OnboardingXiaomiRemoteModel? {
        if let selectedModel = settings.selectedRemoteProfile?.model {
            switch selectedModel {
            case .rc001: return .rc001
            case .rc003: return .rc003
            default: break
            }
        }
        let connected = model.connectedOnboardingXiaomiModels
        if connected.count == 1 {
            return connected.first
        }
        return nil
    }

    private func prepareForStep(_ step: OnboardingStep) {
        refreshPermissionStates()
        if step != .audio {
            model.endOnboardingAudioPreparation(reason: "onboarding_step_\(step.rawValue)")
        }
        if settings.onboardingControlSource == .xiaomiRemote {
            reconcileOnboardingXiaomiModel()
            let stepsRequiringModel: Set<OnboardingStep> = [
                .permissions, .remote, .audio, .voiceTool, .voiceTest, .controls, .complete,
            ]
            if settings.onboardingXiaomiRemoteModel == nil, stepsRequiringModel.contains(step) {
                settings.setOnboardingStep(.remoteAvailability)
                return
            }
        }
        if step == .permissions, requiredPermissions.bluetooth {
            model.startBluetoothForChosenRemote()
        }
        switch step {
        case .voiceTool:
            settings.prepareOnboardingVoiceToolSelectionIfNeeded()
            refreshVoiceToolAvailability()
            refreshSystemFunctionKeyUsage()
            refreshInputSourceState()
            model.applyAutomaticInputSourceSwitchDefaultIfNeeded(
                currentInputSourceID: currentInputSourceID,
                availableInputSourceIDs: Set(availableInputSources.map(\.id))
            )
            if settings.onboardingVoiceTool != .other {
                isInputSourceListExpanded = false
            }
        case .remoteAvailability:
            routeConnectedPhysicalRemoteIfNeeded()
        case .remote:
            observedRemoteButtons.removeAll()
            pendingRemoteButtons.removeAll()
            pendingRemoteButtonProfileID = nil
            remoteInputDiagnostic = remoteInputDiagnosticOverride ?? FirstUseRemoteInputDiagnostic()
            requestedRemoteConnectionRecovery = false
            secureInputWaitStartedAtUptime = nil
            prepareSelectedControlConnection()
        case .audio:
            model.refreshAudioDevices()
            if audioOutputSelected {
                model.prepareOnboardingAudioOutput(reason: "onboarding_audio_entered")
            }
        case .voiceTest:
            refreshSelectedVoiceToolRuntimeState()
            refreshInputSourceState()
            ensureSelectedVoiceToolRunning()
            // 退出 App 或强制结束后，试用快照会被还原并清掉 staged Binding；
            // 回到语音测试页时必须重新暂存，否则真实测试通过后没有 Binding 可提交。
            if settings.stagedVoiceToolBinding == nil || !appVoiceKeyConfigurationReady {
                stageCurrentDocumentedPairingPlanIfPossible()
            }
            resetVoiceTestForRetry()
        case .controls:
            testedControlButtons.removeAll()
            secureInputWaitStartedAtUptime = nil
        case .complete:
            secureInputActive = nil
            secureInputWaitStartedAtUptime = nil
            lastLoggedSecureInputState = nil
            if usesNoRemote {
                // The voice app page was skipped, but the Mac's microphone still needs to know
                // whether the app chosen in Settings listens while a key is held.
                settings.prepareOnboardingVoiceToolSelectionIfNeeded()
            }
            prepareSelectedControlConnection()
            model.refreshAudioDevices()
        default:
            secureInputActive = nil
            secureInputWaitStartedAtUptime = nil
            lastLoggedSecureInputState = nil
            break
        }
        settings.recordFirstUseEvent(.entered, step: step)
        lastRecordedFailure = nil
        DispatchQueue.main.async {
            recordFailureTransition(failureReason)
        }
    }

    private func recordFailureTransition(_ failure: FirstUseFailureReason?) {
        if settings.onboardingStep == .voiceTest {
            guard failure != lastRecordedFailure else { return }
            lastRecordedFailure = failure
            return
        }
        if let failure {
            guard failure != lastRecordedFailure else { return }
            if let previousFailure = lastRecordedFailure {
                settings.recordFirstUseEvent(
                    .recovered,
                    step: settings.onboardingStep,
                    failureReason: previousFailure
                )
            }
            settings.recordFirstUseEvent(.blocked, step: settings.onboardingStep, failureReason: failure)
        } else if let previousFailure = lastRecordedFailure {
            settings.recordFirstUseEvent(
                .recovered,
                step: settings.onboardingStep,
                failureReason: previousFailure
            )
            settings.recordFirstUseEvent(.passed, step: settings.onboardingStep)
        }
        lastRecordedFailure = failure
    }

    private func performRecovery(for failure: FirstUseFailureReason) {
        settings.recordFirstUseEvent(
            .retry,
            step: settings.onboardingStep,
            failureReason: failure
        )
        switch failure {
        case .bluetoothPermissionDenied:
            requestBluetoothPermission()
        case .inputMonitoringPermissionDenied:
            requestInputMonitoringPermission()
        case .accessibilityPermissionDenied:
            requestAccessibilityPermission()
        case .remoteNotFound:
            prepareSelectedControlConnection()
        case .remoteButtonNotReady, .controlsNotConfirmed:
            model.applyHIDSettings()
        case .audioNoOutputDevice, .audioSelectedDeviceMissing:
            model.refreshAudioDevices()
        case .audioOutputNotReady:
            model.prepareOnboardingAudioOutput(reason: "onboarding_recovery")
        case .voiceManualInput,
             .voiceInputTargetNotReady,
             .voiceInputTargetFocusLost,
             .voiceExternalToolNoCommit:
            resetVoiceTestForRetry()
        case .voiceNoSamples, .voiceAudioDeliveryFailed:
            model.applyAudioSettings(reason: "onboarding_voice_retry")
            resetVoiceTestForRetry()
        case .completeRuntimeRegressed:
            let recoveryStep = OnboardingCompletionRecoveryPolicy.recoveryStep(
                capabilityRecoveryStep: OnboardingFlowPolicy.recoveryStep(
                    remoteAvailability: settings.onboardingRemoteAvailability,
                    controlMethod: settings.onboardingControlMethod,
                    capabilities: capabilities
                ),
                voiceConfigurationReady: completionVoiceConfigurationReady
            )
            guard let recoveryStep else { return }
            settings.setOnboardingStep(recoveryStep)
        }
    }

    private func resetVoiceTestForRetry() {
        voiceTranscriptDeadlineToken = UUID()
        voiceAttemptStartedAtUptime = nil
        voiceTranscriptWaitStartedAtUptime = nil
        activeFocusLossStartedAtUptime = nil
        voiceSessionStarted = false
        voiceSamplesReceived = false
        voiceSessionEnded = false
        lastVoiceTranscriptCandidate = ""
        manualTranscriptInputObserved = false
        transcript = ""
        voiceAttempt = FirstUseVoiceAttemptDiagnostic(
            attemptID: voiceAttempt.attemptID,
            phase: .idle,
            triggerPath: "none",
            triggerReady: false,
            editorMounted: transcriptEditorMounted,
            windowKeyAtStart: false,
            firstResponderAtStart: false,
            firstResponderAtEnd: false,
            focusLost: false,
            firstSampleLatencyMilliseconds: nil,
            sessionDurationMilliseconds: nil,
            transcriptWaitMilliseconds: nil,
            result: .none
        )
        lastRecordedFailure = nil
        requestTranscriptFocus()
    }

    private func requestTranscriptFocus() {
        guard settings.onboardingStep == .voiceTest else { return }
        transcriptFocusRequest &+= 1
    }

    private func updateTranscriptFocus(_ snapshot: OnboardingTranscriptFocusSnapshot) {
        let changed = transcriptEditorMounted != snapshot.editorMounted ||
            transcriptWindowKey != snapshot.windowKey ||
            transcriptFirstResponder != snapshot.firstResponder
        transcriptEditorMounted = snapshot.editorMounted
        transcriptWindowKey = snapshot.windowKey
        transcriptFirstResponder = snapshot.firstResponder
        if voiceAttempt.phase == .recording || voiceAttempt.phase == .awaitingTranscript {
            let now = ProcessInfo.processInfo.systemUptime
            let targetReady = snapshot.editorMounted && snapshot.windowKey && snapshot.firstResponder
            if !targetReady {
                voiceAttempt.focusLost = true
                voiceAttempt.focusEditorUnmounted = voiceAttempt.focusEditorUnmounted || !snapshot.editorMounted
                voiceAttempt.focusWindowNotKey = voiceAttempt.focusWindowNotKey || !snapshot.windowKey
                voiceAttempt.focusFirstResponderChanged =
                    voiceAttempt.focusFirstResponderChanged || !snapshot.firstResponder
                if activeFocusLossStartedAtUptime == nil {
                    activeFocusLossStartedAtUptime = now
                    voiceAttempt.focusLossCount += 1
                    if voiceAttempt.firstFocusLossLatencyMilliseconds == nil,
                       let voiceAttemptStartedAtUptime {
                        voiceAttempt.firstFocusLossLatencyMilliseconds = max(
                            0,
                            Int((now - voiceAttemptStartedAtUptime) * 1_000)
                        )
                    }
                }
            } else if let lossStartedAt = activeFocusLossStartedAtUptime {
                voiceAttempt.totalFocusLossMilliseconds += max(
                    0,
                    Int((now - lossStartedAt) * 1_000)
                )
                activeFocusLossStartedAtUptime = nil
                voiceAttempt.focusRecovered = true
            }
            voiceAttempt.editorMounted = snapshot.editorMounted
        }
        if changed {
            AppLogger.shared.write(
                "ONBOARDING TRANSCRIPT_TARGET attempt=\(voiceAttempt.attemptID) " +
                    "phase=\(voiceAttempt.phase.rawValue) mounted=\(snapshot.editorMounted) " +
                    "window_key=\(snapshot.windowKey) first_responder=\(snapshot.firstResponder) " +
                    "ready=\(snapshot.editorMounted && snapshot.windowKey && snapshot.firstResponder) " +
                    "loss_count=\(voiceAttempt.focusLossCount)"
            )
        }
    }

    private func beginVoiceAttempt(triggerPath: String) {
        voiceTranscriptDeadlineToken = UUID()
        voiceAttemptStartedAtUptime = ProcessInfo.processInfo.systemUptime
        voiceTranscriptWaitStartedAtUptime = nil
        activeFocusLossStartedAtUptime = nil
        voiceSessionStarted = true
        voiceSamplesReceived = false
        voiceSessionEnded = false
        lastVoiceTranscriptCandidate = ""
        manualTranscriptInputObserved = false
        transcript = ""

        let targetReady = transcriptEditorMounted && transcriptWindowKey && transcriptFirstResponder
        voiceAttempt = FirstUseVoiceAttemptDiagnostic(
            attemptID: voiceAttempt.attemptID + 1,
            phase: .recording,
            triggerPath: triggerPath,
            triggerReady: targetReady,
            editorMounted: transcriptEditorMounted,
            windowKeyAtStart: transcriptWindowKey,
            firstResponderAtStart: transcriptFirstResponder,
            firstResponderAtEnd: false,
            focusLost: false,
            firstSampleLatencyMilliseconds: nil,
            sessionDurationMilliseconds: nil,
            transcriptWaitMilliseconds: nil,
            externalToolVoiceKeyUserConfirmed: externalToolVoiceKeyConfirmed,
            externalToolExpectedVoiceKey: externalToolExpectedVoiceKeyDiagnosticValue,
            externalToolMicrophoneUserConfirmed: externalToolMicrophoneConfirmed,
            audioDelivery: model.voiceAudioDeliveryDiagnosticSnapshot(),
            result: .none
        )
        lastRecordedFailure = nil
        if !targetReady {
            requestTranscriptFocus()
        }
        AppLogger.shared.write(
            "ONBOARDING VOICE_ATTEMPT started attempt=\(voiceAttempt.attemptID) " +
                "trigger_path=\(triggerPath) trigger_ready=\(targetReady) " +
                "editor_mounted=\(transcriptEditorMounted) window_key=\(transcriptWindowKey) " +
                "first_responder=\(transcriptFirstResponder) " +
                "external_microphone_observable=false " +
                "external_microphone_user_confirmed=\(externalToolMicrophoneConfirmed) " +
                "audio_generation=\(voiceAttempt.audioDelivery.generation) " +
                "audio_selected=\(voiceAttempt.audioDelivery.outputAtStart.selectedDeviceKind.rawValue) " +
                "audio_actual=\(voiceAttempt.audioDelivery.outputAtStart.actualDeviceKind.rawValue) " +
                "audio_bound=\(voiceAttempt.audioDelivery.outputAtStart.boundToSelectedDevice.map(String.init) ?? "unknown")"
        )
    }

    private func endVoiceAttempt() {
        guard voiceAttempt.phase == .recording else { return }
        voiceSessionEnded = true
        voiceAttempt.phase = .awaitingTranscript
        let attemptID = voiceAttempt.attemptID
        let transcriptCandidate = lastVoiceTranscriptCandidate
        transcriptCommitRequest &+= 1
        scheduleTranscriptRecovery(
            attemptID: attemptID,
            candidate: transcriptCandidate
        )
        let targetReadyAtEnd = transcriptEditorMounted && transcriptWindowKey && transcriptFirstResponder
        voiceAttempt.firstResponderAtEnd = targetReadyAtEnd
        voiceAttempt.focusReadyAtEnd = targetReadyAtEnd
        voiceAttempt.audioDelivery = model.voiceAudioDeliveryDiagnosticSnapshot()
        if let voiceAttemptStartedAtUptime {
            voiceAttempt.sessionDurationMilliseconds = elapsedMilliseconds(
                sinceUptime: voiceAttemptStartedAtUptime
            )
        }
        voiceTranscriptWaitStartedAtUptime = ProcessInfo.processInfo.systemUptime

        let result = FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: manualTranscriptInputObserved,
            samplesReceived: voiceSamplesReceived,
            transcriptionAppeared: transcriptionAppeared,
            triggerReady: voiceAttempt.triggerReady,
            focusReadyAtDeadline: targetReadyAtEnd,
            audioDeliveryResult: voiceAttempt.audioDelivery.result,
            finalObservation: false
        )
        if result == .manualInput || result == .noSamples ||
            result == .audioDeliveryFailed || result == .passed {
            finishVoiceAttempt(result: result)
        } else {
            // 文字可能先于松键出现；音频仍在排空时也要继续观察，排空完成后立即通过。
            scheduleVoiceCompletionEvaluation(attemptID: voiceAttempt.attemptID)
            scheduleVoiceTranscriptDeadline(attemptID: voiceAttempt.attemptID)
        }
    }

    private func scheduleTranscriptRecovery(attemptID: Int, candidate: String) {
        guard !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        for delay in [0.05, 0.2, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard settings.onboardingStep == .voiceTest,
                      voiceAttempt.attemptID == attemptID,
                      voiceSessionEnded,
                      !manualTranscriptInputObserved,
                      transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return
                }
                transcript = candidate
                AppLogger.shared.write(
                    "ONBOARDING TRANSCRIPT restored_after_voice_release=true source=voice_candidate"
                )
            }
        }
    }

    private func scheduleVoiceCompletionEvaluation(attemptID: Int) {
        for delay in [0.05, 0.2, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard settings.onboardingStep == .voiceTest,
                      voiceAttempt.attemptID == attemptID,
                      voiceAttempt.phase == .awaitingTranscript,
                      voiceSessionEnded,
                      !manualTranscriptInputObserved,
                      transcriptionAppeared else {
                    return
                }
                refreshVoiceAttemptObservableState(atDeadline: false)
                if voiceAttempt.audioDelivery.result == .deliveredToSelectedDevice {
                    finishVoiceAttempt(result: .passed)
                }
            }
        }
    }

    private func scheduleVoiceTranscriptDeadline(attemptID: Int) {
        let token = UUID()
        voiceTranscriptDeadlineToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + FirstUseVoiceAttemptPolicy.transcriptDeadlineSeconds) {
            guard settings.onboardingStep == .voiceTest,
                  voiceTranscriptDeadlineToken == token,
                  voiceAttempt.attemptID == attemptID,
                  voiceAttempt.phase == .awaitingTranscript else { return }
            refreshVoiceAttemptObservableState(atDeadline: true)
            let result = FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
                manualInputObserved: manualTranscriptInputObserved,
                samplesReceived: voiceSamplesReceived,
                transcriptionAppeared: transcriptionAppeared,
                triggerReady: voiceAttempt.triggerReady,
                focusReadyAtDeadline: voiceAttempt.focusReadyAtDeadline == true,
                audioDeliveryResult: voiceAttempt.audioDelivery.result,
                finalObservation: true
            )
            finishVoiceAttempt(result: result)
        }
    }

    private func finishVoiceAttempt(result: FirstUseVoiceAttemptResult) {
        guard voiceAttempt.phase == .awaitingTranscript else { return }
        voiceTranscriptDeadlineToken = UUID()
        refreshVoiceAttemptObservableState(atDeadline: false)
        if let voiceTranscriptWaitStartedAtUptime {
            voiceAttempt.transcriptWaitMilliseconds = elapsedMilliseconds(
                sinceUptime: voiceTranscriptWaitStartedAtUptime
            )
        }
        voiceAttempt.result = result
        voiceAttempt.phase = result == .passed ? .passed : .failed
        let failure = result.failureReason
        settings.recordFirstUseEvent(
            result == .passed ? .passed : .blocked,
            step: .voiceTest,
            failureReason: failure,
            voiceAttemptID: voiceAttempt.attemptID,
            voiceResult: result
        )
        lastRecordedFailure = failure
        let delivery = voiceAttempt.audioDelivery
        let totalElapsedMilliseconds = (voiceAttempt.sessionDurationMilliseconds ?? 0) +
            (voiceAttempt.transcriptWaitMilliseconds ?? 0)
        let diagnosticEvent = DiagnosticEvent(
            operationID: "onboarding_voice_\(voiceAttempt.attemptID)",
            component: "onboarding",
            action: "voice_test",
            phase: "completed",
            result: result == .passed ? "passed" : "failed",
            reason: result.rawValue,
            elapsedMS: totalElapsedMilliseconds,
            receivedSamples: delivery.receivedSamples,
            scheduledSamples: delivery.scheduledSamples,
            playedSamples: delivery.playedSamples,
            interruptedSamples: delivery.interruptedSamples,
            pendingSamples: delivery.outputAtObservation.pendingSamples,
            failureCount: delivery.enqueueFailures,
            source: "onboarding",
            audioDeviceKind: AppEnvironmentSnapshot.audioDeviceKind(
                for: settings.selectedAudioDeviceUID
            ),
            voiceTool: settings.onboardingVoiceTool.rawValue
        )
        if let diagnosticEvent {
            AppLogger.shared.record(diagnosticEvent)
        }
        AppLogger.shared.write(
            "ONBOARDING VOICE_ATTEMPT terminal attempt=\(voiceAttempt.attemptID) " +
                "result=\(result.rawValue) observed_failure=\(result.observedFailure) " +
                "probable_cause=\(voiceAttempt.probableCause) " +
                "probable_cause_confirmed=\(voiceAttempt.probableCauseConfirmed) " +
                "boundary=\(result.diagnosticBoundary) " +
                "audio_generation=\(voiceAttempt.audioDelivery.generation) " +
                "audio_route=\(voiceAttempt.audioDelivery.route.rawValue) " +
                "audio_result=\(voiceAttempt.audioDelivery.result.rawValue) " +
                "audio_selected=\(voiceAttempt.audioDelivery.outputAtStart.selectedDeviceKind.rawValue) " +
                "audio_actual_start=\(voiceAttempt.audioDelivery.outputAtStart.actualDeviceKind.rawValue) " +
                "audio_bound_start=\(voiceAttempt.audioDelivery.outputAtStart.boundToSelectedDevice.map(String.init) ?? "unknown") " +
                "audio_actual_observation=\(voiceAttempt.audioDelivery.outputAtObservation.actualDeviceKind.rawValue) " +
                "audio_bound_observation=\(voiceAttempt.audioDelivery.outputAtObservation.boundToSelectedDevice.map(String.init) ?? "unknown") " +
                "audio_received_samples=\(voiceAttempt.audioDelivery.receivedSamples) " +
                "audio_scheduled_samples=\(voiceAttempt.audioDelivery.scheduledSamples) " +
                "audio_played_samples=\(voiceAttempt.audioDelivery.playedSamples) " +
                "audio_interrupted_samples=\(voiceAttempt.audioDelivery.interruptedSamples) " +
                "audio_pending_samples=\(voiceAttempt.audioDelivery.outputAtObservation.pendingSamples) " +
                "audio_enqueue_failures=\(voiceAttempt.audioDelivery.enqueueFailures) " +
                "focus_loss_count=\(voiceAttempt.focusLossCount) " +
                "focus_editor_unmounted=\(voiceAttempt.focusEditorUnmounted) " +
                "focus_window_not_key=\(voiceAttempt.focusWindowNotKey) " +
                "focus_first_responder_changed=\(voiceAttempt.focusFirstResponderChanged) " +
                "focus_recovered=\(voiceAttempt.focusRecovered) " +
                "focus_ready_at_end=\(voiceAttempt.focusReadyAtEnd) " +
                "focus_ready_at_deadline=\(voiceAttempt.focusReadyAtDeadline.map(String.init) ?? "unknown") " +
                "focus_total_loss_ms=\(voiceAttempt.totalFocusLossMilliseconds) " +
                "external_voice_key_observable=false " +
                "external_voice_key_user_confirmed=\(voiceAttempt.externalToolVoiceKeyUserConfirmed) " +
                "external_expected_voice_key=\(voiceAttempt.externalToolExpectedVoiceKey) " +
                "external_microphone_observable=false " +
                "external_microphone_user_confirmed=\(voiceAttempt.externalToolMicrophoneUserConfirmed) " +
                "external_next_checks=trigger_matches_binding,microphone_matches_selected_device " +
                "first_sample_latency_ms=\(voiceAttempt.firstSampleLatencyMilliseconds.map(String.init) ?? "unavailable") " +
                "session_duration_ms=\(voiceAttempt.sessionDurationMilliseconds.map(String.init) ?? "unavailable") " +
                "session_under_1s=\((voiceAttempt.sessionDurationMilliseconds ?? 1_000) < 1_000) " +
                "transcript_wait_ms=\(voiceAttempt.transcriptWaitMilliseconds.map(String.init) ?? "unavailable")"
        )
    }

    private func refreshVoiceAttemptObservableState(atDeadline: Bool) {
        voiceAttempt.audioDelivery = model.voiceAudioDeliveryDiagnosticSnapshot()
        let targetReady = transcriptEditorMounted && transcriptWindowKey && transcriptFirstResponder
        if atDeadline {
            voiceAttempt.focusReadyAtDeadline = targetReady
        }
        if let lossStartedAt = activeFocusLossStartedAtUptime {
            let now = ProcessInfo.processInfo.systemUptime
            voiceAttempt.totalFocusLossMilliseconds += max(
                0,
                Int((now - lossStartedAt) * 1_000)
            )
            activeFocusLossStartedAtUptime = targetReady ? nil : now
            voiceAttempt.focusRecovered = voiceAttempt.focusRecovered || targetReady
        }
    }

    private func resetExternalToolMicrophoneConfirmation(reason: String) {
        guard externalToolMicrophoneConfirmed else { return }
        externalToolMicrophoneConfirmed = false
        AppLogger.shared.write(
            "ONBOARDING EXTERNAL_MICROPHONE_CONFIRMATION reset reason=\(reason)"
        )
    }

    private func resetExternalToolVoiceKeyConfirmation(reason: String) {
        guard externalToolVoiceKeyConfirmed else { return }
        externalToolVoiceKeyConfirmed = false
        AppLogger.shared.write(
            "ONBOARDING EXTERNAL_VOICE_KEY_CONFIRMATION reset reason=\(reason)"
        )
    }

    private func elapsedMilliseconds(sinceUptime uptime: TimeInterval) -> Int {
        max(0, Int((ProcessInfo.processInfo.systemUptime - uptime) * 1_000))
    }

    private func copyDiagnosticSummary() {
        guard interactionProbe == nil else { return }
        var diagnosticVoiceAttempt = voiceAttempt
        diagnosticVoiceAttempt.audioDelivery = model.voiceAudioDeliveryDiagnosticSnapshot()
        let snapshot = FirstUseDiagnosticSnapshot(
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            systemMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            architecture: FirstUseDiagnosticSnapshot.architecture,
            voiceTool: settings.onboardingVoiceTool,
            voiceKeyMode: settings.voiceKeyMode,
            voiceFnTapModeEnabled: settings.voiceFnTapModeEnabled,
            context: diagnosticContext,
            voiceAttempt: diagnosticVoiceAttempt,
            bluetoothStatus: model.connectionStatus.key,
            buttonStatus: model.hidStatus.key,
            audioStatus: model.audioStatus.key,
            events: settings.firstUseEvents,
            appLanguage: localization.locale.identifier,
            controlSource: settings.onboardingControlSource,
            voiceBinding: settings.stagedVoiceToolBinding ?? settings.verifiedVoiceToolBinding
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(snapshot.redactedText, forType: .string)
        AppLogger.shared.write(
            "ONBOARDING DIAGNOSTICS copied step=\(settings.onboardingStep.rawValue) " +
                "failure=\(failureReason?.rawValue ?? "none") "
        )
        AppLogger.shared.writeDiagnosticSummary(
            snapshot.redactedText,
            event: "ONBOARDING DIAGNOSTICS"
        )
    }

    private func recoverRemoteConnectionIfNeeded() {
        guard OnboardingFlowPolicy.shouldRequestRemoteReconnect(
            remoteConnected: model.isConnected,
            remoteButtonObserved: !observedRemoteButtons.isEmpty,
            recoveryRequested: requestedRemoteConnectionRecovery
        ) else { return }
        requestedRemoteConnectionRecovery = true
        model.reconnect()
    }

    private func recordRemoteVoiceButtonPress() {
        remoteInputDiagnostic.recordVoiceButtonPress()
        AppLogger.shared.write(
            "ONBOARDING REMOTE_INPUT observed=voice " +
                "source=\(model.activeVoiceSource?.rawValue ?? "unknown") " +
                "voice_count=\(remoteInputDiagnostic.voiceButtonPressCount) " +
                "control_count=\(remoteInputDiagnostic.controlButtonObservationCount) " +
                "last_input=\(remoteInputDiagnostic.lastInputKind.rawValue)"
        )
    }

    private func recordRemoteControlButtons(_ buttons: Set<RemoteButton>) {
        let newlyObserved = buttons.subtracting(observedRemoteButtons)
        guard !newlyObserved.isEmpty else { return }
        observedRemoteButtons.formUnion(newlyObserved)
        for _ in newlyObserved {
            remoteInputDiagnostic.recordControlButtonObservation()
        }
        AppLogger.shared.write(
            "ONBOARDING REMOTE_INPUT observed=control source=physical_remote " +
                "new_count=\(newlyObserved.count) " +
                "voice_count=\(remoteInputDiagnostic.voiceButtonPressCount) " +
                "control_count=\(remoteInputDiagnostic.controlButtonObservationCount) " +
                "last_input=\(remoteInputDiagnostic.lastInputKind.rawValue)"
        )
    }

    private func handleXiaomiRemoteButton(_ button: RemoteButton) {
        guard let selectedModel = settings.onboardingXiaomiRemoteModel else { return }
        let profileID = model.lastRemoteButtonPressProfileID
        let profileModel = profileID.flatMap { profileID in
            settings.remoteDeviceProfiles.first { $0.id == profileID }?.model
        }
        let disposition = OnboardingXiaomiEventPolicy.disposition(
            profileModel: profileModel,
            selectedModel: selectedModel,
            controlSource: settings.onboardingControlSource
        )
        switch disposition {
        case .accept:
            if profileID != model.profileID(forXiaomiModel: selectedModel) {
                AppLogger.shared.write(
                    "ONBOARDING REMOTE_INPUT accepted=same_model_secondary_profile"
                )
            }
            recordConfirmedXiaomiRemoteButton(button)
        case .pendingIdentity:
            if pendingRemoteButtonProfileID != profileID {
                pendingRemoteButtons.removeAll()
            }
            pendingRemoteButtonProfileID = profileID
            pendingRemoteButtons.insert(button)
            AppLogger.shared.write(
                "ONBOARDING REMOTE_INPUT observed=pending_identity " +
                    "control_count=\(pendingRemoteButtons.count)"
            )
            model.recoverOnboardingXiaomiModelIdentity(for: profileID)
        case .rejectOtherModel:
            AppLogger.shared.write(
                "ONBOARDING REMOTE_INPUT ignored=profile_mismatch"
            )
        }
    }

    private func recordConfirmedXiaomiRemoteButton(_ button: RemoteButton) {
        switch settings.onboardingStep {
        case .remote:
            recordRemoteControlButtons(Set([button]))
            recoverRemoteConnectionIfNeeded()
        case .controls:
            testedControlButtons.insert(button)
        default:
            break
        }
    }

    private func reconcilePendingRemoteButtons() {
        guard !pendingRemoteButtons.isEmpty,
              let selectedModel = settings.onboardingXiaomiRemoteModel,
              let profileID = pendingRemoteButtonProfileID
        else { return }
        let profileModel = settings.remoteDeviceProfiles.first { $0.id == profileID }?.model
        let disposition = OnboardingXiaomiEventPolicy.disposition(
            profileModel: profileModel,
            selectedModel: selectedModel,
            controlSource: settings.onboardingControlSource
        )
        switch disposition {
        case .accept:
            let confirmed = pendingRemoteButtons
            pendingRemoteButtons.removeAll()
            pendingRemoteButtonProfileID = nil
            recordedPendingButtonsIntoGate(confirmed)
        case .rejectOtherModel:
            pendingRemoteButtons.removeAll()
            pendingRemoteButtonProfileID = nil
            AppLogger.shared.write(
                "ONBOARDING REMOTE_INPUT pending=discarded reason=profile_mismatch"
            )
        case .pendingIdentity:
            model.recoverOnboardingXiaomiModelIdentity(for: pendingRemoteButtonProfileID)
        }
    }

    private func recordedPendingButtonsIntoGate(_ buttons: Set<RemoteButton>) {
        switch settings.onboardingStep {
        case .remote:
            recordRemoteControlButtons(buttons)
            recoverRemoteConnectionIfNeeded()
        case .controls:
            testedControlButtons.formUnion(buttons)
        default:
            break
        }
    }

    private func prepareSelectedControlConnection() {
        switch settings.onboardingControlSource {
        case .xiaomiRemote:
            prepareSelectedXiaomiRemoteConnection()
        case .unselected:
            break
        }
    }

    private func prepareSelectedXiaomiRemoteConnection() {
        guard let selectedModel = settings.onboardingXiaomiRemoteModel else {
            model.findRemoteDevices()
            model.applyHIDSettings()
            return
        }
        if let profileID = model.profileID(forXiaomiModel: selectedModel) {
            if settings.selectedRemoteProfileID != profileID {
                model.selectRemoteProfile(profileID)
            }
            if !model.isRemoteConnected(profileID) {
                model.connectRemoteProfile(profileID)
            }
            AppLogger.shared.write(
                "ONBOARDING XIAOMI_CONNECT model=\(selectedModel.rawValue) " +
                    "result=profile_found"
            )
        } else {
            AppLogger.shared.write(
                "ONBOARDING XIAOMI_CONNECT model=\(selectedModel.rawValue) " +
                    "result=discovery_started"
            )
            model.recoverOnboardingXiaomiModelIdentity(for: settings.selectedRemoteProfileID)
        }
        model.findRemoteDevices()
        model.applyHIDSettings()
    }

    private func routeConnectedPhysicalRemoteIfNeeded() {
        guard settings.onboardingStep == .remoteAvailability,
              settings.onboardingRemoteAvailability != .noRemote,
              settings.onboardingControlSource == .unselected,
              model.isOnboardingControlSourceConnected(.xiaomiRemote),
              let connectedModel = preferredConnectedXiaomiModel else { return }
        // Keep the control-device page visible so the user can see and confirm the
        // selected hardware; an existing connection only preselects the card.
        selectXiaomiRemote(connectedModel)
        AppLogger.shared.write(
            "ONBOARDING CONTROL_SOURCE preselected=xiaomi_remote " +
                "model=\(connectedModel.rawValue) reason=connected_physical_remote"
        )
    }

    private var preferredConnectedXiaomiModel: OnboardingXiaomiRemoteModel? {
        let connected = model.connectedOnboardingXiaomiModels
        if let selectedModel = settings.selectedRemoteProfile?.model {
            switch selectedModel {
            case .rc001:
                if connected.contains(.rc001) { return .rc001 }
            case .rc003:
                if connected.contains(.rc003) { return .rc003 }
            default:
                break
            }
        }
        return OnboardingXiaomiRemoteModel.allCases.first { connected.contains($0) }
    }

    private func selectedControlAcceptsVoice(_ source: UsageEventSource?) -> Bool {
        switch settings.onboardingControlSource {
        case .xiaomiRemote:
            guard source == .bluetoothRemote,
                  model.activePhysicalVoiceControlSource == .xiaomiRemote
            else { return false }
            let activeProfileID = model.activePhysicalVoiceProfileID
            let activeProfileModel = activeProfileID.flatMap { profileID in
                settings.remoteDeviceProfiles.first { $0.id == profileID }?.model
            }
            return OnboardingXiaomiEventPolicy.acceptsVoiceSessionProfile(
                activeProfileModel: activeProfileModel,
                selectedModel: settings.onboardingXiaomiRemoteModel,
                activeProfileID: activeProfileID
            )
        case .unselected:
            return false
        }
    }

    private var selectedPhysicalRemoteProfileMatchesSource: Bool {
        guard let profileModel = settings.selectedRemoteProfile?.model else { return false }
        switch settings.onboardingControlSource {
        case .xiaomiRemote:
            guard let selectedModel = settings.onboardingXiaomiRemoteModel else {
                return true
            }
            return profileModel == selectedModel.model
        case .unselected:
            return false
        }
    }

    private func continueFlow() {
        guard canContinue else { return }
        if settings.onboardingStep == .voiceTool {
            stageCurrentDocumentedPairingPlanIfPossible()
        }
        if settings.onboardingStep == .voiceTest {
            settings.verifyOnboardingVoiceBinding()
        }
        if settings.onboardingStep != .voiceTest {
            settings.recordFirstUseEvent(.passed, step: settings.onboardingStep)
        }
        if settings.onboardingStep == .remoteAvailability {
            settings.setOnboardingStep(.permissions)
            return
        }
        if settings.onboardingStep == .permissions {
            if settings.onboardingControlMethod == .physicalRemote {
                settings.customMappingEnabled = true
            }
        }
        if settings.onboardingStep == .complete {
            model.completeOnboarding()
            return
        }
        if let next = path.next(after: settings.onboardingStep) {
            settings.setOnboardingStep(next)
        }
    }

    private var previousStep: OnboardingStep? {
        return path.previous(before: settings.onboardingStep)
    }

    private func goBack(to previous: OnboardingStep) {
        AppLogger.shared.write(
            "ONBOARDING NAVIGATION from=\(settings.onboardingStep.rawValue) " +
                "to=\(previous.rawValue) reason=user_back"
        )
        if settings.stagedVoiceToolBinding != nil {
            settings.discardOnboardingVoiceTrial()
            model.applyHIDSettings()
        }
        settings.setOnboardingStep(previous)
    }

    private func closeOnboardingRerun() {
        guard settings.canCancelOnboardingRerun else { return }
        AppLogger.shared.write(
            "ONBOARDING NAVIGATION from=\(settings.onboardingStep.rawValue) " +
                "to=main_surface reason=user_close"
        )
        let audioDeviceBeforeClose = settings.selectedAudioDeviceUID
        if settings.cancelOnboardingRerun() {
            model.updateOutputVolumePercent(settings.outputVolumePercent)
            if settings.selectedAudioDeviceUID != audioDeviceBeforeClose {
                model.endOnboardingAudioPreparation(reason: "onboarding_closed_audio_restore")
                model.applyAudioSettings(reason: "onboarding_closed_audio_restore")
            }
            model.resetAutomaticInputSourceSwitchFeedback()
            model.applyHIDSettings()
        }
    }

    private func requestBluetoothPermission() {
        guard interactionProbe == nil else { return }
        if bluetoothAuthorization == .allowedAlways {
            openBluetoothPrivacySettings()
            return
        }

        model.reconnect()
        if bluetoothAuthorization == .denied || bluetoothAuthorization == .restricted {
            openBluetoothPrivacySettings()
        }
    }

    private func requestInputMonitoringPermission() {
        guard interactionProbe == nil else { return }
        model.requestInputMonitoringPermission(source: .onboarding)
    }

    private func requestAccessibilityPermission() {
        guard interactionProbe == nil else { return }
        model.requestAccessibilityPermission(source: .onboarding)
    }

    private func openBluetoothPrivacySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
        ) else { return }
        openOnboardingURL(url)
    }

    private func openBluetoothSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") else {
            return
        }
        openOnboardingURL(url)
    }

    private func openKeyboardSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
        ) else { return }
        openOnboardingURL(url)
    }

    private func openOnboardingURL(_ url: URL) {
        if let interactionProbe {
            interactionProbe.recordOpenedURL(url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

private extension View {
    func onboardingFocusEffectDisabled() -> some View {
        modifier(OnboardingView.OnboardingFocusEffectDisabledModifier())
    }
}

struct OnboardingTranscriptFocusSnapshot: Equatable {
    let editorMounted: Bool
    let windowKey: Bool
    let firstResponder: Bool
}

final class OnboardingTranscriptTextView: NSTextView {
    var placeholder = "" {
        didSet {
            if placeholder != oldValue { needsDisplay = true }
        }
    }

    // 输入法组字时，编辑器中的文字可能先于 SwiftUI 绑定更新。
    var showsPlaceholder: Bool { string.isEmpty && !hasMarkedText() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard showsPlaceholder else { return }
        let origin = textContainerOrigin
        let inset = origin.x + (textContainer?.lineFragmentPadding ?? 0)
        let rect = bounds.insetBy(dx: inset, dy: origin.y)
        (placeholder as NSString).draw(in: rect, withAttributes: [
            .font: font ?? NSFont.systemFont(ofSize: 15),
            .foregroundColor: NSColor.placeholderTextColor
        ])
    }
}

struct OnboardingTranscriptEditor: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focusRequest: Int
    let isActive: Bool
    let commitRequest: Int
    let onTextStateChanged: (String) -> Void
    let onFocusStateChanged: (OnboardingTranscriptFocusSnapshot) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = OnboardingTranscriptScrollView()
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false

        let textView = OnboardingTranscriptTextView(frame: .zero)
        textView.placeholder = placeholder
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: 15)
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.minSize = .zero
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.string = text
        scrollView.documentView = textView

        context.coordinator.attach(scrollView: scrollView, textView: textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        (scrollView.documentView as? OnboardingTranscriptTextView)?.placeholder = placeholder
        context.coordinator.update(parent: self)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private var parent: OnboardingTranscriptEditor
        private weak var scrollView: OnboardingTranscriptScrollView?
        private weak var textView: NSTextView?
        private var appliedFocusRequest: Int?
        private var appliedCommitRequest: Int?
        private var lastPublishedSnapshot: OnboardingTranscriptFocusSnapshot?

        init(parent: OnboardingTranscriptEditor) {
            self.parent = parent
            super.init()
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowFocusChanged),
                name: NSWindow.didBecomeKeyNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowFocusChanged),
                name: NSWindow.didResignKeyNotification,
                object: nil
            )
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        fileprivate func attach(scrollView: OnboardingTranscriptScrollView, textView: NSTextView) {
            self.scrollView = scrollView
            self.textView = textView
            scrollView.didMoveToWindowHandler = { [weak self] in
                self?.applyFocusRequestIfPossible()
                self?.publishFocusSnapshot()
            }
            applyFocusRequestIfPossible()
            publishFocusSnapshot()
        }

        func update(parent: OnboardingTranscriptEditor) {
            self.parent = parent
            if appliedCommitRequest != parent.commitRequest {
                appliedCommitRequest = parent.commitRequest
                commitMarkedTextIfNeeded()
            }
            if let textView,
               !textView.hasMarkedText(),
               textView.string != parent.text {
                textView.string = parent.text
            }
            applyFocusRequestIfPossible()
            publishFocusSnapshot()
        }

        func detach() {
            textView?.delegate = nil
            scrollView?.didMoveToWindowHandler = nil
            scrollView = nil
            textView = nil
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            let updatedText = textView.string
            parent.onTextStateChanged(updatedText)
            guard parent.text != updatedText else { return }
            parent.text = updatedText
        }

        func textDidBeginEditing(_ notification: Notification) {
            publishFocusSnapshot()
        }

        func textDidEndEditing(_ notification: Notification) {
            publishFocusSnapshot()
        }

        @objc private func windowFocusChanged(_ notification: Notification) {
            guard let window = notification.object as? NSWindow,
                  window === scrollView?.window else { return }
            applyFocusRequestIfPossible()
            publishFocusSnapshot()
        }

        private func applyFocusRequestIfPossible() {
            guard parent.isActive,
                  appliedFocusRequest != parent.focusRequest,
                  let textView,
                  let window = textView.window else { return }
            if window.makeFirstResponder(textView) {
                appliedFocusRequest = parent.focusRequest
            }
        }

        private func commitMarkedTextIfNeeded() {
            guard let textView, textView.hasMarkedText() else { return }
            textView.unmarkText()
            let committedText = textView.string
            parent.onTextStateChanged(committedText)
            if parent.text != committedText {
                parent.text = committedText
            }
            AppLogger.shared.write(
                "ONBOARDING TRANSCRIPT marked_text_commit=true"
            )
        }

        private func publishFocusSnapshot() {
            let snapshot = OnboardingTranscriptFocusSnapshot(
                editorMounted: textView?.window != nil,
                windowKey: textView?.window?.isKeyWindow == true,
                firstResponder: textView?.window?.firstResponder === textView
            )
            guard snapshot != lastPublishedSnapshot else { return }
            lastPublishedSnapshot = snapshot
            DispatchQueue.main.async { [weak self] in
                self?.parent.onFocusStateChanged(snapshot)
            }
        }
    }
}

private final class OnboardingTranscriptScrollView: NSScrollView {
    var didMoveToWindowHandler: (() -> Void)?

    override func layout() {
        super.layout()
        guard let textView = documentView as? NSTextView else { return }
        var frame = textView.frame
        let targetWidth = contentSize.width
        let targetHeight = max(frame.height, contentSize.height)
        guard frame.width != targetWidth || frame.height != targetHeight else { return }
        frame.size = NSSize(width: targetWidth, height: targetHeight)
        textView.frame = frame
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        didMoveToWindowHandler?()
    }
}

/// 在遥控器图的指定按键上同步呼吸。
/// 坐标是相对图片容器的归一化值，窗口放大或缩小时圆环随图片一起缩放。
private struct OnboardingHoldPulsePair: View {
    let points: [UnitPoint]
    let diameterRatio: CGFloat
    let minimumDiameter: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPressed = false

    var body: some View {
        GeometryReader { proxy in
            let diameter = max(minimumDiameter, proxy.size.width * diameterRatio)
            ZStack {
                ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                    indicator(at: point, diameter: diameter, in: proxy.size)
                }
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    isPressed = true
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func indicator(
        at point: UnitPoint,
        diameter: CGFloat,
        in size: CGSize
    ) -> some View {
        ZStack {
            Circle()
                .fill(Color.accentColor.opacity(isPressed ? 0.45 : 0.16))
            Circle()
                .stroke(
                    Color.accentColor.opacity(isPressed ? 0.95 : 0.5),
                    lineWidth: 2
                )
        }
        .frame(width: diameter, height: diameter)
        .scaleEffect(isPressed ? 1.06 : 0.98)
        .shadow(
            color: Color.accentColor.opacity(isPressed ? 0.55 : 0.18),
            radius: isPressed ? 6 : 2
        )
        .position(x: size.width * point.x, y: size.height * point.y)
    }
}

/// 小米遥控器首次配对时，在 Home 与 Menu 两颗实体键上同时呼吸，
/// 把左栏「同时长按」的文字变成遥控器上可直接对位的动作。
private struct XiaomiHomeMenuHoldAnimation: View {
    // 坐标按图片原始 1024 × 1536 的按键中心归一化。RC001 与 RC003 的按键位置
    // 相差不到 1pt，取共同值即可；圆环直径贴合按键本体，避免盖到相邻按键。
    private static let homeButton = UnitPoint(x: 0.428, y: 0.471)
    private static let menuButton = UnitPoint(x: 0.428, y: 0.557)

    var body: some View {
        OnboardingHoldPulsePair(
            points: [Self.homeButton, Self.menuButton],
            diameterRatio: 0.116,
            minimumDiameter: 32
        )
    }
}
