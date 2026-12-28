import Foundation

enum OnboardingStep: String, CaseIterable, Codable {
    case welcome
    case voiceTool
    case remoteAvailability
    case permissions
    case remote
    case audio
    case voiceTest
    case controls
    case complete

    var requiresRuntime: Bool {
        switch self {
        case .welcome, .remoteAvailability:
            return false
        case .permissions, .remote, .audio, .voiceTool, .voiceTest, .controls, .complete:
            return true
        }
    }
}

/// The pages of one setup run, in order. The remote and the voice tool decide which ones appear;
/// navigation, the progress bar and resuming after a relaunch all read this list.
struct OnboardingPath: Equatable {
    let steps: [OnboardingStep]

    /// Every page. The remote decides about the pages after it, and so does the voice tool.
    private static let allSteps: [OnboardingStep] = [
        .welcome, .remoteAvailability, .permissions, .remote, .voiceTool, .audio,
        .voiceTest, .controls, .complete,
    ]

    /// Before a choice is made, the pages are those for a remote and another app.
    static func path(
        for remoteAvailability: OnboardingRemoteAvailability,
        voiceTool: OnboardingVoiceTool,
        skipsVoiceTest: Bool = false
    ) -> Self {
        Self(steps: allSteps.filter { step in
            switch step {
            case .remote, .controls: return remoteAvailability != .noRemote
            case .voiceTest: return remoteAvailability != .noRemote && !skipsVoiceTest
            // Only other apps listen to the virtual microphone.
            case .audio: return voiceTool != .builtIn
            case .welcome, .remoteAvailability, .permissions, .voiceTool, .complete: return true
            }
        })
    }

    func previous(before step: OnboardingStep) -> OnboardingStep? {
        guard let index = steps.firstIndex(of: step), index > 0 else { return nil }
        return steps[index - 1]
    }

    func next(after step: OnboardingStep) -> OnboardingStep? {
        guard let index = steps.firstIndex(of: step), index + 1 < steps.count else { return nil }
        return steps[index + 1]
    }

    func progress(at step: OnboardingStep) -> Double {
        guard let index = steps.firstIndex(of: step), steps.count > 1 else { return 0 }
        return Double(index) / Double(steps.count - 1)
    }

    /// A stored page that this path does not have resumes at the last page before it that it has.
    /// Older versions asked for the voice tool later, so someone can be past its page without a choice.
    func resumeStep(from step: OnboardingStep, voiceTool: OnboardingVoiceTool) -> OnboardingStep {
        let pagesUpToHere = Self.allSteps.prefix { $0 != step } + [step]
        if voiceTool == .unselected, pagesUpToHere.contains(.voiceTool) { return .voiceTool }
        return pagesUpToHere.last(where: steps.contains) ?? .welcome
    }
}

/// 已进入过主页面的用户重新运行 Onboarding 后，关闭向导时应回到的页面。
enum OnboardingReturnDestination: String, Codable, Equatable {
    case settings
    case connection
    /// The person finished the guide without a language, and adds one there.
    case voiceTyping
}

/// 从主页面重新进入 Onboarding 前保存的正式向导状态。
/// 中途关闭向导时必须恢复它，避免把未完成的重新配置当成用户设置。
struct OnboardingRerunSnapshot: Codable, Equatable {
    let completedVersion: Int
    let step: OnboardingStep
    let remoteAvailability: OnboardingRemoteAvailability
    let controlMethod: OnboardingControlMethod
    let controlSource: OnboardingControlSource
    let xiaomiRemoteModel: OnboardingXiaomiRemoteModel?
    let voiceTool: OnboardingVoiceTool
    let preferredGesture: VoiceGestureMode?
    /// 重跑中通过语音测试会覆盖正式 verified Binding 并删除试用快照；
    /// 关闭重跑时必须从本快照恢复，不能依赖已经删除的试用快照。
    let verifiedVoiceBinding: VoiceToolUserBinding?
    let voiceKeyMode: VoiceKeyMode
    let voiceFnTapModeEnabled: Bool
    let selectedAudioDeviceUID: String
    let outputVolumePercent: Double
    let customMappingEnabled: Bool
    let returnDestination: OnboardingReturnDestination
    /// 重跑中修改过的正式语音工具与自动切换输入法配置。
    let voiceInputTool: VoiceInputTool
    let automaticInputSourceSwitchEnabled: Bool
    let automaticInputSourceTargetID: String?
    let restorePreviousInputSourceEnabled: Bool
}

enum OnboardingPhase: String, CaseIterable {
    case prepare
    case setup
    case tryIt = "try_it"

    var localizationKey: String {
        "onboarding.phase.\(rawValue)"
    }

    static func phase(for step: OnboardingStep) -> OnboardingPhase {
        switch step {
        case .welcome, .remoteAvailability:
            return .prepare
        case .permissions, .remote, .audio, .voiceTool:
            return .setup
        case .voiceTest, .controls, .complete:
            return .tryIt
        }
    }
}

enum OnboardingRemoteAvailability: String, Codable {
    case unselected
    case hasRemote = "has_remote"
    /// Only this Mac's microphone is used until a remote is added.
    case noRemote = "no_remote"
}

enum OnboardingControlMethod: String, Codable {
    case unselected
    case physicalRemote = "physical_remote"

    var requiresBluetoothPermission: Bool {
        self != .unselected
    }

    var requiresInputMonitoringPermission: Bool {
        self != .unselected
    }
}

/// The permissions that setup insists on.
struct OnboardingPermissionRequirements: Equatable {
    let bluetooth: Bool
    let inputMonitoring: Bool
    let accessibility: Bool

    static func required(
        remoteAvailability: OnboardingRemoteAvailability,
        controlMethod: OnboardingControlMethod,
        voiceTool: OnboardingVoiceTool = .other
    ) -> Self {
        switch remoteAvailability {
        case .noRemote:
            // `MacMicrophoneVoiceKeyMonitor` listens for the voice key and needs Input Monitoring.
            // ClickMic's own voice typing needs Accessibility to put the text into the text field.
            // With another app, nothing on the Mac microphone's path sends keys or talks to a Bluetooth
            // device. Accessibility would only add the text to Reflections, so it stays optional.
            // macOS asks for the microphone itself when it is first used.
            return Self(bluetooth: false, inputMonitoring: true, accessibility: voiceTool == .builtIn)
        case .unselected, .hasRemote:
            return Self(
                bluetooth: controlMethod.requiresBluetoothPermission,
                inputMonitoring: controlMethod.requiresInputMonitoringPermission,
                accessibility: true
            )
        }
    }

    func isSatisfied(
        bluetoothGranted: Bool,
        inputMonitoringGranted: Bool,
        accessibilityGranted: Bool
    ) -> Bool {
        (!bluetooth || bluetoothGranted) &&
            (!inputMonitoring || inputMonitoringGranted) &&
            (!accessibility || accessibilityGranted)
    }

    func isSatisfied(by capabilities: OnboardingCapabilities) -> Bool {
        isSatisfied(
            bluetoothGranted: capabilities.bluetoothGranted,
            inputMonitoringGranted: capabilities.inputMonitoringGranted,
            accessibilityGranted: capabilities.accessibilityGranted
        )
    }
}

/// Starting Bluetooth makes macOS ask for the permission, so it must not happen at launch, on wake
/// or when the app comes to the front for someone who said that they have no remote.
enum RemoteBluetoothStartPolicy {
    static func mayStartAutomatically(
        remoteAvailability: OnboardingRemoteAvailability,
        availabilityBeforeRerun: OnboardingRemoteAvailability?,
        hasKnownRemote: Bool
    ) -> Bool {
        if hasKnownRemote { return true }
        switch remoteAvailability {
        case .hasRemote: return true
        case .noRemote: return false
        case .unselected:
            // A rerun has not reached a new choice yet, so the earlier one still counts.
            return availabilityBeforeRerun != .noRemote
        }
    }
}

enum OnboardingVoiceTool: String, CaseIterable, Codable, Identifiable {
    case unselected
    case builtIn = "built_in"
    case typeless
    case vokie
    case other

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .other
    }

    var id: String { rawValue }

    var titleKey: String {
        "onboarding.voice_tool.\(rawValue).title"
    }

    /// The name inside a sentence. “Other app” is only the name of the choice.
    var nameKey: String { self == .other ? "voice_input.tool.other.in_text" : titleKey }

    var detailKey: String {
        "onboarding.voice_tool.\(rawValue).detail"
    }

    var publicLaunchURL: URL? {
        switch self {
        case .vokie:
            return URL(string: "vokie://launch")
        case .unselected, .builtIn, .typeless, .other:
            return nil
        }
    }

    var applicationBundleIdentifier: String? {
        switch self {
        case .typeless:
            return "now.typeless.desktop"
        case .unselected, .builtIn, .vokie, .other:
            return nil
        }
    }
}

enum VoiceGestureMode: String, Codable {
    case hold
    case toggle
}

enum VoiceToolBindingSource: String, Codable {
    case documentedDefault = "documented_default"
    case userLearned = "user_learned"

    /// 来源只用于诊断；读到未知来源时仍保留用户的绑定，不能让整条绑定解码失败。
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .userLearned
    }
}

enum VoiceToolBindingValidationState: String, Codable {
    case staged
    case verified
}

enum VoiceToolInstallationProbe: String, Codable {
    case applicationBundle
    case publicURLScheme
    case none
}

struct VoiceToolAdapterProfile: Equatable {
    let tool: OnboardingVoiceTool
    let supportedModes: Set<VoiceGestureMode>
    let recommendedMode: VoiceGestureMode?
    let installationProbe: VoiceToolInstallationProbe

    static func profile(for tool: OnboardingVoiceTool) -> Self {
        switch tool {
        case .builtIn:
            return Self(
                tool: tool,
                supportedModes: [.hold],
                recommendedMode: .hold,
                installationProbe: .none
            )
        case .typeless:
            return Self(
                tool: tool,
                supportedModes: [.toggle],
                recommendedMode: .toggle,
                installationProbe: .applicationBundle
            )
        case .vokie:
            return Self(
                tool: tool,
                supportedModes: [.hold, .toggle],
                recommendedMode: .toggle,
                installationProbe: .publicURLScheme
            )
        case .other:
            return Self(
                tool: tool,
                supportedModes: [.hold],
                // 语音输入工具使用当前语音键的按住/松开语义，不提供手势切换。
                recommendedMode: .hold,
                installationProbe: .none
            )
        case .unselected:
            return Self(
                tool: tool,
                supportedModes: [],
                recommendedMode: nil,
                installationProbe: .none
            )
        }
    }
}

struct VoiceToolUserBinding: Codable, Equatable {
    let tool: OnboardingVoiceTool
    let shortcut: VoiceKeyMode
    let gestureMode: VoiceGestureMode
    let source: VoiceToolBindingSource
    var validationState: VoiceToolBindingValidationState
    var verifiedAt: Date?

    func verified(at date: Date = Date()) -> Self {
        var copy = self
        copy.validationState = .verified
        copy.verifiedAt = date
        return copy
    }
}

enum OnboardingControlSource: String, Codable {
    case unselected
    case xiaomiRemote = "xiaomi_remote"

    var legacyControlMethod: OnboardingControlMethod {
        switch self {
        case .xiaomiRemote:
            return .physicalRemote
        case .unselected:
            return .unselected
        }
    }

    static func migrated(from method: OnboardingControlMethod) -> Self {
        switch method {
        case .physicalRemote: return .xiaomiRemote
        case .unselected: return .unselected
        }
    }
}

/// During the ordinary-button check, Onboarding observes fresh input events but must
/// never execute mappings that the user configured before starting (or rerunning) the flow.
enum OnboardingControlValidationPolicy {
    static func suppressConfiguredActions(
        at step: OnboardingStep,
        source: OnboardingControlSource
    ) -> Bool {
        guard step == .controls else { return false }
        switch source {
        case .xiaomiRemote:
            return true
        case .unselected:
            return false
        }
    }
}

enum OnboardingSecureInputPolicy {
    static let warningDelay: TimeInterval = 3

    static func shouldMonitor(
        step: OnboardingStep,
        source: OnboardingControlSource
    ) -> Bool {
        guard step == .remote || step == .controls else { return false }
        switch source {
        case .xiaomiRemote:
            return true
        case .unselected:
            return false
        }
    }

    static func shouldShowWarning(
        step: OnboardingStep,
        source: OnboardingControlSource,
        remoteConnected: Bool,
        remoteButtonObserved: Bool,
        secureInputActive: Bool?,
        waitStartedAtUptime: TimeInterval?,
        nowUptime: TimeInterval
    ) -> Bool {
        guard shouldMonitor(step: step, source: source),
              remoteConnected,
              !remoteButtonObserved,
              secureInputActive == true,
              let waitStartedAtUptime
        else { return false }
        return nowUptime - waitStartedAtUptime >= warningDelay
    }
}

/// 遥控器 HID 设备被其他输入工具独占时的引导页提示。
///
/// 只有 `kIOReturnExclusiveAccess` 才能触发：安装或运行 Karabiner-Elements 本身
/// 不是根因，前者只决定是否补充该工具的专项操作步骤。
enum OnboardingHIDBusyWarning: Equatable {
    case karabiner
    case otherInputTool

    var titleKey: String { "onboarding.remote.hid_busy.title" }

    var detailKey: String {
        switch self {
        case .karabiner:
            return "onboarding.remote.hid_busy.karabiner_detail"
        case .otherInputTool:
            return "onboarding.remote.hid_busy.detail"
        }
    }
}

enum OnboardingHIDBusyPolicy {
    static func warning(
        step: OnboardingStep,
        source: OnboardingControlSource,
        buttonObserved: Bool,
        hidStatusKey: String
    ) -> OnboardingHIDBusyWarning? {
        guard step == .remote, source == .xiaomiRemote, !buttonObserved else {
            return nil
        }
        switch hidStatusKey {
        case "button_mapping.error.exclusive_access.karabiner":
            return .karabiner
        case "button_mapping.error.exclusive_access":
            return .otherInputTool
        default:
            return nil
        }
    }
}

enum OnboardingPermissionRefreshPolicy {
    /// 引导页的周期权限查询间隔（秒）。
    ///
    /// 1 Hz 只是兜底：用户从系统设置改完权限回到 App 时，
    /// `NSApplication.didBecomeActiveNotification` 会立即触发一次刷新，
    /// 因此 2 s 已经足够感知权限变化。
    static let permissionRefreshIntervalSeconds: TimeInterval = 2

    /// App 在后台时不做周期权限查询。
    ///
    /// 权限查询要同步访问 tccd，而后台没有任何用户可见收益；
    /// 用户回到前台时由 `didBecomeActive` 立即刷新一次，状态不会漏。
    static func shouldRefreshPermissions(isApplicationActive: Bool) -> Bool {
        isApplicationActive
    }
}

/// Onboarding 需要用户明确选择的具体小米型号。
///
/// 持久化只允许这两个已验证型号；`.unknown` 不属于这个选择。
enum OnboardingXiaomiRemoteModel: String, Codable, CaseIterable, Identifiable {
    case rc003
    case rc001

    var id: String { rawValue }

    var model: XiaomiRemoteModel {
        switch self {
        case .rc003: return .rc003
        case .rc001: return .rc001
        }
    }

    var titleKey: String { model.localizationKey }
    /// The two look alike, so the text names what tells them apart.
    var detailKey: String {
        switch self {
        case .rc003: return "onboarding.control_source.xiaomi_remote.with_light"
        case .rc001: return "onboarding.control_source.xiaomi_remote.without_light"
        }
    }
}

enum OnboardingControlSourceSelectionPolicy {
    static func isComplete(
        remoteAvailability: OnboardingRemoteAvailability = .hasRemote,
        source: OnboardingControlSource,
        xiaomiModel: OnboardingXiaomiRemoteModel?
    ) -> Bool {
        if remoteAvailability == .noRemote { return true }
        return source == .xiaomiRemote && xiaomiModel != nil
    }
}

/// Onboarding 期间如何对待来自某个小米档案的按键或语音事件。
enum OnboardingXiaomiEventDisposition: Equatable {
    /// 事件来自用户选择的型号，可以进入现有门禁。
    case accept
    /// 档案型号尚未识别；可以暂存第一条证据，但型号确认前不能通过。
    case pendingIdentity
    /// 事件来自另一只已识别的小米遥控器；不得改变选择或满足门禁。
    case rejectOtherModel

    var logValue: String {
        switch self {
        case .accept: return "accepted"
        case .pendingIdentity: return "pending_identity"
        case .rejectOtherModel: return "profile_mismatch"
        }
    }
}

/// Onboarding 等待小米遥控器型号确认时，按键已经证明所选设备在场，但 BLE 链路
/// 可能因为此前自动恢复预算耗尽而停在 `paused`。此时允许一次显式手动重连去读取
/// DIS 型号；只解决 `unknown` 档案在 Onboarding 中的身份确认，不重置失败历史。
enum OnboardingXiaomiIdentityRecoveryPolicy {
    static func shouldRequest(
        profileModel: XiaomiRemoteModel?,
        hasBluetoothIdentifier: Bool,
        isConnected: Bool,
        isConnectionBusy: Bool,
        manualAvailableAt: TimeInterval?,
        now: TimeInterval,
        voiceSessionActive: Bool
    ) -> Bool {
        guard !voiceSessionActive, !isConnected, !isConnectionBusy, hasBluetoothIdentifier else {
            return false
        }
        guard profileModel == .unknown else { return false }
        if let manualAvailableAt, now < manualAvailableAt { return false }
        return true
    }
}

enum OnboardingXiaomiEventPolicy {
    static func disposition(
        profileModel: XiaomiRemoteModel?,
        selectedModel: OnboardingXiaomiRemoteModel?,
        controlSource: OnboardingControlSource
    ) -> OnboardingXiaomiEventDisposition {
        guard controlSource == .xiaomiRemote, let selectedModel else { return .accept }
        switch profileModel {
        case .rc001?, .rc003?:
            return profileModel == selectedModel.model ? .accept : .rejectOtherModel
        case .unknown?, .none:
            return .pendingIdentity
        }
    }

    /// 语音测试是否采纳这次语音会话。
    ///
    /// 同型号可能有多只实体遥控器：会话必须来自所选型号（型号一致即可），
    /// 不能要求恰好是当前选中档案，也不能因为选中档案被向导切到第一只而
    /// 忽略实际使用的那只遥控器。
    static func acceptsVoiceSessionProfile(
        activeProfileModel: XiaomiRemoteModel?,
        selectedModel: OnboardingXiaomiRemoteModel?,
        activeProfileID: UUID?
    ) -> Bool {
        guard activeProfileID != nil, let selectedModel else { return false }
        return activeProfileModel == selectedModel.model
    }

    /// 未识别档案只有在所选型号还没有可用档案时才接管当前选择。
    /// 所选型号已经有档案时，未知档案不能把 HID/语音路由切走。
    static func shouldAdoptSelection(
        profileModel: XiaomiRemoteModel?,
        selectedModel: OnboardingXiaomiRemoteModel?,
        selectedModelProfileExists: Bool,
        controlSource: OnboardingControlSource
    ) -> Bool {
        switch disposition(
            profileModel: profileModel,
            selectedModel: selectedModel,
            controlSource: controlSource
        ) {
        case .accept:
            return true
        case .pendingIdentity:
            return !selectedModelProfileExists
        case .rejectOtherModel:
            return false
        }
    }
}

struct OnboardingVoicePairingPlan: Equatable {
    let binding: VoiceToolUserBinding
    let controlSource: OnboardingControlSource
    let fnTapModeEnabled: Bool

    /// Onboarding UI 使用的入口：优先沿用已保存的绑定；旧版本或不同配置留下的
    /// 不兼容绑定不能把向导卡死，此时回退到当前工具与来源的文档默认计划。
    static func resolveForOnboarding(
        tool: OnboardingVoiceTool,
        controlSource: OnboardingControlSource,
        preferredGesture: VoiceGestureMode? = nil,
        userBinding: VoiceToolUserBinding? = nil
    ) -> Self? {
        // 用户在当前向导里显式选过手势时，它优先于上次留下的已验证 Binding。
        // 只在该手势同时被当前工具与控制来源支持时生效：单手势来源自动写入的
        // 首选手势不能覆盖工具根本做不到的组合。
        let preferredOverride: Bool = {
            guard let preferredGesture,
                  let userBinding,
                  preferredGesture != userBinding.gestureMode,
                  VoiceToolAdapterProfile.profile(for: tool).supportedModes.contains(preferredGesture),
                  preferredGesture == .hold
            else { return false }
            return true
        }()
        let effectiveBinding = preferredOverride ? nil : userBinding
        if let plan = resolve(
            tool: tool,
            controlSource: controlSource,
            preferredGesture: preferredGesture,
            userBinding: effectiveBinding,
            forceFunctionKey: true
        ) {
            return plan
        }
        guard effectiveBinding != nil else { return nil }
        return resolve(
            tool: tool,
            controlSource: controlSource,
            preferredGesture: preferredGesture
        )
    }

    static func resolve(
        tool: OnboardingVoiceTool,
        controlSource: OnboardingControlSource,
        preferredGesture: VoiceGestureMode? = nil,
        userBinding: VoiceToolUserBinding? = nil,
        forceFunctionKey: Bool = false
    ) -> Self? {
        guard tool != .unselected, controlSource != .unselected else { return nil }
        let profile = VoiceToolAdapterProfile.profile(for: tool)

        if let userBinding {
            var effectiveBinding = userBinding
            if forceFunctionKey {
                effectiveBinding = VoiceToolUserBinding(
                    tool: userBinding.tool,
                    shortcut: .function,
                    gestureMode: userBinding.gestureMode,
                    source: userBinding.source,
                    validationState: userBinding.validationState,
                    verifiedAt: userBinding.verifiedAt
                )
            }
            guard effectiveBinding.tool == tool,
                  profile.supportedModes.contains(effectiveBinding.gestureMode),
                  // A held button can only drive a tap through the Fn conversion below.
                  effectiveBinding.gestureMode == .hold || effectiveBinding.shortcut == .function
            else { return nil }
            return makePlan(
                binding: effectiveBinding,
                controlSource: controlSource
            )
        }

        guard let gesture = [preferredGesture, .hold, .toggle].compactMap({ $0 })
            .first(where: profile.supportedModes.contains) else { return nil }
        return makePlan(
            binding: VoiceToolUserBinding(
                tool: tool,
                shortcut: .function,
                gestureMode: gesture,
                source: .documentedDefault,
                validationState: .staged,
                verifiedAt: nil
            ),
            controlSource: controlSource
        )
    }

    private static func makePlan(
        binding: VoiceToolUserBinding,
        controlSource: OnboardingControlSource
    ) -> Self {
        // The remote only starts/stops a voice session (or holds a key), so a toggle binding
        // needs Mac-side Fn tap conversion.
        let fnTap = binding.gestureMode == .toggle &&
            binding.shortcut == .function
        return Self(
            binding: binding,
            controlSource: controlSource,
            fnTapModeEnabled: fnTap
        )
    }
}

/// What the guide shows for the chosen remote.
enum OnboardingRemotePictureKind: Equatable {
    case model(XiaomiRemoteModel)
    /// Nothing has been chosen, or the remote is not recognized.
    case placeholder

    static func resolve(
        source: OnboardingControlSource,
        selectedModel: XiaomiRemoteModel?,
        onboardingXiaomiModel: OnboardingXiaomiRemoteModel? = nil
    ) -> Self {
        guard source == .xiaomiRemote else { return .placeholder }
        switch onboardingXiaomiModel?.model ?? selectedModel {
        case .rc001?: return .model(.rc001)
        case .rc003?: return .model(.rc003)
        case .unknown?, nil: return .placeholder
        }
    }
}

enum OnboardingVoiceToolAvailability: String, Equatable, Hashable {
    case available
    case notInstalled
    case unknown
}

struct OnboardingInputSourceSnapshot: Equatable {
    let currentSourceID: String?
    let selectableSources: [SystemInputSource]
}

enum OnboardingVoiceToolVisibilityPolicy {
    static func visibleTools(
        availability: [OnboardingVoiceTool: OnboardingVoiceToolAvailability],
        builtInIsAvailable: Bool = false
    ) -> [OnboardingVoiceTool] {
        var tools: [OnboardingVoiceTool] = [.other, .vokie]
        if builtInIsAvailable { tools.insert(.builtIn, at: 0) }
        if availability[.typeless] == .available {
            tools.append(.typeless)
        }
        return tools
    }
}

enum OnboardingVoiceToolRuntimeState: String, Equatable, Hashable {
    case running
    case notRunning = "not_running"
    case unknown
    case notApplicable = "not_applicable"
}

enum OnboardingVoiceToolRuntimePolicy {
    static func requiresRunningApplication(for tool: OnboardingVoiceTool) -> Bool {
        switch VoiceToolAdapterProfile.profile(for: tool).installationProbe {
        case .applicationBundle, .publicURLScheme:
            return true
        case .none:
            return false
        }
    }
}

struct OnboardingCapabilities: Equatable {
    var bluetoothGranted = false
    var inputMonitoringGranted = false
    var accessibilityGranted = false
    var remoteConnected = false
    var remoteButtonObserved = false
    var audioReady = false
    var audioOutputSelected = false
    var voiceSessionStarted = false
    var voiceSamplesReceived = false
    var voiceSessionEnded = false
    var transcriptionAppeared = false
    var manualTranscriptInputObserved = false
    var testedRemoteButtonCount = 0
}

enum OnboardingAudioSelectionPolicy {
    static func isSupportedDevice(uid: String, name: String) -> Bool {
        uid == VirtualMicrophonePolicy.deviceUID || uid == "BlackHole2ch_UID" || name == "BlackHole 2ch"
    }

    static func isSupportedDeviceSelected(
        selectedUID: String,
        availableSupportedUIDs: some Sequence<String>
    ) -> Bool {
        !selectedUID.isEmpty && availableSupportedUIDs.contains(selectedUID)
    }
}

/// 音频页与完成页的音频门禁：遥控器在连接期间常驻输出引擎，所以要求设备已选中且持续 Ready。
///
/// 音频页停留期间由页面自己的临时租约启动输出引擎，与遥控器无关，因此没有遥控器时同样要求 Ready。
/// 离开该页后没有遥控器保持引擎，Mac 麦克风每次使用时才启动它，完成页只能要求设备仍然选中且可用。
enum OnboardingAudioReadinessPolicy {
    static func isSatisfied(
        audioOutputSelected: Bool,
        audioReady: Bool
    ) -> Bool {
        audioOutputSelected && audioReady
    }

    static func isSatisfiedAtCompletion(
        remoteAvailability: OnboardingRemoteAvailability,
        audioOutputSelected: Bool,
        audioReady: Bool
    ) -> Bool {
        if remoteAvailability == .noRemote { return audioOutputSelected }
        return isSatisfied(audioOutputSelected: audioOutputSelected, audioReady: audioReady)
    }
}

/// How the last page says to start the Mac's microphone.
enum OnboardingMacMicrophoneGuide: Equatable {
    /// No microphone is connected to this Mac.
    case noMicrophone
    /// The user turns it on, then speaks with the voice key.
    case voiceKey(VoiceGestureMode)
    /// A backup mode chosen earlier turns it on by itself.
    case automatic

    static func resolve(
        hasMicrophone: Bool,
        backupMode: BackupMicrophoneMode,
        gesture: VoiceGestureMode
    ) -> Self {
        guard hasMicrophone else { return .noMicrophone }
        switch backupMode {
        case .manual: return .voiceKey(gesture)
        case .onDemand, .alwaysOn: return .automatic
        }
    }
}

enum OnboardingTranscriptInputPolicy {
    private static let keyDownEventTypeRawValue: UInt = 10
    private static let hidSystemStateRawValue: Int64 = 1

    static func isConfirmedPhysicalKeyboardInput(
        eventTypeRawValue: UInt?,
        sourceStateID: Int64?,
        sourceUnixProcessID: Int64?
    ) -> Bool {
        guard eventTypeRawValue == keyDownEventTypeRawValue,
              sourceStateID == hidSystemStateRawValue,
              let sourceUnixProcessID,
              sourceUnixProcessID <= 0 else {
            return false
        }
        return true
    }
}

enum OnboardingVoiceStreamAction: Equatable {
    case ignore
    case recordRemoteVoiceButtonPress
    case beginVoiceAttempt
    case endVoiceAttempt
}

/// Decides what an `isStreaming` change means for the current onboarding step.
///
/// The end transition deliberately does not require `sourceAccepted`: the model
/// clears `activeVoiceSource` in the same update that publishes `isStreaming = false`,
/// so requiring the source again would drop the release and leave the attempt in
/// `.recording` forever.
enum OnboardingVoiceStreamPolicy {
    static func action(
        isStreaming: Bool,
        step: OnboardingStep,
        voiceSessionStarted: Bool,
        sourceAccepted: Bool
    ) -> OnboardingVoiceStreamAction {
        switch step {
        case .remote where isStreaming:
            return sourceAccepted ? .recordRemoteVoiceButtonPress : .ignore
        case .voiceTest:
            if isStreaming {
                return sourceAccepted ? .beginVoiceAttempt : .ignore
            }
            return voiceSessionStarted ? .endVoiceAttempt : .ignore
        default:
            return .ignore
        }
    }
}

enum OnboardingVoiceTranscriptVerificationPolicy {
    static func isVerified(
        transcriptionAppeared: Bool,
        manualInputObserved: Bool,
        attemptPhase: FirstUseVoiceAttemptPhase
    ) -> Bool {
        transcriptionAppeared &&
            !manualInputObserved &&
            attemptPhase == .passed
    }
}

enum OnboardingVoiceTestCompletionPolicy {
    static func canContinue(
        policyAllowsContinue: Bool,
        configurationConfirmed: Bool,
        requiresInputMethodAcknowledgment: Bool,
        inputMethodAcknowledged: Bool,
        verifiedTranscriptionAppeared: Bool,
        selectedVoiceToolRuntimeReady: Bool,
        automaticInputSourceReady: Bool = true
    ) -> Bool {
        policyAllowsContinue &&
            configurationConfirmed &&
            (!requiresInputMethodAcknowledgment || inputMethodAcknowledged) &&
            automaticInputSourceReady &&
            verifiedTranscriptionAppeared &&
            selectedVoiceToolRuntimeReady
    }
}

enum OnboardingCompletionConfigurationPolicy {
    static func canContinue(
        policyAllowsContinue: Bool,
        voiceConfigurationReady: Bool
    ) -> Bool {
        policyAllowsContinue && voiceConfigurationReady
    }
}

enum OnboardingCompletionRecoveryPolicy {
    static func recoveryStep(
        capabilityRecoveryStep: OnboardingStep?,
        voiceConfigurationReady: Bool
    ) -> OnboardingStep? {
        if let capabilityRecoveryStep { return capabilityRecoveryStep }
        return voiceConfigurationReady ? nil : .voiceTest
    }
}

enum OnboardingFlowPolicy {
    static func isPhysicalRemoteRecognized(
        at step: OnboardingStep,
        voiceConnectionReady: Bool,
        validatedHIDButtonObserved: Bool
    ) -> Bool {
        voiceConnectionReady || (step == .remote && validatedHIDButtonObserved)
    }

    static func shouldRequestRemoteReconnect(
        remoteConnected: Bool,
        remoteButtonObserved: Bool,
        recoveryRequested: Bool
    ) -> Bool {
        !remoteConnected && remoteButtonObserved && !recoveryRequested
    }

    static func canContinue(
        from step: OnboardingStep,
        voiceTool: OnboardingVoiceTool,
        remoteAvailability: OnboardingRemoteAvailability = .hasRemote,
        controlMethod: OnboardingControlMethod = .physicalRemote,
        capabilities: OnboardingCapabilities
    ) -> Bool {
        switch step {
        case .welcome:
            return true
        case .voiceTool:
            return voiceTool != .unselected
        case .remoteAvailability:
            return remoteAvailability != .unselected
        case .permissions:
            return isControlSelectionValid(
                remoteAvailability: remoteAvailability,
                controlMethod: controlMethod
            ) &&
                OnboardingPermissionRequirements.required(
                    remoteAvailability: remoteAvailability,
                    controlMethod: controlMethod,
                    voiceTool: voiceTool
                ).isSatisfied(by: capabilities)
        case .remote:
            return capabilities.remoteConnected && capabilities.remoteButtonObserved
        case .audio:
            return OnboardingAudioReadinessPolicy.isSatisfied(
                audioOutputSelected: capabilities.audioOutputSelected,
                audioReady: capabilities.audioReady
            )
        case .voiceTest:
            return capabilities.voiceSessionStarted &&
                capabilities.voiceSamplesReceived &&
                capabilities.voiceSessionEnded &&
                capabilities.transcriptionAppeared &&
                !capabilities.manualTranscriptInputObserved
        case .controls:
            return capabilities.testedRemoteButtonCount >= 3
        case .complete:
            return isControlSelectionValid(
                remoteAvailability: remoteAvailability,
                controlMethod: controlMethod
            ) &&
                OnboardingPermissionRequirements.required(
                    remoteAvailability: remoteAvailability,
                    controlMethod: controlMethod,
                    voiceTool: voiceTool
                ).isSatisfied(by: capabilities) &&
                (remoteAvailability == .noRemote || capabilities.remoteConnected) &&
                (voiceTool == .builtIn || OnboardingAudioReadinessPolicy.isSatisfiedAtCompletion(
                    remoteAvailability: remoteAvailability,
                    audioOutputSelected: capabilities.audioOutputSelected,
                    audioReady: capabilities.audioReady
                ))
        }
    }

    /// The page that repairs what the last page is missing.
    static func recoveryStep(
        voiceTool: OnboardingVoiceTool = .other,
        remoteAvailability: OnboardingRemoteAvailability = .hasRemote,
        controlMethod: OnboardingControlMethod = .physicalRemote,
        capabilities: OnboardingCapabilities
    ) -> OnboardingStep? {
        guard !canContinue(
            from: .complete,
            voiceTool: voiceTool,
            remoteAvailability: remoteAvailability,
            controlMethod: controlMethod,
            capabilities: capabilities
        ) else { return nil }
        if !isControlSelectionValid(
            remoteAvailability: remoteAvailability,
            controlMethod: controlMethod
        ) {
            return .remoteAvailability
        }
        if !OnboardingPermissionRequirements.required(
            remoteAvailability: remoteAvailability,
            controlMethod: controlMethod,
            voiceTool: voiceTool
        ).isSatisfied(by: capabilities) {
            return .permissions
        }
        if remoteAvailability != .noRemote, !capabilities.remoteConnected { return .remote }
        return .audio
    }

    static func isControlSelectionValid(
        remoteAvailability: OnboardingRemoteAvailability,
        controlMethod: OnboardingControlMethod
    ) -> Bool {
        switch remoteAvailability {
        case .hasRemote:
            return controlMethod == .physicalRemote
        case .noRemote:
            return controlMethod == .unselected
        case .unselected:
            return false
        }
    }
}

enum OnboardingLaunchPolicy {
    static func shouldStartRuntime(isComplete: Bool, step: OnboardingStep) -> Bool {
        isComplete || step.requiresRuntime
    }

    static func shouldShowMainWindow(
        isComplete: Bool,
        completedUpdate: Bool,
        openMainWindowAtLaunch: Bool
    ) -> Bool {
        !isComplete || completedUpdate || openMainWindowAtLaunch
    }
}

enum CompletedUpdatePermissionRepairPolicy {
    static func shouldOpenPermissions(
        isOnboardingComplete: Bool,
        completedUpdate: Bool,
        remoteAvailability: OnboardingRemoteAvailability = .hasRemote,
        voiceTool: OnboardingVoiceTool = .other,
        bluetoothGranted: Bool,
        inputMonitoringGranted: Bool,
        accessibilityGranted: Bool
    ) -> Bool {
        isOnboardingComplete &&
            completedUpdate &&
            !OnboardingPermissionRequirements.required(
                remoteAvailability: remoteAvailability,
                controlMethod: remoteAvailability == .noRemote ? .unselected : .physicalRemote,
                voiceTool: voiceTool
            ).isSatisfied(
                bluetoothGranted: bluetoothGranted,
                inputMonitoringGranted: inputMonitoringGranted,
                accessibilityGranted: accessibilityGranted
            )
    }
}
