import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import VoiceTyping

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

/// Spacing and sizes that all pages of the guide share.
private enum OnboardingStyle {
    static let pageSpacing: CGFloat = 14
    static let tileSpacing: CGFloat = 8
    static let tilePadding: CGFloat = 12
    static let tileCornerRadius: CGFloat = 10
    static let stageCornerRadius: CGFloat = 20
    static let paneWidth: ClosedRange<CGFloat> = 520...640
    static let panePadding: CGFloat = 40
    static let titleInset: CGFloat = 56
    static let inputSourceListMaxVisibleRows = 6
}

private extension View {
    /// The background of a choice or a small box inside a card.
    func onboardingTile(isSelected: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: OnboardingStyle.tileCornerRadius)
        return background(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.045), in: shape)
            .overlay { if isSelected { shape.strokeBorder(Color.accentColor, lineWidth: 1.5) } }
    }
}

private struct OnboardingIconBadge: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(Color.accentColor)
            .frame(width: 32, height: 32)
            .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}

/// How far one check has come. Every state has its own shape, so color is never the only sign.
private enum OnboardingCheckState {
    case waiting, working, done, problem
}

private struct OnboardingCheckIcon: View {
    let state: OnboardingCheckState

    var body: some View {
        Group {
            switch state {
            case .waiting: Image(systemName: "circle").foregroundStyle(.secondary)
            case .working: ProgressView().controlSize(.small)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
            case .problem: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.orange)
            }
        }
        .font(.system(size: 17))
        .frame(width: 24, height: 20)
        .accessibilityHidden(true)
    }
}

/// Decides whether something that is missing is a problem now, or only the task of the page.
enum OnboardingProblemPolicy {
    static func isProblem(
        _ failure: FirstUseFailureReason,
        remoteIsBusy: Bool,
        hasSupportedAudioDevice: Bool
    ) -> Bool {
        switch failure {
        case .bluetoothPermissionDenied, .inputMonitoringPermissionDenied, .accessibilityPermissionDenied,
             .remoteNotFound, .controlsNotConfirmed:
            // The page itself asks for these and shows how far they are.
            return false
        case .remoteButtonNotReady:
            return remoteIsBusy
        case .audioNoOutputDevice:
            return !hasSupportedAudioDevice
        case .audioSelectedDeviceMissing, .audioOutputNotReady,
             .voiceNoSamples, .voiceManualInput, .voiceInputTargetNotReady, .voiceInputTargetFocusLost,
             .voiceAudioDeliveryFailed, .voiceExternalToolNoCommit, .voiceNoLanguage, .voiceTypingFailed,
             .voiceNoText, .completeRuntimeRegressed:
            return true
        }
    }
}

/// Fixed states for pictures and tests of pages that otherwise need a real remote.
struct OnboardingPreviewState {
    var pressedButtons = Set<RemoteButton>()
    var voiceResult = FirstUseVoiceAttemptResult.none
    /// Opens the sections that are closed at first.
    var opensMoreOptions = false
}

/// The remote of the setup guide. It points at the keys to use and lights up those that are held down.
private struct OnboardingRemotePicture: View {
    let remote: RemoteModelAsset
    let pose: RemoteModelPose
    var pointedKey: RemoteModelKey?
    var heldKeys: Set<RemoteModelKey>
    /// Keys to hold together. They light up slowly again and again, or stay lit with Reduce Motion.
    var keysToHold: Set<RemoteModelKey>

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isLit = true

    /// A still picture would have to be drawn again for every change.
    private var pulses: Bool { !keysToHold.isEmpty && !reduceMotion && !RemoteModelStill.isPreferred }

    var body: some View {
        RemoteModelView(
            remote: remote, pose: pose, selected: pointedKey,
            pressed: heldKeys.union(isLit || !pulses ? keysToHold : [])
        )
        .task(id: pulses) {
            isLit = true
            guard pulses else { return }
            while true {
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                guard !Task.isCancelled else { return }
                isLit.toggle()
            }
        }
    }
}

/// This Mac with its microphone, for setup without a remote.
private struct OnboardingMacPicture: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(white: 0.10))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color(red: 0.16, green: 0.45, blue: 0.47), Color(red: 0.05, green: 0.20, blue: 0.24)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                        .overlay { screen }
                        .padding(9)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(metal, lineWidth: 1.5)
                }
                .frame(width: 292, height: 188)
            UnevenBase()
                .fill(metal)
                .overlay(alignment: .top) {
                    Capsule().fill(Color.black.opacity(0.22)).frame(width: 58, height: 5).offset(y: -1)
                }
                .frame(width: 356, height: 14)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.22), radius: 22, y: 16)
        .accessibilityHidden(true)
    }

    private var screen: some View {
        HStack(spacing: 7) {
            ForEach(Array([18, 34, 24].enumerated()), id: \.offset) { bar($0.element) }
            Image(systemName: "mic.fill")
                .font(.system(size: 46, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
            ForEach(Array([24, 34, 18].enumerated()), id: \.offset) { bar($0.element) }
        }
    }

    private func bar(_ height: CGFloat) -> some View {
        Capsule().fill(.white.opacity(0.55)).frame(width: 5, height: height)
    }

    private var metal: LinearGradient {
        LinearGradient(colors: [Color(white: 0.82), Color(white: 0.52)], startPoint: .top, endPoint: .bottom)
    }

    /// The lower half of the Mac from the front: flat on top, rounded below.
    private struct UnevenBase: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: rect.origin)
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX - 34, y: rect.maxY), control: CGPoint(x: rect.maxX - 6, y: rect.maxY)
            )
            path.addLine(to: CGPoint(x: rect.minX + 34, y: rect.maxY))
            path.addQuadCurve(to: rect.origin, control: CGPoint(x: rect.minX + 6, y: rect.maxY))
            return path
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
    private let previewState: OnboardingPreviewState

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
    /// The same buttons in the order in which they were pressed.
    @State private var testedControlOrder: [RemoteButton] = []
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
    @State private var automaticInputSourceNeededAttention = false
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
    @State private var permissionsAreKnown = false
    /// Languages of ClickMic's own voice typing. The library is not observed, because it also
    /// reports every step of a download.
    @State private var installedLanguages = Set<SpeechLanguage>()
    @State private var isDownloadingLanguage = false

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
        initialInputSourceListExpanded: Bool = false,
        previewState: OnboardingPreviewState = OnboardingPreviewState()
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
        self.previewState = previewState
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
                        .frame(width: min(
                            OnboardingStyle.paneWidth.upperBound,
                            max(OnboardingStyle.paneWidth.lowerBound, proxy.size.width * 0.53)
                        ))
                    rightPane
                }
            }
        }
    }

    private var onboardingStyledLayout: some View {
        onboardingFrame
            .padding(.top, LiquidGlass.pageTop)
            .ignoresSafeArea(.container, edges: .top)
            .background(Color(nsColor: .controlBackgroundColor).ignoresSafeArea())
            .textLanguage(localization.locale)
            .frame(minWidth: LiquidGlass.minimumContentSize.width, minHeight: LiquidGlass.minimumContentSize.height)
            // 引导图缩略图不高，竖版截图只剩几十 pt 宽。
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
                    refreshInputSourceState()
                }
                if settings.onboardingStep == .audio {
                    refreshSystemFunctionKeyUsage()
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
                refreshInputSourceState()
            case .voiceTest:
                refreshInputSourceState()
                requestTranscriptFocus()
            case .remoteAvailability:
                routeConnectedPhysicalRemoteIfNeeded()
            case .remote:
                prepareSelectedControlConnection()
            case .audio:
                refreshSystemFunctionKeyUsage()
                model.refreshAudioDevices()
                if audioOutputSelected {
                    model.prepareOnboardingAudioOutput(reason: "onboarding_audio_became_active")
                }
            case .complete:
                refreshSystemFunctionKeyUsage()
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
        .onChange(of: testedControlButtons) { buttons in
            testedControlOrder.removeAll { !buttons.contains($0) }
            testedControlOrder += RemoteButton.xiaomiCases.filter {
                buttons.contains($0) && !testedControlOrder.contains($0)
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
        .onReceive(languageStates) { states in
            let installed = Set(states.filter { if case .installed = $0.value { true } else { false } }.keys)
            let isDownloading = states.values.contains { if case .installing = $0 { true } else { false } }
            if installedLanguages != installed { installedLanguages = installed }
            if isDownloadingLanguage != isDownloading { isDownloadingLanguage = isDownloading }
        }
        .onReceive(model.builtInVoiceTyping.$problem) { problem in
            guard settings.onboardingStep == .voiceTest, voiceAttempt.phase == .awaitingTranscript,
                  let result = builtInFailure(problem) else { return }
            finishVoiceAttempt(result: result)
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
            if voiceAttempt.audioDelivery.result.isDelivered {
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
            HStack(alignment: .top, spacing: 18) {
                ForEach(OnboardingPhase.allCases, id: \.rawValue) { phase in
                    VStack(spacing: 8) {
                        Text(localization.text(phase.localizationKey))
                            .font(.system(size: 13, weight: phase == currentPhase ? .semibold : .regular))
                            .foregroundStyle(phase == currentPhase ? Color.primary : Color.secondary)
                        HStack(spacing: 4) {
                            ForEach(steps(in: phase), id: \.rawValue) { step in
                                Capsule()
                                    .fill(Color.primary.opacity(isReached(step) ? 0.75 : 0.13))
                                    .frame(width: 38, height: 4)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: progressDescription))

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
                .help(localization.text("common.action.close"))
                .accessibilityLabel(Text(verbatim: localization.text("common.action.close")))
                .accessibilityIdentifier("onboarding.close")
                .padding(.top, 14)
                .padding(.trailing, 18)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 60, alignment: .top)
    }

    private func steps(in phase: OnboardingPhase) -> [OnboardingStep] {
        path.steps.filter { OnboardingPhase.phase(for: $0) == phase }
    }

    private func isReached(_ step: OnboardingStep) -> Bool {
        path.progress(at: step) <= path.progress(at: settings.onboardingStep)
    }

    private var progressDescription: String {
        LocalizedMessage("onboarding.progress", arguments: [
            String(path.steps.filter(isReached).count),
            String(path.steps.count),
            localization.text(currentPhase.localizationKey),
        ]).text(using: localization)
    }

    private var leftPane: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        // Titles stay at one height. Only a page that needs the room starts higher.
                        Spacer(minLength: 0)
                            .frame(maxHeight: isCoverPage ? .infinity : OnboardingStyle.titleInset)
                        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
                            stepContent
                            if let failureReason, shouldShowStandaloneRecoveryCard(failureReason) {
                                recoveryCard(for: failureReason)
                            }
                            stepHelp
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        Spacer(minLength: 0)
                            .frame(maxHeight: .infinity)
                    }
                    .padding(.horizontal, OnboardingStyle.panePadding)
                    .padding(.top, 20)
                    .padding(.bottom, 8)
                    .frame(minHeight: proxy.size.height)
                }
                .scrollIndicators(.hidden)
            }

            HStack(alignment: .center, spacing: 14) {
                if let previous = previousStep {
                    onboardingActionButton(id: "back") {
                        goBack(to: previous)
                    } label: {
                        Text(verbatim: localization.text("onboarding.action.back"))
                            .frame(minWidth: 56)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .accessibilityIdentifier("onboarding.back")
                }

                Text(verbatim: continueHint ?? "")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)

                onboardingActionButton(id: "continue", action: continueFlow) {
                    Text(localization.text(primaryActionKey))
                        .fontWeight(.semibold)
                        .frame(minWidth: 110)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canContinue)
                .accessibilityIdentifier("onboarding.continue")
            }
            .padding(.horizontal, OnboardingStyle.panePadding)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
    }

    /// The first and the last page have no task, so they stand in the middle.
    private var isCoverPage: Bool {
        settings.onboardingStep == .welcome || settings.onboardingStep == .complete
    }

    /// Says what is missing when that is easy to overlook on the page.
    private var continueHint: String? {
        guard !canContinue else { return nil }
        switch settings.onboardingStep {
        case .voiceTool:
            return voiceToolContinueHint
        case .audio where onboardingAudioReady:
            return localization.text("onboarding.voice_tool.guide.continue_hint")
        case .voiceTest where verifiedTranscriptionAppeared && !voiceTestChecklistCompleted:
            return localization.text("onboarding.voice_test.configuration.detail")
        default:
            return nil
        }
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

    /// Explanations and repairs that are only needed when a page does not go as it should.
    @ViewBuilder
    private var stepHelp: some View {
        if let help = stepHelpDetail {
            moreOptions("onboarding.help.title") {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: help)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        if let failure = failureInHelp {
                            recoveryButton(for: failure)
                                .buttonStyle(.bordered)
                        }
                        // The card of a problem has the same button.
                        if failureReason.map(isProblem) != true {
                            copyDiagnosticsButton
                        }
                    }
                }
            }
        }
    }

    private var stepHelpDetail: String? {
        switch settings.onboardingStep {
        case .permissions:
            return localization.text("onboarding.permissions.help")
        case .remote:
            return localization.text("onboarding.recovery.remote.button_not_ready.detail")
        case .audio:
            return localization.text("onboarding.audio.help")
        case .controls:
            return localization.text("onboarding.recovery.controls.not_confirmed.detail")
        case .welcome, .remoteAvailability, .voiceTool, .voiceTest, .complete:
            return nil
        }
    }

    /// A repair that helps only if the user has already tried what the page asks for.
    private var failureInHelp: FirstUseFailureReason? {
        guard let failureReason, !isProblem(failureReason) else { return nil }
        switch failureReason {
        case .remoteButtonNotReady, .controlsNotConfirmed, .audioNoOutputDevice:
            return failureReason
        default:
            return nil
        }
    }

    private func moreOptions<Content: View>(
        _ titleKey: String,
        summary: String? = nil,
        isOpen: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        MoreOptions(
            localization.text(titleKey),
            summary: summary,
            isOpen: isOpen || previewState.opensMoreOptions,
            content: content
        )
        .padding(.horizontal, 16)
        .padding(.top, 2)
    }

    private var welcomeContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.welcome.title",
                detail: localization.text("onboarding.welcome.detail")
            )

            ContentCard {
                VStack(alignment: .leading, spacing: 14) {
                    featureLine("waveform", "onboarding.welcome.feature.voice")
                    featureLine("rectangle.and.hand.point.up.left", "onboarding.welcome.feature.controls")
                    featureLine("laptopcomputer", "onboarding.welcome.feature.no_remote")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func onboardingPageHeader(_ titleKey: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(localization.text(titleKey))
                .font(.system(size: 24, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(verbatim: detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 4)
    }

    private var voiceToolContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.voice_tool.title",
                detail: localization.text("onboarding.voice_tool.detail")
            )

            ContentCard {
                VStack(alignment: .leading, spacing: OnboardingStyle.tileSpacing) {
                    ForEach(visibleVoiceTools) { tool in
                        voiceToolCard(for: tool)
                    }
                    if allRecognizedVoiceToolsUnavailable {
                        Text(verbatim: localization.text("onboarding.voice_tool.none_detected"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
            }

            if asksForAccessibilityWithTool {
                ContentCard { accessibilityPermissionRow }
            }
            if settings.onboardingVoiceTool == .other {
                automaticInputSourceSection
            }
        }
    }

    /// Without a remote only ClickMic's own voice typing needs this permission. Someone who picks it
    /// in place of another app has passed the page for permissions already.
    private var asksForAccessibilityWithTool: Bool {
        settings.onboardingVoiceTool == .builtIn && permissionsAreKnown && !accessibilityGranted
    }

    /// The languages belong to ClickMic as the numbered steps belong to another app.
    private func languageGuide(_ library: SpeechLanguageLibrary) -> some View {
        ContentCard {
            VStack(alignment: .leading, spacing: 12) {
                // One of the recognizers has a single download for all languages.
                let isOneDownload = library.engine.features.recognizesEveryLanguage
                CardHeading(
                    title: localization.text(isOneDownload ? "voice_typing.languages.title" : "onboarding.voice_tool.languages.title"),
                    detail: localization.text(
                        isOneDownload ? "voice_typing.languages.detail_every"
                            : library.engine.features.allowsSeveralLanguages ? "onboarding.voice_tool.languages.detail"
                            : "voice_typing.languages.detail_one"
                    )
                )
                VoiceTypingLanguageList(library: library, settings: settings)
                if !hasLanguage {
                    Divider()
                    HStack(spacing: 12) {
                        Text(verbatim: localization.text("onboarding.voice_tool.languages.skip.detail"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        onboardingActionButton(id: "voice-tool.languages.skip", action: continueWithoutLanguage) {
                            Text(verbatim: localization.text("onboarding.voice_tool.languages.skip"))
                        }
                        .buttonStyle(.bordered)
                        .disabled(!accessibilityGranted)
                    }
                }
            }
        }
    }

    /// Stays open once it needed attention, so that fixing it does not close it under the pointer.
    private var automaticInputSourceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            moreOptions(
                "voice_input.auto_switch.title",
                summary: automaticInputSourceSummary,
                isOpen: automaticInputSourceNeededAttention
            ) {
                automaticInputSourceCard
            }
            .id(automaticInputSourceNeededAttention)

            if let warning = automaticInputSourceWarningText {
                checkRow(title: warning, state: .problem)
                    .padding(.horizontal, 12)
            }
        }
        .onChange(of: automaticInputSourceConfigurationValid) { valid in
            if !valid { automaticInputSourceNeededAttention = true }
        }
    }

    private var automaticInputSourceSummary: String {
        settings.automaticInputSourceSwitchEnabled
            ? automaticInputSourceTargetDisplayText
            : localization.text("audio.backup_microphone.status.off")
    }

    private var remoteAvailabilityContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.control_source.title",
                detail: localization.text("onboarding.control_source.detail")
            )

            ContentCard {
                VStack(spacing: OnboardingStyle.tileSpacing) {
                    ForEach(OnboardingXiaomiRemoteModel.allCases) { remoteModel in
                        physicalRemoteCard(remoteModel)
                    }
                    noRemoteCard
                }
            }
        }
    }

    private func physicalRemoteCard(_ remoteModel: OnboardingXiaomiRemoteModel) -> some View {
        let isSelected = settings.onboardingControlSource == .xiaomiRemote &&
            settings.onboardingXiaomiRemoteModel == remoteModel
        return choiceButton(
            id: "control-source.xiaomi_remote.\(remoteModel.rawValue)",
            title: localization.text(remoteModel.titleKey),
            detail: localization.text(remoteModel.detailKey),
            isSelected: isSelected,
            action: { selectXiaomiRemote(remoteModel) }
        ) {
            physicalCardThumbnail(remoteModel)
        }
        .onboardingTile(isSelected: isSelected)
    }

    private var noRemoteCard: some View {
        choiceButton(
            id: "control-source.no_remote",
            title: localization.text("onboarding.control_source.no_remote.title"),
            detail: localization.text("onboarding.control_source.no_remote.detail"),
            isSelected: usesNoRemote,
            action: selectNoRemote
        ) {
            OnboardingIconBadge(systemName: "laptopcomputer")
                .frame(width: 40, height: 56)
        }
        .onboardingTile(isSelected: usesNoRemote)
    }

    /// One answer to the question of the page.
    private func choiceButton<Leading: View>(
        id: String,
        title: String,
        detail: String? = nil,
        note: String? = nil,
        badge: String? = nil,
        isSelected: Bool,
        action: @escaping () -> Void,
        @ViewBuilder leading: () -> Leading
    ) -> some View {
        let leading = leading()
        return onboardingActionButton(id: id, action: action) {
            HStack(alignment: .center, spacing: 12) {
                leading
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(verbatim: title)
                            .font(.system(size: 13, weight: .medium))
                        if let badge {
                            Text(verbatim: badge)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                    }
                    if let detail {
                        Text(verbatim: detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    if let note {
                        Text(verbatim: note)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.orange)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            .padding(OnboardingStyle.tilePadding)
            .contentShape(RoundedRectangle(cornerRadius: OnboardingStyle.tileCornerRadius))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func physicalCardThumbnail(_ remoteModel: OnboardingXiaomiRemoteModel) -> some View {
        if let image = remoteThumbnail(remoteModel.model) {
            Image(nsImage: image).accessibilityHidden(true)
        } else {
            OnboardingIconBadge(systemName: "appletvremote.gen4.fill")
                .frame(width: 40, height: 66)
        }
    }

    private func voiceToolCard(for tool: OnboardingVoiceTool) -> some View {
        let isSelected = settings.onboardingVoiceTool == tool

        return VStack(alignment: .leading, spacing: 0) {
            choiceButton(
                id: "voice-tool.\(tool.rawValue)",
                title: localization.text(tool.titleKey),
                detail: localization.text(tool.detailKey),
                note: voiceToolAvailability[tool] == .notInstalled
                    ? localization.text("onboarding.voice_tool.status.not_installed")
                    : nil,
                badge: tool == .builtIn ? localization.text("onboarding.voice_tool.recommended") : nil,
                isSelected: isSelected,
                action: { selectVoiceTool(tool) }
            ) {
                OnboardingIconBadge(systemName: voiceToolIcon(tool))
            }

            if tool == .vokie {
                onboardingLink(id: "voice-tool.vokie.website", destination: AppLinks.vokieWebsite) {
                    Text(verbatim: localization.text("onboarding.voice_tool.vokie.website"))
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.leading, OnboardingStyle.tilePadding + 32 + 12)
                .padding(.top, -8)
                .padding(.bottom, OnboardingStyle.tilePadding)
            }
        }
        .onboardingTile(isSelected: isSelected)
    }

    private var automaticInputSourceCard: some View {
        let blocked = model.isVoiceTriggerShortcutEditingBlocked
        let enabled = settings.automaticInputSourceSwitchEnabled

        return VStack(alignment: .leading, spacing: 10) {
            onboardingToggle(
                id: "voice-tool.auto-switch",
                isOn: Binding(
                    get: { settings.automaticInputSourceSwitchEnabled },
                    set: { _ in toggleOnboardingAutomaticInputSourceSwitch() }
                )
            ) {
                Text(verbatim: localization.text("voice_input.auto_switch.title"))
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .accessibilityHint(automaticInputSourceAccessibilityStatus)

            automaticInputSourceRow("onboarding.voice_tool.input_source.current") {
                Text(verbatim: currentInputSourceDisplayName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }

            if enabled {
                automaticInputSourceRow("voice_input.auto_switch.target_label") {
                    onboardingActionButton(id: "voice-tool.auto-target") {
                        isInputSourceListExpanded.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Text(verbatim: automaticInputSourceTargetDisplayText)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isInputSourceListExpanded ? 180 : 0))
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(automaticInputSourceTargetUnavailable ? Color.orange : Color.primary)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(localization.text("voice_input.auto_switch.target_label"))
                    .accessibilityValue(automaticInputSourceTargetDisplayText)
                    .accessibilityAddTraits(isInputSourceListExpanded ? .isSelected : [])
                }

                if isInputSourceListExpanded {
                    inputSourceDropdownList
                }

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
            }
        }
        .padding(OnboardingStyle.tilePadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onboardingTile()
        .opacity(blocked ? 0.55 : 1)
        .disabled(blocked)
        .onExitCommand {
            isInputSourceListExpanded = false
        }
    }

    private func automaticInputSourceRow<Value: View>(
        _ titleKey: String,
        @ViewBuilder value: () -> Value
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(verbatim: localization.text(titleKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            value()
        }
    }

    /// The list opens inside the page, so it is never cut off at the edge of the scrolling area.
    private var inputSourceDropdownList: some View {
        let rowHeight: CGFloat = 28
        let maxRows = OnboardingStyle.inputSourceListMaxVisibleRows

        return Group {
            if availableInputSources.isEmpty {
                Text(verbatim: localization.text("voice_input.auto_switch.empty"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(height: rowHeight)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let rows = VStack(spacing: 0) {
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
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: rowHeight)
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
                    .frame(height: CGFloat(maxRows) * rowHeight)
                    .scrollIndicators(.visible)
                } else {
                    rows
                }
            }
        }
        .padding(4)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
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

    private var voiceToolContinueHint: String? {
        switch settings.onboardingVoiceTool {
        case .builtIn:
            if asksForAccessibilityWithTool { return nil }
            return localization.text(isDownloadingLanguage && !hasLanguage
                ? "onboarding.voice_tool.languages.downloading_hint"
                : "onboarding.voice_tool.languages.continue_hint")
        case .other:
            return localization.text("onboarding.voice_tool.guide.input_source_hint")
        case .unselected, .typeless, .vokie:
            return nil
        }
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
        let nextIndex = steps.firstIndex { !completedInputMethodGuideSteps.contains($0.id) }

        return ContentCard {
            VStack(alignment: .leading, spacing: OnboardingStyle.tileSpacing) {
                CardHeading(
                    title: localization.text("onboarding.voice_tool.guide.title"),
                    detail: localization.text("onboarding.voice_tool.guide.detail")
                )
                .padding(.bottom, 6)

                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    let isOpen = selectedInputMethodGuideStep == index
                    let isCompleted = completedInputMethodGuideSteps.contains(step.id)
                    VStack(alignment: .leading, spacing: 0) {
                        onboardingActionButton(id: "input-guide.\(index)") {
                            selectedInputMethodGuideStep = isOpen ? nil : index
                            completedInputMethodGuideSteps.insert(step.id)
                        } label: {
                            HStack(alignment: .center, spacing: 10) {
                                if isCompleted {
                                    OnboardingCheckIcon(state: .done)
                                } else {
                                    stepNumber(index + 1, isNext: index == nextIndex)
                                }
                                Text(localization.text(step.titleKey))
                                    .font(.system(size: 13, weight: .medium))
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                                    .accessibilityHidden(true)
                            }
                            .padding(OnboardingStyle.tilePadding)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOpen ? .isSelected : [])
                        .accessibilityValue(
                            isCompleted ? localization.text("onboarding.voice_tool.guide.opened") : ""
                        )

                        if isOpen {
                            inputMethodGuideContent(step.content)
                                .padding(.horizontal, OnboardingStyle.tilePadding)
                                .padding(.bottom, OnboardingStyle.tilePadding)
                        }
                    }
                    .onboardingTile()
                }
            }
        }
    }

    @ViewBuilder
    private func inputMethodGuideContent(_ content: OnboardingInputMethodGuideStep.Content) -> some View {
        switch content {
        case let .screenshot(resourceName):
            onboardingGuideScreenshot(resourceName: resourceName)
        case let .screenshotGroup(items):
            onboardingGuideScreenshotGroup(items)
        case let .instruction(systemImage, detailKey):
            HStack(alignment: .center, spacing: 12) {
                OnboardingIconBadge(systemName: systemImage)
                Text(verbatim: localization.text(detailKey))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .systemFunctionKey:
            VStack(alignment: .leading, spacing: 12) {
                onboardingGuideScreenshot(resourceName: "system-fn", maxHeight: 150)
                systemFunctionKeyStatus
            }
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
                        maxHeight: 150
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
                                .font(.system(size: 10, weight: .bold))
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
                    .onboardingTile()
            }
            // The pictures show Chinese apps, so everyone else gets them explained.
            if localization.locale.identifier != AppLanguage.simplifiedChinese.rawValue {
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

    private var systemFunctionKeyStatus: some View {
        HStack(alignment: .top, spacing: 12) {
            OnboardingCheckIcon(state: systemFunctionKeyAvailable ? .done : .problem)
            VStack(alignment: .leading, spacing: 3) {
                Text(localization.text(
                    systemFunctionKeyAvailable
                        ? "onboarding.voice_tool.system_fn.ready"
                        : "onboarding.voice_tool.system_fn.conflict"
                ))
                .font(.system(size: 13, weight: .medium))
                if !systemFunctionKeyAvailable {
                    Text(verbatim: localization.text("onboarding.voice_tool.system_fn.detail"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    onboardingActionButton(id: "keyboard-settings.open") {
                        openKeyboardSettings()
                    } label: {
                        Text(verbatim: localization.text("onboarding.voice_tool.system_fn.open_settings"))
                    }
                    .buttonStyle(.bordered)
                    .padding(.top, 5)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var permissionsContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                !usesNoRemote ? "onboarding.permissions.title" : requiredPermissions.accessibility
                    ? "onboarding.permissions.no_remote.built_in.title" : "onboarding.permissions.no_remote.title",
                detail: localization.text(usesNoRemote
                    ? "onboarding.permissions.no_remote.detail"
                    : "onboarding.permissions.detail")
            )

            ContentCard {
                VStack(spacing: 6) {
                    if requiredPermissions.bluetooth {
                        permissionRow(
                            id: "permission.bluetooth",
                            icon: "antenna.radiowaves.left.and.right",
                            titleKey: "permission.bluetooth.title",
                            detailKey: "onboarding.permissions.bluetooth.detail",
                            granted: bluetoothAuthorization == .allowedAlways,
                            isNext: failureReason == .bluetoothPermissionDenied,
                            action: requestBluetoothPermission
                        )
                        Divider()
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
                            isNext: failureReason == .inputMonitoringPermissionDenied,
                            action: requestInputMonitoringPermission
                        )
                    }
                    if requiredPermissions.accessibility {
                        Divider()
                        accessibilityPermissionRow
                    }
                }
            }
        }
    }

    private var accessibilityPermissionRow: some View {
        permissionRow(
            id: "permission.accessibility",
            icon: "hand.point.up.left",
            titleKey: "permission.accessibility.title",
            detailKey: accessibilityPurposeKey,
            granted: accessibilityGranted,
            isNext: settings.onboardingStep == .voiceTool || failureReason == .accessibilityPermissionDenied,
            action: requestAccessibilityPermission
        )
    }

    private var accessibilityPurposeKey: String {
        guard guideVoiceTool == .builtIn else { return "onboarding.permissions.accessibility.detail" }
        return usesNoRemote
            ? "onboarding.permissions.accessibility.built_in.no_remote.detail"
            : "onboarding.permissions.accessibility.built_in.detail"
    }

    private var physicalRemoteContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.remote.title",
                detail: localization.text("onboarding.remote.detail")
            )

            if !selectedControlConnected {
                ContentCard {
                    VStack(alignment: .leading, spacing: 12) {
                        CardHeading(title: localization.text(physicalRemotePairingGuide.title))
                        // 序号按步骤数组生成，不写死 1/2/3，避免「加一步就得改视图」。
                        ForEach(Array(physicalRemotePairingGuide.steps.enumerated()), id: \.offset) { index, key in
                            numberedRow(index + 1, localization.text(key))
                        }
                        openBluetoothSettingsButton
                            .padding(.leading, 34)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            ContentCard {
                VStack(alignment: .leading, spacing: 12) {
                    checkRow(
                        title: physicalRemoteConnectionTitle,
                        detail: physicalRemoteConnectionDetail,
                        state: selectedControlConnected ? .done : .working
                    )
                    Divider()
                    checkRow(
                        title: localization.text(
                            remoteInputDiagnostic.shouldShowVoiceButtonCorrection
                                ? "onboarding.remote.voice_button_mistake.title"
                                : observedRemoteButtons.isEmpty
                                    ? "onboarding.remote.button_waiting"
                                    : "onboarding.remote.button_received"
                        ),
                        detail: physicalRemoteButtonStatusDetail,
                        state: remoteInputDiagnostic.shouldShowVoiceButtonCorrection
                            ? .problem
                            : observedRemoteButtons.isEmpty ? .waiting : .done
                    )
                }
            }

            if shouldShowSecureInputWarning {
                secureInputWarningCard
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

    private var physicalRemoteConnectionDetail: String? {
        if selectedControlConnected { return nil }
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

    private var physicalRemoteButtonStatusDetail: String? {
        if remoteInputDiagnostic.shouldShowVoiceButtonCorrection {
            return localization.text("onboarding.remote.voice_button_mistake.detail")
        }
        return observedRemoteButtons.isEmpty
            ? localization.text("onboarding.remote.button_waiting_detail")
            : nil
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
        ContentCard {
            problemContent(
                title: localization.text("onboarding.secure_input.title"),
                detail: localization.text("onboarding.secure_input.detail") + "\n" +
                    localization.text("onboarding.secure_input.help")
            ) {
                onboardingActionButton(id: "secure-input.recheck") {
                    recheckSecureInput()
                } label: {
                    Text(verbatim: localization.text("onboarding.secure_input.recheck"))
                }
                .buttonStyle(.borderedProminent)
            }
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
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.audio.title",
                detail: localization.text("onboarding.audio.detail")
            )

            if !supportedAudioDevices.isEmpty {
                ContentCard {
                    VStack(spacing: OnboardingStyle.tileSpacing) {
                        ForEach(supportedAudioDevices, id: \.uid) { device in
                            audioDeviceRow(device)
                        }
                    }
                }
            }
        }
    }

    private func audioDeviceRow(_ device: AudioDeviceInfo) -> some View {
        let isSelected = settings.selectedAudioDeviceUID == device.uid
        // The same check as the Continue button; a device that is not ready has its own card.
        let isReady = isSelected && onboardingAudioReady
        return choiceButton(
            id: "audio.device.\(device.uid)",
            title: device.name,
            detail: isReady ? model.audioStatus.text(using: localization) : nil,
            isSelected: isSelected,
            action: {
                settings.selectedAudioDeviceUID = device.uid
                model.prepareOnboardingAudioOutput(reason: "onboarding_audio_device_selected")
            }
        ) {
            OnboardingIconBadge(systemName: "waveform")
        }
        .onboardingTile(isSelected: isSelected)
    }

    private var voiceTestContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader("onboarding.voice_test.title", detail: voiceGestureInstruction)

            if !usesBuiltIn {
                externalToolChecks
            } else if !usesNoRemote, !selectedControlConnected {
                remoteDisconnectedCard
            }

            ContentCard {
                VStack(alignment: .leading, spacing: 12) {
                    OnboardingTranscriptEditor(
                        text: $transcript,
                        placeholder: localization.text(usesBuiltIn
                            ? "onboarding.voice_test.built_in.placeholder" : "onboarding.voice_test.placeholder"),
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
                        in: RoundedRectangle(cornerRadius: OnboardingStyle.tileCornerRadius)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: OnboardingStyle.tileCornerRadius)
                            .strokeBorder(
                                transcriptFirstResponder
                                    ? Color.accentColor
                                    : Color.primary.opacity(0.12),
                                lineWidth: transcriptFirstResponder ? 1.5 : 1
                            )
                    }
                    .frame(height: usesBuiltIn ? 120 : 80)

                    if let failureReason {
                        problemContent(for: failureReason)
                    } else {
                        checkRow(title: voiceTestStatusText, state: voiceTestState)
                    }
                }
            }

            // The volume only changes what another app hears, and only without the automatic level.
            if !usesBuiltIn, !settings.levelsMicrophones {
                moreOptions(
                    "onboarding.voice_test.volume.title",
                    summary: localization.percent(Int(settings.outputVolumePercent.rounded()))
                ) {
                    onboardingGainCard
                }
            }
        }
    }

    /// The virtual microphone and the settings of the other app.
    private var externalToolChecks: some View {
        Group {
            // 「音频输出设备」是这一侧的状态，不是在语音工具里要核对的东西，所以放在核对卡外面。
            if !onboardingAudioReady {
                externalToolAudioOutputRow
            }

            externalToolConfigurationConfirmationCard
        }
    }

    private var onboardingGainCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: localization.text("onboarding.voice_test.volume.detail"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // 与连接页「语音设备」面板是同一个控件、同一个值，不在这里另做一套增益。
            OutputVolumeSlider(
                settings: settings,
                model: model,
                labelWidth: 52,
                spacing: 12,
                labelFont: .system(size: 12, weight: .medium),
                localizedTitle: localization.text("audio.volume.title"),
                accessibilityIdentifier: "onboarding.voice-test.gain",
                onEditingChanged: logOnboardingVolumeEditing
            )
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
        ContentCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    CardHeading(title: LocalizedMessage(
                        "onboarding.voice_test.configuration.title",
                        arguments: [localization.text(settings.onboardingVoiceTool.nameKey)]
                    ).text(using: localization))
                    Spacer(minLength: 0)
                    if voiceTestChecklistCompleted {
                        OnboardingCheckIcon(state: .done)
                    }
                }

                if let automaticInputSourceWarningText {
                    checkRow(title: automaticInputSourceWarningText, state: .problem)
                }

                if let runtimeStatus = selectedVoiceToolRuntimeStatusText, !selectedVoiceToolRuntimeReady {
                    problemContent(title: runtimeStatus) {
                        onboardingActionButton(id: "voice-tool.reopen") {
                            openSelectedVoiceTool()
                        } label: {
                            Text(verbatim: localization.text("onboarding.voice_tool.runtime.reopen"))
                        }
                        .buttonStyle(.bordered)
                    }
                }

                confirmationToggle(
                    id: "voice-test.confirm.voice-key",
                    isOn: $externalToolVoiceKeyConfirmed,
                    text: voiceGestureConfirmationText
                )

                // 只有「遥控器只能按住、工具只能按一下」这组组合才会出现 fnTap 换算。
                // 此时两侧动作看着不一致，用户会怀疑自己设错了，必须当场说清楚。
                if bridgedGestureHintVisible {
                    Text(verbatim: localization.text("onboarding.voice_test.configuration.gesture_bridged_hint"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 20)
                }

                confirmationToggle(
                    id: "voice-test.confirm.microphone",
                    isOn: $externalToolMicrophoneConfirmed,
                    text: LocalizedMessage(
                        "onboarding.voice_test.microphone_confirmation.checkbox",
                        arguments: [selectedAudioDevice?.name ?? localization.text("audio.output.title")]
                    ).text(using: localization)
                )

                if settings.onboardingVoiceTool == .other {
                    confirmationToggle(
                        id: "voice-test.confirm.input-method",
                        isOn: $inputMethodSwitchAcknowledged,
                        text: localization.text(inputMethodConfirmationTextKey)
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func confirmationToggle(id: String, isOn: Binding<Bool>, text: String) -> some View {
        onboardingToggle(id: id, isOn: isOn) {
            Text(verbatim: text)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.checkbox)
    }

    /// Every box of the checklist that applies to the chosen app is ticked.
    private var voiceTestChecklistCompleted: Bool {
        externalToolVoiceKeyConfirmed && externalToolMicrophoneConfirmed &&
            (settings.onboardingVoiceTool != .other || inputMethodSwitchAcknowledged)
    }

    /// 核对卡上方的一行：这一侧的音频输出还没有准备好。语音工具并不知道这件事。
    private var externalToolAudioOutputRow: some View {
        ContentCard {
            if selectedControlConnected {
                problemContent(
                    title: localization.text("onboarding.voice_test.configuration.app_audio_output"),
                    detail: appAudioOutputConfigurationText
                ) {
                    onboardingActionButton(id: "voice-test.audio-setup") {
                        model.applyAudioSettings(reason: "onboarding_voice_retry")
                    } label: {
                        Text(verbatim: localization.text("onboarding.recovery.audio.output_not_ready.action"))
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isStreaming)
                }
            } else {
                // Without the remote the output is closed on purpose, and setting it up again would do nothing.
                remoteDisconnectedContent
            }
        }
    }

    private var remoteDisconnectedCard: some View { ContentCard { remoteDisconnectedContent } }

    private var remoteDisconnectedContent: some View {
        problemContent(
            title: localization.text("connection.summary.offline"),
            detail: localization.text("connection.summary.wake_and_connect")
        ) {
            onboardingActionButton(id: "voice-test.connect") {
                prepareSelectedControlConnection()
            } label: {
                Text(verbatim: localization.text("connection.history.connect"))
            }
            .buttonStyle(.bordered)
        }
    }

    private var controlsContent: some View {
        let slots = max(3, testedControlOrder.count)
        return VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.controls.title",
                detail: localization.text("onboarding.controls.xiaomi.detail")
            )

            ContentCard {
                VStack(alignment: .leading, spacing: 14) {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: OnboardingStyle.tileSpacing), count: 3),
                        spacing: OnboardingStyle.tileSpacing
                    ) {
                        ForEach(0..<slots, id: \.self) { index in
                            testedButtonTile(index < testedControlOrder.count ? testedControlOrder[index] : nil)
                        }
                    }
                    checkRow(
                        title: testedControlButtons.count >= 3
                            ? localization.text("onboarding.controls.ready")
                            : LocalizedMessage(
                                "onboarding.controls.waiting",
                                arguments: [String(3 - testedControlButtons.count)]
                            ).text(using: localization),
                        state: testedControlButtons.count >= 3 ? .done : .waiting
                    )
                }
            }

            if shouldShowSecureInputWarning {
                secureInputWarningCard
            }
        }
    }

    /// An empty place until a button has been pressed.
    private func testedButtonTile(_ button: RemoteButton?) -> some View {
        VStack(spacing: 8) {
            if let button {
                Image(systemName: button.systemImage)
                    .font(.system(size: 22, weight: .medium))
                    .frame(height: 26)
                Text(verbatim: button.displayName(using: localization))
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            } else {
                Image(systemName: "circle.dashed")
                    .font(.system(size: 26))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 88)
        .overlay(alignment: .topTrailing) {
            if button != nil {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.green)
                    .padding(7)
            }
        }
        .onboardingTile()
        .accessibilityElement(children: .combine)
        .accessibilityHidden(button == nil)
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
            Image(systemName: isReadyToUse ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(isReadyToUse ? Color.green : Color.orange)
                .accessibilityHidden(true)
            onboardingPageHeader(completeTitleKey, detail: completeDetail)

            if !canContinue {
                recoveryCard(for: .completeRuntimeRegressed)
            } else if usesNoRemote {
                macMicrophoneGuideContent
            } else {
                ContentCard {
                    VStack(alignment: .leading, spacing: 12) {
                        if !settings.onboardingSkipsVoiceTest {
                            checkRow(title: localization.text("onboarding.complete.voice"), state: .done)
                        }
                        checkRow(title: localization.text("onboarding.complete.controls"), state: .done)
                    }
                }
            }
        }
    }

    private var isReadyToUse: Bool {
        canContinue && !microphoneIsMissing && !languageIsMissing && !voiceTestIsMissing
    }

    private var microphoneIsMissing: Bool {
        usesNoRemote && macMicrophoneGuide == .noMicrophone
    }

    /// The person went on without a language, and none has been added since.
    private var languageIsMissing: Bool {
        usesBuiltIn && settings.onboardingSkipsVoiceTest && !hasLanguage
    }

    /// Without a remote, the guide has no voice test.
    private var voiceTestIsMissing: Bool {
        usesBuiltIn && !usesNoRemote && settings.onboardingSkipsVoiceTest && hasLanguage
    }

    private var completeTitleKey: String {
        if !canContinue { return "onboarding.complete.unfinished.title" }
        if microphoneIsMissing { return "onboarding.complete.no_microphone.title" }
        if languageIsMissing { return "onboarding.complete.no_language.title" }
        return voiceTestIsMissing ? "onboarding.complete.no_voice_test.title" : "onboarding.complete.title"
    }

    /// The card below says what is wrong when something is.
    private var completeDetail: String? {
        guard canContinue else { return nil }
        if isReadyToUse {
            return localization.text(usesNoRemote
                ? "onboarding.complete.no_remote.detail" : "onboarding.complete.detail")
        }
        return [
            microphoneIsMissing ? "onboarding.complete.no_microphone.detail" : nil,
            languageIsMissing ? "onboarding.complete.no_language.detail" : nil,
            voiceTestIsMissing ? "onboarding.complete.no_voice_test.detail" : nil,
        ].compactMap { $0.map(localization.text) }.joined(separator: "\n")
    }

    private var macMicrophoneGuide: OnboardingMacMicrophoneGuide {
        .resolve(
            hasMicrophone: model.macMicrophoneSelectedDeviceIsReady,
            needsVoiceKey: model.macMicrophoneNeedsVoiceKey,
            gesture: model.macMicrophoneVoiceGesture
        )
    }

    private var macMicrophoneSteps: [String] {
        var steps: [String] = []
        if !usesBuiltIn {
            steps.append(LocalizedMessage(
                "onboarding.complete.no_remote.voice_app",
                arguments: [selectedAudioDevice?.name ?? VirtualMicrophonePolicy.deviceName]
            ).text(using: localization))
        }
        switch macMicrophoneGuide {
        case .noMicrophone:
            break
        case let .voiceKey(gesture):
            steps.append(LocalizedMessage(
                "onboarding.complete.no_remote.turn_on",
                arguments: [model.macMicrophoneButtonTitle(using: localization)]
            ).text(using: localization))
            steps.append(LocalizedMessage(
                usesBuiltIn
                    ? "onboarding.complete.no_remote.built_in.voice_key"
                    : "onboarding.complete.no_remote.voice_key.\(gesture.rawValue)",
                arguments: [localization.text(settings.voiceKeyMode.localizationKey)]
            ).text(using: localization))
        case .automatic:
            steps.append(localization.text("onboarding.complete.no_remote.automatic"))
        }
        return steps
    }

    /// How to use this Mac's microphone, with the names that the user will see in the app.
    private var macMicrophoneGuideContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            if !macMicrophoneSteps.isEmpty {
                ContentCard {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(macMicrophoneSteps.enumerated()), id: \.offset) { index, step in
                            if macMicrophoneGuide == .noMicrophone {
                                checkRow(title: step, state: .waiting)
                            } else {
                                numberedRow(index + 1, step)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if macMicrophoneGuide != .noMicrophone, settings.voiceKeyMode == .function,
               !systemFunctionKeyAvailable {
                ContentCard {
                    systemFunctionKeyStatus
                }
            }

            Label {
                Text(verbatim: localization.text("onboarding.complete.no_remote.add_remote"))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "appletvremote.gen4")
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
        }
    }

    private func recoveryCard(for failure: FirstUseFailureReason) -> some View {
        ContentCard {
            problemContent(for: failure)
        }
    }

    private func problemContent(for reported: FirstUseFailureReason) -> some View {
        // When the chosen device is gone and no other one is left, there is nothing to choose, only to install.
        let failure = reported == .audioSelectedDeviceMissing && supportedAudioDevices.isEmpty
            ? .audioNoOutputDevice : reported
        return problemContent(
            title: recoveryTitleText(for: failure),
            detail: recoveryDetailText(for: failure)
        ) {
            recoveryButton(for: failure)
                .buttonStyle(.borderedProminent)
                .disabled((failure == .voiceNoSamples || failure == .voiceAudioDeliveryFailed) && model.isStreaming)
            if failure == .audioNoOutputDevice {
                onboardingLink(
                    id: "audio.install-instructions",
                    destination: AppLinks.virtualMicrophoneGuide
                ) {
                    Text(verbatim: localization.text("onboarding.audio.install_instructions"))
                }
            }
            // The buttons of the remote work without voice typing.
            if usesBuiltIn, settings.onboardingStep == .voiceTest {
                onboardingActionButton(id: "voice-test.skip", action: continueWithoutVoiceTest) {
                    Text(verbatim: localization.text("onboarding.voice_tool.languages.skip"))
                }
                .buttonStyle(.bordered)
            }
            copyDiagnosticsButton
        }
    }

    private func recoveryButton(for failure: FirstUseFailureReason) -> some View {
        onboardingActionButton(id: "recovery.\(failure.rawValue)") {
            performRecovery(for: failure)
        } label: {
            Text(localization.text("onboarding.recovery.\(failure.rawValue).action"))
        }
    }

    private var copyDiagnosticsButton: some View {
        onboardingActionButton(id: "diagnostics.copy") {
            copyDiagnosticSummary()
        } label: {
            Text(verbatim: localization.text("onboarding.diagnostics.copy"))
        }
        .buttonStyle(.bordered)
    }

    private func isProblem(_ failure: FirstUseFailureReason) -> Bool {
        OnboardingProblemPolicy.isProblem(
            failure,
            remoteIsBusy: hidBusyWarning != nil,
            hasSupportedAudioDevice: !supportedAudioDevices.isEmpty
        )
    }

    /// The voice test and the last page show their problems where the work is.
    private func shouldShowStandaloneRecoveryCard(_ failure: FirstUseFailureReason) -> Bool {
        settings.onboardingStep != .voiceTest && settings.onboardingStep != .complete && isProblem(failure)
    }

    private func recoveryTitleText(for failure: FirstUseFailureReason) -> String {
        if failure == .remoteButtonNotReady, let hidBusyWarning {
            return localization.text(hidBusyWarning.titleKey)
        }
        return localization.text("onboarding.recovery.\(failure.rawValue).title")
    }

    private func recoveryDetailText(for failure: FirstUseFailureReason) -> String {
        switch failure {
        case .remoteButtonNotReady:
            if let hidBusyWarning {
                return localization.text(hidBusyWarning.detailKey)
            }
        case .voiceExternalToolNoCommit:
            return noCommitHintText
        default:
            break
        }
        return localization.text("onboarding.recovery.\(failure.rawValue).detail")
    }

    private var rightPane: some View {
        ZStack {
            RoundedRectangle(cornerRadius: OnboardingStyle.stageCornerRadius, style: .continuous)
                .fill(LinearGradient(
                    colors: rightPaneGradientColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .overlay {
                    // Light behind the picture, so that it does not look pasted on.
                    RadialGradient(
                        colors: [rightPaneHighlightColor, .clear],
                        center: UnitPoint(x: 0.5, y: 0.42), startRadius: 0, endRadius: 320
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: OnboardingStyle.stageCornerRadius, style: .continuous))

            if settings.onboardingStep == .voiceTool, usesBuiltIn, let voiceTypingLibrary {
                rightPaneScroll { languageGuide(voiceTypingLibrary) }
            } else if settings.onboardingStep == .audio, !inputMethodGuideSteps(for: settings.onboardingVoiceTool).isEmpty {
                ScrollViewReader { scroller in
                    rightPaneScroll { inputMethodGuide(for: settings.onboardingVoiceTool) }
                        .onChange(of: selectedInputMethodGuideStep) { index in
                            // A step near the end opens below the edge of a small window.
                            let steps = inputMethodGuideSteps(for: settings.onboardingVoiceTool)
                            guard let index, steps.indices.contains(index) else { return }
                            DispatchQueue.main.async { scroller.scrollTo(steps[index].id) }
                        }
                }
            } else {
                stepPicture
                    .padding(.horizontal, 24)
                    .padding(.vertical, 28)
            }
        }
        .padding(.trailing, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// In the middle as long as there is room, and scrolls when there is not.
    private func rightPaneScroll<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        GeometryReader { proxy in
            ScrollView(.vertical) {
                content()
                    .frame(maxWidth: 440)
                    .padding(.horizontal, 24)
                    .frame(
                        maxWidth: .infinity,
                        minHeight: max(0, proxy.size.height - 56),
                        alignment: .center
                    )
                    .padding(.vertical, 28)
            }
        }
    }

    @ViewBuilder
    private var stepPicture: some View {
        if settings.onboardingStep == .welcome {
            welcomeIllustration
        } else if usesNoRemote {
            OnboardingMacPicture()
        } else {
            VStack(spacing: 14) {
                onboardingRemotePicture
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(verbatim: pictureCaption ?? " ")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var welcomeIllustration: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: 118, height: 118)
            .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            .accessibilityHidden(true)
    }

    private var remotePictureKind: OnboardingRemotePictureKind {
        .resolve(
            source: settings.onboardingControlSource,
            selectedModel: settings.selectedRemoteProfile?.model,
            onboardingXiaomiModel: settings.onboardingXiaomiRemoteModel
        )
    }

    /// The chosen remote in 3D, if there is a model of it on this Mac.
    private var shownRemote: RemoteModelAsset? {
        guard case let .model(remoteModel) = remotePictureKind else { return nil }
        return RemoteModelLibrary.shared.remote(for: remoteModel)
    }

    /// One view for all pages, so that the remote turns from one page to the next instead of starting again.
    @ViewBuilder
    private var onboardingRemotePicture: some View {
        if let remote = shownRemote {
            OnboardingRemotePicture(
                remote: remote,
                pose: remoteIsInUse ? .front : .resting,
                pointedKey: pointedRemoteKey,
                heldKeys: heldRemoteKeys,
                keysToHold: isPairing ? [.home, .menu] : []
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: selectedXiaomiModelDisplayName ?? ""))
        } else {
            Image(systemName: "appletvremote.gen4.fill")
                .font(.system(size: 170))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }

    /// The user works with the keys on these pages, so the remote faces the front.
    private var remoteIsInUse: Bool {
        switch settings.onboardingStep {
        case .remote, .voiceTest, .controls: return true
        case .welcome, .remoteAvailability, .permissions, .audio, .voiceTool, .complete: return false
        }
    }

    private var isPairing: Bool {
        settings.onboardingStep == .remote &&
            settings.onboardingControlSource == .xiaomiRemote &&
            !selectedControlConnected
    }

    /// The key that the page asks for next.
    private var pointedRemoteKey: RemoteModelKey? {
        switch settings.onboardingStep {
        case .remote where !isPairing && observedRemoteButtons.isEmpty: return .ok
        case .voiceTest where !verifiedTranscriptionAppeared: return .voice
        default: return nil
        }
    }

    private var pictureCaption: String? {
        if case .placeholder = remotePictureKind {
            return localization.text("onboarding.remote_availability.illustration")
        }
        // Without a 3D remote there are no lit buttons to point at. The step on the left says the same.
        if isPairing, shownRemote != nil {
            return localization.text("onboarding.remote.picture.pair")
        }
        return nil
    }

    /// What is held down on the real remote right now. Another remote does not light up this one.
    private var heldRemoteKeys: Set<RemoteModelKey> {
        guard remoteIsInUse else { return [] }
        var keys = Set(previewState.pressedButtons.map(RemoteModelKey.init))
        if selectedPhysicalRemoteProfileMatchesSource {
            keys.formUnion(model.activeRemoteButtons.map(RemoteModelKey.init))
        }
        if model.isStreaming, selectedControlAcceptsVoice(model.activeVoiceSource) {
            keys.insert(.voice)
        }
        return keys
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
            Color(red: 0.88, green: 0.94, blue: 0.99),
            Color(red: 0.95, green: 0.97, blue: 1.0)
        ]
    }

    private var rightPaneHighlightColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.85)
    }

    private func featureLine(_ icon: String, _ titleKey: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(localization.text(titleKey))
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stepNumber(_ number: Int, isNext: Bool = true) -> some View {
        Text(verbatim: "\(number)")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isNext ? Color.white : Color.secondary)
            .frame(width: 20, height: 20)
            .background(isNext ? Color.accentColor : Color.primary.opacity(0.08), in: Circle())
            .frame(width: 24)
    }

    private func numberedRow(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            stepNumber(number)
            Text(verbatim: text)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
        }
        .accessibilityElement(children: .combine)
    }

    private func checkRow(title: String, detail: String? = nil, state: OnboardingCheckState) -> some View {
        HStack(alignment: .top, spacing: 10) {
            OnboardingCheckIcon(state: state)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                    .font(.system(size: 13, weight: .medium))
                if let detail {
                    Text(verbatim: detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
        }
        .accessibilityElement(children: .combine)
    }

    private func problemContent<Actions: View>(
        title: String,
        detail: String? = nil,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            checkRow(title: title, detail: detail, state: .problem)
            let buttons = actions()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons }
                VStack(alignment: .leading, spacing: 8) { buttons }
            }
            .padding(.leading, 34)
        }
    }

    private func permissionRow(
        id: String,
        icon: String,
        titleKey: String,
        detailKey: String,
        granted: Bool,
        isNext: Bool,
        action: @escaping () -> Void
    ) -> some View {
        SettingRow(
            localization.text(titleKey),
            detail: localization.text(detailKey),
            symbol: icon
        ) {
            // An allowed permission still opens its page in System Settings.
            let button = onboardingActionButton(id: id, action: action) {
                if granted {
                    Label {
                        Text(verbatim: localization.text("permission.status.enabled"))
                            .foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.green)
                    }
                    .font(.system(size: 13))
                    .contentShape(Rectangle())
                } else {
                    Text(verbatim: localization.text("onboarding.permissions.allow"))
                        .frame(minWidth: 52)
                }
            }
            .accessibilityLabel(Text(verbatim: localization.text(titleKey)))
            .accessibilityValue(Text(verbatim: localization.text(
                granted ? "permission.status.enabled" : "permission.status.pending"
            )))
            if granted {
                button.buttonStyle(.plain)
            } else if isNext {
                button.buttonStyle(.borderedProminent)
            } else {
                button.buttonStyle(.bordered)
            }
        }
    }

    private var path: OnboardingPath {
        .path(
            for: settings.onboardingRemoteAvailability,
            voiceTool: guideVoiceTool,
            skipsVoiceTest: settings.onboardingSkipsVoiceTest
        )
    }

    /// The chosen tool, or the one that its page is going to select.
    private var guideVoiceTool: OnboardingVoiceTool {
        settings.onboardingVoiceTool == .unselected
            ? settings.suggestedOnboardingVoiceTool(builtInIsAvailable: voiceTypingLibrary != nil)
            : settings.onboardingVoiceTool
    }

    private var usesBuiltIn: Bool { settings.onboardingVoiceTool == .builtIn }

    private var voiceTypingLibrary: SpeechLanguageLibrary? { model.builtInVoiceTyping.library }

    private var languageStates: AnyPublisher<[SpeechLanguage: LanguageInstallState], Never> {
        voiceTypingLibrary?.$states.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()
    }

    /// One language is on this Mac and switched on, so ClickMic can type.
    private var hasLanguage: Bool {
        if voiceTypingLibrary?.engine.features.recognizesEveryLanguage == true { return !installedLanguages.isEmpty }
        return settings.voiceTyping.languages.contains(where: installedLanguages.contains)
    }

    private var usesNoRemote: Bool {
        settings.onboardingRemoteAvailability == .noRemote
    }

    private var requiredPermissions: OnboardingPermissionRequirements {
        .required(
            remoteAvailability: settings.onboardingRemoteAvailability,
            controlMethod: settings.onboardingControlMethod,
            voiceTool: guideVoiceTool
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
            voiceTool: guideVoiceTool,
            remoteAvailability: settings.onboardingRemoteAvailability,
            controlMethod: settings.onboardingControlMethod,
            capabilities: capabilities
        )
        if settings.onboardingStep == .voiceTest {
            return OnboardingVoiceTestCompletionPolicy.canContinue(
                policyAllowsContinue: policyAllowsContinue,
                configurationConfirmed: usesBuiltIn || externalToolConfigurationConfirmed,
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
        switch settings.onboardingStep {
        case .voiceTool:
            return policyAllowsContinue && voiceToolSelectionIsValid && automaticInputSourceConfigurationValid
        case .audio:
            return policyAllowsContinue && inputMethodGuideStepsCompleted
        default:
            return policyAllowsContinue
        }
    }

    private var inputMethodGuideStepsCompleted: Bool {
        inputMethodGuideSteps(for: settings.onboardingVoiceTool).allSatisfy {
            completedInputMethodGuideSteps.contains($0.id)
        }
    }

    private var visibleVoiceTools: [OnboardingVoiceTool] {
        OnboardingVoiceToolVisibilityPolicy.visibleTools(
            availability: voiceToolAvailability,
            builtInIsAvailable: voiceTypingLibrary != nil
        )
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
        case .builtIn:
            return hasLanguage && accessibilityGranted
        case .other, .vokie:
            return usesNoRemote || proposedPairingPlan != nil
        case .typeless:
            return voiceToolAvailability[settings.onboardingVoiceTool] == .available &&
                (usesNoRemote || proposedPairingPlan != nil)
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
            voiceTool: guideVoiceTool,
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
    /// ClickMic's own voice typing needs no key.
    private var completionVoiceConfigurationReady: Bool {
        usesNoRemote || usesBuiltIn || appVoiceKeyConfigurationReady
    }

    /// 用户实际要执行的操作提示必须跟随控制设备的能力。
    /// 小米遥控器只支持按住，不能把工具侧 Fn 点按绑定显示成“按一下开始、再按一下结束”。
    private var voiceGestureInstruction: String {
        localization.text("onboarding.voice_test.gesture")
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
        return localization.text(key)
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
                localization.text(settings.onboardingVoiceTool.nameKey),
                selectedAudioDevice?.name ?? localization.text("audio.output.title"),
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
                arguments: [localization.text(settings.onboardingVoiceTool.nameKey)]
            ).text(using: localization)
        case .unknown:
            guard OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(
                for: settings.onboardingVoiceTool
            ) else { return nil }
            return LocalizedMessage(
                "onboarding.voice_tool.runtime.unknown",
                arguments: [localization.text(settings.onboardingVoiceTool.nameKey)]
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

    private var voiceTestStatusText: String {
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

    private var voiceTestState: OnboardingCheckState {
        if !selectedVoiceToolRuntimeReady { return .waiting }
        if verifiedTranscriptionAppeared, voiceSessionEnded { return .done }
        if manualTranscriptInputObserved { return .problem }
        return voiceSessionStarted ? .working : .waiting
    }

    /// A small picture of the 3D remote. It is drawn once and then kept.
    private func remoteThumbnail(_ remoteModel: XiaomiRemoteModel) -> NSImage? {
        let key = "remote:\(remoteModel.rawValue)" as NSString
        if let cached = Self.imageCache.object(forKey: key) { return cached }
        guard let remote = RemoteModelLibrary.shared.remote(for: remoteModel),
              let image = RemoteModelStill.image(remote, pose: .front, size: CGSize(width: 40, height: 66), scale: 3)
        else { return nil }
        Self.imageCache.setObject(image, forKey: key)
        return image
    }

    private func voiceToolIcon(_ tool: OnboardingVoiceTool) -> String {
        switch tool {
        case .builtIn: return "text.bubble.fill"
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
        case .unselected, .builtIn:
            return []
        }
        // The steps set up the Fn key. Without a remote the person can use another voice key,
        // and the last page names it.
        if usesNoRemote, settings.voiceKeyMode != .function { return [] }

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
            let previousTool = settings.voiceInputTool
            settings.setOnboardingVoiceTool(tool)
            model.applyVoiceToolChosenInGuide(insteadOf: previousTool)
            model.resetAutomaticInputSourceSwitchFeedback()
        }
        isInputSourceListExpanded = false
        if tool == .other {
            refreshInputSourceState()
            applyAutomaticInputSourceSwitchDefaultIfNeeded()
            // The section only notices later changes by itself.
            if !automaticInputSourceConfigurationValid { automaticInputSourceNeededAttention = true }
        }
        AppLogger.shared.write(
            "ONBOARDING VOICE_TOOL selected=\(tool.rawValue) binding_policy=function_key"
        )
        selectedInputMethodGuideStep = nil
        completedInputMethodGuideSteps.removeAll()
        refreshSystemFunctionKeyUsage()
    }

    private func applyAutomaticInputSourceSwitchDefaultIfNeeded() {
        model.applyAutomaticInputSourceSwitchDefaultIfNeeded(
            currentInputSourceID: currentInputSourceID,
            availableInputSourceIDs: Set(availableInputSources.map(\.id))
        )
    }

    /// The person can add a language later. Without one there is nothing to test.
    private func continueWithoutLanguage() {
        settings.onboardingSkipsVoiceTest = true
        settings.recordFirstUseEvent(.passed, step: .voiceTool)
        AppLogger.shared.write("ONBOARDING VOICE_TOOL language=skipped")
        if let next = path.next(after: .voiceTool) {
            settings.setOnboardingStep(next)
        }
    }

    private func continueWithoutVoiceTest() {
        AppLogger.shared.write("ONBOARDING VOICE_TEST result=skipped")
        guard let next = path.next(after: .voiceTest) else { return }
        settings.onboardingSkipsVoiceTest = true
        settings.setOnboardingStep(next)
    }

    private func stageCurrentDocumentedPairingPlanIfPossible() {
        // ClickMic's own voice typing leaves the voice key as it is.
        guard !usesBuiltIn, let plan = proposedPairingPlan else { return }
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
            permissionsAreKnown = true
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
            let previousTool = settings.voiceInputTool
            settings.prepareOnboardingVoiceToolSelectionIfNeeded(builtInIsAvailable: voiceTypingLibrary != nil)
            model.applyVoiceToolChosenInGuide(insteadOf: previousTool)
            refreshVoiceToolAvailability()
            refreshInputSourceState()
            if !usesBuiltIn { applyAutomaticInputSourceSwitchDefaultIfNeeded() }
            if settings.onboardingVoiceTool != .other {
                isInputSourceListExpanded = false
            }
            automaticInputSourceNeededAttention = !automaticInputSourceConfigurationValid
        case .remoteAvailability:
            routeConnectedPhysicalRemoteIfNeeded()
        case .remote:
            observedRemoteButtons = previewState.pressedButtons
            pendingRemoteButtons.removeAll()
            pendingRemoteButtonProfileID = nil
            remoteInputDiagnostic = remoteInputDiagnosticOverride ?? FirstUseRemoteInputDiagnostic()
            requestedRemoteConnectionRecovery = false
            secureInputWaitStartedAtUptime = nil
            prepareSelectedControlConnection()
        case .audio:
            refreshSystemFunctionKeyUsage()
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
            if usesBuiltIn { loadBuiltInVoiceTyping() }
            resetVoiceTestForRetry()
            applyPreviewVoiceResult()
        case .controls:
            testedControlButtons = previewState.pressedButtons
            secureInputWaitStartedAtUptime = nil
        case .complete:
            secureInputActive = nil
            secureInputWaitStartedAtUptime = nil
            lastLoggedSecureInputState = nil
            if usesBuiltIn { loadBuiltInVoiceTyping() }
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

    /// The recognizer is ready before the first words then.
    private func loadBuiltInVoiceTyping() {
        let voiceTyping = model.builtInVoiceTyping
        Task {
            await voiceTyping.refresh()
            voiceTyping.prepare()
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
             .voiceExternalToolNoCommit,
             .voiceTypingFailed,
             .voiceNoText:
            resetVoiceTestForRetry()
        case .voiceNoLanguage:
            settings.setOnboardingStep(.voiceTool)
        case .voiceNoSamples, .voiceAudioDeliveryFailed:
            model.applyAudioSettings(reason: "onboarding_voice_retry")
            resetVoiceTestForRetry()
        case .completeRuntimeRegressed:
            let recoveryStep = OnboardingCompletionRecoveryPolicy.recoveryStep(
                capabilityRecoveryStep: OnboardingFlowPolicy.recoveryStep(
                    voiceTool: guideVoiceTool,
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

    private func applyPreviewVoiceResult() {
        guard previewState.voiceResult != .none else { return }
        voiceSessionStarted = true
        voiceSamplesReceived = previewState.voiceResult != .noSamples
        voiceSessionEnded = true
        if previewState.voiceResult == .passed {
            transcript = localization.text("onboarding.complete.title")
        }
        voiceAttempt.phase = previewState.voiceResult == .passed ? .passed : .failed
        voiceAttempt.result = previewState.voiceResult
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
                (usesBuiltIn ? "" : "external_microphone_observable=false " +
                    "external_microphone_user_confirmed=\(externalToolMicrophoneConfirmed) ") +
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

        // Without a language it is known before the first word that there will be no text.
        if usesBuiltIn, let result = builtInFailure(model.builtInVoiceTyping.problem) {
            return finishVoiceAttempt(result: result)
        }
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

    /// ClickMic's own voice typing says why there is no text. Other apps say nothing.
    private func builtInFailure(_ problem: BuiltInVoiceTyping.Problem?) -> FirstUseVoiceAttemptResult? {
        switch problem {
        case nil: return nil
        case .noLanguage, .engine(.languageNotInstalled): return .noLanguage
        // There was a text, but the cursor was somewhere else.
        case .copiedInstead, .secureField: return .inputTargetFocusLost
        case .nothingHeard: return .noText
        default: return .typingFailed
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
                if voiceAttempt.audioDelivery.result.isDelivered {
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
                voiceTool: settings.onboardingVoiceTool,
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
                (usesBuiltIn ? "" : externalToolDiagnosticFields) +
                "first_sample_latency_ms=\(voiceAttempt.firstSampleLatencyMilliseconds.map(String.init) ?? "unavailable") " +
                "session_duration_ms=\(voiceAttempt.sessionDurationMilliseconds.map(String.init) ?? "unavailable") " +
                "session_under_1s=\((voiceAttempt.sessionDurationMilliseconds ?? 1_000) < 1_000) " +
                "transcript_wait_ms=\(voiceAttempt.transcriptWaitMilliseconds.map(String.init) ?? "unavailable")"
        )
    }

    private var externalToolDiagnosticFields: String {
        "external_voice_key_observable=false " +
            "external_voice_key_user_confirmed=\(voiceAttempt.externalToolVoiceKeyUserConfirmed) " +
            "external_expected_voice_key=\(voiceAttempt.externalToolExpectedVoiceKey) " +
            "external_microphone_observable=false " +
            "external_microphone_user_confirmed=\(voiceAttempt.externalToolMicrophoneUserConfirmed) " +
            "external_next_checks=trigger_matches_binding,microphone_matches_selected_device "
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
            voiceBinding: usesBuiltIn ? nil : settings.stagedVoiceToolBinding ?? settings.verifiedVoiceToolBinding,
            voiceTyping: usesBuiltIn ? voiceTypingDiagnostic : nil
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

    private var voiceTypingDiagnostic: VoiceTypingDiagnostic {
        let problem: String
        switch model.builtInVoiceTyping.problem {
        case nil: problem = "none"
        case .noLanguage: problem = "no_language"
        case .copiedInstead: problem = "copied_instead"
        case .secureField: problem = "secure_field"
        case .noPermission: problem = "no_permission"
        case .nothingHeard: problem = "nothing_heard"
        // Its own words can name folders of this Mac.
        case .engine(.failed): problem = "engine_failed"
        case let .engine(error): problem = BuiltInVoiceTyping.name(error)
        }
        return VoiceTypingDiagnostic(
            engine: voiceTypingLibrary?.engine.id.rawValue ?? "none",
            mode: settings.voiceTyping.mode.rawValue,
            installedLanguages: installedLanguages.map(\.rawValue).sorted(),
            chosenLanguages: settings.voiceTyping.languages.map(\.rawValue),
            problem: problem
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
            settings.onboardingSkipsVoiceTest = false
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
            model.completeOnboarding(opening: languageIsMissing || voiceTestIsMissing ? .voiceTyping : nil)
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
        let toolBeforeClose = settings.voiceInputTool
        if settings.cancelOnboardingRerun() {
            model.updateOutputVolumePercent(settings.outputVolumePercent)
            if settings.selectedAudioDeviceUID != audioDeviceBeforeClose {
                model.endOnboardingAudioPreparation(reason: "onboarding_closed_audio_restore")
                model.applyAudioSettings(reason: "onboarding_closed_audio_restore")
            }
            model.resetAutomaticInputSourceSwitchFeedback()
            model.applyVoiceToolChosenInGuide(insteadOf: toolBeforeClose)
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
