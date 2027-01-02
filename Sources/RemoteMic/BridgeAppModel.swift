import AVFoundation
import AppKit
import Combine
import CoreAudio
import CoreBluetooth
import Foundation
import VoiceTyping

struct HIDPermissionSnapshot: Equatable {
    let inputMonitoringGranted: Bool
    let accessibilityGranted: Bool

    static var current: HIDPermissionSnapshot {
        HIDPermissionSnapshot(
            inputMonitoringGranted: HIDRemoteMonitor.isInputMonitoringGranted,
            accessibilityGranted: KeyboardInjector.isAccessibilityTrusted
        )
    }
}

enum HIDPermissionRecoveryPolicy {
    static func shouldReapplySettings(
        started: Bool,
        customMappingEnabled: Bool,
        voiceKeyMode: VoiceKeyMode = .function,
        voiceFnTapModeEnabled: Bool = false,
        softwareVoiceKeyHeld: Bool = false,
        previous: HIDPermissionSnapshot?,
        current: HIDPermissionSnapshot
    ) -> Bool {
        guard started,
              (
                  customMappingEnabled ||
                      voiceKeyMode.requiresAccessibility ||
                      voiceFnTapModeEnabled ||
                      softwareVoiceKeyHeld
              ),
              let previous
        else { return false }
        return previous != current
    }
}

enum HIDMappingRecoveryPolicy {
    static let retryDelays: [TimeInterval] = [0.5, 1, 2, 4, 8]

    static func shouldPreserveFnTapPreferenceAfterMappingFailure(
        hasMatchingServices: Bool
    ) -> Bool {
        !hasMatchingServices
    }

    static func retryDelay(
        forAttempt attempt: Int,
        started: Bool,
        readyBridgeCount: Int,
        hasMatchingServices: Bool
    ) -> TimeInterval? {
        guard started,
              readyBridgeCount > 0,
              !hasMatchingServices,
              retryDelays.indices.contains(attempt)
        else { return nil }
        return retryDelays[attempt]
    }

    /// 设备已经匹配、但它的 HID 服务还枚举不出来时的重试间隔。
    ///
    /// 与 `retryDelay` 共用同一组退避间隔，但不要求蓝牙桥已经 ready：设备已经匹配
    /// 本身就是它在位的证据，而重连时设备总是先于服务出现。如果第一次遇到
    /// `HID NATIVE MAPPING phase=prepare result=pending reason=no_service` 后不再重试，
    /// F5→Fn 映射就不会写回去，语音键的原生 F5 会直接进系统。
    static func deviceVerificationRetryDelay(
        forAttempt attempt: Int,
        started: Bool,
        hasMatchingServices: Bool
    ) -> TimeInterval? {
        guard started,
              !hasMatchingServices,
              retryDelays.indices.contains(attempt)
        else { return nil }
        return retryDelays[attempt]
    }

    /// 服务已经枚举出来、但写入后回读不一致时的重试间隔。
    ///
    /// 这一类的失败不能用 `hasMatchingServices` 当门槛：失败恰恰发生在服务存在、
    /// 系统瞬时多枚举出一份重复服务的时刻，重复服务几秒内就会消失。
    /// 不重试的话，按键会一直不被接管。
    static func verificationFailedRetryDelay(
        forAttempt attempt: Int,
        started: Bool
    ) -> TimeInterval? {
        guard started, retryDelays.indices.contains(attempt) else { return nil }
        return retryDelays[attempt]
    }
}

/// 系统唤醒后补写语音键映射的有限重试。
///
/// 语音键的 `F5 → Fn` 只由 `applyHIDSettings()` 写入，而该方法只在蓝牙桥从非
/// ready 进入 ready 时触发。唤醒时若链路没有发生跃迁（例如睡前本来就没就绪，
/// `RemoteWakeRecoveryPolicy` 会直接跳过唤醒重连），HID 服务虽然重新附着、普通键
/// 也重新中和，语音键却会一直保持原始 F5，第三方语音工具收不到 Fn。
///
/// 用户真正回来时（屏幕唤醒）是一个明确事件，这里不再依赖蓝牙状态，直接做有界补写。
enum VoiceFunctionMappingWakeRecoveryPolicy {
    /// 唤醒后 HID 服务可能晚于蓝牙就绪才枚举出来；四次尝试覆盖约 17.5 秒，
    /// 之后停止，不持续轮询。
    static let retryDelays: [TimeInterval] = [0.5, 2, 5, 10]

    /// `systemDidWake` 在睡眠期间每 40 秒左右会被维护性暗唤醒触发一次，屏幕并不点亮，
    /// 也没有用户操作。一次 5 小时的睡眠可以有约 500 次 `system_did_wake`，而
    /// `screen_did_wake` 只有十几次；只在系统唤醒上排程会让整夜产生上千次空写。
    ///
    /// 亮屏可能早于会话激活。等最后一个挂起原因解除再排程，避免首轮补写
    /// 在解锁前被取消。会话激活和系统唤醒都要排除屏幕仍关闭的情况。
    static func shouldSchedule(
        event: SystemAudioLifecycleEvent,
        started: Bool,
        customMappingEnabled: Bool,
        isSuspended: Bool,
        displayAsleep: Bool
    ) -> Bool {
        guard started, customMappingEnabled, !isSuspended else { return false }
        switch event {
        case .screenDidWake:
            return true
        case .systemDidWake, .sessionDidBecomeActive:
            return !displayAsleep
        default:
            return false
        }
    }

    /// 不在排程前用 `voiceFunctionMapper.isApplied` 提前判定：那个标记只描述
    /// 上一次写入，唤醒后系统可能已经重建了 HID 服务，标记仍是旧值。每次唤醒
    /// 都按真实枚举结果重写，四次跑满后停止。
    static func retryDelay(forAttempt attempt: Int, started: Bool) -> TimeInterval? {
        guard started, retryDelays.indices.contains(attempt) else { return nil }
        return retryDelays[attempt]
    }
}

/// The Mac microphone's voice session. Each stop carries its own generation so a
/// drain callback that arrives late cannot end a newer session.
struct MicrophoneVoiceLifecycle: Equatable {
    private(set) var isActive = false
    private(set) var isStopping = false
    private(set) var stopGeneration: UInt64 = 0

    mutating func start() {
        isActive = true
    }

    mutating func beginStop() -> UInt64? {
        guard isActive, !isStopping else { return nil }
        isStopping = true
        stopGeneration &+= 1
        return stopGeneration
    }

    mutating func completeStop(generation: UInt64) -> Bool {
        guard isActive, isStopping, stopGeneration == generation else { return false }
        isActive = false
        isStopping = false
        return true
    }

    mutating func reset() {
        stopGeneration &+= 1
        isActive = false
        isStopping = false
    }
}

private struct ManagedDefaultInputTransition {
    let virtualUID: String
    let fallbackUID: String
}

enum BluetoothVoiceStopPolicy {
    /// Remote stop ends capture but must not discard PCM already scheduled for playback.
    static func shouldFlushAudio(handledByFnTapMode _: Bool) -> Bool {
        false
    }

    /// The remote's 60-second timeout is not a physical Fn release: the target
    /// voice tool can remain in its hold-to-dictate state. Force one software
    /// Fn up only for that timeout, and only when the hardware-mapped key is not
    /// already managed by the software latch or the Fn-tap session.
    static func shouldForceHardwareVoiceKeyRelease(
        mode: VoiceKeyMode,
        fnTapEnabled: Bool,
        isHeldByLatch: Bool,
        reason: BluetoothVoiceStopReason?
    ) -> Bool {
        !fnTapEnabled &&
            !isHeldByLatch &&
            mode.usesHardwareMapping &&
            reason == .remoteTimeout
    }
}

enum VoiceKeyPendingDownPolicy {
    static func shouldRejectStart(
        streaming: Bool,
        pendingDown: Bool
    ) -> Bool {
        streaming && pendingDown
    }
}

/// 语音键软件按下失败的具体阶段。
///
/// 诊断日志只写一个 `voice_key_press_failed` 时，现场无法区分是待定按键没
/// 清掉、输入法准备失败，还是辅助功能没生效。这里把内部各个失败分支映射成稳定
/// reason，只影响诊断，不改变任何按键行为。
enum VoiceKeyPressFailure: String {
    case pendingDown = "voice_key_pending_down"
    case sourcePrepare = "voice_key_source_prepare_failed"
    case injectDenied = "voice_key_inject_denied"
    case injectFailed = "voice_key_inject_failed"
}

/// 诊断日志只写一个 `bluetooth_unavailable` 时，关闭、权限拒绝、系统重置和
/// 未初始化会合并成同一条。这里按 `BluetoothBridgeState` 的状态键拆开，只影响
/// 诊断 reason，不改变连接行为。
enum BluetoothUnavailableReason {
    static func reason(forStatusKey key: String) -> String {
        switch key {
        case "bluetooth.status.off": return "bluetooth_powered_off"
        case "bluetooth.status.permission_denied": return "bluetooth_permission_denied"
        case "bluetooth.status.unsupported": return "bluetooth_unsupported"
        case "bluetooth.status.resetting": return "bluetooth_resetting"
        case "bluetooth.status.initializing": return "bluetooth_initializing"
        default: return "bluetooth_unavailable"
        }
    }
}

struct CommandVoiceActivationAudioBuffer {
    private let maximumSampleCount: Int
    private var samples: [Int16] = []
    private(set) var isWaiting = false

    init(maximumSampleCount: Int = 8_000) {
        self.maximumSampleCount = maximumSampleCount
    }

    var bufferedSampleCount: Int {
        samples.count
    }

    mutating func begin() {
        samples.removeAll(keepingCapacity: true)
        isWaiting = true
    }

    mutating func appendIfWaiting(_ newSamples: [Int16]) -> Bool {
        guard isWaiting else { return false }
        samples.append(contentsOf: newSamples)
        if samples.count > maximumSampleCount {
            samples.removeFirst(samples.count - maximumSampleCount)
        }
        return true
    }

    mutating func drain() -> [Int16] {
        guard isWaiting else { return [] }
        isWaiting = false
        defer { samples.removeAll(keepingCapacity: true) }
        return samples
    }

    mutating func cancel() {
        isWaiting = false
        samples.removeAll(keepingCapacity: true)
    }
}

/// PCM from later physical presses belongs to its own ATVV operation while
/// the preceding press is waiting for the virtual microphone.
struct BluetoothVoiceStartupQueue {
    struct Entry {
        let diagnostic: ATVVAudioDiagnostics
        var samples: [Int16] = []
        var stopReason: BluetoothVoiceStopReason?
    }

    private(set) var entries: [Entry] = []
    private let maximumSamples: Int

    init(maximumSamples: Int = AudioConfigurationRetryPolicy.bluetoothStartupBufferSampleCount) {
        self.maximumSamples = maximumSamples
    }

    mutating func begin(_ diagnostic: ATVVAudioDiagnostics) -> Bool {
        guard entries.count < 8, entries.last?.diagnostic !== diagnostic else { return false }
        entries.append(Entry(diagnostic: diagnostic))
        return true
    }

    /// A nil result means this packet belongs to another operation.
    mutating func append(_ samples: [Int16], to diagnostic: ATVVAudioDiagnostics?) -> Bool? {
        guard let index = entries.indices.last, entries[index].diagnostic === diagnostic,
              entries[index].stopReason == nil else { return nil }
        let sampleCount = entries.reduce(0) { $0 + $1.samples.count }
        guard samples.count <= maximumSamples - sampleCount else { return false }
        entries[index].samples.append(contentsOf: samples)
        return true
    }

    mutating func stop(_ diagnostic: ATVVAudioDiagnostics?, reason: BluetoothVoiceStopReason) -> Bool {
        guard let index = entries.indices.last, entries[index].diagnostic === diagnostic else { return false }
        entries[index].stopReason = reason
        return true
    }

    mutating func takeFirst() -> Entry? {
        guard !entries.isEmpty else { return nil }
        return entries.removeFirst()
    }

    mutating func cancelLast(_ diagnostic: ATVVAudioDiagnostics?) -> Entry? {
        guard entries.last?.diagnostic === diagnostic, !entries.isEmpty else { return nil }
        return entries.removeLast()
    }
}

enum VoiceSamplePresentationPolicy {
    static func shouldPublishReceipt(
        hasReceivedSamples: Bool,
        sampleCount: Int
    ) -> Bool {
        sampleCount > 0 && !hasReceivedSamples
    }
}

struct AudioRecoveryCoalescingState {
    private(set) var pendingEventCount = 0
    private(set) var includesHardwareChange = false

    mutating func recordEvent(reason: String) {
        pendingEventCount += 1
        if reason == "hardware_change" {
            includesHardwareChange = true
        }
    }

    mutating func consumePendingEvents() -> (count: Int, includesHardwareChange: Bool) {
        let result = (pendingEventCount, includesHardwareChange)
        pendingEventCount = 0
        includesHardwareChange = false
        return result
    }

    mutating func reset() {
        pendingEventCount = 0
        includesHardwareChange = false
    }
}

enum AudioConfigurationCompletionPolicy {
    static func reportsReady(configured: Bool, readyNow: Bool) -> Bool {
        configured && readyNow
    }
}

enum AudioRecoveryBackoffPolicy {
    static let retryDelays: [TimeInterval] = [2, 4, 8]

    static func retryDelay(forRetry retry: Int) -> TimeInterval? {
        guard retry >= 0, retryDelays.indices.contains(retry) else { return nil }
        return retryDelays[retry]
    }
}

struct AudioRecoveryBackoffState {
    private(set) var retryCount = 0

    mutating func nextRetryDelay() -> TimeInterval? {
        guard let delay = AudioRecoveryBackoffPolicy.retryDelay(forRetry: retryCount) else {
            return nil
        }
        retryCount += 1
        return delay
    }

    mutating func reset() {
        retryCount = 0
    }

    var exhausted: Bool {
        AudioRecoveryBackoffPolicy.retryDelay(forRetry: retryCount) == nil
    }
}

struct BluetoothVoiceTailSnapshot: Equatable {
    let sampleCount: Int
    let durationMilliseconds: Int
    let nonZeroSampleCount: Int
    let peak: Int
    let rms: Int
    let finalWindowSampleCount: Int
    let finalWindowDurationMilliseconds: Int
    let finalWindowNonZeroSampleCount: Int
    let finalWindowPeak: Int
    let finalWindowRMS: Int
    let lastAudioAgeMilliseconds: Int?
    /// 整段会话（不是尾部窗口）的样本数与峰值 / RMS。
    let sessionSampleCount: Int
    let sessionPeak: Int
    let sessionRMS: Int
    /// 与 `BluetoothVoiceTailDiagnostics.sessionLevelThresholdsDBFS` 一一对应的占比（%）。
    let sessionLevelPercents: [Double]
}

struct BluetoothVoiceTailDiagnostics {
    static let sampleRate = 16_000
    static let maximumSampleCount = 4_800
    /// 整段电平分布的门槛（dBFS）。不引入任何语音检测规则：只回答
    /// 「这段音频里有多大比例的样本落在这个电平以上」。
    static let sessionLevelThresholdsDBFS = [-20, -30, -40, -50, -60]

    private static let sessionLevelThresholdMagnitudes: [Int] = sessionLevelThresholdsDBFS.map {
        max(1, Int((32_767.0 * pow(10, Double($0) / 20)).rounded()))
    }

    private var recentSamples: [Int16] = []
    private var lastAudioUptime: TimeInterval?
    private var sessionSampleCount = 0
    private var sessionPeak = 0
    private var sessionSquareSum = 0.0
    private var sessionAboveCounts = [Int](repeating: 0, count: sessionLevelThresholdsDBFS.count)

    mutating func reset() {
        recentSamples.removeAll(keepingCapacity: true)
        lastAudioUptime = nil
        sessionSampleCount = 0
        sessionPeak = 0
        sessionSquareSum = 0
        sessionAboveCounts = [Int](repeating: 0, count: Self.sessionLevelThresholdsDBFS.count)
    }

    mutating func append(_ samples: [Int16], at uptime: TimeInterval) {
        guard !samples.isEmpty else { return }
        lastAudioUptime = uptime
        accumulateSessionMetrics(samples)
        if samples.count >= Self.maximumSampleCount {
            recentSamples = Array(samples.suffix(Self.maximumSampleCount))
            return
        }
        let overflow = max(0, recentSamples.count + samples.count - Self.maximumSampleCount)
        if overflow > 0 {
            recentSamples.removeFirst(overflow)
        }
        recentSamples.append(contentsOf: samples)
    }

    private mutating func accumulateSessionMetrics(_ samples: [Int16]) {
        sessionSampleCount += samples.count
        for sample in samples {
            let magnitude = abs(Int(sample))
            if magnitude > sessionPeak { sessionPeak = magnitude }
            let value = Double(sample)
            sessionSquareSum += value * value
            for (index, threshold) in Self.sessionLevelThresholdMagnitudes.enumerated()
            where magnitude >= threshold {
                sessionAboveCounts[index] += 1
            }
        }
    }

    func snapshot(at stopUptime: TimeInterval) -> BluetoothVoiceTailSnapshot {
        var metrics = AudioSignalMetrics()
        metrics.append(recentSamples)
        let finalWindowSamples = Array(recentSamples.suffix(Self.sampleRate / 10))
        var finalWindowMetrics = AudioSignalMetrics()
        finalWindowMetrics.append(finalWindowSamples)
        let sessionRMS = sessionSampleCount > 0
            ? Int((sessionSquareSum / Double(sessionSampleCount)).squareRoot().rounded())
            : 0
        let sessionPercents = sessionAboveCounts.map { count -> Double in
            guard sessionSampleCount > 0 else { return 0 }
            return Double(count) / Double(sessionSampleCount) * 100
        }
        return BluetoothVoiceTailSnapshot(
            sampleCount: metrics.sampleCount,
            durationMilliseconds: metrics.sampleCount * 1_000 / Self.sampleRate,
            nonZeroSampleCount: metrics.nonZeroSampleCount,
            peak: metrics.peak,
            rms: metrics.rms,
            finalWindowSampleCount: finalWindowMetrics.sampleCount,
            finalWindowDurationMilliseconds:
                finalWindowMetrics.sampleCount * 1_000 / Self.sampleRate,
            finalWindowNonZeroSampleCount: finalWindowMetrics.nonZeroSampleCount,
            finalWindowPeak: finalWindowMetrics.peak,
            finalWindowRMS: finalWindowMetrics.rms,
            lastAudioAgeMilliseconds: lastAudioUptime.map {
                max(0, Int(((stopUptime - $0) * 1_000).rounded()))
            },
            sessionSampleCount: sessionSampleCount,
            sessionPeak: sessionPeak,
            sessionRMS: sessionRMS,
            sessionLevelPercents: sessionPercents
        )
    }

    /// 把 16 bit 幅度换算成 dBFS 文本，供日志直接判读。
    static func decibelsText(_ magnitude: Int) -> String {
        guard magnitude > 0 else { return "none" }
        return String(format: "%.1f", 20 * log10(Double(magnitude) / Double(Int16.max)))
    }
}

private enum RecordingPlaybackOperationError: Error {
    case playerRejected
}

private enum RecordingPlaybackStage: String {
    case resolveAsset = "resolve_asset"
    case initializePlayer = "initialize_player"
    case preparePlayer = "prepare_player"
    case startPlayback = "start_playback"
}

enum VoiceKeyCompatibilityWarning: Equatable {
    case karabiner
    case otherInputTool

    var messageKey: String {
        switch self {
        case .karabiner:
            return "connection.voice_key_compatibility.karabiner_detail"
        case .otherInputTool:
            return "connection.voice_key_compatibility.other_detail"
        }
    }
}

final class BridgeAppModel: NSObject, ObservableObject, XiaomiBluetoothBridgeDelegate, AVAudioPlayerDelegate {
    let settings: AppSettings
    let loginItemService: LoginItemService

    @Published private(set) var connectionStatus = LocalizedMessage("bluetooth.status.initializing")
    @Published private(set) var hidStatus = LocalizedMessage("button_mapping.status.disabled")
    @Published private(set) var audioStatus = LocalizedMessage("audio.output.none_selected")
    @Published private(set) var isRemoteVoiceRecoveryInFlight = false
    @Published private(set) var isStreaming = false
    @Published private(set) var voiceSessionWarningLevel: VoiceSessionWarningLevel = .none
    @Published private(set) var isConnected = false
    @Published private(set) var activeRemoteButtons = Set<RemoteButton>()
    @Published private(set) var buttonGestureLearningStatus = RemoteButtonGestureLearningStatus()
    @Published private(set) var buttonGestureLearningResult: RemoteButtonGestureLearningResult?
    @Published private(set) var lastRemoteButtonPress: RemoteButton?
    /// 与 `lastRemoteButtonPress` 同时更新，供 Onboarding 判断按键来自哪只小米遥控器。
    @Published private(set) var lastRemoteButtonPressProfileID: UUID?
    @Published private(set) var connectedRemoteProfileIDs = Set<UUID>()
    @Published private(set) var remoteBatteryLevels: [UUID: Int] = [:]
    @Published private(set) var remotePowerStates: [UUID: RemotePowerState] = [:]
    private var pendingRemoteBatteryLevels: [UUID: Int] = [:]
    private var pendingRemotePowerStates: [UUID: RemotePowerState] = [:]
    private var pendingRemoteModels: [UUID: XiaomiRemoteModel] = [:]
    @Published private(set) var remoteButtonReadiness: [UUID: RemoteFunctionReadiness] = [:]
    private var lastLoggedCardStatuses: [UUID: RemoteDeviceCardStatus] = [:]
    private var lastLoggedCardReadiness: [UUID: RemoteCardReadinessSnapshot] = [:]
    private var cardStatusOperation: UInt64 = 0
    private var screenshotCardStatuses: [UUID: RemoteDeviceCardStatus] = [:]
    private var screenshotCardStatusDisplayOverrides: [UUID: RemoteDeviceCardStatusDisplay] = [:]
    @Published private(set) var remoteSystemDeviceNames: [UUID: String] = [:]
    @Published private(set) var audioDevices: [AudioDeviceInfo] = []
    @Published private(set) var macMicrophoneDevices: [AudioDeviceInfo] = []
    @Published private(set) var macMicrophoneState: MacMicrophoneSessionState = .idle
    @Published private(set) var macMicrophoneEnabled = false
    private let macMicrophoneVoiceKeyMonitor = MacMicrophoneVoiceKeyMonitor()
    private var macMicrophoneMonitoredMode: VoiceKeyMode?
    private var macMicrophoneMonitoredGesture: VoiceGestureMode?
    private let macMicrophoneCapture = MacMicrophoneCapture()
    private let macMicrophoneHotKey = MacMicrophoneShortcut()
    private var macMicrophoneShortcutSubscription: AnyCancellable?
    private var macMicrophoneDrainCompletion: ((Bool) -> Void)?
    @Published private(set) var backupMicrophoneStatus: BackupMicrophoneStatus = .off
    private enum BackupMicrophoneCaptureState { case idle, starting, running }
    private let backupMicrophoneCapture = MacMicrophoneCapture()
    private let backupMicrophoneProbeQueue = DispatchQueue(label: "ClickMic.backupMicrophone.probe", qos: .userInitiated)
    private var backupMicrophoneRouting = BackupMicrophoneRouting()
    private var backupMicrophoneTimer: DispatchSourceTimer?
    private var backupMicrophoneProbeInFlight = false
    private var backupMicrophoneCaptureState: BackupMicrophoneCaptureState = .idle
    private var backupMicrophoneOperationID: UInt64 = 1_000_000
    private let microphoneLeveler = MicrophoneLeveler()
    private let backupMicrophoneLeveler = MicrophoneLeveler()
    private var backupMicrophoneCaptureUID = ""
    private var backupMicrophoneFailure: MacMicrophoneFailure?
    private var backupMicrophoneFailureCount = 0
    private var backupMicrophoneRetryAt: TimeInterval = 0
    private var backupMicrophoneConsumers: [String] = []
    private var backupMicrophoneFeedPaused = false
    private var backupMicrophonePermissionRequested = false
    private var backupMicrophoneOutputRequestedAt: TimeInterval = 0
    private lazy var macMicrophoneSession: MacMicrophoneSessionController = {
        let session = MacMicrophoneSessionController(
            isBusy: { [weak self] in
                guard let self else { return true }
                return self.isStreaming || self.systemAudioSuspensionState.isSuspended ||
                    self.pendingBluetoothVoiceStartIdentifier != nil ||
                    self.microphoneVoice.isStopping ||
                    self.voiceKeyLatch.isHeld || self.voiceFnTapSession.requiresCleanupBeforeMapping
            },
            prepare: { [weak self] completion in self?.prepareMacMicrophone(completion: completion) },
            startCapture: { [weak self] completion in self?.startMacMicrophoneCapture(completion: completion) },
            stopCapture: { [weak self] completion in
                guard let self else { completion(); return }
                self.macMicrophoneCapture.stop(completion: completion)
            },
            drain: { [weak self] completion in
                guard let self, self.microphoneVoice.isActive else { completion(true); return }
                self.macMicrophoneDrainCompletion = completion
                self.stopMicrophoneVoice()
            },
            finish: { [weak self] in self?.releaseVirtualAudioOutputIfUnused(reason: "mac_microphone_stopped") }
        )
        session.onStateChange = { [weak self, weak session] state in
            guard let self, let session else { return }
            self.macMicrophoneState = state
            self.macMicrophoneEnabled = session.isEnabled
            if !session.isEnabled { self.macMicrophoneVoiceKeyMonitor.stop() }
        }
        return session
    }()
    @Published private(set) var isAudioOutputReady = false
    @Published private(set) var hasReceivedCurrentVoiceSamples = false
    @Published private(set) var activeVoiceSource: UsageEventSource?
    @Published private(set) var voiceShortcutStatus = LocalizedMessage("voice_button.status.preparing")
    @Published private(set) var automaticInputSourceSwitchFailed = false
    @Published private(set) var voiceKeyCompatibilityWarning: VoiceKeyCompatibilityWarning?
    @Published private(set) var transcriptRecords: [TranscriptRecord] = []
    @Published private(set) var recordingAssets: [RecordingAssetManifest] = []
    @Published private(set) var recordingPlaybackError: RecordingPlaybackFailure?
    @Published private(set) var recordingPlaybackAssetID: UUID?
    @Published private(set) var isRecordingPlaybackPlaying = false

    private let transcriptArchiveStore: TranscriptArchiveStore
    private let recordingAssetStore: RecordingAssetStore
    private let transcriptArchiveOperationQueue = DispatchQueue(
        label: "RemoteMic.transcriptArchive.operations",
        qos: .utility
    )
    private let recordingPlaybackDiagnosticQueue = DispatchQueue(
        label: "RemoteMic.recordingPlayback.diagnostics",
        qos: .utility
    )
    private let audioOutput = VirtualAudioOutput()
    private let actionSender: (
        ButtonAction,
        CustomKeyboardShortcut?,
        Int?,
        CustomApplicationProfile?,
        @escaping (Bool) -> Void
    ) -> Bool
    private let appearanceToggle: SystemAppearanceController.Toggle
    private let appearanceAuthorizationRequest: SystemAppearanceController.AuthorizationRequest
    private let customApplicationURLResolver: (String) -> URL?
    private var recordingPlayback: AVAudioPlayer?

    func isOnboardingControlSourceConnected(_ source: OnboardingControlSource) -> Bool {
        isOnboardingControlSourceConnected(source, xiaomiModel: nil)
    }

    func isOnboardingControlSourceConnected(
        _ source: OnboardingControlSource,
        xiaomiModel: OnboardingXiaomiRemoteModel?
    ) -> Bool {
        switch source {
        case .xiaomiRemote:
            if let xiaomiModel {
                guard let profileID = profileID(forXiaomiModel: xiaomiModel) else { return false }
                return connectedRemoteProfileIDs.contains(profileID)
            }
            return connectedRemoteProfileIDs.contains { profileID in
                settings.remoteDeviceProfiles.contains { $0.id == profileID }
            }
        case .unselected:
            return false
        }
    }

    var connectedOnboardingXiaomiModels: Set<OnboardingXiaomiRemoteModel> {
        Set(settings.remoteDeviceProfiles.compactMap { profile in
            guard connectedRemoteProfileIDs.contains(profile.id) else { return nil }
            switch profile.model {
            case .rc001: return .rc001
            case .rc003: return .rc003
            default: return nil
            }
        })
    }

    /// 选择型号时要操作的档案：已连接优先，其次当前选中，最后第一个匹配档案。
    func profileID(forXiaomiModel model: OnboardingXiaomiRemoteModel) -> UUID? {
        let matches = settings.remoteDeviceProfiles.filter { $0.model == model.model }
        if let connected = matches.first(where: { connectedRemoteProfileIDs.contains($0.id) }) {
            return connected.id
        }
        if let selected = matches.first(where: { $0.id == settings.selectedRemoteProfileID }) {
            return selected.id
        }
        return matches.first?.id
    }

    /// 当前蓝牙语音会话对应的档案；没有活跃会话时为 nil。
    var activePhysicalVoiceProfileID: UUID? {
        guard bluetoothVoiceActive,
              let identifier = activeBluetoothVoiceDeviceIdentifier
        else { return nil }
        return settings.profileID(forBluetoothIdentifier: identifier)
    }

    var activePhysicalVoiceControlSource: OnboardingControlSource? {
        if bluetoothVoiceActive { return .xiaomiRemote }
        return nil
    }

    /// Onboarding 已选定小米型号时，HID/语音路由必须锁定在该型号。
    /// 完成后或未选择型号时不改变现有运行时行为。
    private var isOnboardingXiaomiSelectionLocked: Bool {
        settings.onboardingCompletedVersion == 0 &&
            settings.onboardingControlSource == .xiaomiRemote &&
            settings.onboardingXiaomiRemoteModel != nil
    }

    private func onboardingXiaomiDisposition(
        for profileID: UUID,
        selectedModel: OnboardingXiaomiRemoteModel
    ) -> OnboardingXiaomiEventDisposition {
        let profileModel = settings.remoteDeviceProfiles.first { $0.id == profileID }?.model
        return OnboardingXiaomiEventPolicy.disposition(
            profileModel: profileModel,
            selectedModel: selectedModel,
            controlSource: settings.onboardingControlSource
        )
    }

    private func shouldAdoptOnboardingXiaomiProfile(
        _ candidateProfileID: UUID,
        selectedModel: OnboardingXiaomiRemoteModel
    ) -> Bool {
        let profileModel = settings.remoteDeviceProfiles.first {
            $0.id == candidateProfileID
        }?.model
        return OnboardingXiaomiEventPolicy.shouldAdoptSelection(
            profileModel: profileModel,
            selectedModel: selectedModel,
            selectedModelProfileExists: profileID(forXiaomiModel: selectedModel) != nil,
            controlSource: settings.onboardingControlSource
        )
    }
    private let voiceFunctionMapper = RemoteVoiceFunctionMapper()
    private let remoteNativeKeyMapper = RemoteNativeKeyMapper()
    /// Keyboards whose keys do something else.
    let keyboards: KeyboardController
    private lazy var preferredInputSourceMonitor = PreferredInputSourceMonitor(
        automaticTarget: { [weak self] in
            guard let self,
                  self.settings.voiceInputTool == .other,
                  self.settings.automaticInputSourceSwitchEnabled
            else { return nil }
            // Enabled without a target is unavailable: an empty target fails
            // preparation and blocks software triggers instead of silently
            // sending the voice key without switching.
            return AutomaticInputSourceTarget(
                inputSourceID: self.settings.automaticInputSourceTargetID ?? "",
                restoresPrevious: self.settings.restorePreviousInputSourceEnabled
            )
        }
    )
    private lazy var voiceInputDestinationCoordinator = VoiceInputDestinationCoordinator(
        onStateChange: { [weak self] state in
            self?.handleVoiceInputDestinationState(state)
        }
    )
    /// 遥控器鼠标移动时显示在光标周围的定位圈。
    private lazy var mouseCursorIndicator = MouseCursorIndicatorController(
        isEnabled: { [weak self] in self?.settings.mouseCursorIndicatorEnabled ?? false },
        logger: { AppLogger.shared.write($0) }
    )
    /// 鼠标移动引擎：遥控器按键触发的移动都从这里开始/结束。
    private lazy var mousePointerMotion = MousePointerMotionController(
        engine: MousePointerMotionEngine(dependencies: .init(
            cursorMoved: { [weak self] in
                // 引擎在自己的串行队列上回调；定位圈是 AppKit 视图，必须在主线程创建和更新。
                DispatchQueue.main.async { [weak self] in
                    self?.mouseCursorIndicator.show()
                }
            }
        ))
    )
    /// 只有成功移动后的短暂窗口内，OK 才改为单击；编辑器打开时不抢占 OK。
    private lazy var mouseClickOnOK = MouseClickOnOKController(
        isEnabled: { [weak self] in
            guard let self else { return false }
            return self.settings.mouseClickOnOKEnabled
        },
        lastSuccessfulMoveAt: { [weak self] in self?.mousePointerMotion.lastSuccessfulMoveAt },
        postClick: { KeyboardInjector.postLeftClick() },
        logger: { AppLogger.shared.write($0) }
    )
    private lazy var voiceFnTapSession = VoiceFnTapSessionController(
        destinationReadiness: { [weak self] completion in
            self?.voiceInputDestinationCoordinator.waitUntilReady(completion: completion) ?? .immediate
        },
        setFunctionKeyPressed: { KeyboardInjector.setFunctionKeyPressed($0) },
        performCustomTrigger: { [weak self] in
            guard let self else { return nil }
            let plan = self.settings.voiceInputTool.triggerPlan(
                mode: self.settings.voiceInputMode,
                customShortcut: self.settings.voiceTriggerShortcut
            )
            guard let shortcut = plan.startShortcut else { return nil }
            AppLogger.shared.write(
                "VOICE FN TAP trigger=custom phase=requested " +
                    "has_function=\(shortcut.modifierFlags.contains(.function)) " +
                    "modifier_count=\(shortcut.activeModifierCount) " +
                    "modifier_chord=\(shortcut.isModifierChord)"
            )
            let submitted = KeyboardInjector.sendVoiceTrigger(shortcut)
            AppLogger.shared.write(
                "VOICE FN TAP trigger=custom phase=completed " +
                    "result=\(submitted ? "submitted" : "failed") target_response=unknown"
            )
            return submitted
        },
        performCustomTriggerHold: { [weak self] pressed in
            guard let self,
                  self.settings.voiceInputTool == .other,
                  let shortcut = self.settings.voiceTriggerShortcut
            else { return false }
            return KeyboardInjector.setVoiceTriggerPressed(shortcut, isPressed: pressed)
        },
        customTriggerUsesHold: { [weak self] in
            guard let self else { return false }
            return self.settings.voiceInputTool == .other &&
                self.settings.voiceTriggerShortcut != nil
        },
        customTriggerStopsWithFunctionKey: { [weak self] in
            guard let self else { return true }
            return self.settings.voiceInputTool.triggerPlan(
                mode: self.settings.voiceInputMode,
                customShortcut: self.settings.voiceTriggerShortcut
            ).stopsWithFunctionKey
        },
        enqueueAudio: { [weak self] samples in
            self?.enqueueVoiceFnTapAudio(samples)
        },
        drainAudio: { [weak self] operationID, completion in
            guard let self else {
                completion()
                return
            }
            self.audioOutput.endSessionAfterDraining(
                source: "voice_fn_tap",
                operationID: operationID
            ) { outcome in
                AppLogger.shared.write(
                    "VOICE FN TAP playback_stop operation_id=\(operationID) " +
                        "phase=completed result=\(outcome.rawValue)"
                )
                self.preferredInputSourceMonitor.finishAfterAudioDrain(
                    reason: "voice_fn_tap_stop"
                )
                completion()
            }
        },
        onFailure: { [weak self] failure in
            self?.handleVoiceFnTapFailure(failure)
        },
        onSessionIdle: { [weak self] in
            self?.notifyVoiceFnTapCleanupStateChanged()
        },
        logger: { AppLogger.shared.write($0) }
    )

    /// ClickMic turns speech into text itself, without another app.
    var usesBuiltInVoiceTyping: Bool { settings.voiceInputTool == .builtIn }
    /// Without it, nothing that is said arrives anywhere.
    var needsVirtualMicrophone: Bool { !usesBuiltInVoiceTyping }
    /// With ClickMic's own voice typing, the virtual microphone is an extra for other apps.
    var offersVirtualMicrophone: Bool { needsVirtualMicrophone || hasCompatibleVoiceOutputDevice }
    /// Tests and pictures choose this, everybody else depends on the version of macOS.
    var seesRecordingApps = CoreAudioDeviceCatalog.tellsWhichAppsRecord
    /// An app that records from the virtual microphone hears the microphone of this Mac whenever the
    /// remote is not speaking. ClickMic's own voice typing makes no difference to these apps.
    var backupMicrophoneFeedsApps: Bool {
        let output = audioDevices.first { $0.uid == settings.selectedAudioDeviceUID }
        return seesRecordingApps && output.map { VoiceOutputDevicePolicy.hasCompatibleDevice(in: [$0]) } == true
    }
    /// Somebody has to say when to speak with the microphone of this Mac: ClickMic's own voice typing
    /// has no other sign, and older versions of macOS don't tell that an app is recording.
    var macMicrophoneNeedsVoiceKey: Bool { usesBuiltInVoiceTyping || !seesRecordingApps }
    /// ClickMic's own voice typing has nothing it could write down.
    var needsSpeechLanguage: Bool { usesBuiltInVoiceTyping && onMain { self.builtInVoiceTyping.readyLanguages.isEmpty } }
    private var voiceButtonReadyKey: String {
        usesBuiltInVoiceTyping
            ? "voice_button.status.built_in_enabled" : "voice_button.status.\(settings.voiceKeyMode.rawValue)_enabled"
    }
    /// The current voice session goes to ClickMic's own voice typing.
    private var builtInVoiceSessionActive = false
    private var builtInVoiceTypingWasUsed = false
    /// Pictures of the settings page use example languages.
    @MainActor var makeSpeechEngines: @MainActor () -> [any SpeechEngine] = { SpeechEngines.all() }

    /// Everything here already runs on the main thread. This tells the compiler.
    private func onMain<T: Sendable>(_ body: @MainActor () -> T) -> T {
        MainActor.assumeIsolated { body() }
    }

    private func wakeUpBuiltInVoiceTyping() {
        guard started, usesBuiltInVoiceTyping else { return }
        onMain { self.builtInVoiceTyping.wakeUp() }
    }

    /// A language is on its way to this Mac, and this process is the one that downloads it.
    @MainActor var isDownloadingLanguage: Bool {
        builtInVoiceTypingWasUsed && builtInVoiceTyping.libraries.contains { $0.downloading != nil }
    }

    @MainActor private(set) lazy var builtInVoiceTyping: BuiltInVoiceTyping = {
        builtInVoiceTypingWasUsed = true
        let voiceTyping = makeBuiltInVoiceTyping()
        voiceTyping.onText = { [weak self] utterance, text, endedAt in
            self?.archiveCapturedTranscript(CapturedTranscript(
                sessionID: utterance.sessionID,
                startedAt: utterance.startedAt,
                endedAt: endedAt,
                applicationName: utterance.application?.applicationName ?? "",
                bundleIdentifier: utterance.application?.bundleIdentifier ?? "",
                source: utterance.source,
                text: text
            ))
        }
        voiceTyping.onNothingToKeep = { [weak self] utterance in
            // Also if History was turned off a moment ago.
            guard let self else { return }
            self.recordingAssetCoordinator.forget(sessionID: utterance.sessionID)
            self.refreshRecordingAssets()
        }
        voiceTypingChoicesCancellable = settings.$voiceTyping
            .map { [$0.engine.rawValue] + $0.languages.map(\.rawValue) }
            .removeDuplicates()
            .dropFirst()
            // The setting has its new value only after this message.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.started, self.usesBuiltInVoiceTyping else { return }
                self.onMain { self.builtInVoiceTyping.choicesChanged() }
            }
        // The other pages show whether there is a language. Each step of a download would be too much for them.
        voiceTypingLanguagesCancellable = Publishers.MergeMany(voiceTyping.libraries.map { library in
            library.$states.map { $0.filter { if case .installed = $0.value { true } else { false } }.keys.map(\.rawValue).sorted() }
                .removeDuplicates().dropFirst().map { _ in }
        })
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.objectWillChange.send() }
        return voiceTyping
    }()
    private var voiceTypingChoicesCancellable: AnyCancellable?
    private var voiceTypingLanguagesCancellable: AnyCancellable?

    /// What was spoken last with ClickMic's own voice typing can be copied until ClickMic quits.
    var canCopyLastSpokenText: Bool {
        builtInVoiceTypingWasUsed && onMain { self.builtInVoiceTyping.lastText != nil }
    }

    func copyLastSpokenText() {
        guard canCopyLastSpokenText else { return }
        onMain { self.builtInVoiceTyping.copyLastText() }
    }

    private func notifyVoiceFnTapCleanupStateChanged() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }
    private lazy var transcriptCaptureCoordinator = TranscriptCaptureCoordinator(
        isEnabled: { [weak self] in
            guard let self else { return false }
            return self.settings.localTranscriptHistoryEnabled &&
                !self.settings.localTranscriptAllowedBundleIdentifiers.isEmpty
        },
        snapshot: { [weak self] in
            guard let policy = self?.settings.transcriptAccessPolicy else { return nil }
            return TranscriptCaptureSnapshot.system(mayRead: policy.isAllowed(bundleIdentifier:))
        },
        onCapture: { [weak self] capture in
            self?.archiveCapturedTranscript(capture)
        }
    )
    private lazy var recordingAssetCoordinator = RecordingAssetCoordinator(
        store: recordingAssetStore,
        isEnabled: { [weak self] in
            self?.settings.transcriptAccessPolicy.savesRecordings ?? false
        },
        onCommit: { [weak self] _ in
            self?.refreshRecordingAssets()
        }
    )
    private var transcriptHistoryToggleCancellable: AnyCancellable?
    private var recordingToggleCancellable: AnyCancellable?
    private var transcriptAccessPolicyCancellable: AnyCancellable?
    private var voiceKeyLatch = VoiceFunctionKeyLatch()
    private var voiceKeyReleaseGeneration: UInt64 = 0
    private var voiceInputSessionGeneration: UInt64 = 0
    private var softwareVoiceKeyRelease: SoftwareVoiceKeyRelease?
    private var softwareVoiceKeyCommitWindowGeneration: UInt64?
    private var softwareVoiceKeyCommitWindowWorkItem: DispatchWorkItem?
    private var heldVoiceKeyMode: VoiceKeyMode?
    private var pendingVoiceKeyMode: VoiceKeyMode?
    private var heldSoftwareVoiceKeyDiagnostic: ATVVAudioDiagnostics?
    private var pendingCommandVoiceAudioDiagnostic: ATVVAudioDiagnostics?
    private var pendingCommandVoiceAudio = CommandVoiceActivationAudioBuffer()
    private var voiceSessionStartedAt: Date?
    private var voiceSessionID: UUID?
    private var voiceAudioDeliveryGeneration = 0
    private var voiceAudioDeliveryDiagnostic = VoiceAudioDeliveryDiagnostic()
    private var voiceSessionUsageSource: UsageEventSource?
    private var voiceSessionApplicationName: String?
    private var voiceSessionTargetBundleIdentifier: String?
    private var bluetoothVoiceActive = false
    private var voiceSessionWarningTasks: [DispatchWorkItem] = []
    private var voiceSessionWarningGeneration: UInt64 = 0
    private var voiceSessionWarningStartedAt: Date?
    private var loggedBluetoothVoiceAudioDeviceIdentifier: UUID?
    private static let microphoneSourceName = "mac_microphone"
    private var microphoneVoice = MicrophoneVoiceLifecycle()
    private var microphoneVoiceAudioBatchCount = 0
    private var microphoneVoiceAudioEnqueuedSampleCount = 0
    private var microphoneVoiceAudioEnqueueFailureCount = 0
    private var microphoneVoiceAudioSignalMetrics = AudioSignalMetrics()
    private var loggedMicrophoneVoiceFirstBatch = false
    private var microphoneVoiceOperationCounter: UInt64 = 0
    private var activeMicrophoneVoiceOperationID: String?
    private var activeMicrophoneVoiceStartedAt: Date?
    private var bluetoothBridges: [UUID: XiaomiBluetoothBridge] = [:]
    private var bluetoothBridgeStates: [ObjectIdentifier: BluetoothBridgeState] = [:]
    private var discoveryBluetoothBridge: XiaomiBluetoothBridge?
    private var hasBusyBluetoothTarget: Bool {
        bluetoothBridges.values.contains { $0.isConnectionBusy }
    }
    private var remoteRecoveryBudgets: [UUID: RemoteConnectionRecovery] = [:]
    @Published private(set) var remoteRecoveryStates: [UUID: RemoteConnectionRecoveryStatus] = [:]
    private var screenshotBluetoothConnectionBlock: LocalizedMessage?
    private var pendingBluetoothVoiceStartIdentifier: UUID?
    private var pendingBluetoothVoiceAudio = CommandVoiceActivationAudioBuffer(
        maximumSampleCount: AudioConfigurationRetryPolicy.bluetoothStartupBufferSampleCount
    )
    private var pendingBluetoothVoiceAudioDiagnostic: ATVVAudioDiagnostics?
    private var pendingBluetoothVoiceStopReason: BluetoothVoiceStopReason?
    private var bluetoothVoiceStartupQueue = BluetoothVoiceStartupQueue()
    private var bluetoothVoiceStartupQueueOwner: UUID?
    private var activeBluetoothVoiceDiagnostic: ATVVAudioDiagnostics?
    private var activeBluetoothVoiceDeviceIdentifier: UUID?
    private var bluetoothVoiceTraceCounter: UInt64 = 0
    private var activeBluetoothVoiceTraceID: UInt64?
    private var bluetoothVoiceTraceStartedAt: Date?
    private var bluetoothVoiceTraceModel: XiaomiRemoteModel = .unknown
    private var bluetoothVoiceDecodedBatchCount = 0
    private var bluetoothVoiceDecodedSampleCount = 0
    private var bluetoothVoiceEnqueueFailureCount = 0
    /// 因为活动设备标识不匹配而被静默丢掉的蓝牙音频批次。
    private var bluetoothVoiceIdentifierDropCount = 0
    private var latestBluetoothAudioDiagnosticOperationID: UInt64?
    private var latestBluetoothAudioDiagnosticGeneration: Int?
    private var sharedBluetoothAudioDiagnosticGenerations: [Int] = []
    private var transcriptDiagnosticOperations: [(sessionID: UUID, operationID: UInt64)] = []
    private var bluetoothVoiceTraceRoute = "none"
    private var bluetoothVoiceTailDiagnostics = BluetoothVoiceTailDiagnostics()
    private let hidEventSuppressor = KeyboardEventSuppressor()
    private var hidMonitors: [String: HIDRemoteMonitor] = [:]
    private var discoveryHIDMonitor: HIDRemoteMonitor?
    private var hidMonitorRebuildWorkItem: DispatchWorkItem?
    private var hidMonitorRebuildPending = false

    private var buttonGestureLearner = RemoteButtonGestureLearner()
    private var buttonGestureLearningProfileID: UUID?
    private var buttonGestureLearningOperationID: String?
    private var hidPowerKeySuppressed = false
    private var started = false
    private var remoteDeviceNameRefreshOperation: UInt64 = 0
    private var appliedHIDPermissionSnapshot: HIDPermissionSnapshot?
    private var terminationObserver: NSObjectProtocol?
    private var screenParametersObserver: NSObjectProtocol?
    private var buttonLifecycleObservers: [NSObjectProtocol] = []
    private var completedUpdateHIDRecoveryWorkItem: DispatchWorkItem?
    private var hidMappingRecoveryWorkItem: DispatchWorkItem?
    private var hidMappingRecoveryAttempt = 0
    /// 服务已在、但写入回读不一致导致的重试计数；与「服务还枚举不出来」的预算分开，
    /// 由一次成功接管清零，避免两条恢复路径互相重置。
    private var hidVerificationRecoveryAttempt = 0
    private var hidMappingRecoveryVerificationPending = false
    private var hidMappingRecoveryGeneration: UInt64 = 0
    private var voiceWakeRecoveryWorkItem: DispatchWorkItem?
    private var voiceWakeRecoveryAttempt = 0
    private var voiceWakeRecoveryGeneration: UInt64 = 0
    private var activeVoiceUsageProfileIDs = Set<UUID>()
    private var hasUnidentifiedVoiceUsage = false
    private var voiceMappingCheckWorkItem: DispatchWorkItem?
    private var voiceMappingRepairWorkItem: DispatchWorkItem?
    private var voiceMappingRepairAttempt = 0
    private var voiceMappingRepairPending = false
    private var voiceMappingLastRepairAt: Date?
    private var voiceMappingCooldownLogged = false
    private var nativeMappingRepairWorkItem: DispatchWorkItem?
    private var nativeMappingRepairAttempt = 0
    private let audioPreparationQueue = DispatchQueue(label: "RemoteMic.audioPreparation", qos: .userInitiated)
    private var audioConfigurationGeneration: UInt64 = 0
    private var audioStartupGeneration: UInt64 = 0
    private var audioDeviceRefreshGeneration: UInt64 = 0
    private var audioStartupPending = false
    private let audioHardwareListenerQueue = DispatchQueue(label: "RemoteMic.audioHardware")
    private var observedAudioHardwareAddresses: [AudioObjectPropertyAddress] = []
    private var audioRecoveryWorkItem: DispatchWorkItem?
    private var audioRecoveryRetryWorkItem: DispatchWorkItem?
    private var audioRecoveryInFlightGeneration: UInt64?
    private var audioRecoveryRetryExhausted = false
    private var audioRecoveryGeneration: UInt64 = 0
    private var audioRecoveryCoalescingState = AudioRecoveryCoalescingState()
    private var audioRecoveryBackoffState = AudioRecoveryBackoffState()
    private var virtualAudioReleaseGeneration: UInt64 = 0
    private var pendingVirtualAudioRelease: (generation: UInt64, reason: String)?
    private var idleVirtualAudioReleaseWorkItem: DispatchWorkItem?
    private var systemAudioSuspensionState = SystemAudioSuspensionState()
    /// A user-present wake can arrive while the session is still inactive.
    /// Keep it until the last suspension reason clears instead of losing it
    /// because the session-resume event itself is not a wake event.
    private var pendingUserWakeVoiceLinkRecoveryEvent: SystemAudioLifecycleEvent?
    private var managedDefaultInputTransition: ManagedDefaultInputTransition?
    private lazy var audioHardwareListener: AudioObjectPropertyListenerBlock = { [weak self] count, addresses in
        let properties = Self.audioHardwarePropertyNames(count: count, addresses: addresses)
        self?.scheduleAudioRecovery(reason: "hardware_change", details: "properties=\(properties)")
    }

    init(
        settings: AppSettings = AppSettings(),
        initialAudioDevices: [AudioDeviceInfo] = [],
        initialMacMicrophoneDevices: [AudioDeviceInfo] = [],
        initialReadyAudioStatus: LocalizedMessage? = nil,
        loginItemService: LoginItemService = LoginItemService(),
        transcriptArchiveStore: TranscriptArchiveStore = TranscriptArchiveStore(),
        recordingAssetStore: RecordingAssetStore = RecordingAssetStore(),
        actionSender: @escaping (
            ButtonAction,
            CustomKeyboardShortcut?,
            Int?,
            CustomApplicationProfile?,
            @escaping (Bool) -> Void
        ) -> Bool = {
            KeyboardInjector.send(
                $0,
                shortcut: $1,
                mouseMoveDistance: $2,
                applicationProfile: $3,
                completion: $4
            )
        },
        customApplicationURLResolver: @escaping (String) -> URL? = {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        },
        appearanceToggle: @escaping SystemAppearanceController.Toggle = { operationID, completion in
            SystemAppearanceController.toggle(operationID: operationID, completion: completion)
        },
        appearanceAuthorizationRequest: @escaping SystemAppearanceController.AuthorizationRequest = {
            operationID, completion in
            SystemAppearanceController.requestAuthorization(
                operationID: operationID,
                completion: completion
            )
        }
    ) {
        self.settings = settings
        self.loginItemService = loginItemService
        self.transcriptArchiveStore = transcriptArchiveStore
        self.recordingAssetStore = recordingAssetStore
        self.actionSender = actionSender
        self.customApplicationURLResolver = customApplicationURLResolver
        self.appearanceToggle = appearanceToggle
        self.appearanceAuthorizationRequest = appearanceAuthorizationRequest
        keyboards = KeyboardController(
            settings: settings, devices: SystemKeyboards(), mapper: KeyboardMapper(), presses: KeyboardPressWatcher()
        )
        super.init()
        audioDevices = initialAudioDevices
        macMicrophoneDevices = initialMacMicrophoneDevices
        if let initialReadyAudioStatus {
            audioStatus = initialReadyAudioStatus
            isAudioOutputReady = true
        }
        settings.onInteractionModeChanged = { [weak self] device in
            self?.cancelButtonMappingInteractions(device: device)
        }
        audioOutput.onConfigurationChange = { [weak self] in
            self?.scheduleAudioRecovery(reason: "engine_configuration_change")
        }
        transcriptHistoryToggleCancellable = settings.$localTranscriptHistoryEnabled
            .removeDuplicates()
            .sink { [weak self] isEnabled in
                guard let self else { return }
                if isEnabled {
                    refreshTranscriptRecords()
                } else {
                    transcriptCaptureCoordinator.cancel()
                    recordingAssetCoordinator.cancel(reason: "feature_disabled")
                }
            }
        recordingToggleCancellable = settings.$localOriginalAudioRecordingEnabled
            .removeDuplicates()
            .sink { [weak self] isEnabled in
                guard let self else { return }
                if !isEnabled {
                    self.recordingAssetCoordinator.cancel(reason: "feature_disabled")
                }
                self.refreshRecordingAssets()
            }
        transcriptAccessPolicyCancellable = Publishers.CombineLatest(
            settings.$localTranscriptHistoryEnabled.removeDuplicates(),
            settings.$localTranscriptAllowedBundleIdentifiers.removeDuplicates()
        ).sink { [weak self] _, _ in
            self?.cancelTranscriptAccessIfPolicyRevoked()
        }
    }

    func startIfNeeded() {
        guard !started else { return }
        started = true
        wakeUpBuiltInVoiceTyping()
        startAudioSubsystem()
        applyHIDSettings()
        keyboards.start()
        refreshRemoteDeviceNames(reason: .startup)
        macMicrophoneHotKey.onPress = { [weak self] in self?.toggleMacMicrophone(from: .shortcut) }
        macMicrophoneShortcutSubscription = settings.$macMicrophoneShortcut
            .receive(on: RunLoop.main)
            .sink { [weak self] shortcut in
                guard let self else { return }
                self.macMicrophoneHotKey.register(shortcut)
            }
        refreshBackupMicrophoneTimer()
        for notification in [NSWorkspace.willSleepNotification,
                             NSWorkspace.screensDidSleepNotification,
                             NSWorkspace.didActivateApplicationNotification,
                             NSWorkspace.sessionDidResignActiveNotification] {
            buttonLifecycleObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: notification, object: nil, queue: .main
            ) { [weak self] event in
                guard let self else { return }
                self.cancelConfiguredButtonInteractions(reason: "environment_changed")
                self.hidMonitors.values.forEach { $0.cancelConfiguredInteractions(reason: "environment_changed") }
                self.discoveryHIDMonitor?.cancelConfiguredInteractions(reason: "environment_changed")
                if event.name == NSWorkspace.didActivateApplicationNotification {
                    self.cancelTranscriptAccessIfTargetChanged()
                }
            })
        }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stop()
        }
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.mousePointerMotion.stopAll(reason: "display_changed")
            self?.mouseCursorIndicator.hide(reason: "display_changed")
        }
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "development"
        AppLogger.shared.write("APP START version=\(version)")
    }

    func stop() {
        if hidMonitorRebuildWorkItem != nil {
            AppLogger.shared.write("HID MONITOR REBUILD phase=cancelled reason=app_stop")
        }
        hidMonitorRebuildWorkItem?.cancel()
        hidMonitorRebuildWorkItem = nil
        hidMonitorRebuildPending = false
        cancelConfiguredButtonInteractions(reason: "app_stop")
        mousePointerMotion.stopAll(reason: "app_stop")
        mouseCursorIndicator.stop()
        // 退出、断连或映射关闭都必须抬起被按住的键，绝不让它在系统里留到下次启动。
        KeyboardHoldExecution.shared.end(reason: "app_stop")
        buttonLifecycleObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        buttonLifecycleObservers.removeAll()
        macMicrophoneShortcutSubscription?.cancel()
        macMicrophoneShortcutSubscription = nil
        macMicrophoneHotKey.stop()
        macMicrophoneVoiceKeyMonitor.stop()
        macMicrophoneSession.shutdown()
        backupMicrophoneTimer?.cancel()
        backupMicrophoneTimer = nil
        backupMicrophoneRouting = BackupMicrophoneRouting()
        backupMicrophoneConsumers = []
        stopBackupMicrophoneCapture(reason: "app_stop")
        preferredInputSourceMonitor.stop()
        transcriptCaptureCoordinator.cancel()
        if builtInVoiceTypingWasUsed {
            builtInVoiceSessionActive = false
            onMain { self.builtInVoiceTyping.shutDown() }
        }
        recordingAssetCoordinator.cancel(reason: "app_stop")
        stopRecordingPlayback()
        guard started else { return }
        started = false
        onboardingAudioPreparationActive = false
        cancelHIDMappingRecovery(reason: "app_stop")
        cancelVoiceFunctionMappingWakeRecovery(reason: "app_stop")
        resetVoiceMappingRepairState(reason: "app_stop")
        completedUpdateHIDRecoveryWorkItem?.cancel()
        completedUpdateHIDRecoveryWorkItem = nil
        audioStartupGeneration &+= 1
        audioDeviceRefreshGeneration &+= 1
        let shouldStopAudioOnPreparationQueue = audioStartupPending
        audioStartupPending = false
        audioRecoveryGeneration &+= 1
        audioRecoveryWorkItem?.cancel()
        audioRecoveryWorkItem = nil
        audioRecoveryRetryWorkItem?.cancel()
        audioRecoveryRetryWorkItem = nil
        audioRecoveryInFlightGeneration = nil
        audioRecoveryRetryExhausted = false
        audioRecoveryCoalescingState.reset()
        audioRecoveryBackoffState.reset()
        stopObservingAudioHardware()
        voiceInputDestinationCoordinator.shutdown()
        voiceFnTapSession.shutdown()
        bluetoothBridges.values.forEach { $0.stop() }
        discoveryBluetoothBridge?.stop()
        bluetoothBridges.removeAll()
        bluetoothBridgeStates.removeAll()
        discoveryBluetoothBridge = nil
        pendingBluetoothVoiceStartIdentifier = nil
        cancelPendingBluetoothVoiceAudio(reason: "app_stop")
        cancelQueuedBluetoothVoice(reason: "app_stop")
        activeBluetoothVoiceDiagnostic = nil
        pendingBluetoothVoiceStopReason = nil
        activeBluetoothVoiceDeviceIdentifier = nil
        cancelVoiceSessionWarningTracking()
        bluetoothVoiceActive = false
        microphoneVoice.reset()
        activeMicrophoneVoiceOperationID = nil
        activeMicrophoneVoiceStartedAt = nil
        voiceSessionUsageSource = nil
        voiceSessionApplicationName = nil
        voiceSessionTargetBundleIdentifier = nil
        releaseVoiceKeyIfNeeded()
        stopHIDMonitors()
        isAudioOutputReady = false
        virtualAudioReleaseGeneration &+= 1
        pendingVirtualAudioRelease = nil
        cancelIdleVirtualAudioRelease()
        managedDefaultInputTransition = nil
        if shouldStopAudioOnPreparationQueue {
            audioPreparationQueue.async { [weak self] in
                self?.audioOutput.stop()
            }
        } else {
            audioOutput.stop()
        }
        voiceFunctionMapper.restore()
        remoteNativeKeyMapper.restore()
        keyboards.stop()
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
            self.terminationObserver = nil
        }
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
            self.screenParametersObserver = nil
        }
        AppLogger.shared.write("APP STOP")
    }

    private func cancelTranscriptAccessIfTargetChanged() {
        // ClickMic reads nothing from the app for its own voice typing, so the person may look something up meanwhile.
        guard !builtInVoiceSessionActive else { return }
        guard isStreaming, let targetBundleIdentifier = voiceSessionTargetBundleIdentifier else {
            return
        }
        let currentBundleIdentifier =
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        guard currentBundleIdentifier != targetBundleIdentifier else { return }
        cancelTranscriptAccess(reason: "destination_changed")
    }

    private func cancelTranscriptAccessIfPolicyRevoked() {
        guard isStreaming, let targetBundleIdentifier = voiceSessionTargetBundleIdentifier else {
            return
        }
        guard !settings.transcriptAccessPolicy.isAllowed(
            bundleIdentifier: targetBundleIdentifier
        ) else { return }
        cancelTranscriptAccess(reason: "policy_revoked")
    }

    private func cancelTranscriptAccess(reason: String) {
        transcriptCaptureCoordinator.cancel(reason: reason)
        recordingAssetCoordinator.cancel(reason: reason)
        voiceSessionTargetBundleIdentifier = nil
    }

    func refreshTranscriptRecords() {
        transcriptArchiveOperationQueue.async { [weak self] in
            guard let self else { return }
            do {
                let records = try transcriptArchiveStore.loadAll()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.transcriptRecords != records else { return }
                    self.transcriptRecords = records
                }
            } catch {
                AppLogger.shared.write(
                    "TRANSCRIPT ARCHIVE load_failed reason=load_all " +
                        AppLogger.errorFields(error)
                )
            }
        }
    }

    func refreshRecordingAssets() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            do {
                let assets = try self.recordingAssetStore.loadAll()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.recordingAssets != assets else { return }
                    self.recordingAssets = assets
                }
            } catch {
                AppLogger.shared.write(
                    "RECORDING ASSET load_failed reason=load_all " +
                        AppLogger.errorFields(error)
                )
            }
        }
    }

    func playRecording(_ asset: RecordingAssetManifest) {
        recordingPlaybackError = nil
        if recordingPlaybackAssetID == asset.id, let player = recordingPlayback {
            if player.isPlaying {
                player.pause()
                isRecordingPlaybackPlaying = false
                AppLogger.shared.write(
                    "RECORDING ASSET playback_paused record_id=\(asset.id.uuidString)"
                )
            } else {
                guard player.play() else {
                    stopRecordingPlayback()
                    recordingPlaybackError = .playerUnavailable
                    AppLogger.shared.write(
                        "RECORDING ASSET playback_resume_failed " +
                            "record_id=\(asset.id.uuidString)"
                    )
                    return
                }
                isRecordingPlaybackPlaying = true
                AppLogger.shared.write(
                    "RECORDING ASSET playback_resumed record_id=\(asset.id.uuidString)"
                )
            }
            return
        }
        var stage = RecordingPlaybackStage.resolveAsset
        var prepareResult: Bool?
        do {
            let url = try recordingAssetStore.mediaURL(for: asset)
            stopRecordingPlayback(reason: "superseded")
            stage = .initializePlayer
            recordingPlayback = try AVAudioPlayer(contentsOf: url)
            recordingPlayback?.delegate = self
            stage = .preparePlayer
            prepareResult = recordingPlayback?.prepareToPlay()
            recordingPlaybackAssetID = asset.id
            stage = .startPlayback
            guard recordingPlayback?.play() == true else {
                throw RecordingPlaybackOperationError.playerRejected
            }
            isRecordingPlaybackPlaying = true
        } catch {
            let playerDurationMilliseconds = recordingPlayback.map {
                Int(($0.duration * 1_000).rounded())
            } ?? -1
            let playerChannelCount = recordingPlayback?.numberOfChannels ?? -1
            let playerSampleRate = recordingPlayback.map {
                Int($0.format.sampleRate.rounded())
            } ?? -1
            stopRecordingPlayback()
            let failure: RecordingPlaybackFailure = error is RecordingPlaybackOperationError
                ? .playerUnavailable
                : .classify(error)
            recordingPlaybackError = failure
            let failureFields = [
                "RECORDING ASSET playback_failed",
                "record_id=\(asset.id.uuidString)",
                "session_id=\(asset.sessionID.uuidString)",
                "application_key=\(AppLogger.stableToken(asset.applicationKey ?? "__unknown__"))",
                "date=\(asset.localDateKey)",
                "reason=\(failure.logReason)",
                "stage=\(stage.rawValue)",
                "source=\(asset.source.rawValue)",
                "manifest_format_supported=\(asset.format == "m4a-aac")",
                "manifest_bytes=\(asset.byteCount)",
                "manifest_duration_ms=\(asset.durationMilliseconds)",
                "prepare_result=\(prepareResult.map { String($0) } ?? "not_attempted")",
                "player_duration_ms=\(playerDurationMilliseconds)",
                "player_channels=\(playerChannelCount)",
                "player_sample_rate_hz=\(playerSampleRate)",
                AppLogger.errorFields(error)
            ]
            AppLogger.shared.write(failureFields.joined(separator: " "))
            logRecordingPlaybackIntegrity(asset)
        }
    }

    private func logRecordingPlaybackIntegrity(_ asset: RecordingAssetManifest) {
        recordingPlaybackDiagnosticQueue.async { [weak self] in
            guard let self else { return }
            do {
                let diagnostics = try self.recordingAssetStore.integrityDiagnostics(for: asset)
                AppLogger.shared.write(
                    "RECORDING ASSET playback_integrity " +
                        "record_id=\(asset.id.uuidString) " +
                        "session_id=\(asset.sessionID.uuidString) " +
                        "actual_bytes=\(diagnostics.actualByteCount) " +
                        "byte_count_match=\(diagnostics.byteCountMatches) " +
                        "sha256_match=\(diagnostics.sha256Matches)"
                )
            } catch {
                AppLogger.shared.write(
                    "RECORDING ASSET playback_integrity_failed " +
                        "record_id=\(asset.id.uuidString) " +
                        "session_id=\(asset.sessionID.uuidString) " +
                        AppLogger.errorFields(error)
                )
            }
        }
    }

    func clearRecordingPlaybackError() {
        recordingPlaybackError = nil
    }

    func stopRecordingPlayback(reason: String = "user") {
        let hadPlayback = recordingPlayback != nil || recordingPlaybackAssetID != nil
        recordingPlayback?.stop()
        recordingPlayback = nil
        recordingPlaybackAssetID = nil
        isRecordingPlaybackPlaying = false
        if hadPlayback {
            AppLogger.shared.write(
                "RECORDING ASSET playback_stopped reason=\(reason)"
            )
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, player === self.recordingPlayback else { return }
            self.recordingPlayback = nil
            self.recordingPlaybackAssetID = nil
            self.isRecordingPlaybackPlaying = false
            AppLogger.shared.write(
                "RECORDING ASSET playback_finished success=\(flag)"
            )
        }
    }

    func exportRecording(_ asset: RecordingAssetManifest) {
        guard let sourceURL = try? recordingAssetStore.mediaURL(for: asset) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = LocalizedMessage(
            "statistics.recordings.export_filename", arguments: [asset.localDateKey]
        ).text(using: LocalizationStore(settings: settings))
        panel.allowedFileTypes = ["m4a"]
        panel.begin { response in
            guard response == .OK, let destinationURL = panel.url else { return }
            do {
                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    try FileManager.default.trashItem(at: destinationURL, resultingItemURL: nil)
                }
                try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            } catch {
                AppLogger.shared.write("RECORDING ASSET export_failed")
            }
        }
    }

    func deleteRecording(_ asset: RecordingAssetManifest) {
        stopRecordingPlayback(reason: "deleted")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            do {
                try self.recordingAssetStore.delete(id: asset.id)
                self.refreshRecordingAssets()
            } catch {
                AppLogger.shared.write("RECORDING ASSET delete_failed")
            }
        }
    }

    func deleteRecordingApplication(bundleIdentifier: String) {
        stopRecordingPlayback(reason: "application_deleted")
        let applicationKeys = Set(recordingAssets.lazy
            .filter { $0.bundleIdentifier == bundleIdentifier }
            .compactMap(\.applicationKey))
        guard !applicationKeys.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            for applicationKey in applicationKeys {
                do {
                    try self.recordingAssetStore.deleteApplication(
                        applicationKey: applicationKey
                    )
                } catch {
                    AppLogger.shared.write("RECORDING ASSET delete_application_failed")
                }
            }
            self.refreshRecordingAssets()
        }
    }

    func deleteAllRecordings() {
        stopRecordingPlayback(reason: "all_deleted")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            do {
                try self.recordingAssetStore.deleteAll()
                self.refreshRecordingAssets()
            } catch {
                AppLogger.shared.write("RECORDING ASSET delete_all_failed")
            }
        }
    }

    @discardableResult
    func copyTranscript(_ record: TranscriptRecord) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects([record.originalTranscript as NSString])
    }

    func deleteTranscriptRecord(_ record: TranscriptRecord) {
        updateTranscriptArchive {
            try self.transcriptArchiveStore.deleteRecord(id: record.id)
        }
    }

    func deleteTranscriptRecordAndRecording(
        _ record: TranscriptRecord,
        recording: RecordingAssetManifest
    ) {
        deleteTranscriptRecord(record)
        deleteRecording(recording)
    }

    func deleteTranscriptApplication(bundleIdentifier: String) {
        let applicationKeys = Set(transcriptRecords.lazy
            .filter { $0.bundleIdentifier == bundleIdentifier }
            .map(\.applicationKey))
        guard !applicationKeys.isEmpty else { return }
        updateTranscriptArchive {
            for applicationKey in applicationKeys {
                do {
                    try self.transcriptArchiveStore.deleteApplication(
                        applicationKey: applicationKey
                    )
                } catch {
                    AppLogger.shared.write("TRANSCRIPT ARCHIVE delete_application_failed")
                }
            }
        }
    }

    func deleteAllTranscripts() {
        updateTranscriptArchive {
            try self.transcriptArchiveStore.deleteAll()
        }
    }

    static func shouldRecoverHIDAfterCompletedUpdate(
        completedUpdate: Bool,
        customMappingEnabled: Bool
    ) -> Bool {
        completedUpdate && customMappingEnabled
    }

    static func shouldReapplyHIDSettings(
        previousState: BluetoothBridgeState?,
        currentState: BluetoothBridgeState
    ) -> Bool {
        guard case .ready = currentState else { return false }
        guard let previousState else { return true }
        if case .ready = previousState { return false }
        return true
    }

    static func canStartBluetoothVoice(
        mode: VoiceKeyMode,
        voiceFnTapModeEnabled: Bool = false,
        isVoiceKeyNeutralized: Bool
    ) -> Bool {
        (mode == .function && !voiceFnTapModeEnabled) || isVoiceKeyNeutralized
    }

    static func canFallbackVoiceKeyMode(
        isStreaming: Bool,
        allowVoiceKeyModeFallback: Bool
    ) -> Bool {
        !isStreaming && allowVoiceKeyModeFallback
    }

    static func voiceKeyCompatibilityWarning(
        remoteConnected: Bool,
        customMappingEnabled: Bool,
        hidStatusKey: String,
        voiceShortcutStatusKey: String,
        karabinerRunning: Bool
    ) -> VoiceKeyCompatibilityWarning? {
        guard remoteConnected, customMappingEnabled else { return nil }

        let isExclusiveAccess = hidStatusKey == "button_mapping.error.exclusive_access" ||
            hidStatusKey == "button_mapping.error.exclusive_access.karabiner"
        if isExclusiveAccess {
            return hidStatusKey == "button_mapping.error.exclusive_access.karabiner" && karabinerRunning
                ? .karabiner
                : .otherInputTool
        }

        let isVoiceKeyMappingUnavailable = voiceShortcutStatusKey == "voice_button.status.waiting" ||
            hidStatusKey == "button_mapping.status.disconnected" ||
            hidStatusKey == "button_mapping.status.waiting_for_device"
        return isVoiceKeyMappingUnavailable && karabinerRunning ? .karabiner : nil
    }

    @discardableResult
    static func importConfiguration(
        from data: Data,
        into settings: AppSettings,
        isStreaming: Bool,
        releaseVoiceKey: () -> Bool
    ) throws -> Bool {
        let importedVoiceKeyConfiguration = try settings.voiceKeyConfigurationState(in: data)
        let changesVoiceKeyConfiguration =
            importedVoiceKeyConfiguration != settings.voiceKeyConfigurationState
        if changesVoiceKeyConfiguration {
            guard !isStreaming, releaseVoiceKey() else {
                throw AppConfigurationError.unsafeVoiceKeyChange
            }
        }
        try settings.importConfiguration(from: data)
        return changesVoiceKeyConfiguration
    }

    func recoverHIDAfterCompletedUpdate(delay: TimeInterval = 2) {
        guard started, settings.customMappingEnabled else { return }
        completedUpdateHIDRecoveryWorkItem?.cancel()
        stopHIDMonitors()
        AppLogger.shared.write("HID UPDATE RECOVERY scheduled delay_ms=\(Int(delay * 1_000))")
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.started, self.settings.customMappingEnabled else { return }
            self.completedUpdateHIDRecoveryWorkItem = nil
            self.applyHIDSettings()
            AppLogger.shared.write("HID UPDATE RECOVERY applied")
        }
        completedUpdateHIDRecoveryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    func refreshHIDAfterPermissionChange() {
        let current = HIDPermissionSnapshot.current
        guard HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: started,
            customMappingEnabled: settings.customMappingEnabled,
            voiceKeyMode: settings.voiceKeyMode,
            voiceFnTapModeEnabled: settings.voiceFnTapModeEnabled,
            softwareVoiceKeyHeld: voiceKeyLatch.isHeld,
            previous: appliedHIDPermissionSnapshot,
            current: current
        ) else { return }
        let previous = appliedHIDPermissionSnapshot
        AppLogger.shared.write(
            "HID PERMISSIONS changed " +
                "input=\(previous?.inputMonitoringGranted ?? false)->\(current.inputMonitoringGranted) " +
                "accessibility=\(previous?.accessibilityGranted ?? false)->\(current.accessibilityGranted) " +
                "recovery=apply_settings"
        )
        recordDiagnosticEvent(
            component: "permission",
            action: "input_monitoring",
            phase: "observed",
            result: current.inputMonitoringGranted ? "granted" : "denied",
            reason: "status_changed",
            source: "app"
        )
        recordDiagnosticEvent(
            component: "permission",
            action: "accessibility",
            phase: "observed",
            result: current.accessibilityGranted ? "granted" : "denied",
            reason: "status_changed",
            source: "app"
        )
        applyHIDSettings()
    }

    func reconnect() {
        guard started else { return }
        if bluetoothBridges.isEmpty && discoveryBluetoothBridge == nil {
            AppLogger.shared.write("BLE RECONNECT starting_missing_bridges")
            startBluetoothConnections()
            return
        }
        if let profile = settings.selectedRemoteProfile, !isRemoteConnected(profile.id),
           profile.bluetoothIdentifier != nil {
            connectRemoteProfile(profile.id)
        } else if settings.mayStartBluetoothAutomatically {
            refreshRemoteDiscovery()
        } else {
            // Without a remote nothing searches by itself, but this is the user's own request.
            findRemoteDevices()
        }
    }

    var remoteDiscoveryIsActive: Bool { discoveryBluetoothBridge?.isDiscoveringDevices == true }

    var bluetoothConnectionBlock: LocalizedMessage? {
        if let screenshotBluetoothConnectionBlock { return screenshotBluetoothConnectionBlock }
        guard let state = discoveryBluetoothBridge?.state,
              case .bluetoothUnavailable(let message) = state
        else { return nil }
        return message
    }

    func openBluetoothPrivacySettings() {
        if bluetoothConnectionBlock?.key == "bluetooth.status.off",
           let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        } else {
            openPrivacyPane("Privacy_Bluetooth")
        }
    }

    func findRemoteDevices() {
        guard started else { return }
        if discoveryBluetoothBridge == nil { startBluetoothDiscoveryIfNeeded(manual: true) }
        else { discoveryBluetoothBridge?.refreshDiscovery(manual: true) }
    }

    func connectRemoteProfile(_ profileID: UUID) {
        guard started, !isRemoteConnected(profileID),
              let profile = settings.remoteDeviceProfiles.first(where: { $0.id == profileID }) else { return }
        guard bluetoothConnectionBlock == nil, let identifier = profile.bluetoothIdentifier else { return }
        connectBluetoothIdentifier(identifier, manual: true)
    }

    func cancelRemoteConnection(_ profileID: UUID) {
        guard let profile = settings.remoteDeviceProfiles.first(where: { $0.id == profileID }),
              let identifier = profile.bluetoothIdentifier else { return }
        bluetoothBridges[identifier]?.cancelRecovery()
    }

    func canConnectRemoteProfile(_ profileID: UUID) -> Bool {
        guard bluetoothConnectionBlock == nil else { return false }
        guard let identifier = settings.remoteDeviceProfiles.first(where: { $0.id == profileID })?.bluetoothIdentifier,
              let availableAt = bluetoothBridges[identifier]?.manualRecoveryAvailableAt
        else { return true }
        return ProcessInfo.processInfo.systemUptime >= availableAt
    }

    func cancelRemoteDiscovery() { discoveryBluetoothBridge?.cancelDiscovery() }

    func recheckRemoteInput() {
        guard started, !isStreaming else { return }
        AppLogger.shared.write("HID USER_RECHECK requested")
        applyHIDSettings()
        refreshVoiceKeyCompatibilityWarning()
    }

    func refreshVoiceKeyCompatibilityWarning() {
        let warning = Self.voiceKeyCompatibilityWarning(
            remoteConnected: isConnected,
            customMappingEnabled: settings.customMappingEnabled,
            hidStatusKey: hidStatus.key,
            voiceShortcutStatusKey: voiceShortcutStatus.key,
            karabinerRunning: HIDRemoteMonitor.isKarabinerElementsRunning()
        )
        guard warning != voiceKeyCompatibilityWarning else { return }
        voiceKeyCompatibilityWarning = warning
        let reason: String
        switch warning {
        case .karabiner: reason = "karabiner"
        case .otherInputTool: reason = "other_input_tool"
        case nil: reason = "none"
        }
        AppLogger.shared.write(
            "HID VOICE_KEY_COMPATIBILITY state=\(warning == nil ? "clear" : "warning") reason=\(reason)"
        )
    }

    private func recoverBluetoothVoiceLink(
        reason: String,
        trigger: RemoteConnectionRecoveryTrigger = .automatic
    ) {
        let targets = Array(bluetoothBridges.values)
        AppLogger.shared.write(
            "BLE RECOVERY phase=begin trigger=\(reason) recovery_trigger=\(trigger.rawValue) " +
                "target_bridges=\(targets.count) " +
                "configured_bridges=\(bluetoothBridges.count) " +
                "discovery=\(discoveryBluetoothBridge != nil) " +
                "ready_bridges=\(readyBluetoothBridgeCount)"
        )
        if targets.isEmpty, !settings.mayStartBluetoothAutomatically {
            AppLogger.shared.write("BLE RECOVERY phase=skipped trigger=\(reason) cause=no_remote")
            return
        }
        if targets.isEmpty, discoveryBluetoothBridge == nil {
            startBluetoothConnections()
            AppLogger.shared.write(
                "BLE RECOVERY phase=begin trigger=\(reason) cause=started_missing_bridges"
            )
            return
        }
        targets.forEach { $0.recoverVoiceLink(reason: reason, trigger: trigger) }
        if trigger != .systemWake {
            discoveryBluetoothBridge?.recoverVoiceLink(reason: reason, trigger: trigger)
        }
    }

    /// A screen wake is user presence, not a connection failure. Recover the
    /// selected remote's voice link before the first voice-key press can be
    /// spent on reconnecting. This bypasses the automatic failure budget and
    /// the dark-wake failure latch inside the bridge.
    private func recoverSelectedBluetoothVoiceLinkAfterUserWake() {
        guard let profile = settings.selectedRemoteProfile, let identifier = profile.bluetoothIdentifier
        else {
            AppLogger.shared.write(
                "SYSTEM AUDIO user_wake_voice_link recovery skipped reason=no_bluetooth_target"
            )
            return
        }
        AppLogger.shared.write(
            "SYSTEM AUDIO user_wake_voice_link recovery requested " +
                "selected_ready=\(isRemoteConnected(profile.id)) " +
                "ready_bridges=\(readyBluetoothBridgeCount) " +
                "configured_bridges=\(bluetoothBridges.count)"
        )
        connectBluetoothIdentifier(identifier, manual: false, recoveryTrigger: .screenWake)
    }

    /// A voice-key press is explicit user intent. When the selected remote's
    /// voice link is down, spend one assisted attempt instead of silently
    /// ignoring the key. The HID event itself is never consumed here.
    private func handleHIDVoiceUsageDown(profileID: UUID?) {
        guard started,
              let profileID,
              profileID == settings.selectedRemoteProfileID
        else { return }
        guard !bluetoothVoiceActive, !isStreaming else { return }
        guard !isRemoteConnected(profileID) else { return }
        guard let bridge = selectedBluetoothBridge else {
            AppLogger.shared.write(
                "VOICE KEY reconnect_skipped reason=no_bluetooth_link source=hid_voice_usage"
            )
            return
        }
        if bridge.isConnectionBusy {
            AppLogger.shared.write(
                "VOICE KEY reconnect_skipped reason=already_recovering source=hid_voice_usage"
            )
            return
        }
        AppLogger.shared.write(
            "VOICE KEY reconnect_requested reason=voice_link_down source=hid_voice_usage"
        )
        if !bridge.reconnectNow(trigger: .voiceKey) {
            AppLogger.shared.write(
                "VOICE KEY reconnect_skipped reason=recovery_rejected source=hid_voice_usage"
            )
        }
    }

    private func setBluetoothSystemSuspended(_ suspended: Bool, reason: String) {
        bluetoothBridges.values.forEach {
            $0.setSystemSuspended(suspended, reason: reason)
        }
        discoveryBluetoothBridge?.setSystemSuspended(suspended, reason: reason)
    }

    private func resumeBluetoothConnectionCyclesIfNeeded(reason: String) {
        bluetoothBridges.values.forEach {
            $0.resumeConnectionCycleIfNeeded(reason: reason)
        }
        discoveryBluetoothBridge?.resumeConnectionCycleIfNeeded(reason: reason)
    }

    /// Runs whenever the app or the Connection page opens, not at the user's request.
    func refreshRemoteDiscovery() {
        guard started, settings.mayStartBluetoothAutomatically else { return }
        if hasBusyBluetoothTarget {
            discoveryBluetoothBridge?.cancelAutomaticDiscovery()
            return
        }
        if discoveryBluetoothBridge == nil {
            startBluetoothDiscoveryIfNeeded()
        } else {
            discoveryBluetoothBridge?.refreshDiscovery()
        }
    }

    func refreshAudioDevices() {
        audioDeviceRefreshGeneration &+= 1
        let generation = audioDeviceRefreshGeneration
        AppLogger.shared.write("AUDIO DEVICES refresh_requested id=\(generation)")
        audioPreparationQueue.async { [weak self] in
            let devices = CoreAudioDeviceCatalog.outputDevices()
            let diagnostic = Self.audioDevicesDiagnostic(devices)
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.started,
                      self.audioDeviceRefreshGeneration == generation
                else { return }
                self.publishAudioDevices(devices)
                AppLogger.shared.write("AUDIO DEVICES refreshed id=\(generation) \(diagnostic)")
            }
        }
    }

    private func startAudioSubsystem() {
        audioStartupGeneration &+= 1
        let generation = audioStartupGeneration
        let selectedDeviceUID = settings.selectedAudioDeviceUID
        let rememberedDeviceUID = settings.lastKnownAudioDeviceUID
        let hasHistoricalAudioConfiguration = settings.hasHistoricalAudioConfiguration
        audioStartupPending = true
        AppLogger.shared.write("AUDIO STARTUP scheduled id=\(generation)")
        audioPreparationQueue.async { [weak self] in
            guard let self else { return }
            let devices = CoreAudioDeviceCatalog.outputDevices()
            let devicesDiagnostic = Self.audioDevicesDiagnostic(devices)
            AppLogger.shared.write("AUDIO DEVICES startup id=\(generation) \(devicesDiagnostic)")
            let selection = VirtualAudioSelectionRecoveryPolicy.resolve(
                selectedUID: selectedDeviceUID,
                rememberedUID: rememberedDeviceUID,
                availableDevices: devices,
                hasHistoricalConfiguration: hasHistoricalAudioConfiguration
            )
            if selection.source != .currentSelection {
                let phase = selection.uid == nil ? "skipped" : "candidate"
                AppLogger.shared.write(
                    "AUDIO SELECTION RECOVERY phase=\(phase) source=\(selection.source.rawValue) " +
                        "reason=\(selection.reason?.rawValue ?? "none") " +
                        "kind=\(selection.kind.rawValue) " +
                        "supported_candidates=\(selection.supportedCandidateCount) " +
                        "historical=\(hasHistoricalAudioConfiguration)"
                )
            }
            AppLogger.shared.write(
                "AUDIO REBIND begin reason=startup state={\(self.audioOutput.diagnosticState())}"
            )
            self.audioOutput.configureAsync(deviceUID: selection.uid ?? "") { [weak self] configured in
                guard let self else { return }
                let audioStatus = self.audioOutput.status
                let isAudioOutputReady = self.audioOutput.isOutputReady
                let outputState = self.audioOutput.diagnosticState()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    guard self.started, self.audioStartupGeneration == generation else {
                        self.audioPreparationQueue.async { [weak self] in
                            self?.audioOutput.stop()
                        }
                        return
                    }
                    if configured,
                       selection.source != .currentSelection,
                       let recoveredUID = selection.uid,
                       self.settings.selectedAudioDeviceUID.isEmpty {
                        self.settings.selectedAudioDeviceUID = recoveredUID
                        AppLogger.shared.write(
                            "AUDIO SELECTION RECOVERY phase=completed result=restored " +
                            "source=\(selection.source.rawValue) kind=\(selection.kind.rawValue)"
                        )
                    } else if !configured, selection.source != .currentSelection {
                        AppLogger.shared.write(
                            "AUDIO SELECTION RECOVERY phase=failed result=not_restored " +
                                "source=\(selection.source.rawValue) reason=configure_failed " +
                                "kind=\(selection.kind.rawValue)"
                        )
                    }
                    self.audioStartupPending = false
                    self.publishAudioDevices(devices)
                    self.audioStatus = audioStatus
                    self.isAudioOutputReady = isAudioOutputReady
                    self.startObservingAudioHardware()
                    if self.systemAudioSuspensionState.isSuspended {
                        AppLogger.shared.write(
                            "SYSTEM AUDIO startup_release reasons=\(self.systemAudioSuspensionState.diagnostic) " +
                                "state={\(outputState)}"
                        )
                        self.releaseVirtualAudioOutputIfUnused(reason: "startup_system_suspended")
                    }
                    if self.settings.mayStartBluetoothAutomatically {
                        self.startBluetoothConnections()
                    } else {
                        self.connectionStatus = LocalizedMessage("connection.history.empty")
                    }
                    AppLogger.shared.write(
                        "AUDIO REBIND finished reason=startup success=\(configured) status=\(audioStatus.key) " +
                            "state={\(outputState)}"
                    )
                }
            }
        }
    }

    private func publishAudioDevices(_ devices: [AudioDeviceInfo]) {
        audioPreparationQueue.async { [weak self] in
            let inputs = CoreAudioDeviceCatalog.inputDevices().filter { device in
                let transport = CoreAudioDeviceCatalog.transportType(for: device.id)
                return MacMicrophoneInputEligibilityPolicy.isSelectable(transport: transport) &&
                    VirtualAudioDeviceDiagnosticKind.classify(device) == .other
            }
            let builtInDeviceIDs = Set(inputs.compactMap { device in
                CoreAudioDeviceCatalog.transportType(for: device.id) == kAudioDeviceTransportTypeBuiltIn ? device.id : nil
            })
            let defaultSelection = MacMicrophoneDefaultInputPolicy.select(
                available: inputs,
                systemDefault: CoreAudioDeviceCatalog.defaultInputDevice(),
                builtInDeviceIDs: builtInDeviceIDs
            )
            let defaultUID = defaultSelection?.device.uid
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let previousSelected = self.macMicrophoneDevices.first {
                    $0.uid == self.settings.macMicrophoneInputUID
                }
                self.macMicrophoneDevices = inputs
                if self.settings.macMicrophoneInputUID.isEmpty, let defaultUID {
                    self.settings.macMicrophoneInputUID = defaultUID
                    AppLogger.shared.write(
                        "MAC MICROPHONE INPUT phase=defaulted result=selected " +
                            "source=\(defaultSelection?.source.rawValue ?? "unknown")"
                    )
                } else if !inputs.contains(where: {
                    $0.uid == self.settings.macMicrophoneInputUID
                }) {
                    if let previousSelected,
                       let replacement = inputs.first(where: { $0.name == previousSelected.name }) {
                        self.settings.macMicrophoneInputUID = replacement.uid
                        AppLogger.shared.write(
                            "MAC MICROPHONE INPUT phase=migrated result=selected " +
                                "reason=core_audio_roster_changed"
                        )
                    } else if let defaultUID {
                        self.settings.macMicrophoneInputUID = defaultUID
                        AppLogger.shared.write(
                            "MAC MICROPHONE INPUT phase=fallback result=selected " +
                                "reason=selected_unavailable"
                        )
                    }
                }
                if self.macMicrophoneEnabled,
                   !inputs.contains(where: { $0.uid == self.settings.macMicrophoneInputUID }) {
                    self.macMicrophoneSession.stop(failure: .inputUnavailable)
                }
                // A roster change earns the backup microphone a fresh start.
                self.backupMicrophoneFailureCount = 0
                self.backupMicrophoneRetryAt = 0
            }
        }
        audioDevices = devices
        refreshBackupMicrophoneTimer()
    }

    private static func audioDevicesDiagnostic(_ devices: [AudioDeviceInfo]) -> String {
        "outputs={\(CoreAudioDeviceCatalog.outputDevicesDiagnostic(devices))} " +
            CoreAudioDeviceCatalog.routeDiagnostic()
    }

    var hasCompatibleVoiceOutputDevice: Bool {
        VoiceOutputDevicePolicy.hasCompatibleDevice(in: audioDevices)
    }

    func macMicrophoneButtonTitle(using localization: LocalizationStore) -> String {
        let name = macMicrophoneSelectedDevice?.name
            ?? localization.text("audio.mac_microphone.input")
        if macMicrophoneEnabled {
            return String(
                format: localization.text("audio.mac_microphone.stop"),
                locale: localization.locale,
                arguments: [name]
            )
        }
        return String(
            format: localization.text("audio.mac_microphone.start"),
            locale: localization.locale,
            arguments: [name]
        )
    }

    var macMicrophoneVoiceGesture: VoiceGestureMode {
        // The choice below belongs to another app.
        if usesBuiltInVoiceTyping { return .hold }
        if let binding = settings.verifiedVoiceToolBinding,
           binding.tool == settings.onboardingVoiceTool, binding.shortcut == settings.voiceKeyMode {
            return binding.gestureMode
        }
        return settings.onboardingPreferredGesture ??
            (settings.voiceFnTapModeEnabled ? .toggle :
                VoiceToolAdapterProfile.profile(for: settings.onboardingVoiceTool).recommendedMode ?? .hold)
    }

    var macMicrophoneSelectedDevice: AudioDeviceInfo? {
        macMicrophoneDevices.first { $0.uid == settings.macMicrophoneInputUID }
    }

    var macMicrophoneSelectedDeviceIsReady: Bool {
        macMicrophoneSelectedDevice != nil
    }

    /// Selecting a device also makes it macOS's default input, unless that is the virtual
    /// microphone: apps then hear the selected device through it. The picker only
    /// offers input-ready devices, so this is a synchronous route request.
    func selectMacMicrophoneInput(_ uid: String) {
        guard settings.macMicrophoneInputUID != uid else { return }
        settings.macMicrophoneInputUID = uid
        guard let device = macMicrophoneDevices.first(where: { $0.uid == uid }) else { return }
        if backupMicrophoneFeedsApps,
           CoreAudioDeviceCatalog.defaultInputDevice()?.uid == settings.selectedAudioDeviceUID {
            AppLogger.shared.write("MAC MICROPHONE INPUT phase=switch_skipped reason=virtual_microphone_is_default")
            return
        }
        // The Bluetooth route can be recreated while the picker is open.
        let currentDevice = CoreAudioDeviceCatalog.inputDevices().first(where: {
            $0.uid == device.uid
        }) ?? device
        let result = CoreAudioDeviceCatalog.setDefaultInputDevice(currentDevice)
        AppLogger.shared.write(
            "MAC MICROPHONE INPUT phase=switch_requested " +
                "result=\(result == noErr ? "applied" : "failed")"
        )
    }

    // MARK: Backup microphone

    /// Any remote or manual voice activity owns the virtual microphone.
    /// While this is true the backup microphone's audio is dropped, not mixed.
    private var voiceActivityBlocksBackupMicrophone: Bool {
        let remoteIsBusy = bluetoothVoiceActive ||
            pendingBluetoothVoiceStartIdentifier != nil || pendingBluetoothVoiceStopReason != nil ||
            bluetoothVoiceStartupQueueOwner != nil
        // ClickMic types from the microphone of this Mac without the virtual one. Apps keep hearing it.
        if usesBuiltInVoiceTyping { return remoteIsBusy }
        return remoteIsBusy || isStreaming || microphoneVoice.isActive || microphoneVoice.isStopping ||
            voiceKeyLatch.isHeld || macMicrophoneState.isActive
    }

    private var backupMicrophoneHoldsVirtualAudio: Bool {
        started && !systemAudioSuspensionState.silencesBackupMicrophone &&
            (backupMicrophoneRouting.owner != .none || backupMicrophoneCaptureState != .idle)
    }

    /// With a backup microphone, an app that records from the virtual microphone never hears silence.
    private var backupMicrophoneCanAnswer: Bool {
        started && backupMicrophoneFeedsApps && macMicrophoneSelectedDeviceIsReady &&
            AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    /// After a change of the virtual microphone or of the voice typing tool.
    private func applyBackupMicrophoneChange() {
        if !macMicrophoneNeedsVoiceKey, macMicrophoneSession.isEnabled {
            macMicrophoneSession.toggle(from: .connectionPage)
        }
        backupMicrophoneFailure = nil
        backupMicrophoneFailureCount = 0
        backupMicrophoneRetryAt = 0
        refreshBackupMicrophoneTimer()
    }

    private func refreshBackupMicrophoneTimer() {
        let needed = started && backupMicrophoneFeedsApps
        if needed, backupMicrophoneTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + 0.15, repeating: 0.15, leeway: .milliseconds(30))
            timer.setEventHandler { [weak self] in self?.refreshBackupMicrophone() }
            timer.resume()
            backupMicrophoneTimer = timer
        } else if !needed, let timer = backupMicrophoneTimer {
            timer.cancel()
            backupMicrophoneTimer = nil
            refreshBackupMicrophone()
        }
    }

    private func refreshBackupMicrophone() {
        guard started, backupMicrophoneFeedsApps else {
            applyBackupMicrophoneRouting(consumers: [])
            return
        }
        guard !backupMicrophoneProbeInFlight else { return }
        backupMicrophoneProbeInFlight = true
        let virtualUID = settings.selectedAudioDeviceUID
        backupMicrophoneProbeQueue.async { [weak self] in
            let consumers = CoreAudioDeviceCatalog.inputConsumerBundleIDs(ofDeviceUID: virtualUID)
            DispatchQueue.main.async {
                guard let self else { return }
                self.backupMicrophoneProbeInFlight = false
                self.applyBackupMicrophoneRouting(consumers: consumers ?? [])
            }
        }
    }

    private func applyBackupMicrophoneRouting(consumers: [String]) {
        let isOn = started && backupMicrophoneFeedsApps
        if consumers != backupMicrophoneConsumers {
            backupMicrophoneConsumers = consumers
            AppLogger.shared.write(
                "BACKUP MICROPHONE phase=listeners count=\(consumers.count) " +
                    "apps=\(consumers.isEmpty ? "none" : consumers.joined(separator: ","))"
            )
        }
        let remoteBusy = voiceActivityBlocksBackupMicrophone
        let previousOwner = backupMicrophoneRouting.owner
        let decision = backupMicrophoneRouting.update(
            isOn: isOn,
            consumerActive: !consumers.isEmpty,
            remoteBusy: remoteBusy,
            now: ProcessInfo.processInfo.systemUptime
        )
        let owner = backupMicrophoneRouting.owner
        if owner != previousOwner {
            AppLogger.shared.write("BACKUP MICROPHONE phase=session owner=\(owner) remote_busy=\(remoteBusy)")
            if owner == .backup {
                backupMicrophoneFailure = nil
                backupMicrophoneFailureCount = 0
                backupMicrophoneRetryAt = 0
            }
        }
        if decision.capture, !systemAudioSuspensionState.silencesBackupMicrophone {
            startBackupMicrophoneCaptureIfNeeded(remoteBusy: remoteBusy)
        } else {
            let onlyTheRemoteWasHeard = backupMicrophoneCaptureState == .idle
            stopBackupMicrophoneCapture(reason: decision.capture ? "system_suspended" : "not_needed")
            if !decision.capture { backupMicrophoneFailure = nil }
            if onlyTheRemoteWasHeard, owner == .none, previousOwner != .none {
                releaseVirtualAudioOutputIfUnused(reason: "apps_stopped_recording")
            }
        }
        let paused = decision.capture && !decision.feed
        if paused != backupMicrophoneFeedPaused {
            backupMicrophoneFeedPaused = paused
            AppLogger.shared.write("BACKUP MICROPHONE phase=feed result=\(paused ? "yielded_to_remote" : "resumed")")
        }
        let status: BackupMicrophoneStatus
        if !isOn {
            status = .off
        } else if remoteBusy || owner == .remote {
            status = .remote
        } else if !decision.capture {
            status = .waiting
        } else if let failure = backupMicrophoneFailure {
            status = .failed(failure)
        } else {
            status = backupMicrophoneCaptureState == .running ? .live : .starting
        }
        if status != backupMicrophoneStatus { backupMicrophoneStatus = status }
    }

    private func startBackupMicrophoneCaptureIfNeeded(remoteBusy: Bool) {
        guard backupMicrophoneCaptureState == .idle else {
            if backupMicrophoneCaptureState == .running,
               backupMicrophoneCaptureUID != settings.macMicrophoneInputUID {
                stopBackupMicrophoneCapture(reason: "input_changed")
            }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= backupMicrophoneRetryAt, backupMicrophoneFailureCount < 5 else { return }
        func reject(_ failure: MacMicrophoneFailure) {
            if backupMicrophoneFailure != failure {
                AppLogger.shared.write("BACKUP MICROPHONE phase=rejected reason=\(failure.rawValue)")
            }
            backupMicrophoneFailure = failure
            backupMicrophoneRetryAt = now + 2
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            // Nobody is asked before an app really wants to hear this microphone.
            backupMicrophoneRetryAt = now + 1
            if !backupMicrophonePermissionRequested {
                backupMicrophonePermissionRequested = true
                AppLogger.shared.write("BACKUP MICROPHONE phase=permission_requested")
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            }
            return
        default:
            reject(.permission); return
        }
        guard let input = macMicrophoneSelectedDevice else { reject(.inputUnavailable); return }
        let output = audioDevices.first { $0.uid == settings.selectedAudioDeviceUID }
        guard let output,
              [.clickMicVirtual, .blackHole2ch].contains(VirtualAudioDeviceDiagnosticKind.classify(output)) else {
            reject(.outputUnavailable); return
        }
        backupMicrophoneOperationID &+= 1
        let operation = backupMicrophoneOperationID
        backupMicrophoneCaptureState = .starting
        backupMicrophoneCaptureUID = input.uid
        backupMicrophoneLeveler.start(input.uid)
        AppLogger.shared.write(
            "BACKUP MICROPHONE operation_id=\(operation) phase=requested " +
                "remote_busy=\(remoteBusy)"
        )
        if !remoteBusy { requestVirtualAudioForBackupMicrophone() }
        backupMicrophoneCapture.start(
            input: input,
            operationID: operation,
            onSamples: { [weak self] samples in
                self?.receiveBackupMicrophoneAudio(samples, operation: operation)
            },
            onFailure: { [weak self] failure in
                self?.backupMicrophoneCaptureDidFail(failure, operation: operation)
            },
            completion: { [weak self] failure in
                guard let self, self.backupMicrophoneOperationID == operation,
                      self.backupMicrophoneCaptureState == .starting else { return }
                if let failure {
                    self.backupMicrophoneCaptureDidFail(failure, operation: operation)
                    return
                }
                self.backupMicrophoneCaptureState = .running
                self.backupMicrophoneFailure = nil
                self.backupMicrophoneFailureCount = 0
                AppLogger.shared.write("BACKUP MICROPHONE operation_id=\(operation) phase=started result=capturing")
            }
        )
    }

    private func backupMicrophoneCaptureDidFail(_ failure: MacMicrophoneFailure, operation: UInt64) {
        guard operation == backupMicrophoneOperationID, backupMicrophoneCaptureState != .idle else { return }
        backupMicrophoneFailure = failure
        backupMicrophoneFailureCount += 1
        backupMicrophoneRetryAt = ProcessInfo.processInfo.systemUptime + 3
        AppLogger.shared.write(
            "BACKUP MICROPHONE operation_id=\(operation) phase=failed reason=\(failure.rawValue) " +
                "attempt=\(backupMicrophoneFailureCount)"
        )
        stopBackupMicrophoneCapture(reason: "failed")
    }

    private func stopBackupMicrophoneCapture(reason: String) {
        guard backupMicrophoneCaptureState != .idle else { return }
        let operation = backupMicrophoneOperationID
        backupMicrophoneCaptureState = .idle
        // Later callbacks from this capture are stale.
        backupMicrophoneOperationID &+= 1
        AppLogger.shared.write("BACKUP MICROPHONE operation_id=\(operation) phase=stopped reason=\(reason)")
        backupMicrophoneCapture.stop { [weak self] in
            self?.releaseVirtualAudioOutputIfUnused(reason: "backup_microphone_stopped")
        }
    }

    private func requestVirtualAudioForBackupMicrophone() {
        guard !audioOutput.isOutputReady else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - backupMicrophoneOutputRequestedAt >= 2 else { return }
        backupMicrophoneOutputRequestedAt = now
        ensureVirtualAudioOutputReady(reason: "backup_microphone") { _ in }
    }

    private func receiveBackupMicrophoneAudio(_ samples: [Int16], operation: UInt64) {
        guard operation == backupMicrophoneOperationID, backupMicrophoneCaptureState != .idle,
              !voiceActivityBlocksBackupMicrophone else { return }
        guard audioOutput.isOutputReady else {
            requestVirtualAudioForBackupMicrophone()
            return
        }
        // The microphone and the virtual device run on different clocks. Dropping a
        // batch when playback falls behind keeps a long always-on feed from lagging.
        guard audioOutput.pendingVoiceSampleCountForDiagnostics < 6_400 else { return }
        _ = audioOutput.enqueue(samples: settings.levelsMicrophones ? backupMicrophoneLeveler.process(samples) : samples)
    }

    /// ClickMic writes down what the remote says. An app that records from the virtual microphone hears it too.
    private func sendRemoteVoiceToRecordingApps(_ samples: [Int16]) {
        guard !backupMicrophoneConsumers.isEmpty else { return }
        guard audioOutput.isOutputReady else {
            requestVirtualAudioForBackupMicrophone()
            return
        }
        _ = audioOutput.enqueue(samples: samples)
    }

    func toggleMacMicrophone(from entry: MacMicrophoneEntry) {
        guard macMicrophoneNeedsVoiceKey else { return }
        if !macMicrophoneSession.isEnabled {
            guard macMicrophoneSelectedDeviceIsReady else {
                AppLogger.shared.write("MAC MICROPHONE phase=rejected reason=input_unavailable")
                return
            }
            let mode = settings.voiceKeyMode
            let gesture = macMicrophoneVoiceGesture
            macMicrophoneVoiceKeyMonitor.onEdge = { [weak self] pressed, observedAt in
                self?.macMicrophoneSession.handleVoiceKey(pressed: pressed, gesture: gesture, observedAt: observedAt)
            }
            macMicrophoneMonitoredMode = mode
            macMicrophoneMonitoredGesture = gesture
        }
        macMicrophoneSession.toggle(from: entry)
    }

    private func prepareMacMicrophone(completion: @escaping (MacMicrophoneFailure?) -> Void) {
        let operation = macMicrophoneSession.operationID
        guard macMicrophoneVoiceKeyMonitor.start(mode: macMicrophoneMonitoredMode ?? settings.voiceKeyMode) else {
            completion(.inputMonitoring)
            return
        }
        let resume: (Bool) -> Void = { [weak self] granted in
            guard let self, self.macMicrophoneSession.operationID == operation,
                  self.macMicrophoneState == .preparing else { return }
            guard granted else { completion(.permission); return }
            guard self.macMicrophoneDevices.contains(where: {
                $0.uid == self.settings.macMicrophoneInputUID
            }) else {
                completion(.inputUnavailable); return
            }
            if self.usesBuiltInVoiceTyping { completion(nil); return }
            let output = self.audioDevices.first { $0.uid == self.settings.selectedAudioDeviceUID }
            guard let output, [.clickMicVirtual, .blackHole2ch].contains(VirtualAudioDeviceDiagnosticKind.classify(output)) else {
                completion(.outputUnavailable); return
            }
            self.ensureVirtualAudioOutputReady(reason: "mac_microphone_audio_start") { [weak self] ready in
                guard let self, self.macMicrophoneSession.operationID == operation,
                      self.macMicrophoneState == .preparing else { return }
                completion(ready ? nil : .outputUnavailable)
            }
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: resume(true)
        case .notDetermined:
            AppLogger.shared.write("MAC MICROPHONE operation_id=\(operation) phase=permission_requested")
            AVCaptureDevice.requestAccess(for: .audio) { granted in DispatchQueue.main.async { resume(granted) } }
        default: resume(false)
        }
    }

    private func startMacMicrophoneCapture(completion: @escaping (MacMicrophoneFailure?) -> Void) {
        guard let input = macMicrophoneDevices.first(where: {
            $0.uid == settings.macMicrophoneInputUID
        }), !isStreaming, startMicrophoneVoice() else {
            completion(.inputUnavailable); return
        }
        let operation = macMicrophoneSession.operationID
        AppLogger.shared.write("MAC MICROPHONE operation_id=\(operation) phase=route_ready voice_operation_id=\(activeMicrophoneVoiceOperationID ?? "none") mode=physical_voice_key voice_key_injection=none key_event_passthrough=true target_activation=none target_response=unknown")
        macMicrophoneCapture.start(input: input, operationID: operation,
            onSamples: { [weak self] samples in
                self?.macMicrophoneSession.observePCM(samples)
                self?.receiveMicrophoneAudio(samples)
            },
            onFailure: { [weak self] failure in self?.macMicrophoneSession.stop(failure: failure) },
            completion: completion)
    }

    /// 连接页唯一的音量滑块：立即作用到送往语音工具的声音，不需要重建音频链路。
    func updateOutputVolumePercent(_ percent: Double) {
        let clamped = VirtualAudioOutputLevelPolicy.clampedPercent(percent)
        if settings.outputVolumePercent != clamped {
            settings.outputVolumePercent = clamped
        }
        applyOutputVolume()
    }

    /// Takes effect with the next press of the voice button, and at once for the backup microphone.
    func setLevelsMicrophones(_ isOn: Bool) {
        settings.levelsMicrophones = isOn
        applyOutputVolume()
    }

    private func applyOutputVolume() {
        audioOutput.setOutputLevelPercent(
            settings.levelsMicrophones ? VirtualAudioOutputLevelPolicy.defaultPercent : settings.outputVolumePercent)
    }

    func applyAudioSettings(
        reason: String = "settings_change",
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        if macMicrophoneState.isActive {
            macMicrophoneSession.stop(failure: .interrupted)
            completion(false)
            return
        }
        refreshBackupMicrophoneTimer()
        guard shouldKeepVirtualAudioActive else {
            releaseVirtualAudioOutputIfUnused(reason: reason)
            completion(false)
            return
        }
        configureVirtualAudioOutput(reason: reason, completion: completion)
    }

    func handleSystemAudioLifecycle(_ event: SystemAudioLifecycleEvent) {
        let changed = systemAudioSuspensionState.apply(event)
        AppLogger.shared.write(
            "SYSTEM AUDIO event=\(event.rawValue) changed=\(changed) " +
                "suspended=\(systemAudioSuspensionState.isSuspended) " +
                "reasons=\(systemAudioSuspensionState.diagnostic) started=\(started) " +
                "ready_bridges=\(readyBluetoothBridgeCount) " +
                "configured_bridges=\(bluetoothBridges.count) " +
                "discovery_bridge=\(discoveryBluetoothBridge != nil) " +
                "bluetooth_voice=\(bluetoothVoiceActive) " +
                "microphone_voice=\(microphoneVoice.isActive) " +
                "audio_ready=\(isAudioOutputReady)"
        )
        if event == .systemDidWake { keyboards.refresh() }
        // 唤醒补写不放在 `changed` 之后：即使本次没有观察到配对的睡眠事件，
        // 系统唤醒本身仍会让 HID 服务重新附着，语音键映射同样需要写回。
        if VoiceFunctionMappingWakeRecoveryPolicy.shouldSchedule(
            event: event,
            started: started,
            customMappingEnabled: settings.customMappingEnabled,
            isSuspended: systemAudioSuspensionState.isSuspended,
            displayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0
        ) {
            scheduleVoiceFunctionMappingWakeRecovery()
        } else if event.isSuspending {
            cancelVoiceFunctionMappingWakeRecovery(reason: event.rawValue)
            cancelNativeKeyMappingRepair(reason: event.rawValue)
        }
        let selectedProfile = settings.selectedRemoteProfile
        let selectedRemoteConfigured = selectedProfile.map {
            $0.bluetoothIdentifier != nil
        } ?? false
        let selectedRemoteConnected = selectedProfile.map { isRemoteConnected($0.id) } ?? false
        let shouldRecoverUserWake = BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
            event: event,
            started: started,
            displayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0,
            selectedRemoteConfigured: selectedRemoteConfigured,
            selectedRemoteConnected: selectedRemoteConnected,
            voiceLinkActive: hasActiveVirtualAudioSource
        )
        if shouldRecoverUserWake {
            if systemAudioSuspensionState.isSuspended {
                // The display can wake before the user session becomes
                // active. Keep this wake until the last suspension reason
                // clears; session activation itself is not a wake event.
                if pendingUserWakeVoiceLinkRecoveryEvent != event {
                    pendingUserWakeVoiceLinkRecoveryEvent = event
                    AppLogger.shared.write(
                        "SYSTEM AUDIO user_wake_voice_link recovery deferred event=\(event.rawValue) " +
                            "remaining_reasons=\(systemAudioSuspensionState.diagnostic)"
                    )
                }
            } else if !changed {
                // A wake can arrive without the paired sleep notification (for
                // example during app startup). The bridge is not suspended in
                // that case, so recover now instead of waiting for a transition
                // that will never arrive.
                pendingUserWakeVoiceLinkRecoveryEvent = nil
                recoverSelectedBluetoothVoiceLinkAfterUserWake()
            }
        } else if event.isSuspending {
            pendingUserWakeVoiceLinkRecoveryEvent = nil
        }
        guard started, changed else { return }
        if event.isSuspending { macMicrophoneSession.stop(failure: .interrupted) }
        setBluetoothSystemSuspended(
            systemAudioSuspensionState.isSuspended,
            reason: event.rawValue
        )
        // Consume the user-present wake before the audio-startup early
        // return: the BLE voice link can recover while the virtual audio
        // engine is still starting.
        var didRecoverUserWake = false
        if !systemAudioSuspensionState.isSuspended {
            let pendingWakeEvent = pendingUserWakeVoiceLinkRecoveryEvent
            pendingUserWakeVoiceLinkRecoveryEvent = nil
            let shouldConsumePendingUserWake = pendingWakeEvent.map {
                BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake(
                    event: $0,
                    started: started,
                    displayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0,
                    selectedRemoteConfigured: selectedRemoteConfigured,
                    selectedRemoteConnected: selectedRemoteConnected,
                    voiceLinkActive: hasActiveVirtualAudioSource
                )
            } ?? false
            if pendingWakeEvent != nil, !shouldConsumePendingUserWake {
                AppLogger.shared.write(
                    "SYSTEM AUDIO user_wake_voice_link recovery skipped " +
                        "reason=target_unavailable deferred=true"
                )
            }
            didRecoverUserWake = shouldRecoverUserWake || shouldConsumePendingUserWake
            if didRecoverUserWake {
                if shouldConsumePendingUserWake {
                    AppLogger.shared.write(
                        "SYSTEM AUDIO user_wake_voice_link recovery requested " +
                            "deferred_consumed=true event=\(pendingWakeEvent?.rawValue ?? "none")"
                    )
                }
                recoverSelectedBluetoothVoiceLinkAfterUserWake()
            }
        }
        guard !audioStartupPending else {
            AppLogger.shared.write(
                "SYSTEM AUDIO lifecycle_deferred event=\(event.rawValue) cause=audio_startup_pending " +
                    "suspended=\(systemAudioSuspensionState.isSuspended)"
            )
            if !systemAudioSuspensionState.isSuspended {
                resumeBluetoothConnectionCyclesIfNeeded(reason: event.rawValue)
            }
            return
        }

        if event.isSuspending {
            if hasActiveVirtualAudioSource {
                AppLogger.shared.write(
                    "SYSTEM AUDIO suspend_deferred event=\(event.rawValue) " +
                        "bluetooth_voice=\(bluetoothVoiceActive) " +
                        "microphone_voice=\(microphoneVoice.isActive)"
                )
                return
            }
            releaseVirtualAudioOutputIfUnused(reason: "system_\(event.rawValue)")
            return
        }

        guard !systemAudioSuspensionState.isSuspended else {
            AppLogger.shared.write(
                "SYSTEM AUDIO resume_deferred event=\(event.rawValue) " +
                    "remaining_reasons=\(systemAudioSuspensionState.diagnostic)"
            )
            return
        }
        resumeVirtualAudioOutputIfNeeded(reason: "system_\(event.rawValue)")
        // Keep the existing all-bridge system-wake recovery for other
        // configured remotes. The selected bridge either already joined the
        // user-present episode above or stays eligible for this path.
        if BluetoothWakeRecoveryPolicy.shouldForceReconnect(event: event, started: started) {
            recoverBluetoothVoiceLink(reason: "system_wake", trigger: .systemWake)
        } else if !didRecoverUserWake,
                  BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume(
                      started: started,
                      configuredBridgeCount: bluetoothBridges.count,
                      readyBridgeCount: readyBluetoothBridgeCount,
                      voiceLinkActive: hasActiveVirtualAudioSource
                  ) {
            AppLogger.shared.write(
                "SYSTEM AUDIO voice_link_recovery event=\(event.rawValue) " +
                    "cause=no_ready_bridge ready_bridges=0 " +
                    "configured_bridges=\(bluetoothBridges.count) " +
                    "discovery_bridge=\(discoveryBluetoothBridge != nil) " +
                    "audio_ready=\(isAudioOutputReady)"
            )
            recoverBluetoothVoiceLink(reason: "session_activated")
        }
        resumeBluetoothConnectionCyclesIfNeeded(reason: event.rawValue)
    }

    private func configureVirtualAudioOutput(
        reason: String,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        cancelVirtualAudioReleaseIfPending(trigger: "rebind_\(reason)")
        virtualAudioReleaseGeneration &+= 1
        audioConfigurationGeneration &+= 1
        if !reason.hasPrefix("recovery_") {
            invalidatePendingAudioRecovery()
        }
        let generation = audioConfigurationGeneration
        let deviceUID = settings.selectedAudioDeviceUID
        AppLogger.shared.write("AUDIO REBIND begin reason=\(reason) state={\(audioOutput.diagnosticState())}")
        // 音量作用在写缓冲的出口，重启链路不会丢；这里再同步一次，避免外部重建后回到 100%。
        applyOutputVolume()
        audioOutput.configureAsync(deviceUID: deviceUID) { [weak self] configured in
            DispatchQueue.main.async {
                guard let self,
                      self.started,
                      self.audioConfigurationGeneration == generation
                else {
                    completion(false)
                    return
                }
                self.audioStatus = self.audioOutput.status
                self.isAudioOutputReady = self.audioOutput.isOutputReady
                self.logRemoteCardStatusChanges()
                let reportsReady = AudioConfigurationCompletionPolicy.reportsReady(
                    configured: configured,
                    readyNow: self.isAudioOutputReady
                )
                AppLogger.shared.write(
                    "AUDIO REBIND finished reason=\(reason) success=\(configured) status=\(self.audioStatus.key) " +
                        "ready=\(self.isAudioOutputReady) selected_available=\(self.selectedAudioDeviceIsAvailable) " +
                        "state={\(self.audioOutput.diagnosticState())}"
                )
                let loggedReason: String
                if reason.contains("voice") {
                    loggedReason = "voice_start"
                } else if reason.contains("startup") {
                    loggedReason = "startup"
                } else {
                    loggedReason = "recovery"
                }
                self.recordDiagnosticEvent(
                    component: "audio",
                    action: "configure",
                    phase: "completed",
                    result: reportsReady ? "ready" : "failed",
                    reason: loggedReason,
                    source: "app"
                )
                if reportsReady {
                    self.resetAudioRecoveryRetryState()
                }
                if configured {
                    self.restoreManagedDefaultInputIfAppropriate(reason: reason)
                    self.scheduleIdleVirtualAudioRelease()
                }
                completion(reportsReady)
            }
        }
    }

    private func invalidatePendingAudioRecovery() {
        audioRecoveryGeneration &+= 1
        audioRecoveryWorkItem?.cancel()
        audioRecoveryWorkItem = nil
        audioRecoveryInFlightGeneration = nil
        resetAudioRecoveryRetryState()
    }

    private func resetAudioRecoveryRetryState() {
        audioRecoveryBackoffState.reset()
        audioRecoveryRetryWorkItem?.cancel()
        audioRecoveryRetryWorkItem = nil
        audioRecoveryRetryExhausted = false
    }

    @discardableResult
    private func ensureVirtualAudioOutputReady(reason: String) -> Bool {
        isAudioOutputReady = audioOutput.isOutputReady
        guard !isAudioOutputReady else {
            invalidatePendingAudioRecovery()
            AppLogger.shared.write(
                "AUDIO HEALTH ready reason=\(reason) state={\(audioOutput.diagnosticState())}"
            )
            return true
        }
        AppLogger.shared.write(
            "AUDIO HEALTH stale reason=\(reason) state={\(audioOutput.diagnosticState())}"
        )
        configureVirtualAudioOutput(reason: reason)
        return false
    }

    private func ensureVirtualAudioOutputReady(
        reason: String,
        completion: @escaping (Bool) -> Void
    ) {
        if audioOutput.isOutputReady {
            isAudioOutputReady = true
            invalidatePendingAudioRecovery()
            completion(true)
            return
        }
        AppLogger.shared.write(
            "AUDIO HEALTH stale reason=\(reason) state={\(audioOutput.diagnosticState())}"
        )
        configureVirtualAudioOutput(reason: reason, completion: completion)
    }

    private func startObservingAudioHardware() {
        guard observedAudioHardwareAddresses.isEmpty else { return }
        rememberCurrentUserInputDeviceIfNeeded(reason: "audio_monitor_start")
        for selector in [
            kAudioHardwarePropertyDevices,
            kAudioHardwarePropertyDefaultInputDevice,
            kAudioHardwarePropertyDefaultOutputDevice,
            kAudioHardwarePropertyDefaultSystemOutputDevice,
        ] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let result = AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                audioHardwareListenerQueue,
                audioHardwareListener
            )
            if result == noErr {
                observedAudioHardwareAddresses.append(address)
            } else {
                AppLogger.shared.write(
                    "AUDIO RECOVERY listener_failed selector=\(selector) " +
                        AppLogger.errorFields(domain: "os_status", code: Int(result))
                )
            }
        }
        AppLogger.shared.write("AUDIO ROUTE_MONITOR started properties=\(Self.audioHardwarePropertyNames(for: observedAudioHardwareAddresses))")
    }

    private func stopObservingAudioHardware() {
        for var address in observedAudioHardwareAddresses {
            _ = AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                audioHardwareListenerQueue,
                audioHardwareListener
            )
        }
        if !observedAudioHardwareAddresses.isEmpty {
            AppLogger.shared.write("AUDIO ROUTE_MONITOR stopped properties=\(Self.audioHardwarePropertyNames(for: observedAudioHardwareAddresses))")
        }
        observedAudioHardwareAddresses.removeAll()
    }

    private func scheduleAudioRecovery(reason: String, details: String = "") {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.started else { return }
            if details == "properties=default_input" {
                self.rememberCurrentUserInputDeviceIfNeeded(reason: "hardware_change")
            }
            guard !self.settings.selectedAudioDeviceUID.isEmpty else {
                AppLogger.shared.write("AUDIO RECOVERY ignored reason=\(reason) detail=\(details) no_selected_device")
                return
            }
            guard details != "properties=default_input" else {
                self.refreshAudioDevices()
                AppLogger.shared.write(
                    "AUDIO RECOVERY ignored reason=\(reason) detail=\(details) explicit_output_unchanged"
                )
                return
            }
            let configurationHealthy = self.audioOutput.isConfigurationHealthyForDiagnostics
            guard !VirtualAudioRecoveryPolicy.shouldIgnoreDefaultSystemOutputChange(
                details: details,
                configurationHealthy: configurationHealthy
            ) else {
                self.refreshAudioDevices()
                AppLogger.shared.write(
                    "AUDIO RECOVERY ignored reason=\(reason) detail=\(details) " +
                        "explicit_output_healthy=true state={\(self.audioOutput.diagnosticState())}"
                )
                return
            }
            guard self.shouldKeepVirtualAudioActive else {
                self.refreshAudioDevices()
                if VirtualAudioRecoveryPolicy.shouldInvalidateIdleAllocatedOutput(
                    details: details,
                    hasAllocatedOutputResources: self.audioOutput.hasAllocatedOutputResources,
                    isStreaming: self.isStreaming
                ) {
                    self.audioOutput.invalidateReadinessForHardwareRouteChange()
                    AppLogger.shared.write(
                        "AUDIO RECOVERY invalidated reason=\(reason) detail=\(details) " +
                            "action=release_idle_output state={\(self.audioOutput.diagnosticState())}"
                    )
                    self.releaseVirtualAudioOutputIfUnused(reason: "hardware_route_change")
                    return
                }
                AppLogger.shared.write(
                    "AUDIO RECOVERY ignored reason=\(reason) detail=\(details) virtual_audio_inactive"
                )
                return
            }
            if reason == "engine_configuration_change", self.audioRecoveryInFlightGeneration != nil {
                AppLogger.shared.write(
                    "AUDIO RECOVERY ignored reason=\(reason) detail=\(details) recovery_in_flight " +
                        "retry_attempt=\(self.audioRecoveryBackoffState.retryCount) " +
                        "state={\(self.audioOutput.diagnosticState())}"
                )
                return
            }
            if reason == "engine_configuration_change", self.audioRecoveryRetryWorkItem != nil {
                AppLogger.shared.write(
                    "AUDIO RECOVERY ignored reason=\(reason) detail=\(details) retry_pending " +
                        "retry_attempt=\(self.audioRecoveryBackoffState.retryCount) " +
                        "state={\(self.audioOutput.diagnosticState())}"
                )
                return
            }
            if reason == "engine_configuration_change", self.audioRecoveryRetryExhausted {
                AppLogger.shared.write(
                    "AUDIO RECOVERY ignored reason=\(reason) detail=\(details) retry_exhausted " +
                        "retry_attempt=\(self.audioRecoveryBackoffState.retryCount) " +
                        "active_audio=\(self.hasActiveVirtualAudioSource) " +
                        "state={\(self.audioOutput.diagnosticState())}"
                )
                return
            }
            if reason == "hardware_change" {
                self.audioRecoveryBackoffState.reset()
                self.audioRecoveryRetryWorkItem?.cancel()
                self.audioRecoveryRetryWorkItem = nil
                self.audioRecoveryInFlightGeneration = nil
                self.audioRecoveryRetryExhausted = false
            }
            self.audioRecoveryCoalescingState.recordEvent(reason: reason)
            self.audioRecoveryGeneration &+= 1
            let generation = self.audioRecoveryGeneration
            self.audioRecoveryWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self,
                      self.started,
                      self.audioRecoveryGeneration == generation
                else { return }
                self.audioRecoveryInFlightGeneration = nil
                let startedAtUptime = ProcessInfo.processInfo.systemUptime
                let coalesced = self.audioRecoveryCoalescingState.consumePendingEvents()
                let effectiveReason = coalesced.includesHardwareChange
                    ? "hardware_change"
                    : reason
                if coalesced.includesHardwareChange {
                    self.audioRecoveryBackoffState.reset()
                    self.audioRecoveryRetryWorkItem?.cancel()
                    self.audioRecoveryRetryWorkItem = nil
                    self.audioRecoveryInFlightGeneration = nil
                    self.audioRecoveryRetryExhausted = false
                }
                AppLogger.shared.write(
                    "AUDIO RECOVERY operation_id=\(generation) phase=started result=pending " +
                        "requested_reason=\(reason) effective_reason=\(effectiveReason) " +
                        "detail=\(details) coalesced_events=\(coalesced.count) " +
                        "includes_hardware_change=\(coalesced.includesHardwareChange)"
                )
                if reason == "engine_configuration_change" && !coalesced.includesHardwareChange {
                    let snapshot = self.audioOutput.diagnosticSnapshot()
                    let configurationHealthy = snapshot.engineRunning &&
                        snapshot.playerPlaying &&
                        snapshot.boundToSelectedDevice == true
                    guard AudioEngineConfigurationChangePolicy.needsRecovery(
                        boundToSelectedDevice: snapshot.boundToSelectedDevice,
                        configurationHealthy: configurationHealthy,
                        hasActiveAudioSource: self.hasActiveVirtualAudioSource,
                        pendingVoiceBufferCount: snapshot.pendingBuffers
                    ) else {
                        let ignoredReason = configurationHealthy
                            ? "configuration_healthy"
                            : "still_bound_idle"
                        AppLogger.shared.write(
                            "AUDIO RECOVERY operation_id=\(generation) phase=completed result=ignored " +
                                "reason=engine_configuration_change decision=\(ignoredReason) " +
                                "detail=\(details) coalesced_events=\(coalesced.count) " +
                                "includes_hardware_change=false " +
                                "active_audio=\(self.hasActiveVirtualAudioSource) " +
                                "pending_buffers=\(snapshot.pendingBuffers) pending_samples=\(snapshot.pendingSamples) " +
                                "engine_running=\(snapshot.engineRunning) player_playing=\(snapshot.playerPlaying) " +
                                "bound_to_selected=\(self.optionalDiagnosticBool(snapshot.boundToSelectedDevice)) " +
                                "elapsed_ms=\(self.elapsedMilliseconds(since: startedAtUptime)) " +
                                "state={\(self.audioOutput.diagnosticState())}"
                        )
                        self.audioRecoveryWorkItem = nil
                        return
                    }
                }
                AppLogger.shared.write(
                    "AUDIO RECOVERY operation_id=\(generation) phase=applying result=pending " +
                        "reason=\(effectiveReason) detail=\(details) " +
                        "coalesced_events=\(coalesced.count) " +
                        "includes_hardware_change=\(coalesced.includesHardwareChange) " +
                        "state={\(self.audioOutput.diagnosticState())}"
                )
                self.refreshAudioDevices()
                self.audioRecoveryInFlightGeneration = generation
                self.applyAudioSettings(reason: "recovery_\(effectiveReason)") { [weak self] _ in
                    guard let self,
                          self.audioRecoveryGeneration == generation
                    else { return }
                    if self.audioRecoveryInFlightGeneration == generation {
                        self.audioRecoveryInFlightGeneration = nil
                    }
                    let completedSnapshot = self.audioOutput.diagnosticSnapshot()
                    let ready = completedSnapshot.engineRunning &&
                        completedSnapshot.playerPlaying &&
                        completedSnapshot.boundToSelectedDevice == true
                    AppLogger.shared.write(
                        "AUDIO RECOVERY operation_id=\(generation) phase=completed " +
                            "result=\(ready ? "ready" : "degraded") reason=\(effectiveReason) " +
                            "engine_running=\(completedSnapshot.engineRunning) " +
                            "player_playing=\(completedSnapshot.playerPlaying) " +
                            "bound_to_selected=\(self.optionalDiagnosticBool(completedSnapshot.boundToSelectedDevice)) " +
                            "pending_buffers=\(completedSnapshot.pendingBuffers) " +
                            "pending_samples=\(completedSnapshot.pendingSamples) " +
                            "elapsed_ms=\(self.elapsedMilliseconds(since: startedAtUptime)) " +
                            "state={\(self.audioOutput.diagnosticState())}"
                    )
                    self.audioRecoveryWorkItem = nil
                    if ready {
                        self.resetAudioRecoveryRetryState()
                    } else if self.shouldKeepVirtualAudioActive,
                              !self.systemAudioSuspensionState.isSuspended {
                        self.scheduleAudioRecoveryRetry(reason: effectiveReason)
                    } else {
                        let reason = self.systemAudioSuspensionState.isSuspended
                            ? "system_suspended"
                            : "virtual_audio_inactive"
                        self.skipAudioRecoveryRetry(reason: reason)
                    }
                }
            }
            self.audioRecoveryWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
        }
    }

    private func skipAudioRecoveryRetry(reason: String) {
        let attempts = audioRecoveryBackoffState.retryCount
        audioRecoveryRetryWorkItem?.cancel()
        audioRecoveryRetryWorkItem = nil
        audioRecoveryInFlightGeneration = nil
        audioRecoveryBackoffState.reset()
        AppLogger.shared.write(
            "AUDIO RECOVERY retry_skipped reason=\(reason) " +
                "attempt=\(attempts) state={\(audioOutput.diagnosticState())}"
        )
    }

    private func scheduleAudioRecoveryRetry(reason: String) {
        guard started else {
            audioRecoveryRetryWorkItem = nil
            return
        }
        guard !systemAudioSuspensionState.isSuspended else {
            skipAudioRecoveryRetry(reason: "system_suspended")
            return
        }
        guard shouldKeepVirtualAudioActive else {
            skipAudioRecoveryRetry(reason: "virtual_audio_inactive")
            return
        }
        guard !macMicrophoneState.isActive else {
            skipAudioRecoveryRetry(reason: "mac_microphone_active")
            return
        }
        guard let delay = audioRecoveryBackoffState.nextRetryDelay() else {
            audioRecoveryRetryWorkItem = nil
            audioRecoveryInFlightGeneration = nil
            audioRecoveryRetryExhausted = true
            AppLogger.shared.write(
                "AUDIO RECOVERY retry_exhausted reason=\(reason) " +
                    "attempts=\(audioRecoveryBackoffState.retryCount) " +
                    "state={\(audioOutput.diagnosticState())}"
            )
            return
        }
        let attempt = audioRecoveryBackoffState.retryCount
        audioRecoveryRetryWorkItem?.cancel()
        let generation = audioRecoveryGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.started,
                  self.audioRecoveryGeneration == generation
            else { return }
            self.audioRecoveryInFlightGeneration = nil
            let snapshot = self.audioOutput.diagnosticSnapshot()
            if snapshot.engineRunning,
               snapshot.playerPlaying,
               snapshot.boundToSelectedDevice == true {
                self.audioRecoveryBackoffState.reset()
                self.audioRecoveryRetryWorkItem = nil
                self.audioRecoveryInFlightGeneration = nil
                AppLogger.shared.write(
                    "AUDIO RECOVERY retry completed result=ready reason=already_healthy " +
                        "attempt=\(attempt)"
                )
                return
            }
            guard self.systemAudioSuspensionState.isSuspended == false else {
                self.skipAudioRecoveryRetry(reason: "system_suspended")
                return
            }
            guard self.shouldKeepVirtualAudioActive else {
                self.skipAudioRecoveryRetry(reason: "virtual_audio_inactive")
                return
            }
            guard !self.macMicrophoneState.isActive else {
                self.skipAudioRecoveryRetry(reason: "mac_microphone_active")
                return
            }
            guard self.hasActiveVirtualAudioSource || snapshot.pendingBuffers > 0 else {
                self.skipAudioRecoveryRetry(reason: "no_active_audio")
                return
            }
            AppLogger.shared.write(
                "AUDIO RECOVERY retry started attempt=\(attempt) " +
                    "delay_ms=\(Int(delay * 1_000)) reason=\(reason) " +
                    "state={\(self.audioOutput.diagnosticState())}"
            )
            self.audioRecoveryInFlightGeneration = generation
            self.applyAudioSettings(reason: "recovery_retry") { [weak self] _ in
                guard let self,
                      self.audioRecoveryGeneration == generation
                else { return }
                if self.audioRecoveryInFlightGeneration == generation {
                    self.audioRecoveryInFlightGeneration = nil
                }
                let completedSnapshot = self.audioOutput.diagnosticSnapshot()
                let ready = completedSnapshot.engineRunning &&
                    completedSnapshot.playerPlaying &&
                    completedSnapshot.boundToSelectedDevice == true
                AppLogger.shared.write(
                    "AUDIO RECOVERY retry completed " +
                        "result=\(ready ? "ready" : "degraded") attempt=\(attempt) " +
                        "reason=\(reason) " +
                        "engine_running=\(completedSnapshot.engineRunning) " +
                        "player_playing=\(completedSnapshot.playerPlaying) " +
                        "bound_to_selected=\(self.optionalDiagnosticBool(completedSnapshot.boundToSelectedDevice)) " +
                        "pending_buffers=\(completedSnapshot.pendingBuffers) " +
                        "pending_samples=\(completedSnapshot.pendingSamples) " +
                        "state={\(self.audioOutput.diagnosticState())}"
                )
                if ready {
                    self.resetAudioRecoveryRetryState()
                } else {
                    self.scheduleAudioRecoveryRetry(reason: reason)
                }
            }
        }
        audioRecoveryRetryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func audioHardwarePropertyNames(
        count: UInt32,
        addresses: UnsafePointer<AudioObjectPropertyAddress>
    ) -> String {
        guard count > 0 else { return "none" }
        return (0..<Int(count))
            .map { audioHardwarePropertyName(addresses[$0].mSelector) }
            .joined(separator: ",")
    }

    private static func audioHardwarePropertyNames(
        for addresses: [AudioObjectPropertyAddress]
    ) -> String {
        addresses.map { audioHardwarePropertyName($0.mSelector) }.joined(separator: ",")
    }

    private static func audioHardwarePropertyName(
        _ selector: AudioObjectPropertySelector
    ) -> String {
        switch selector {
        case kAudioHardwarePropertyDevices:
            return "devices"
        case kAudioHardwarePropertyDefaultInputDevice:
            return "default_input"
        case kAudioHardwarePropertyDefaultOutputDevice:
            return "default_output"
        case kAudioHardwarePropertyDefaultSystemOutputDevice:
            return "default_system_output"
        default:
            return "selector_\(selector)"
        }
    }

    func applyHIDSettings(
        allowVoiceKeyModeFallback: Bool = true
    ) {
        if macMicrophoneEnabled,
           macMicrophoneMonitoredMode != settings.voiceKeyMode || macMicrophoneMonitoredGesture != macMicrophoneVoiceGesture {
            macMicrophoneSession.stop(failure: .interrupted)
        }
        let permissionSnapshot = HIDPermissionSnapshot.current
        appliedHIDPermissionSnapshot = permissionSnapshot
        if !settings.customMappingEnabled || !permissionSnapshot.accessibilityGranted ||
            !permissionSnapshot.inputMonitoringGranted {
            remoteNativeKeyMapper.restore()
        }
        if !permissionSnapshot.accessibilityGranted {
            _ = releaseVoiceKeyIfNeeded()
        }
        if started, permissionSnapshot.inputMonitoringGranted {
            preferredInputSourceMonitor.start()
        } else {
            preferredInputSourceMonitor.stop()
        }

        let requestedVoiceKeyMode = settings.voiceKeyMode
        let accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        let requestedFnTapMode = settings.voiceFnTapModeEnabled && requestedVoiceKeyMode == .function &&
            !usesBuiltInVoiceTyping
        let requestedSoftwareFnHold = requestedVoiceKeyMode == .function &&
            !requestedFnTapMode &&
            settings.voiceInputTool == .other &&
            settings.automaticInputSourceSwitchEnabled
        if settings.voiceFnTapModeEnabled != requestedFnTapMode {
            settings.voiceFnTapModeEnabled = requestedFnTapMode
        }
        if !requestedFnTapMode, voiceFnTapSession.requiresCleanupBeforeMapping {
            voiceFnTapSession.setEnabled(false) { [weak self] in
                self?.applyHIDSettings(
                    allowVoiceKeyModeFallback: allowVoiceKeyModeFallback
                )
            }
            return
        }
        requestNextHIDPermissionIfNeeded(
            voiceFnTapModeRequested: requestedFnTapMode,
            voiceKeyModeRequested: requestedVoiceKeyMode
        )
        let canFallbackVoiceKeyMode = Self.canFallbackVoiceKeyMode(
            isStreaming: isStreaming,
            allowVoiceKeyModeFallback: allowVoiceKeyModeFallback
        )
        var powerKeySuppressed: Bool
        if usesBuiltInVoiceTyping {
            // The voice button only starts and stops ClickMic's own voice typing. It presses no key.
            voiceFnTapSession.setEnabled(false)
            powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: true)
            if !voiceFunctionMapper.isVoiceKeyNeutralized {
                AppLogger.shared.write(
                    "VOICE TYPING voice_key_mapping result=pending " +
                        "matching_services=\(voiceFunctionMapper.hasMatchingServices)"
                )
                if !voiceFunctionMapper.hasMatchingServices { scheduleHIDMappingRecoveryIfNeeded() }
            }
        } else if requestedFnTapMode, accessibilityGranted {
            powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: true)
            if voiceFunctionMapper.isVoiceKeyNeutralized {
                voiceFnTapSession.setEnabled(true)
            } else if !canFallbackVoiceKeyMode, isStreaming {
                AppLogger.shared.write(
                    "VOICE FN TAP mode_preserved reason=voice_active_mapping_failed"
                )
            } else if !canFallbackVoiceKeyMode {
                AppLogger.shared.write(
                    "VOICE FN TAP mode_preserved reason=voice_start_mapping_failed"
                )
            } else if HIDMappingRecoveryPolicy.shouldPreserveFnTapPreferenceAfterMappingFailure(
                hasMatchingServices: voiceFunctionMapper.hasMatchingServices
            ) {
                voiceFnTapSession.setEnabled(false)
                AppLogger.shared.write(
                    "VOICE FN TAP mode_pending_mapping reason=no_matching_service"
                )
                scheduleHIDMappingRecoveryIfNeeded()
            } else {
                settings.voiceFnTapModeEnabled = false
                voiceFnTapSession.setEnabled(false)
                powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: false)
            }
        } else if requestedSoftwareFnHold, accessibilityGranted {
            powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: true)
            voiceFnTapSession.setEnabled(false)
            if !voiceFunctionMapper.isVoiceKeyNeutralized {
                powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: false)
                AppLogger.shared.write(
                    "VOICE INPUT fn_hold_fallback reason=voice_mapping_failed " +
                        "mapping_applied=\(voiceFunctionMapper.isApplied)"
                )
            }
        } else if requestedVoiceKeyMode != .function {
            powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: true)
            if !voiceFunctionMapper.isVoiceKeyNeutralized {
                if voiceFunctionMapper.hasMatchingServices {
                    if isStreaming {
                        voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting")
                        AppLogger.shared.write(
                            "VOICE KEY mode_preserved reason=voice_active_mapping_failed " +
                                "mode=\(requestedVoiceKeyMode.rawValue)"
                        )
                    } else if canFallbackVoiceKeyMode {
                        settings.voiceKeyMode = .function
                        powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: false)
                        AppLogger.shared.write(
                            "VOICE KEY mode_fallback reason=voice_mapping_failed " +
                                "mode=\(requestedVoiceKeyMode.rawValue)"
                        )
                    } else {
                        voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting")
                        AppLogger.shared.write(
                            "VOICE KEY mode_preserved reason=voice_start_mapping_failed " +
                                "mode=\(requestedVoiceKeyMode.rawValue)"
                        )
                    }
                } else if !accessibilityGranted {
                    voiceShortcutStatus = LocalizedMessage(
                        "connection.voice_key_mode.command_permission"
                    )
                    AppLogger.shared.write(
                        "VOICE KEY mode_pending_permission_and_mapping " +
                            "mode=\(requestedVoiceKeyMode.rawValue)"
                    )
                } else {
                    voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting")
                    AppLogger.shared.write(
                        "VOICE KEY mode_pending_mapping reason=no_matching_service " +
                            "mode=\(requestedVoiceKeyMode.rawValue)"
                    )
                }
            } else if !accessibilityGranted {
                voiceShortcutStatus = LocalizedMessage(
                    "connection.voice_key_mode.command_permission"
                )
                AppLogger.shared.write(
                    "VOICE KEY mode_pending_permission mode=\(requestedVoiceKeyMode.rawValue)"
                )
            }
        } else {
            if requestedFnTapMode {
                settings.voiceFnTapModeEnabled = false
            }
            voiceFnTapSession.setEnabled(false)
            powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: false)
        }
        startHIDMonitors(powerKeySuppressed: powerKeySuppressed)
        completeHIDMappingRecoveryIfNeeded()
        refreshVoiceKeyCompatibilityWarning()
    }

    func completeOnboarding(opening destination: OnboardingReturnDestination? = nil) {
        settings.completeOnboarding(opening: destination)
    }

    /// 只切换遥控器鼠标定位圈的可见性；鼠标移动本身不受影响。
    func setMouseCursorIndicatorEnabled(_ enabled: Bool) {
        settings.mouseCursorIndicatorEnabled = enabled
        mouseCursorIndicator.setEnabled(enabled)
        AppLogger.shared.write(
            "MOUSE CURSOR INDICATOR phase=preference result=\(enabled ? "visible" : "hidden")"
        )
    }

    /// 排一次原生键映射的恢复重试。
    ///
    /// - Parameter requiresReadyBridge: 蓝牙桥是否必须 ready。语音键持久化分支要求
    ///   ready；设备匹配失败引发的那次不要求——设备已经匹配说明它就在位，只是 HID
    ///   服务还没枚举出来，而重连时蓝牙桥恰好可能还没回到 ready。
    private func scheduleHIDMappingRecoveryIfNeeded(
        requiresReadyBridge: Bool = true,
        verificationFailed: Bool = false
    ) {
        guard hidMappingRecoveryWorkItem == nil else { return }
        // 只在新增的校验失败路径上跳过"映射已关闭"：既有两条路径的重排条件保持不变。
        if verificationFailed, !settings.customMappingEnabled { return }
        let hasMatchingServices = voiceFunctionMapper.hasMatchingServices
        let delay: TimeInterval?
        if verificationFailed {
            delay = HIDMappingRecoveryPolicy.verificationFailedRetryDelay(
                forAttempt: hidVerificationRecoveryAttempt,
                started: started
            )
        } else if requiresReadyBridge {
            delay = HIDMappingRecoveryPolicy.retryDelay(
                forAttempt: hidMappingRecoveryAttempt,
                started: started,
                readyBridgeCount: readyBluetoothBridgeCount,
                hasMatchingServices: hasMatchingServices
            )
        } else {
            delay = HIDMappingRecoveryPolicy.deviceVerificationRetryDelay(
                forAttempt: hidMappingRecoveryAttempt,
                started: started,
                hasMatchingServices: hasMatchingServices
            )
        }
        guard let delay else {
            if verificationFailed,
               started,
               hidVerificationRecoveryAttempt == HIDMappingRecoveryPolicy.retryDelays.count {
                AppLogger.shared.write(
                    "HID MAPPING RECOVERY exhausted attempts=\(hidVerificationRecoveryAttempt) " +
                        "ready_bridges=\(readyBluetoothBridgeCount) trigger=mapping_not_verified"
                )
            } else if started,
                      !hasMatchingServices,
                      hidMappingRecoveryAttempt == HIDMappingRecoveryPolicy.retryDelays.count {
                AppLogger.shared.write(
                    "HID MAPPING RECOVERY exhausted attempts=\(hidMappingRecoveryAttempt) " +
                        "ready_bridges=\(readyBluetoothBridgeCount) " +
                        "trigger=\(Self.hidMappingRecoveryTrigger(requiresReadyBridge))"
                )
            }
            return
        }

        let attempt = (verificationFailed ? hidVerificationRecoveryAttempt : hidMappingRecoveryAttempt) + 1
        if verificationFailed {
            hidVerificationRecoveryAttempt = attempt
            hidMappingRecoveryVerificationPending = true
        } else {
            hidMappingRecoveryAttempt = attempt
        }
        hidMappingRecoveryGeneration &+= 1
        let generation = hidMappingRecoveryGeneration
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.hidMappingRecoveryGeneration == generation else { return }
            self.hidMappingRecoveryWorkItem = nil
            self.hidMappingRecoveryVerificationPending = false
            guard self.started,
                  !requiresReadyBridge || self.readyBluetoothBridgeCount > 0,
                  verificationFailed || !self.voiceFunctionMapper.hasMatchingServices
            else {
                self.cancelHIDMappingRecovery(reason: "conditions_changed")
                return
            }
            AppLogger.shared.write(
                "HID MAPPING RECOVERY applying attempt=\(attempt) " +
                    "ready_bridges=\(self.readyBluetoothBridgeCount) " +
                    "trigger=\(verificationFailed ? "mapping_not_verified" : Self.hidMappingRecoveryTrigger(requiresReadyBridge))"
            )
            self.applyHIDSettings()
            // 校验失败类的重试不在这里自我续排：成功由 connected 状态收尾，
            // 再次失败由新的回调重新排程，避免与 `completeHIDMappingRecoveryIfNeeded` 互相重置成死循环。
            if !verificationFailed, !self.voiceFunctionMapper.hasMatchingServices {
                self.scheduleHIDMappingRecoveryIfNeeded(
                    requiresReadyBridge: requiresReadyBridge
                )
            }
        }
        hidMappingRecoveryWorkItem = workItem
        AppLogger.shared.write(
            "HID MAPPING RECOVERY scheduled attempt=\(attempt) " +
                "delay_ms=\(Int(delay * 1_000)) ready_bridges=\(readyBluetoothBridgeCount) " +
                "trigger=\(verificationFailed ? "mapping_not_verified" : Self.hidMappingRecoveryTrigger(requiresReadyBridge))"
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    /// 一次成功接管（含"旁听但已中和"）会收尾校验失败类重试，避免计数跨会话累积。
    private func noteHIDMappingVerifiedConnected() {
        guard hidVerificationRecoveryAttempt > 0 else { return }
        let attempts = hidVerificationRecoveryAttempt
        hidVerificationRecoveryAttempt = 0
        if hidMappingRecoveryVerificationPending {
            hidMappingRecoveryVerificationPending = false
            hidMappingRecoveryGeneration &+= 1
            hidMappingRecoveryWorkItem?.cancel()
            hidMappingRecoveryWorkItem = nil
        }
        AppLogger.shared.write(
            "HID MAPPING RECOVERY completed attempts=\(attempts) trigger=mapping_not_verified"
        )
    }

    private static func hidMappingRecoveryTrigger(_ requiresReadyBridge: Bool) -> String {
        requiresReadyBridge ? "bridge_ready" : "device_verification"
    }

    private func completeHIDMappingRecoveryIfNeeded() {
        guard voiceFunctionMapper.hasMatchingServices,
              hidMappingRecoveryWorkItem != nil || hidMappingRecoveryAttempt > 0
        else { return }
        let attempts = hidMappingRecoveryAttempt
        hidMappingRecoveryGeneration &+= 1
        hidMappingRecoveryWorkItem?.cancel()
        hidMappingRecoveryWorkItem = nil
        hidMappingRecoveryAttempt = 0
        AppLogger.shared.write(
            "HID MAPPING RECOVERY completed attempts=\(attempts) " +
                "matched=\(voiceFunctionMapper.matchedServiceCount)"
        )
    }

    private func cancelHIDMappingRecovery(reason: String) {
        guard hidMappingRecoveryWorkItem != nil || hidMappingRecoveryAttempt > 0 else { return }
        let attempts = hidMappingRecoveryAttempt
        hidMappingRecoveryGeneration &+= 1
        hidMappingRecoveryWorkItem?.cancel()
        hidMappingRecoveryWorkItem = nil
        hidMappingRecoveryAttempt = 0
        AppLogger.shared.write(
            "HID MAPPING RECOVERY cancelled reason=\(reason) attempts=\(attempts)"
        )
    }

    /// 唤醒后直接补写语音键映射，不等蓝牙桥跃迁。
    ///
    /// 只做映射这一件事，不重建 HID 监视：
    /// 唤醒时蓝牙可能还在恢复，重建监视只会增加 `HID START` 重复注册的风险。
    ///
    /// 四次尝试全部执行，不因某一次写入成功提前停止：唤醒初期可能先枚举到睡眠前的
    /// 旧服务，写入"成功"后系统才重建出真正在用的服务；提前停止会漏掉后者。
    private func scheduleVoiceFunctionMappingWakeRecovery() {
        guard voiceWakeRecoveryWorkItem == nil else { return }
        guard let delay = VoiceFunctionMappingWakeRecoveryPolicy.retryDelay(
            forAttempt: voiceWakeRecoveryAttempt,
            started: started
        ) else {
            if started, voiceWakeRecoveryAttempt >= VoiceFunctionMappingWakeRecoveryPolicy.retryDelays.count {
                AppLogger.shared.write(
                    "VOICE FN MAPPING wake_recovery phase=exhausted attempts=\(voiceWakeRecoveryAttempt)"
                )
            }
            return
        }
        let attempt = voiceWakeRecoveryAttempt + 1
        voiceWakeRecoveryAttempt = attempt
        voiceWakeRecoveryGeneration &+= 1
        let generation = voiceWakeRecoveryGeneration
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.voiceWakeRecoveryGeneration == generation else { return }
            self.voiceWakeRecoveryWorkItem = nil
            guard self.started,
                  self.settings.customMappingEnabled,
                  !self.systemAudioSuspensionState.isSuspended
            else {
                self.cancelVoiceFunctionMappingWakeRecovery(reason: "conditions_changed")
                return
            }
            // 语音进行中改写 `UserKeyMapping` 可能打断已经按住的 Fn；
            // 这一次按下也来不及补救，直接放弃整条补写链。
            guard !VoiceMappingHealthPolicy.voiceKeyIsActive(
                isStreaming: self.isStreaming,
                bluetoothVoiceActive: self.bluetoothVoiceActive,
                isVoiceKeyHeld: self.voiceKeyLatch.isHeld,
                isVoiceUsageActive: self.isVoiceUsageActive
            ) else {
                self.cancelVoiceFunctionMappingWakeRecovery(reason: "voice_active")
                return
            }
            let applied = self.applyVoiceFunctionMappingAfterWake()
            AppLogger.shared.write(
                "VOICE FN MAPPING wake_recovery phase=applied attempt=\(attempt) " +
                    "result=\(applied ? "write_observed" : "not_applied") " +
                    "mode=\(self.settings.voiceKeyMode.rawValue) " +
                    "matched=\(self.voiceFunctionMapper.matchedServiceCount) native_delivery=unknown"
            )
            if self.voiceWakeRecoveryAttempt < VoiceFunctionMappingWakeRecoveryPolicy.retryDelays.count {
                self.scheduleVoiceFunctionMappingWakeRecovery()
            } else {
                self.voiceWakeRecoveryAttempt = 0
                AppLogger.shared.write(
                    "VOICE FN MAPPING wake_recovery phase=completed attempts=\(attempt) " +
                        "last_result=\(applied ? "write_observed" : "not_applied")"
                )
            }
        }
        voiceWakeRecoveryWorkItem = workItem
        AppLogger.shared.write(
            "VOICE FN MAPPING wake_recovery phase=scheduled attempt=\(attempt) " +
                "delay_ms=\(Int(delay * 1_000))"
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func applyVoiceFunctionMappingAfterWake() -> Bool {
        // 与 `applyHIDSettings` 的模式判定保持一致：Fn 点按模式需要中和物理按键，
        // 非 Fn 模式同样中和后由软件注入。
        let neutralize = voiceKeyIsNeutral
        // 与 `applyHIDSettings` 的顺序一致：先写语音键映射，再准备普通键原生中和。
        // 同一张 `UserKeyMapping` 表被重置时两者都会丢失；如果只恢复语音映射，
        // 语音正常但 OK 等普通键会回退到遥控器默认行为。
        voiceFunctionMapper.apply(
            suppressPowerKey: false,
            neutralizeVoiceKey: neutralize,
            preservePowerKeyMapping: true
        )
        let nativePrepared = reapplyNativeKeyMappings()
        if settings.customMappingEnabled, !nativePrepared {
            scheduleNativeKeyMappingRepair()
        } else if nativePrepared {
            cancelNativeKeyMappingRepair(reason: "verified")
        }
        return voiceFunctionMapper.isApplied && nativePrepared
    }

    private var isVoiceUsageActive: Bool {
        !activeVoiceUsageProfileIDs.isEmpty || hasUnidentifiedVoiceUsage
    }

    private func noteVoiceUsage(profileID: UUID?, isDown: Bool) {
        if let profileID {
            if isDown {
                activeVoiceUsageProfileIDs.insert(profileID)
            } else {
                activeVoiceUsageProfileIDs.remove(profileID)
            }
        } else {
            hasUnidentifiedVoiceUsage = isDown
        }
        guard !isDown else {
            voiceMappingCheckWorkItem?.cancel()
            voiceMappingCheckWorkItem = nil
            return
        }
        scheduleVoiceMappingCheck()
    }

    private func scheduleVoiceMappingCheck() {
        voiceMappingCheckWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.voiceMappingCheckWorkItem = nil
            guard self.started else { return }
            self.verifyVoiceMappingAfterVoiceUsage()
        }
        voiceMappingCheckWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + VoiceMappingHealthPolicy.repairDelay,
            execute: workItem
        )
    }

    private func verifyVoiceMappingAfterVoiceUsage() {
        guard started, HardwareMappingWriteAuthorization.isAuthorized else { return }
        guard !voiceFnTapSession.requiresCleanupBeforeMapping else {
            cancelVoiceMappingRepair(reason: "mapping_cleanup")
            return
        }
        if let voiceMappingLastRepairAt,
           Date().timeIntervalSince(voiceMappingLastRepairAt) < VoiceMappingHealthPolicy.repairCooldown {
            if !voiceMappingCooldownLogged {
                voiceMappingCooldownLogged = true
                AppLogger.shared.write(
                    "VOICE FN MAPPING health phase=check result=deferred reason=cooldown"
                )
            }
            return
        }
        let expectedNeutralize = voiceKeyIsNeutral
        let verification = voiceFunctionMapper.verify(
            expectedNeutralized: expectedNeutralize
        )
        guard verification.hasServices else {
            cancelVoiceMappingRepair(reason: "no_service")
            return
        }
        guard !verification.isHealthy else {
            cancelVoiceMappingRepair(reason: "healthy")
            return
        }
        voiceMappingRepairPending = true
        voiceMappingRepairAttempt = 0
        AppLogger.shared.write(
            "VOICE FN MAPPING health phase=check result=mismatched trigger=voice_usage " +
                "expected=\(expectedNeutralize ? "neutralized" : "fn") " +
                "services=\(verification.serviceCount) verified=\(verification.verifiedCount)"
        )
        scheduleVoiceMappingRepair()
    }

    private func scheduleVoiceMappingRepair() {
        voiceMappingRepairWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.voiceMappingRepairWorkItem = nil
            guard self.started, self.voiceMappingRepairPending else { return }
            switch VoiceMappingHealthPolicy.repairDisposition(
                isStreaming: self.isStreaming,
                isVoiceUsageActive: self.isVoiceUsageActive,
                lastRepairAt: self.voiceMappingLastRepairAt,
                now: Date()
            ) {
            case .deferVoiceActive:
                self.voiceMappingRepairAttempt += 1
                guard self.voiceMappingRepairAttempt <= VoiceMappingHealthPolicy.maximumActiveDeferrals else {
                    self.cancelVoiceMappingRepair(reason: "voice_active_timeout")
                    return
                }
                self.scheduleVoiceMappingRepair()
            case .deferCooldown:
                self.cancelVoiceMappingRepair(reason: "cooldown")
            case .proceed:
                self.performVoiceMappingRepair()
            }
        }
        voiceMappingRepairWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + VoiceMappingHealthPolicy.repairDelay,
            execute: workItem
        )
    }

    private func performVoiceMappingRepair() {
        guard started, HardwareMappingWriteAuthorization.isAuthorized else {
            cancelVoiceMappingRepair(reason: "not_authorized")
            return
        }
        let expectedNeutralize = voiceKeyIsNeutral
        let before = voiceFunctionMapper.verify(
            expectedNeutralized: expectedNeutralize
        )
        guard before.hasServices, !before.isHealthy else {
            cancelVoiceMappingRepair(reason: before.hasServices ? "already_healthy" : "no_service")
            return
        }
        voiceMappingRepairPending = false
        voiceMappingRepairAttempt = 0
        voiceMappingLastRepairAt = Date()
        voiceMappingCooldownLogged = false
        AppLogger.shared.write(
            "VOICE FN MAPPING health phase=repair result=started trigger=voice_usage " +
                "expected=\(expectedNeutralize ? "neutralized" : "fn") " +
                "services=\(before.serviceCount) verified=\(before.verifiedCount)"
        )
        let applied = voiceFunctionMapper.apply(
            suppressPowerKey: false,
            neutralizeVoiceKey: expectedNeutralize,
            preservePowerKeyMapping: true
        )
        let nativePrepared = reapplyNativeKeyMappings()
        if settings.customMappingEnabled, !nativePrepared {
            scheduleNativeKeyMappingRepair()
        } else if nativePrepared {
            cancelNativeKeyMappingRepair(reason: "verified")
        }
        let after = voiceFunctionMapper.verify(
            expectedNeutralized: expectedNeutralize
        )
        let voiceMappingEnabled = expectedNeutralize
            ? after.isHealthy
            : after.verifiedCount > 0
        let repairResult = after.isHealthy
            ? "repaired"
            : (voiceMappingEnabled ? "partial" : "repair_failed")
        if !isStreaming {
            voiceShortcutStatus = LocalizedMessage(
                voiceMappingEnabled
                    ? voiceButtonReadyKey
                    : "voice_button.status.waiting"
            )
        }
        AppLogger.shared.write(
            "VOICE FN MAPPING health phase=repair result=\(repairResult) " +
                "trigger=voice_usage expected=\(expectedNeutralize ? "neutralized" : "fn") " +
                "services=\(after.serviceCount) verified=\(after.verifiedCount) " +
                "enabled=\(voiceMappingEnabled) write_observed=\(applied) " +
                "native_mapping=\(nativePrepared ? "verified" : "failed") native_delivery=unknown"
        )
    }

    @discardableResult
    private func reapplyNativeKeyMappings() -> Bool {
        var monitors = Array(hidMonitors.values)
        if let discoveryHIDMonitor {
            monitors.append(discoveryHIDMonitor)
        }
        guard !monitors.isEmpty else { return !settings.customMappingEnabled }
        return monitors.reduce(true) { result, monitor in
            // 恢复路径已有自己的有限重试预算；这里不再触发设备验收失败回调，
            // 避免同一失败同时排起 `applyHIDSettings` 重建链。
            monitor.prepareNativeKeyMapping(notifyOnFailure: false) && result
        }
    }

    private func scheduleNativeKeyMappingRepair() {
        guard nativeMappingRepairWorkItem == nil else { return }
        guard let delay = VoiceMappingHealthPolicy.nativeMappingRetryDelay(
            forAttempt: nativeMappingRepairAttempt
        ) else {
            if nativeMappingRepairAttempt >= VoiceMappingHealthPolicy.nativeMappingRetryDelays.count {
                let attempts = nativeMappingRepairAttempt
                nativeMappingRepairAttempt = 0
                AppLogger.shared.write(
                    "HID NATIVE MAPPING recovery phase=exhausted attempts=\(attempts)"
                )
            }
            return
        }
        nativeMappingRepairAttempt += 1
        let attempt = nativeMappingRepairAttempt
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.nativeMappingRepairWorkItem = nil
            guard self.started,
                  self.settings.customMappingEnabled,
                  !VoiceMappingHealthPolicy.voiceKeyIsActive(
                      isStreaming: self.isStreaming,
                      bluetoothVoiceActive: self.bluetoothVoiceActive,
                      isVoiceKeyHeld: self.voiceKeyLatch.isHeld,
                      isVoiceUsageActive: self.isVoiceUsageActive
                  )
            else {
                self.cancelNativeKeyMappingRepair(reason: "conditions_changed")
                return
            }
            let prepared = self.reapplyNativeKeyMappings()
            AppLogger.shared.write(
                "HID NATIVE MAPPING recovery phase=attempted attempt=\(attempt) " +
                    "result=\(prepared ? "verified" : "failed")"
            )
            if prepared {
                self.cancelNativeKeyMappingRepair(reason: "verified")
            } else {
                self.scheduleNativeKeyMappingRepair()
            }
        }
        nativeMappingRepairWorkItem = workItem
        AppLogger.shared.write(
            "HID NATIVE MAPPING recovery phase=scheduled attempt=\(attempt) " +
                "delay_ms=\(Int(delay * 1_000))"
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func cancelNativeKeyMappingRepair(reason: String) {
        guard nativeMappingRepairWorkItem != nil || nativeMappingRepairAttempt > 0 else { return }
        let attempts = nativeMappingRepairAttempt
        nativeMappingRepairWorkItem?.cancel()
        nativeMappingRepairWorkItem = nil
        nativeMappingRepairAttempt = 0
        AppLogger.shared.write(
            "HID NATIVE MAPPING recovery phase=cancelled reason=\(reason) attempts=\(attempts)"
        )
    }

    private func cancelVoiceMappingRepair(reason: String) {
        guard voiceMappingRepairWorkItem != nil || voiceMappingRepairPending else { return }
        voiceMappingRepairWorkItem?.cancel()
        voiceMappingRepairWorkItem = nil
        voiceMappingRepairPending = false
        voiceMappingRepairAttempt = 0
        AppLogger.shared.write(
            "VOICE FN MAPPING health phase=cancelled reason=\(reason)"
        )
    }

    private func resetVoiceMappingRepairState(reason: String) {
        cancelVoiceMappingRepair(reason: reason)
        cancelNativeKeyMappingRepair(reason: reason)
        voiceMappingCheckWorkItem?.cancel()
        voiceMappingCheckWorkItem = nil
        voiceMappingCooldownLogged = false
        activeVoiceUsageProfileIDs.removeAll()
        hasUnidentifiedVoiceUsage = false
    }

    private func cancelVoiceFunctionMappingWakeRecovery(reason: String) {
        guard voiceWakeRecoveryWorkItem != nil || voiceWakeRecoveryAttempt > 0 else { return }
        let attempts = voiceWakeRecoveryAttempt
        voiceWakeRecoveryGeneration &+= 1
        voiceWakeRecoveryWorkItem?.cancel()
        voiceWakeRecoveryWorkItem = nil
        voiceWakeRecoveryAttempt = 0
        AppLogger.shared.write(
            "VOICE FN MAPPING wake_recovery phase=cancelled reason=\(reason) attempts=\(attempts)"
        )
    }

    private func startHIDMonitors(powerKeySuppressed: Bool) {
        stopHIDMonitors()
        let backOnlyMode = !settings.customMappingEnabled && (
            settings.onboardingControlMethod == .physicalRemote ||
            settings.onboardingRemoteAvailability == .hasRemote ||
            settings.remoteDeviceProfiles.contains { $0.hidFingerprint != nil }
        )
        hidPowerKeySuppressed = powerKeySuppressed
        // The power-key suppressor's location IDs describe native-event
        // suppression. They are not an identity allowlist for the HID device
        // or its reports. Reusing them here rejected valid RC001 devices after
        // reconnect, so production HID routing must not apply that filter.
        AppLogger.shared.write(
            "HID LOCATION_GATING mode=disabled reason=power_suppression_ids_are_not_device_identity"
        )
        guard settings.customMappingEnabled || backOnlyMode else {
            hidStatus = LocalizedMessage("button_mapping.status.system_managed")
            return
        }
        if settings.customMappingEnabled { _ = hidEventSuppressor.start() }
        for profile in settings.remoteDeviceProfiles {
            guard let fingerprint = profile.hidFingerprint
            else { continue }
            let monitor = makeHIDMonitor(
                profileID: profile.id,
                targetFingerprint: fingerprint
            )
            hidMonitors[fingerprint] = monitor
            monitor.start(
                powerKeySuppressed: powerKeySuppressed,
                allowedLocationIDs: nil,
                allowBackOnly: backOnlyMode
            )
        }
        startHIDDiscoveryIfNeeded(allowBackOnly: backOnlyMode)
    }

    /// discovery monitor 提升为 profile monitor 后，不复用可能已经静默的旧回调。
    ///
    /// 提升后的 device 与 manager 回调可以同时停止；此时新 discovery
    /// 只会把同一指纹当作 excluded。异步重建一组全新的 profile monitor，让
    /// IOHIDManager 和 device callback 重新绑定，同时保留当前这次按键的执行结果。
    private func scheduleHIDMonitorRebuildAfterDiscoveryAdoption() {
        hidMonitorRebuildPending = false
        hidMonitorRebuildWorkItem?.cancel()
        guard HIDMonitorRebuildPolicy.shouldSchedule(
            started: started,
            customMappingEnabled: settings.customMappingEnabled,
            isStreaming: isStreaming
        ) else {
            if started, settings.customMappingEnabled, isStreaming {
                hidMonitorRebuildPending = true
                AppLogger.shared.write("HID MONITOR REBUILD phase=deferred reason=voice_active")
            }
            return
        }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard HIDMonitorRebuildPolicy.shouldSchedule(
                started: self.started,
                customMappingEnabled: self.settings.customMappingEnabled,
                isStreaming: self.isStreaming
            ) else {
                if self.started, self.settings.customMappingEnabled, self.isStreaming {
                    self.hidMonitorRebuildPending = true
                    AppLogger.shared.write(
                        "HID MONITOR REBUILD phase=deferred reason=voice_active"
                    )
                }
                return
            }
            AppLogger.shared.write("HID MONITOR REBUILD phase=started reason=discovery_adoption")
            self.startHIDMonitors(powerKeySuppressed: self.hidPowerKeySuppressed)
            AppLogger.shared.write("HID MONITOR REBUILD phase=completed reason=discovery_adoption")
        }
        hidMonitorRebuildWorkItem = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    // One controller per source keeps simultaneous holds isolated.
    private var configuredButtonInteractions: [String: RemoteButtonInteractionController] = [:]
    private var configuredButtonInteractionOwners: [String: UUID] = [:]

    private func cancelConfiguredButtonInteractions(source: String? = nil, reason: String) {
        if let source {
            configuredButtonInteractions.removeValue(forKey: source)?.cancelAll(reason: reason)
            configuredButtonInteractionOwners.removeValue(forKey: source)
        } else {
            configuredButtonInteractions.values.forEach { $0.cancelAll(reason: reason) }
            configuredButtonInteractions.removeAll()
            configuredButtonInteractionOwners.removeAll()
        }
    }

    private func cancelButtonMappingInteractions(
        device: UUID?,
        reason: String = "mapping_changed"
    ) {
        for source in configuredButtonInteractions.keys.filter({ configuredButtonInteractionOwners[$0] == device }) {
            cancelConfiguredButtonInteractions(source: source, reason: reason)
        }
        hidMonitors.values.filter { $0.profileID == device }.forEach { $0.cancelMappingInteractions() }
        if discoveryHIDMonitor?.profileID == device { discoveryHIDMonitor?.cancelMappingInteractions() }
        AppLogger.shared.write(
            "BUTTON CONFIGURATION phase=completed result=interactions_cancelled " +
                "reason=\(reason)"
        )
    }

    private func stopHIDMonitors() {
        mousePointerMotion.stopAll(reason: "hid_monitors_stopped")
        hidMonitors.values.forEach { $0.stop() }
        discoveryHIDMonitor?.stop()
        hidMonitors.removeAll()
        remoteButtonReadiness.removeAll()
        discoveryHIDMonitor = nil
        hidEventSuppressor.stop()
        activeRemoteButtons = []
    }

    private func startHIDDiscoveryIfNeeded(allowBackOnly: Bool = false) {
        guard (settings.customMappingEnabled || allowBackOnly), discoveryHIDMonitor == nil else { return }
        let monitor = makeHIDMonitor(
            profileID: nil,
            targetFingerprint: nil,
            excludedFingerprints: { [weak self] in
                guard let self else { return [] }
                return Set(self.hidMonitors.keys)
            }
        )
        discoveryHIDMonitor = monitor
        monitor.start(
            powerKeySuppressed: hidPowerKeySuppressed,
            allowedLocationIDs: nil,
            allowBackOnly: allowBackOnly
        )
    }

    private func makeHIDMonitor(
        profileID: UUID?,
        targetFingerprint: String?,
        excludedFingerprints: @escaping () -> Set<String> = { [] }
    ) -> HIDRemoteMonitor {
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            targetFingerprint: targetFingerprint,
            excludedFingerprints: excludedFingerprints,
            eventSuppressor: hidEventSuppressor,
            ownsEventSuppressor: false,
            actionPerformer: { [weak self] _, _, configured in
                self?.performConfiguredAction(configured) ?? false
            },
            holdBeginPerformer: { [weak self] configured in
                self?.beginHeldKeyExecution(configured) ?? false
            },
            holdEndPerformer: { [weak self] reason in
                self?.endHeldKeyExecution(reason: reason)
            },
            prepareNativeKeys: { [weak self] in
                guard let self else { return false }
                let voiceActive = VoiceMappingHealthPolicy.voiceKeyIsActive(
                    isStreaming: self.isStreaming,
                    bluetoothVoiceActive: self.bluetoothVoiceActive,
                    isVoiceKeyHeld: self.voiceKeyLatch.isHeld,
                    isVoiceUsageActive: self.isVoiceUsageActive
                )
                if !voiceActive {
                    self.voiceFunctionMapper.apply(
                        suppressPowerKey: false,
                        neutralizeVoiceKey: self.voiceKeyIsNeutral,
                        preservePowerKeyMapping: true
                    )
                }
                return self.remoteNativeKeyMapper.prepare(
                    rewriteMatchingMappings: !voiceActive
                )
            },
            restoreNativeKeys: { [weak self] in self?.remoteNativeKeyMapper.restore() }
        )
        // 设备匹配先于 HID 服务可枚举：重连时校验只跑一次就会得到 no_service，
        // 不排一次重试的话设备永久不被接管，语音键的 F5→Fn 映射也再不会写回去。
        monitor.onNativeMappingVerificationFailed = { [weak self] in
            self?.scheduleHIDMappingRecoveryIfNeeded(
                requiresReadyBridge: false,
                verificationFailed: true
            )
        }
        monitor.claimsRuntimeButton = { [weak self] profileID, button in
            self?.claimsButtonGestureLearning(profileID: profileID) == true
        }
        monitor.onRuntimeButton = { [weak self] profileID, button, phase, timestampMilliseconds in
            if self?.handleButtonGestureLearning(
                phase,
                button: button,
                profileID: profileID,
                timestampMilliseconds: timestampMilliseconds
            ) == true { return true }
            return false
        }
        monitor.mouseClickOnOKPerformer = { [weak self] button, phase in
            self?.mouseClickOnOK.handle(button: button, phase: phase) ?? false
        }
        monitor.beginMouseMotion = { [weak self] button, configured in
            guard let self, let direction = configured.action.mouseMoveDirection else { return nil }
            return self.mousePointerMotion.begin(
                button: button,
                direction: direction,
                distance: configured.resolvedMouseMoveDistance
            )
        }
        monitor.endMouseMotion = { [weak self] token, reason in
            self?.mousePointerMotion.end(token, reason: reason)
        }
        monitor.onMouseMotionStop = { [weak self] reason in
            self?.mousePointerMotion.stopAll(reason: reason)
        }
        monitor.onInputReset = { [weak self] profileID in
            self?.resetVoiceMappingRepairState(reason: "hid_input_reset")
            if self?.buttonGestureLearningProfileID == profileID {
                self?.cancelButtonGestureLearning(reason: "hid_input_reset")
            }
        }
        monitor.onStatus = { [weak self, weak monitor] value in
            guard let self, let monitor else { return }
            if let profileID = monitor.profileID {
                self.recordHIDButtonStatus(value, profileID: profileID)
            }
            // A bound HID device appearing is evidence of presence, not a voice-key gesture.
            // It may request recovery, but cannot reset that device's exhausted budget.
            if value.key.hasPrefix("button_mapping.status.connected"), let profileID = monitor.profileID, let profile = self.settings.remoteDeviceProfiles.first(where: { $0.id == profileID }), let identifier = profile.bluetoothIdentifier {
                self.connectBluetoothIdentifier(identifier, manual: false)
            }
            if monitor.profileID == self.settings.selectedRemoteProfileID || monitor.profileID == nil {
                self.hidStatus = value
                self.refreshVoiceKeyCompatibilityWarning()
            }
        }
        monitor.onActiveButtons = { [weak self] profileID, buttons in
            guard let self, profileID == self.settings.selectedRemoteProfileID else { return }
            self.activeRemoteButtons = buttons
        }
        monitor.onVoiceUsageDown = { [weak self] profileID in
            self?.noteVoiceUsage(profileID: profileID, isDown: true)
            self?.handleHIDVoiceUsageDown(profileID: profileID)
        }
        monitor.onVoiceUsageUp = { [weak self] profileID in
            self?.noteVoiceUsage(profileID: profileID, isDown: false)
        }
        monitor.onButtonPressed = { [weak self, weak monitor] profileID, fingerprint, button in
            guard let self, let monitor else {
                return profileID.map { ($0, true) }
            }
            let existingProfileID = self.settings.hidRoutingProfileID(
                reportedProfileID: profileID,
                fingerprint: fingerprint
            )
            let resolvedProfileID = existingProfileID
                ?? self.settings.registerHIDRemote(fingerprint: fingerprint)
            let isNewBinding = existingProfileID == nil
            if isNewBinding {
                monitor.assignProfileID(resolvedProfileID)
                self.hidMonitors[fingerprint] = monitor
                if self.discoveryHIDMonitor === monitor {
                    self.discoveryHIDMonitor = nil
                    self.scheduleHIDMonitorRebuildAfterDiscoveryAdoption()
                }
            }
            var onboardingDisposition: OnboardingXiaomiEventDisposition?
            if isOnboardingXiaomiSelectionLocked,
               let selectedModel = settings.onboardingXiaomiRemoteModel {
                let disposition = onboardingXiaomiDisposition(
                    for: resolvedProfileID,
                    selectedModel: selectedModel
                )
                onboardingDisposition = disposition
                if disposition == .rejectOtherModel {
                    AppLogger.shared.write(
                        "ONBOARDING BUTTON ignored reason=\(disposition.logValue)"
                    )
                    return (resolvedProfileID, false)
                }
                if shouldAdoptOnboardingXiaomiProfile(
                    resolvedProfileID,
                    selectedModel: selectedModel
                ) {
                    self.selectRemoteProfile(resolvedProfileID)
                }
                if disposition == .pendingIdentity {
                    AppLogger.shared.write(
                        "ONBOARDING XIAOMI_MODEL result=pending_model_identity"
                    )
                }
            } else {
                self.selectRemoteProfile(resolvedProfileID)
            }
            self.lastRemoteButtonPressProfileID = resolvedProfileID
            self.lastRemoteButtonPress = button
            self.settings.recordButtonPress(control: .remoteButton(button))
            let suppressConfiguredAction = OnboardingControlValidationPolicy
                .suppressConfiguredActions(
                    at: self.settings.onboardingStep,
                    source: self.settings.onboardingControlSource
                )
            let holdConfiguredActionForPendingIdentity =
                onboardingDisposition == .pendingIdentity
            if suppressConfiguredAction || holdConfiguredActionForPendingIdentity {
                AppLogger.shared.write(
                    "ONBOARDING CONTROLS button=\(button.rawValue) action=suppressed"
                )
            }
            return (
                resolvedProfileID,
                !suppressConfiguredAction &&
                    !holdConfiguredActionForPendingIdentity
            )
        }
        return monitor
    }

    func setVoiceFnTapModeEnabled(_ enabled: Bool) {
        guard settings.voiceKeyMode == .function else {
            settings.voiceFnTapModeEnabled = false
            return
        }
        if enabled {
            enableVoiceFnTapMode()
            return
        }
        settings.voiceFnTapModeEnabled = false
        voiceFnTapSession.setEnabled(false) { [weak self] in
            self?.applyHIDSettings()
        }
    }

    func restoreCompleteConfiguration(_ backup: MacConfigurationBackup) throws {
        let host = try settings.validatedCompleteConfigurationSnapshot(backup.configuration)
        guard !isVoiceTriggerShortcutEditingBlocked,
              releaseVoiceKeyIfNeeded()
        else { throw AppConfigurationError.unsafeVoiceKeyChange }
        let before = try settings.settingsSnapshot()
        do { try settings.applySettingsSnapshot(host) }
        catch {
            try settings.applySettingsSnapshot(before)
            throw error
        }
        preferredInputSourceMonitor.endVoiceSession()
        preferredInputSourceMonitor.finishAfterAudioDrain(reason: "configuration_restore")
        automaticInputSourceSwitchFailed = false
        applyBackupMicrophoneChange()
        applyAudioSettings(reason: "configuration_import")
        applyHIDSettings()
        // The file can name languages that are not on this Mac.
        wakeUpBuiltInVoiceTyping()
    }

    func importConfiguration(from data: Data) throws {
        let changedVoiceKeyConfiguration: Bool
        do {
            changedVoiceKeyConfiguration = try Self.importConfiguration(
                from: data,
                into: settings,
                isStreaming: isVoiceTriggerShortcutEditingBlocked,
                releaseVoiceKey: { releaseVoiceKeyIfNeeded() }
            )
        } catch AppConfigurationError.unsafeVoiceKeyChange {
            AppLogger.shared.write(
                "CONFIGURATION IMPORT rejected reason=unsafe_voice_key_change"
            )
            throw AppConfigurationError.unsafeVoiceKeyChange
        }
        if changedVoiceKeyConfiguration {
            preferredInputSourceMonitor.endVoiceSession()
            preferredInputSourceMonitor.finishAfterAudioDrain(reason: "configuration_import")
        }
        automaticInputSourceSwitchFailed = false
        applyBackupMicrophoneChange()
        applyAudioSettings(reason: "configuration_import")
        applyHIDSettings()
        // The file can name languages that are not on this Mac.
        wakeUpBuiltInVoiceTyping()
    }

    func setVoiceKeyMode(_ mode: VoiceKeyMode) {
        guard mode != settings.voiceKeyMode else { return }
        let previousMode = settings.voiceKeyMode.rawValue
        AppLogger.shared.write(
            "VOICE KEY mode_change requested from=\(previousMode) to=\(mode.rawValue)"
        )
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write(
                "VOICE KEY mode_change_rejected reason=voice_active requested=\(mode.rawValue)"
            )
            return
        }

        guard releaseVoiceKeyIfNeeded() else {
            AppLogger.shared.write(
                "VOICE KEY mode_change_rejected reason=release_failed requested=\(mode.rawValue)"
            )
            return
        }
        preferredInputSourceMonitor.endVoiceSession()
        preferredInputSourceMonitor.finishAfterAudioDrain(reason: "voice_key_mode_change")
        automaticInputSourceSwitchFailed = false
        if mode != .function {
            settings.voiceFnTapModeEnabled = false
            voiceFnTapSession.setEnabled(false) { [weak self] in
                guard let self else { return }
                self.settings.voiceKeyMode = mode
                self.applyHIDSettings()
                AppLogger.shared.write(
                    "VOICE KEY mode_change completed from=\(previousMode) to=\(mode.rawValue) result=applied"
                )
            }
            return
        }

        settings.voiceKeyMode = .function
        if settings.voiceInputTool.requiresFunctionTap {
            settings.voiceFnTapModeEnabled = true
            enableVoiceFnTapMode()
        } else {
            applyHIDSettings()
        }
        AppLogger.shared.write(
            "VOICE KEY mode_change completed from=\(previousMode) to=fn result=applied"
        )
    }

    var isVoiceTriggerShortcutEditingBlocked: Bool {
        isStreaming || voiceFnTapSession.requiresCleanupBeforeMapping ||
            preferredInputSourceMonitor.hasPendingInputSourceWork ||
            softwareVoiceKeyCommitWindowPending
    }

    private var softwareVoiceKeyCommitWindowPending: Bool {
        softwareVoiceKeyCommitWindowGeneration == voiceInputSessionGeneration
    }

    /// Auto-switch with the generic hold-to-talk tool uses software Fn hold so
    /// the input source is confirmed before Fn reaches the target input method.
    private var softwareFnHoldRequested: Bool {
        settings.voiceKeyMode == .function &&
            settings.voiceInputTool == .other &&
            settings.automaticInputSourceSwitchEnabled &&
            !settings.voiceFnTapModeEnabled
    }

    /// Whether the voice button of the remote must press no key by itself. Everything that writes
    /// or checks the mapping asks here, so that nothing maps the button back to Fn.
    private var voiceKeyIsNeutral: Bool {
        VoiceMappingHealthPolicy.expectedNeutralize(
            voiceKeyMode: settings.voiceKeyMode,
            fnTapModeEnabled: settings.voiceFnTapModeEnabled,
            softwareFnHoldEnabled: softwareFnHoldRequested,
            typesItself: usesBuiltInVoiceTyping
        )
    }

    func setVoiceInputTool(_ tool: VoiceInputTool) {
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write("VOICE INPUT tool_change_rejected reason=voice_active")
            return
        }
        if tool == settings.voiceInputTool {
            if tool.requiresFunctionTap,
               settings.voiceKeyMode == .function,
               !settings.voiceFnTapModeEnabled {
                applyVoiceInputToolRuntime(tool)
            }
            return
        }
        let previousTool = settings.voiceInputTool
        settings.voiceInputTool = tool
        automaticInputSourceSwitchFailed = false
        settings.setOnboardingVoiceTool(tool.onboardingTool)
        if tool.requiresFunctionTap {
            settings.voiceInputMode = .dictation
        }
        let usedBuiltIn = previousTool == .builtIn
        applyVoiceInputToolRuntime(tool)
        if usedBuiltIn != usesBuiltInVoiceTyping {
            // Only other apps need the virtual microphone.
            applyBackupMicrophoneChange()
            applyAudioSettings(reason: "voice_tool_change")
            if usedBuiltIn { onMain { self.builtInVoiceTyping.shutDown() } }
            wakeUpBuiltInVoiceTyping()
        }
        AppLogger.shared.write(
            "VOICE INPUT tool_change completed tool=\(tool.rawValue) mode=\(settings.voiceInputMode.rawValue)"
        )
    }

    /// The setup guide changed the tool in the settings. What the voice button does for another app
    /// follows when the person goes on to the next page.
    func applyVoiceToolChosenInGuide(insteadOf previousTool: VoiceInputTool) {
        let usedBuiltIn = previousTool == .builtIn
        // `startIfNeeded` applies the settings when the app is not running yet.
        guard started, usedBuiltIn != usesBuiltInVoiceTyping else { return }
        if usesBuiltInVoiceTyping {
            applyVoiceInputToolRuntime(.builtIn)
        } else {
            applyHIDSettings()
            onMain { self.builtInVoiceTyping.shutDown() }
        }
        applyBackupMicrophoneChange()
        applyAudioSettings(reason: "onboarding_voice_tool_change")
    }

    func setVoiceInputMode(_ mode: VoiceInputMode) {
        guard settings.voiceInputTool.requiresFunctionTap else { return }
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write("VOICE INPUT mode_change_rejected reason=voice_active")
            return
        }
        guard mode != settings.voiceInputMode else { return }
        settings.voiceInputMode = mode
        applyVoiceInputToolRuntime(settings.voiceInputTool)
        AppLogger.shared.write(
            "VOICE INPUT mode_change completed tool=\(settings.voiceInputTool.rawValue) mode=\(mode.rawValue)"
        )
    }

    func setAutomaticInputSourceSwitchEnabled(
        _ enabled: Bool,
        currentInputSourceID: String? = nil,
        availableInputSourceIDs: Set<String> = []
    ) {
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write("VOICE INPUT auto_switch_change_rejected reason=voice_active")
            return
        }
        guard settings.automaticInputSourceSwitchEnabled != enabled else { return }
        settings.automaticInputSourceSwitchEnabled = enabled
        automaticInputSourceSwitchFailed = false
        if settings.voiceInputTool == .other, settings.voiceKeyMode == .function {
            applyHIDSettings()
        }
        AppLogger.shared.write("VOICE INPUT auto_switch enabled=\(enabled)")
        if enabled,
           settings.automaticInputSourceTargetID == nil,
           let currentInputSourceID,
           availableInputSourceIDs.contains(currentInputSourceID) {
            setAutomaticInputSourceTargetID(currentInputSourceID)
        }
    }

    @discardableResult
    func applyAutomaticInputSourceSwitchDefaultIfNeeded(
        currentInputSourceID: String?,
        availableInputSourceIDs: Set<String>
    ) -> Bool {
        guard !isVoiceTriggerShortcutEditingBlocked else { return false }
        let applied = settings.applyAutomaticInputSourceSwitchDefaultIfNeeded(
            currentSelectableInputSourceID: currentInputSourceID,
            availableInputSourceIDs: availableInputSourceIDs
        )
        guard applied else { return false }
        automaticInputSourceSwitchFailed = false
        if settings.voiceInputTool == .other, settings.voiceKeyMode == .function {
            applyHIDSettings()
        }
        return true
    }

    func setAutomaticInputSourceTargetID(_ id: String?) {
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write("VOICE INPUT auto_target_change_rejected reason=voice_active")
            return
        }
        let normalized = id?.isEmpty == false ? id : nil
        guard settings.automaticInputSourceTargetID != normalized else { return }
        settings.automaticInputSourceTargetID = normalized
        automaticInputSourceSwitchFailed = false
        AppLogger.shared.write(
            "VOICE INPUT auto_target configured=\(normalized != nil)"
        )
    }

    func setRestorePreviousInputSourceEnabled(_ enabled: Bool) {
        guard !isVoiceTriggerShortcutEditingBlocked else {
            AppLogger.shared.write("VOICE INPUT auto_restore_change_rejected reason=voice_active")
            return
        }
        guard settings.restorePreviousInputSourceEnabled != enabled else { return }
        settings.restorePreviousInputSourceEnabled = enabled
        automaticInputSourceSwitchFailed = false
        AppLogger.shared.write("VOICE INPUT auto_restore enabled=\(enabled)")
    }

    /// 重跑向导关闭并恢复进入前配置后，旧的自动切换失败提示不再对应当前设置。
    func resetAutomaticInputSourceSwitchFeedback() {
        automaticInputSourceSwitchFailed = false
    }

    private func applyVoiceInputToolRuntime(_ tool: VoiceInputTool) {
        if tool.requiresFunctionTap, settings.voiceKeyMode == .function {
            settings.voiceFnTapModeEnabled = true
            enableVoiceFnTapMode()
            return
        }
        settings.voiceFnTapModeEnabled = false
        voiceFnTapSession.setEnabled(false) { [weak self] in
            self?.applyHIDSettings()
        }
    }

    private func enableVoiceFnTapMode() {
        guard KeyboardInjector.isAccessibilityTrusted else {
            settings.voiceFnTapModeEnabled = false
            requestNextHIDPermissionIfNeeded(voiceFnTapModeRequested: true)
            applyHIDSettings()
            return
        }

        var powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: true)
        guard voiceFunctionMapper.isVoiceKeyNeutralized else {
            voiceFnTapSession.setEnabled(false)
            if HIDMappingRecoveryPolicy.shouldPreserveFnTapPreferenceAfterMappingFailure(
                hasMatchingServices: voiceFunctionMapper.hasMatchingServices
            ) {
                settings.voiceFnTapModeEnabled = true
                AppLogger.shared.write(
                    "VOICE FN TAP mode_pending_mapping reason=no_matching_service"
                )
                startHIDMonitors(powerKeySuppressed: powerKeySuppressed)
                scheduleHIDMappingRecoveryIfNeeded()
                return
            }
            settings.voiceFnTapModeEnabled = false
            powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: false)
            startHIDMonitors(powerKeySuppressed: powerKeySuppressed)
            return
        }
        settings.voiceFnTapModeEnabled = true
        voiceFnTapSession.setEnabled(true)
        startHIDMonitors(powerKeySuppressed: powerKeySuppressed)
    }

    private func handleVoiceFnTapFailure(_ failure: VoiceFnTapFailure) {
        AppLogger.shared.write("VOICE FN TAP failed reason=\(failure.rawValue) fallback=hardware_fn")
        settings.voiceFnTapModeEnabled = false
        voiceFnTapSession.setEnabled(false)
        applyHIDSettings()
    }

    private func requestNextHIDPermissionIfNeeded(
        voiceFnTapModeRequested: Bool? = nil,
        voiceKeyModeRequested: VoiceKeyMode? = nil
    ) {
        // Tests build this model without starting it, and must not make macOS ask for a permission.
        guard started, settings.needsAccessibility else { return }
        let request = HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: settings.customMappingEnabled,
            // Putting text into a text field needs the same permission as sending a key.
            voiceFnTapModeEnabled: usesBuiltInVoiceTyping ||
                (voiceFnTapModeRequested ?? settings.voiceFnTapModeEnabled),
            voiceKeyMode: voiceKeyModeRequested ?? settings.voiceKeyMode,
            inputMonitoringGranted: HIDRemoteMonitor.isInputMonitoringGranted,
            accessibilityGranted: KeyboardInjector.isAccessibilityTrusted
        )
        switch request {
        case .none:
            break
        case .inputMonitoring:
            _ = HIDRemoteMonitor.requestInputMonitoringAccess()
        case .accessibility:
            _ = KeyboardInjector.requestAccessibilityAccess()
        }
    }

    func requestInputMonitoringPermission(
        source: PermissionDragHelperSource = .settings
    ) {
        _ = HIDRemoteMonitor.requestInputMonitoringAccess()
        openPrivacyPane("Privacy_ListenEvent")
        PermissionDragHelperController.shared.present(
            pane: .inputMonitoring,
            source: source,
            settings: settings
        )
    }

    func requestAccessibilityPermission(
        source: PermissionDragHelperSource = .settings
    ) {
        _ = KeyboardInjector.requestAccessibilityAccess()
        openPrivacyPane("Privacy_Accessibility")
        PermissionDragHelperController.shared.present(
            pane: .accessibility,
            source: source,
            settings: settings
        )
    }

    /// 在设置页选中「切换深色模式」时提前触发系统「自动化」授权提示，
    /// 避免用户远离 Mac 后首次按键才要求授权。
    func requestSystemAppearanceAuthorization(
        completion: ((SystemAppearanceAuthorizationOutcome) -> Void)? = nil
    ) {
        appearanceAuthorizationRequest(UUID().uuidString) { outcome in
            completion?(outcome)
        }
    }

    func openLogFolder() {
        NSWorkspace.shared.open(AppLogger.shared.logDirectoryURL)
    }

    private func recordDiagnosticEvent(
        operationID: String? = nil,
        component: String,
        action: String,
        phase: String,
        result: String,
        reason: String,
        source: String? = nil,
        remoteModelFamily: String? = nil,
        elapsedMS: Int? = nil,
        receivedSamples: Int? = nil,
        scheduledSamples: Int? = nil,
        playedSamples: Int? = nil,
        interruptedSamples: Int? = nil,
        pendingSamples: Int? = nil,
        failureCount: Int? = nil
    ) {
        let commonArguments = (
            component: component,
            action: action,
            phase: phase,
            result: result,
            reason: reason,
            source: source,
            remoteModelFamily: remoteModelFamily,
            audioDeviceKind: ["environment", "audio", "voice", "onboarding"].contains(component)
                ? AppEnvironmentSnapshot.audioDeviceKind(for: settings.selectedAudioDeviceUID)
                : nil,
            voiceTool: ["environment", "voice", "onboarding"].contains(component)
                ? settings.onboardingVoiceTool.rawValue
                : nil,
            elapsedMS: elapsedMS,
            receivedSamples: receivedSamples,
            scheduledSamples: scheduledSamples,
            playedSamples: playedSamples,
            interruptedSamples: interruptedSamples,
            pendingSamples: pendingSamples,
            failureCount: failureCount
        )
        let event: DiagnosticEvent?
        if let operationID {
            event = DiagnosticEvent(
                operationID: operationID,
                component: commonArguments.component,
                action: commonArguments.action,
                phase: commonArguments.phase,
                result: commonArguments.result,
                reason: commonArguments.reason,
                elapsedMS: commonArguments.elapsedMS,
                receivedSamples: commonArguments.receivedSamples,
                scheduledSamples: commonArguments.scheduledSamples,
                playedSamples: commonArguments.playedSamples,
                interruptedSamples: commonArguments.interruptedSamples,
                pendingSamples: commonArguments.pendingSamples,
                failureCount: commonArguments.failureCount,
                source: commonArguments.source,
                remoteModelFamily: commonArguments.remoteModelFamily,
                audioDeviceKind: commonArguments.audioDeviceKind,
                voiceTool: commonArguments.voiceTool
            )
        } else {
            event = DiagnosticEvent(
                component: commonArguments.component,
                action: commonArguments.action,
                phase: commonArguments.phase,
                result: commonArguments.result,
                reason: commonArguments.reason,
                elapsedMS: commonArguments.elapsedMS,
                receivedSamples: commonArguments.receivedSamples,
                scheduledSamples: commonArguments.scheduledSamples,
                playedSamples: commonArguments.playedSamples,
                interruptedSamples: commonArguments.interruptedSamples,
                pendingSamples: commonArguments.pendingSamples,
                failureCount: commonArguments.failureCount,
                source: commonArguments.source,
                remoteModelFamily: commonArguments.remoteModelFamily,
                audioDeviceKind: commonArguments.audioDeviceKind,
                voiceTool: commonArguments.voiceTool
            )
        }
        guard let event else { return }
        AppLogger.shared.record(event)
    }

    private func recordVoiceSessionCompletion(
        operationID: String,
        source: String,
        remoteModelFamily: String?,
        startedAt: Date?,
        receivedSamples: Int,
        failureCount: Int
    ) {
        let diagnostic = voiceAudioDeliveryDiagnostic
        let received = max(receivedSamples, diagnostic.receivedSamples)
        let scheduled = diagnostic.scheduledSamples
        let played = diagnostic.playedSamples
        let interrupted = diagnostic.interruptedSamples
        let pending = diagnostic.outputAtObservation.pendingSamples
        let totalFailures = max(failureCount, diagnostic.enqueueFailures)
        let failureReason = diagnostic.failureReason(
            receivedSamples: received, failureCount: totalFailures, isPlayed: needsVirtualMicrophone
        )
        recordDiagnosticEvent(
            operationID: operationID,
            component: "voice",
            action: "session",
            phase: failureReason == nil ? "completed" : "failed",
            result: failureReason == nil ? "passed" : "failed",
            reason: failureReason ?? "voice_stop",
            source: source,
            remoteModelFamily: remoteModelFamily,
            elapsedMS: startedAt.map { max(0, Int(Date().timeIntervalSince($0) * 1_000)) },
            receivedSamples: received,
            scheduledSamples: scheduled,
            playedSamples: played,
            interruptedSamples: interrupted,
            pendingSamples: pending,
            failureCount: totalFailures
        )
    }

    private func openPrivacyPane(_ pane: String) {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?\(pane)"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

    private var selectedBluetoothBridge: XiaomiBluetoothBridge? {
        guard let identifier = settings.selectedRemoteProfile?.bluetoothIdentifier else { return nil }
        return bluetoothBridges[identifier]
    }

    private func startBluetoothConnections() {
        startBluetoothDiscoveryIfNeeded()
    }

    /// Setup calls this once a remote is chosen. If the app was started without one, Bluetooth is
    /// not running yet; a start that is still preparing the audio devices starts it by itself.
    func startBluetoothForChosenRemote() {
        guard started, !audioStartupPending,
              bluetoothBridges.isEmpty, discoveryBluetoothBridge == nil else { return }
        AppLogger.shared.write("BLE CONNECTIONS phase=requested reason=remote_chosen_in_setup")
        startBluetoothConnections()
    }

    /// Onboarding 收到未识别型号遥控器的普通按键时，按键已经证明所选设备在场。
    /// 如果此前自动连接超时耗尽了恢复预算，已有桥会拒绝自动 `start()`，型号便一直
    /// 停在 `unknown`。这里显式请求一次手动重连，让 BLE GATT 有机会读取 DIS 型号。
    /// 仅在 Onboarding 的显式按键或重新进入步骤时调用；不改恢复预算规则。
    func recoverOnboardingXiaomiModelIdentity(for preferredProfileID: UUID? = nil) {
        guard started, !bluetoothVoiceActive, pendingBluetoothVoiceStartIdentifier == nil else {
            return
        }
        guard let profileID = preferredProfileID ?? settings.selectedRemoteProfileID,
              let profile = settings.remoteDeviceProfiles.first(where: { $0.id == profileID }),
              let identifier = profile.bluetoothIdentifier else { return }
        let bridge = bluetoothBridges[identifier]
        guard OnboardingXiaomiIdentityRecoveryPolicy.shouldRequest(
            profileModel: profile.model,
            hasBluetoothIdentifier: true,
            isConnected: isRemoteConnected(profileID),
            isConnectionBusy: bridge?.isConnectionBusy ?? false,
            manualAvailableAt: bridge?.manualRecoveryAvailableAt,
            now: ProcessInfo.processInfo.systemUptime,
            voiceSessionActive: bluetoothVoiceActive || isStreaming
        ) else { return }
        AppLogger.shared.write(
            "ONBOARDING XIAOMI_IDENTITY recovery=requested reason=pending_model_identity"
        )
        connectBluetoothIdentifier(identifier, manual: true)
    }

    private func connectBluetoothIdentifier(
        _ identifier: UUID,
        manual: Bool,
        recoveryTrigger: RemoteConnectionRecoveryTrigger? = nil
    ) {
        let reconciledProfileID = reconcileStaleRemoteIdentity(for: identifier)
        if let bridge = bluetoothBridges[identifier] {
            if reconciledProfileID != nil {
                // 已就绪的 bridge 不会再走一次 Ready 注册；补一次档案绑定和卡片刷新，
                // 否则刚绑定 HID-only 档案时卡片和型号仍会停在旧状态。
                _ = registerBluetoothBridgeIfNeeded(bridge)
                refreshBluetoothPresentation()
            }
            if let recoveryTrigger {
                bridge.start(trigger: recoveryTrigger)
            } else if manual {
                bridge.reconnectNow(manual: true)
            } else {
                bridge.start()
            }
            return
        }
        let budget = remoteRecoveryBudgets[identifier] ?? RemoteConnectionRecovery()
        remoteRecoveryBudgets[identifier] = budget
        let bridge = XiaomiBluetoothBridge(delegate: self, targetIdentifier: identifier, recovery: budget)
        bluetoothBridges[identifier] = bridge
        bridge.setSystemSuspended(systemAudioSuspensionState.isSuspended, reason: "bridge_start")
        if let recoveryTrigger {
            bridge.start(trigger: recoveryTrigger)
        } else {
            bridge.start(manual: manual)
        }
    }

    /// 发现回调带来新的 BLE identifier 时，先用 HID 指纹确认它是不是已有档案的同一只
    /// 物理遥控器。HID-only 档案还没有 BLE 字段时直接绑定；已有旧 identifier 时替换。
    /// 新设备、重复指纹或语音进行中都保持原状。
    ///
    /// `allowLink=false` 只用于准入前探测：那时还不能证明候选属于小米语音设备，只能
    /// 修复已有旧 identifier，不能把未知 HID 档案绑定给一个随后会被拒绝的外来设备。
    @discardableResult
    private func reconcileStaleRemoteIdentity(for identifier: UUID, allowLink: Bool = true) -> UUID? {
        guard !bluetoothVoiceActive, pendingBluetoothVoiceStartIdentifier == nil else { return nil }
        guard settings.profileID(forBluetoothIdentifier: identifier) == nil else { return nil }
        let fingerprints = RemoteIdentityFingerprint.candidates(for: identifier)
        if allowLink, let profileID = RemoteIdentityReconciliationPolicy.linkCandidate(
            for: identifier,
            hidFingerprints: fingerprints,
            profiles: settings.remoteDeviceProfiles
        ) {
            guard settings.linkBluetoothIdentifier(for: profileID, with: identifier) else {
                return nil
            }
            let model = settings.remoteDeviceProfiles.first(where: { $0.id == profileID })?.model.rawValue
                ?? "unknown"
            AppLogger.shared.write(
                "BLE IDENTITY phase=completed result=linked reason=hid_fingerprint_match " +
                    "model=\(model)"
            )
            return profileID
        }
        guard let match = RemoteIdentityReconciliationPolicy.replacement(
            for: identifier,
            hidFingerprints: fingerprints,
            profiles: settings.remoteDeviceProfiles
        ) else { return nil }
        guard let previousIdentifier = settings.replaceBluetoothIdentifier(
            for: match.profileID,
            with: identifier
        ) else { return nil }
        // 旧 identifier 的恢复预算属于旧目标，不能迁移给新 identifier：如果它已经
        // paused/cancelled，新 bridge 的 begin(manual:) 会直接失败，连 BLE CONNECTING
        // 都不会出现。这里丢弃两侧旧预算，让 connectBluetoothIdentifier 为新目标创建
        // 一份全新的恢复预算。
        let previousStatus = remoteRecoveryBudgets[previousIdentifier]?.status.rawValue
            ?? "none"
        let previousShared = settings.remoteDeviceProfiles.filter {
            $0.id != match.profileID && $0.bluetoothIdentifier == previousIdentifier
        }.count
        remoteRecoveryBudgets.removeValue(forKey: previousIdentifier)
        remoteRecoveryBudgets.removeValue(forKey: identifier)
        if let staleBridge = bluetoothBridges.removeValue(forKey: previousIdentifier) {
            staleBridge.stop()
            // `stop()` 会把 `.stopped` 同步回调给 delegate，并重新写进这张表。移除必须放在
            // 它之后，否则每次身份修复都会留下一条不会再被回收的孤儿状态；`allStates.first`
            // 兜底选择连接状态时可能选中它，把卡片文案永久钉在「已停止」。
            bluetoothBridgeStates.removeValue(forKey: ObjectIdentifier(staleBridge))
        }
        remoteRecoveryStates.removeValue(forKey: match.profileID)
        pendingRemoteBatteryLevels.removeValue(forKey: previousIdentifier)
        pendingRemotePowerStates.removeValue(forKey: previousIdentifier)
        pendingRemoteModels.removeValue(forKey: previousIdentifier)
        let model = settings.remoteDeviceProfiles.first(where: { $0.id == match.profileID })?.model.rawValue
            ?? "unknown"
        AppLogger.shared.write(
            "BLE IDENTITY phase=completed result=replaced reason=hid_fingerprint_match " +
                "model=\(model) previous_recovery=\(previousStatus) previous_shared=\(previousShared)"
        )
        return match.profileID
    }

    private func startBluetoothDiscoveryIfNeeded(manual: Bool = false) {
        guard started, discoveryBluetoothBridge == nil,
              manual || !hasBusyBluetoothTarget else { return }
        let bridge = XiaomiBluetoothBridge(
            delegate: self,
            excludedIdentifiers: { [weak self] in
                guard let self else { return [] }
                return Set(self.bluetoothBridges.compactMap { $0.value.isConnectionBusy ? $0.key : nil })
            },
            knownIdentifiers: { [weak self] in
                guard let self else { return [] }
                return Set(self.settings.remoteDeviceProfiles.compactMap(\.bluetoothIdentifier))
            },
            discoveredCandidate: { [weak self] identifier in
                self?.connectBluetoothIdentifier(identifier, manual: false)
            },
            reconcileCandidateIdentifier: { [weak self] identifier in
                self?.reconcileStaleRemoteIdentity(for: identifier, allowLink: false) != nil
            }
        )
        discoveryBluetoothBridge = bridge
        bridge.setSystemSuspended(
            systemAudioSuspensionState.isSuspended,
            reason: "bridge_start"
        )
        bridge.start(manual: manual)
    }

    private func registerBluetoothBridgeIfNeeded(_ bridge: XiaomiBluetoothBridge) -> UUID? {
        guard let identifier = bluetoothIdentifier(for: bridge) else { return nil }
        let existingProfileID = settings.profileID(forBluetoothIdentifier: identifier)
        let profileCount = settings.remoteDeviceProfiles.count
        let profileID = existingProfileID ?? settings.registerBluetoothRemote(identifier: identifier)
        let profileCreated = settings.remoteDeviceProfiles.count > profileCount
        if discoveryBluetoothBridge === bridge {
            discoveryBluetoothBridge = nil
            bluetoothBridges[identifier] = bridge
            startBluetoothDiscoveryIfNeeded()
        } else if bluetoothBridges[identifier] == nil {
            bluetoothBridges[identifier] = bridge
        }
        applyPendingRemoteTelemetry(identifier: identifier, profileID: profileID)
        AppLogger.shared.write(
            "REMOTE PROFILE phase=completed result=persisted reason=verified_remote_path " +
                "created=\(profileCreated)"
        )
        return profileID
    }

    private func applyPendingRemoteTelemetry(identifier: UUID, profileID: UUID) {
        let hadBattery = pendingRemoteBatteryLevels[identifier] != nil
        let hadPower = pendingRemotePowerStates[identifier] != nil
        let hadModel = pendingRemoteModels[identifier] != nil
        if let level = pendingRemoteBatteryLevels.removeValue(forKey: identifier) {
            remoteBatteryLevels[profileID] = min(100, max(0, level))
        }
        if let powerState = pendingRemotePowerStates.removeValue(forKey: identifier) {
            remotePowerStates[profileID] = powerState
        }
        if let model = pendingRemoteModels.removeValue(forKey: identifier) {
            settings.updateRemoteProfileModel(profileID, model: model)
            refreshRemoteDeviceNames(reason: .connection)
        }
        if hadBattery || hadPower || hadModel {
            AppLogger.shared.write(
                "REMOTE PROFILE_TELEMETRY phase=completed result=applied reason=profile_ready " +
                    "battery=\(hadBattery) power=\(hadPower) model=\(hadModel)"
            )
        }
    }

    private func bluetoothIdentifier(for bridge: XiaomiBluetoothBridge) -> UUID? {
        bridge.deviceIdentifier ?? bluetoothBridges.first(where: { $0.value === bridge })?.key
    }

    private func remoteProfileID(for bridge: XiaomiBluetoothBridge) -> UUID? {
        guard let identifier = bluetoothIdentifier(for: bridge) else { return nil }
        return settings.profileID(forBluetoothIdentifier: identifier)
    }

    func selectRemoteProfile(_ profileID: UUID, persistSelection: Bool = true) {
        if buttonGestureLearningProfileID != nil,
           buttonGestureLearningProfileID != profileID {
            cancelButtonGestureLearning(reason: "remote_changed")
        }
        settings.selectRemoteProfile(profileID, persistSelection: persistSelection)
        refreshBluetoothPresentation()
    }

    func connectionStatusText(using localization: LocalizationStore) -> String {
        guard connectionStatus.key == "connection.status.searching",
              let remoteModel = settings.selectedRemoteProfile?.model,
              remoteModel.localizationKey != "remote.device.model.unknown"
        else { return connectionStatus.text(using: localization) }
        return LocalizedMessage(
            "connection.status.searching_for_device",
            arguments: [localization.text(remoteModel.localizationKey)]
        ).text(using: localization)
    }

    @discardableResult
    func startButtonGestureLearning() -> Bool {
        let operationID = UUID().uuidString
        guard let profileID = settings.selectedRemoteProfileID,
              let model = settings.selectedRemoteProfile?.model else {
            AppLogger.shared.write(
                "BUTTON GESTURE LEARNING operation_id=\(operationID) " +
                    "phase=rejected result=unavailable reason=no_selected_remote"
            )
            return false
        }
        let availability = RemoteButtonGestureLearningAvailability(
            model: model,
            isConnected: isRemoteConnected(profileID)
        )
        guard availability.canSaveTiming else {
            AppLogger.shared.write(
                "BUTTON GESTURE LEARNING operation_id=\(operationID) " +
                    "phase=rejected result=unavailable reason=unknown_model"
            )
            return false
        }
        guard availability.canLearn else {
            AppLogger.shared.write(
                "BUTTON GESTURE LEARNING operation_id=\(operationID) " +
                    "phase=rejected result=unavailable reason=remote_disconnected"
            )
            return false
        }
        cancelButtonMappingInteractions(
            device: profileID,
            reason: "learning_started"
        )
        buttonGestureLearningProfileID = profileID
        buttonGestureLearningOperationID = operationID
        buttonGestureLearningResult = nil
        buttonGestureLearner.start(model: model)
        buttonGestureLearningStatus = buttonGestureLearner.status
        AppLogger.shared.write(
            "BUTTON GESTURE LEARNING operation_id=\(buttonGestureLearningOperationID ?? "none") " +
                "phase=started result=waiting model=\(model.rawValue)"
        )
        return true
    }

    /// 把已保存的学习结果恢复成「学习完成」状态，只影响展示，不改识别时间。
    func restoreButtonGestureLearning(_ stored: StoredButtonGestureLearning, model: XiaomiRemoteModel) {
        guard buttonGestureLearningStatus.step != .complete ||
                buttonGestureLearningStatus.model != model
        else { return }
        buttonGestureLearningStatus = .restored(from: stored, model: model)
    }

    func cancelButtonGestureLearning(reason: String = "user_cancelled") {
        // 已经学完的结果不再被页面切换、遥控器变化或输入重置清掉。
        guard buttonGestureLearningStatus.isCancellable else { return }
        AppLogger.shared.write(
            "BUTTON GESTURE LEARNING operation_id=\(buttonGestureLearningOperationID ?? "none") " +
                "phase=cancelled result=cancelled reason=\(reason)"
        )
        buttonGestureLearner.cancel()
        buttonGestureLearningStatus = buttonGestureLearner.status
        buttonGestureLearningResult = nil
        buttonGestureLearningProfileID = nil
        buttonGestureLearningOperationID = nil
    }

    private func claimsButtonGestureLearning(profileID: UUID?) -> Bool {
        buttonGestureLearningStatus.isActive && profileID == buttonGestureLearningProfileID
    }

    @discardableResult
    private func handleButtonGestureLearning(
        _ phase: RemoteButtonPhase,
        button: RemoteButton,
        profileID: UUID?,
        timestampMilliseconds: Int? = nil
    ) -> Bool {
        guard claimsButtonGestureLearning(profileID: profileID),
              let model = settings.settingsModel(for: profileID) else { return false }
        let previousStep = buttonGestureLearner.status.step
        let previousDiscardedDouble = buttonGestureLearner.status.discardedDoubleClickEdges
        let previousDiscardedLong = buttonGestureLearner.status.discardedLongPressEdges
        let result = buttonGestureLearner.handle(
            phase,
            button: button,
            model: model,
            timestampMilliseconds: timestampMilliseconds ?? Self.uptimeMilliseconds()
        )
        buttonGestureLearningStatus = buttonGestureLearner.status
        if previousDiscardedDouble != buttonGestureLearningStatus.discardedDoubleClickEdges ||
            previousDiscardedLong != buttonGestureLearningStatus.discardedLongPressEdges {
            AppLogger.shared.write(
                "BUTTON GESTURE LEARNING operation_id=\(buttonGestureLearningOperationID ?? "none") " +
                    "phase=measured result=discarded reason=implausible_gesture_interval " +
                    "double=\(buttonGestureLearningStatus.discardedDoubleClickEdges) " +
                    "long=\(buttonGestureLearningStatus.discardedLongPressEdges)"
            )
        }
        if previousStep != buttonGestureLearningStatus.step {
            AppLogger.shared.write(
                "BUTTON GESTURE LEARNING operation_id=\(buttonGestureLearningOperationID ?? "none") " +
                    "phase=measured result=accepted step=\(previousStep.rawValue) " +
                    "next=\(buttonGestureLearningStatus.step.rawValue)"
            )
        }
        if let result {
            buttonGestureLearningResult = result
            AppLogger.shared.write(
                "BUTTON GESTURE LEARNING operation_id=\(buttonGestureLearningOperationID ?? "none") " +
                    "phase=completed result=measured single_ms=\(result.singleClickMilliseconds) " +
                    "double_ms=\(result.doubleClickMilliseconds) long_ms=\(result.longPressMilliseconds) " +
                    "adjusted=\(result.adjustedToAllowedRange)"
            )
        }
        return true
    }

    /// 单调时钟，避免按键学习退回挂钟时间。
    private static func uptimeMilliseconds() -> Int {
        Int(clamping: DispatchTime.now().uptimeNanoseconds / 1_000_000)
    }

    /// 用户在按键页手动点过设备卡：在重新进入按键页之前，连接事件不再改变选中态。
    private var remoteSelectionWasManual = false

    /// 按键页是否正在显示。连接事件只在按键页可见时补默认画布：
    /// 用户在连接页编辑时，选中档案的一次自动切换会打断正在进行的编辑。
    private var isMappingPageVisible = false

    /// 由设置窗口在进入/离开按键页时调用。
    func setMappingPageVisible(_ isVisible: Bool) {
        isMappingPageVisible = isVisible
    }

    /// 记录一次用户主动选择的遥控器档案（点击按键页顶部的设备卡）。
    ///
    /// 连接事件触发的优选只在没有任何手动选择时生效，否则用户刚切到另一台遥控器的画布，
    /// 前一台一次重连就会把它抢回去，看起来像页面自己在乱跳。
    func noteManualRemoteProfileSelection() {
        remoteSelectionWasManual = true
        // 用户已经自己决定了看哪台，重连窗口没有继续等下去的理由。
        finishWaitingForPreviousRemote()
    }

    /// 上次选中的遥控器在启动/进入按键页时留出的重连窗口。
    ///
    /// 冷启动时多台遥控器的就绪顺序不稳定。按「谁先就绪谁接管」会让页面来回跳。
    ///
    /// 选中项本来就是从偏好恢复的，它才是「上一次在用哪台」的唯一依据，所以窗口期内
    /// 任何链路就绪都不改选中态。等窗口到期仍未连上，说明这台设备这次不会出现
    /// （用户卖掉了、换设备了），这时才回退到实际在线的那台——否则页面会永远停在
    /// 一台已经不在的遥控器上。
    private static let previousRemoteReconnectGrace: TimeInterval = 5

    /// 是否还在等上次选中的遥控器连上。窗口内连接事件不得改动选中态。
    private var isWaitingForPreviousRemote = false
    private var previousRemoteGraceWorkItem: DispatchWorkItem?

    func selectDefaultMappingRemoteIfAvailable() {
        // 进入按键页是一次「重新开始」：之前在那个页面里的手动选择不影响这次默认偏好。
        remoteSelectionWasManual = false
        beginWaitingForPreviousRemote(trigger: "mapping_page")
    }

    /// 连接状态变化后的按键页判定。
    ///
    /// 只做三件事：上次选中的设备连上了就结束等待；窗口期内继续等；没有历史选择时才补选。
    /// **不再**按就绪顺序改选中态——那正是冷启动来回跳的来源。
    func applyDefaultMappingRemoteAfterConnectionChange() {
        guard isMappingPageVisible else {
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=mapping_page_hidden trigger=connection"
            )
            return
        }
        guard !remoteSelectionWasManual else {
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=manual_selection trigger=connection"
            )
            return
        }
        if let selectedID = settings.selectedRemoteProfileID, isRemoteConnected(selectedID) {
            finishWaitingForPreviousRemote()
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=previous_remote_connected trigger=connection"
            )
            return
        }
        if isWaitingForPreviousRemote {
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=in_progress result=waiting " +
                    "reason=previous_remote_pending trigger=connection"
            )
            return
        }
        guard settings.selectedRemoteProfile == nil else {
            // 有历史选择、只是此刻不在线：运行中的断连不自动跳。小米休眠或信号抖动
            // 会把画布切到别的设备，而链路就绪不会自动切回来，用户就卡在别的画布上了。
            // 重新进入按键页会再走一次重连窗口，那时才判定要不要回退。
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=previous_remote_offline trigger=connection"
            )
            return
        }
        applyConnectedRemoteFallback(trigger: "connection")
    }

    /// 连接页只展示当前在线的设备。
    ///
    /// 选中的档案离线时，配图和三行状态必须回退到实际在线的那台；否则同一面板会
    /// 混用两台遥控器的信息。按键页有 5 秒重连窗口，连接页没有编辑上下文；
    /// 但页面出现或连接状态变化时，仍要尊重用户当前会话的手动选择和待重连窗口。
    func selectConnectedRemoteForConnectionPage() {
        guard !remoteSelectionWasManual, !isWaitingForPreviousRemote else { return }
        if let selectedID = settings.selectedRemoteProfileID, isRemoteConnected(selectedID) {
            return
        }
        applyConnectedRemoteFallback(trigger: "connection_page")
    }

    /// 以「上次选中的那台」为起点安排一次重连窗口。
    private func beginWaitingForPreviousRemote(trigger: String) {
        finishWaitingForPreviousRemote()
        guard !remoteSelectionWasManual else { return }

        guard let selected = settings.selectedRemoteProfile else {
            // 没有历史选择（首次使用，或档案已被清理）：直接用实际在线的那台。
            applyConnectedRemoteFallback(trigger: trigger)
            return
        }
        if isRemoteConnected(selected.id) {
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=previous_remote_connected trigger=\(trigger)"
            )
            return
        }

        isWaitingForPreviousRemote = true
        let workItem = DispatchWorkItem { [weak self] in
            self?.previousRemoteGraceDidExpire(trigger: trigger)
        }
        previousRemoteGraceWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.previousRemoteReconnectGrace,
            execute: workItem
        )
        AppLogger.shared.write(
            "REMOTE MAPPING_DEFAULT phase=in_progress result=waiting " +
                "reason=previous_remote_pending trigger=\(trigger) " +
                "grace_ms=\(Int(Self.previousRemoteReconnectGrace * 1000))"
        )
    }

    private func previousRemoteGraceDidExpire(trigger: String) {
        previousRemoteGraceWorkItem = nil
        guard isWaitingForPreviousRemote else { return }
        isWaitingForPreviousRemote = false
        guard !remoteSelectionWasManual else { return }
        if let selectedID = settings.selectedRemoteProfileID, isRemoteConnected(selectedID) {
            return
        }
        applyConnectedRemoteFallback(trigger: "grace_expired")
    }

    private func finishWaitingForPreviousRemote() {
        isWaitingForPreviousRemote = false
        previousRemoteGraceWorkItem?.cancel()
        previousRemoteGraceWorkItem = nil
    }

    /// 回退到实际在线的设备。这里才用到型号顺序，而且只是「历史偏好已确定不成立」时的兜底。
    private func applyConnectedRemoteFallback(trigger: String) {
        let localization = LocalizationStore(settings: settings)
        guard let profile = RemoteDeviceNamePolicy.fallbackSelection(
            from: settings.remoteDeviceProfiles,
            isConnected: { self.isRemoteConnected($0.id) },
            modelName: { profile in
                RemoteDeviceNamePolicy.displayName(
                    for: profile,
                    among: self.settings.remoteDeviceProfiles,
                    defaultName: localization.text(profile.model.localizationKey)
                )
            },
            systemName: { self.systemDeviceName(for: $0) }
        ) else {
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=no_connected_remote trigger=\(trigger)"
            )
            return
        }
        guard profile.id != settings.selectedRemoteProfileID else {
            AppLogger.shared.write(
                "REMOTE MAPPING_DEFAULT phase=completed result=preserved " +
                    "reason=connected_remote_already_selected trigger=\(trigger)"
            )
            return
        }
        let persistsFallback = settings.selectedRemoteProfileID == nil
        AppLogger.shared.write(
            "REMOTE MAPPING_DEFAULT phase=completed result=selected " +
                "reason=previous_remote_absent family=\(profile.model.rawValue) trigger=\(trigger) " +
                "persisted=\(persistsFallback)"
        )
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil {
            settings.selectRemoteProfile(profile.id, persistSelection: persistsFallback)
            return
        }
        selectRemoteProfile(profile.id, persistSelection: persistsFallback)
    }

    private func activateRemoteProfile(for bridge: XiaomiBluetoothBridge) -> UUID? {
        guard let profileID = registerBluetoothBridgeIfNeeded(bridge) else { return nil }
        // 首次使用才自动选中；已有选中项时保持不动，否则另一台遥控器重连就会把用户
        // 正在看的画布抢走。画布的重新判定由「上次选中 + 重连窗口」负责。
        if settings.selectedRemoteProfile == nil {
            selectRemoteProfile(profileID)
        }
        return profileID
    }

    /// Refresh display metadata without starting discovery, reconnecting, or changing device identity.
    func refreshRemoteDeviceNames(reason: RemoteDeviceNameRefreshReason) {
        guard started, CBManager.authorization == .allowedAlways else { return }
        remoteDeviceNameRefreshOperation &+= 1
        var requested = 0
        var resolved = 0
        var changed = 0
        for (identifier, bridge) in bluetoothBridges {
            guard let profileID = settings.profileID(forBluetoothIdentifier: identifier),
                  connectedRemoteProfileIDs.contains(profileID)
            else { continue }
            requested += 1
            bridge.refreshBatteryTelemetry(reason: reason.rawValue)
            let name = bridge.currentSystemDeviceName()
            if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                resolved += 1
            }
            if let name = RemoteDeviceNamePolicy.observedSystemName(from: name) {
                remoteSystemDeviceNames[profileID] = name
            }
            if settings.updateRemoteProfileSystemName(profileID, name: name) { changed += 1 }
        }
        collapseDuplicateRemoteProfiles()
        AppLogger.shared.write(
            "REMOTE NAME REFRESH operation_id=\(remoteDeviceNameRefreshOperation) " +
                "phase=completed reason=\(reason.rawValue) requested=\(requested) " +
                "resolved=\(resolved) changed=\(changed) unavailable=\(requested - resolved)"
        )
    }

    func recordHIDButtonStatus(_ value: LocalizedMessage, profileID: UUID) {
        let readiness = RemoteFunctionReadiness.buttons(statusKey: value.key)
        let previous = remoteButtonReadiness.updateValue(readiness, forKey: profileID)
        logRemoteCardStatusChanges()

        // 一次成功接管（含"旁听但已中和"）后收尾校验失败类重试。
        if value.key.hasPrefix("button_mapping.status.connected") {
            noteHIDMappingVerifiedConnected()
        }

        guard previous != .ready, readiness == .ready,
              value.key.hasPrefix("button_mapping.status.connected") else { return }

        // Reconcile after the HID callback returns, using the current BLE and HID evidence.
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.remoteButtonReadiness[profileID] == .ready,
                  !self.connectedRemoteProfileIDs.isEmpty,
                  !self.connectedRemoteProfileIDs.contains(profileID)
            else { return }
            self.collapseDuplicateRemoteProfiles(readyHIDProfileID: profileID)
        }
    }

    /// 把被并掉的档案 ID 从运行时映射里搬走。
    ///
    /// 去重时优先保留正在使用的那条，所以被并掉的通常是没有连接的旧档案；但它的
    /// 显示名、电量、设备映射仍可能留在字典里，必须一起迁到保留下来的那条，
    /// 否则下一次渲染会读到一个已经不存在的档案。
    private func collapseDuplicateRemoteProfiles(readyHIDProfileID: UUID? = nil) {
        let liveProfileIDs = connectedRemoteProfileIDs
        var replacements = settings.collapseDuplicateRemoteProfiles(
            preferring: liveProfileIDs
        )
        var activeHIDProfileIDs = Set(hidMonitors.values.compactMap { monitor -> UUID? in
            guard monitor.status.key.hasPrefix("button_mapping.status.connected") else {
                return nil
            }
            return monitor.profileID
        })
        if let readyHIDProfileID { activeHIDProfileIDs.insert(readyHIDProfileID) }
        let pairedReplacements = settings.reconcileComplementaryRemoteProfiles(
            connectedProfileIDs: liveProfileIDs,
            activeHIDProfileIDs: activeHIDProfileIDs
        )
        replacements.merge(pairedReplacements) { existing, _ in existing }
        func finalProfileID(_ profileID: UUID) -> UUID {
            var current = profileID
            var seen = Set<UUID>()
            while let next = replacements[current], next != current, seen.insert(current).inserted {
                current = next
            }
            return current
        }
        replacements = Dictionary(uniqueKeysWithValues: replacements.map {
            ($0.key, finalProfileID($0.value))
        })
        guard !replacements.isEmpty else { return }
        for (discarded, kept) in replacements {
            if let name = remoteSystemDeviceNames[discarded], remoteSystemDeviceNames[kept] == nil {
                remoteSystemDeviceNames[kept] = name
            }
            remoteSystemDeviceNames.removeValue(forKey: discarded)
            if let level = remoteBatteryLevels[discarded], remoteBatteryLevels[kept] == nil {
                remoteBatteryLevels[kept] = level
            }
            remoteBatteryLevels.removeValue(forKey: discarded)
            if let state = remotePowerStates[discarded], remotePowerStates[kept] == nil {
                remotePowerStates[kept] = state
            }
            remotePowerStates.removeValue(forKey: discarded)
            if let model = pendingRemoteModels[discarded], pendingRemoteModels[kept] == nil {
                pendingRemoteModels[kept] = model
            }
            pendingRemoteModels.removeValue(forKey: discarded)
            if let readiness = remoteButtonReadiness[discarded], remoteButtonReadiness[kept] == nil {
                remoteButtonReadiness[kept] = readiness
            }
            remoteButtonReadiness.removeValue(forKey: discarded)
            if let recovery = remoteRecoveryStates[discarded], remoteRecoveryStates[kept] == nil {
                remoteRecoveryStates[kept] = recovery
            }
            remoteRecoveryStates.removeValue(forKey: discarded)
            lastLoggedCardStatuses.removeValue(forKey: discarded)
            lastLoggedCardReadiness.removeValue(forKey: discarded)
            screenshotCardStatuses.removeValue(forKey: discarded)
            screenshotCardStatusDisplayOverrides.removeValue(forKey: discarded)
        }
        connectedRemoteProfileIDs = Set(connectedRemoteProfileIDs.map {
            replacements[$0] ?? $0
        })
        refreshBluetoothPresentation()
        AppLogger.shared.write(
            "REMOTE PROFILES phase=completed result=collapsed merged=\(replacements.count) " +
                "remaining=\(settings.remoteDeviceProfiles.count) " +
                "source=\(readyHIDProfileID == nil ? "metadata_refresh" : "hid_ready")"
        )
    }

    private func refreshBluetoothPresentation() {
        defer { logRemoteCardStatusChanges() }
        let allStates = bluetoothBridgeStates.values
        let connectedBluetoothProfileIDs = Set<UUID>(bluetoothBridges.compactMap { identifier, bridge in
            guard let profileID = settings.profileID(forBluetoothIdentifier: identifier),
                  let state = bluetoothBridgeStates[ObjectIdentifier(bridge)],
                  case .ready = state
            else { return nil }
            return profileID
        })
        connectedRemoteProfileIDs = connectedBluetoothProfileIDs
        let bluetoothIsReady = allStates.contains { state in
            if case .ready = state { return true }
            return false
        }
        isConnected = bluetoothIsReady
        if let selectedBluetoothBridge,
           let state = bluetoothBridgeStates[ObjectIdentifier(selectedBluetoothBridge)] {
            connectionStatus = state.message
        } else if let ready = allStates.first(where: { state in
            if case .ready = state { return true }
            return false
        }) {
            connectionStatus = ready.message
        } else if let state = allStates.first {
            connectionStatus = state.message
        } else {
            connectionStatus = LocalizedMessage("connection.status.searching")
        }
    }

    private func optionalDiagnosticBool(_ value: Bool?) -> String {
        value.map(String.init) ?? "unknown"
    }

    private func elapsedMilliseconds(since uptime: TimeInterval) -> Int {
        max(0, Int((ProcessInfo.processInfo.systemUptime - uptime) * 1_000))
    }

    private static func loggedBluetoothConnectionState(
        _ state: BluetoothBridgeState
    ) -> (phase: String, result: String, reason: String) {
        switch state {
        case .stopped:
            return ("stopped", "stopped", "bridge_stopped")
        case .bluetoothUnavailable(let message):
            return (
                "failed",
                "unavailable",
                BluetoothUnavailableReason.reason(forStatusKey: message.key)
            )
        case .scanning:
            return ("started", "pending", "scanning")
        case .connecting:
            return ("started", "pending", "connecting")
        case .discovering:
            return ("started", "pending", "discovering")
        case .ready:
            return ("completed", "connected", "ready")
        case .reconnecting:
            return ("started", "pending", "reconnecting")
        case .failed:
            return ("failed", "failed", "bridge_failed")
        }
    }

    func bluetoothBridge(
        _ bridge: XiaomiBluetoothBridge,
        didChange state: BluetoothBridgeState
    ) {
        let loggedState = Self.loggedBluetoothConnectionState(state)
        recordDiagnosticEvent(
            component: "remote",
            action: "connection",
            phase: loggedState.phase,
            result: loggedState.result,
            reason: loggedState.reason,
            source: "bluetooth",
            remoteModelFamily: "xiaomi"
        )
        let bridgeObjectID = ObjectIdentifier(bridge)
        let previousState = bluetoothBridgeStates[bridgeObjectID]
        let shouldReapplyHIDSettings = Self.shouldReapplyHIDSettings(
            previousState: previousState,
            currentState: state
        )
        bluetoothBridgeStates[bridgeObjectID] = state
        // 目标桥一旦进入连接/重连/ready，自动发现桥就不再需要继续扫描；手动查找窗口保留。
        if bridge !== discoveryBluetoothBridge, bridge.isConnectionBusy {
            discoveryBluetoothBridge?.cancelAutomaticDiscovery()
        }
        if case .ready = state {
            if registerBluetoothBridgeIfNeeded(bridge) == nil {
                AppLogger.shared.write(
                    "REMOTE PROFILE phase=failed result=missing reason=ready_bridge_without_identifier"
                )
            }
            voiceFnTapSession.resume()
            if shouldReapplyHIDSettings {
                applyHIDSettings()
                scheduleHIDMappingRecoveryIfNeeded()
            }
        } else {
            if readyBluetoothBridgeCount == 0 {
                cancelHIDMappingRecovery(reason: "bluetooth_not_ready")
            }
            let identifier = bluetoothIdentifier(for: bridge)
            if let identifier {
                let hadBattery = pendingRemoteBatteryLevels.removeValue(forKey: identifier) != nil
                let hadPower = pendingRemotePowerStates.removeValue(forKey: identifier) != nil
                let hadModel = pendingRemoteModels.removeValue(forKey: identifier) != nil
                if hadBattery || hadPower || hadModel {
                    AppLogger.shared.write(
                        "REMOTE PROFILE_TELEMETRY phase=cancelled result=discarded " +
                            "reason=bridge_not_ready battery=\(hadBattery) " +
                            "power=\(hadPower) model=\(hadModel)"
                    )
                }
                if let profileID = settings.profileID(forBluetoothIdentifier: identifier) {
                    remoteBatteryLevels.removeValue(forKey: profileID)
                    remotePowerStates.removeValue(forKey: profileID)
                }
            }
            if let identifier, identifier == bluetoothVoiceStartupQueueOwner {
                cancelQueuedBluetoothVoice(reason: "device_disconnected")
            }
            let voiceWasActive = identifier.map { $0 == activeBluetoothVoiceDeviceIdentifier } ?? false
            if voiceWasActive {
                pendingBluetoothVoiceStartIdentifier = nil
                pendingBluetoothVoiceStopReason = nil
                cancelPendingBluetoothVoiceAudio(reason: "device_disconnected")
                cancelVoiceSessionWarningTracking()
                bluetoothVoiceActive = false
                activeBluetoothVoiceDeviceIdentifier = nil
                activeBluetoothVoiceDiagnostic = nil
                activeBluetoothVoiceTraceID = nil
                releaseVoiceKeyIfNeeded(forceSoftware: heldVoiceKeyMode == .function)
                endVoiceSessionIfNeeded(flushAudio: false)
            }
        }
        if let profileID = remoteProfileID(for: bridge) {
            remoteRecoveryStates[profileID] = bridge.recoveryStatus
            if !bridge.isConnectionBusy, let availableAt = bridge.manualRecoveryAvailableAt {
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, availableAt - ProcessInfo.processInfo.systemUptime)) { [weak self] in
                    self?.objectWillChange.send()
                }
            }
        }
        refreshBluetoothPresentation()
        if case .ready = state {
            refreshRemoteDeviceNames(reason: .connection)
            // 小米就绪往往晚于设置窗口打开：此时按键页还停在启动那一刻的选择
            // （可能是另一台遥控器的档案），必须在这里再判一次优选。
            applyDefaultMappingRemoteAfterConnectionChange()
        }
        if isConnected {
            voiceFnTapSession.resume()
            wakeUpBuiltInVoiceTyping()
            if shouldKeepVirtualAudioActive {
                cancelVirtualAudioReleaseIfPending(trigger: "bluetooth_ready")
                _ = ensureVirtualAudioOutputReady(reason: "bluetooth_ready")
            } else if !isAudioOutputReady {
                AppLogger.shared.write(
                    "AUDIO REBIND deferred reason=bluetooth_ready " +
                        "system_suspended=\(systemAudioSuspensionState.isSuspended) " +
                        "reasons=\(systemAudioSuspensionState.diagnostic)"
                )
            }
        } else {
            voiceFnTapSession.suspend { [weak self] in
                self?.releaseVirtualAudioOutputIfUnused(reason: "bluetooth_not_ready")
            }
        }
    }

    func bluetoothBridgeDeviceNameDidChange(_ bridge: XiaomiBluetoothBridge) {
        guard bluetoothBridges.values.contains(where: { $0 === bridge }) else { return }
        refreshRemoteDeviceNames(reason: .peripheralEvent)
    }

    func bluetoothBridgeDidStartVoice(_ bridge: XiaomiBluetoothBridge) {
        guard let identifier = bridge.deviceIdentifier, let diagnostic = bridge.audioDiagnostics else { return }
        if macMicrophoneState.isActive {
            rejectBluetoothVoice(bridge, diagnostic: diagnostic, reason: "mac_microphone_busy")
            return
        }
        if let owner = activeBluetoothVoiceDeviceIdentifier ?? bluetoothVoiceStartupQueueOwner,
           owner != identifier {
            rejectBluetoothVoice(bridge, diagnostic: diagnostic, reason: "another_session_active")
            return
        }
        if pendingBluetoothVoiceStopReason != nil || bluetoothVoiceStartupQueueOwner != nil {
            guard bluetoothVoiceStartupQueue.begin(diagnostic) else {
                rejectBluetoothVoice(bridge, diagnostic: diagnostic, reason: "startup_queue_full")
                return
            }
            bluetoothVoiceStartupQueueOwner = identifier
            diagnostic.awaitsOutputConfiguration = true
            AppLogger.shared.write(
                "ATVV STREAM phase=deferred reason=previous_voice_draining operation_id=\(diagnostic.operationID)"
            )
            return
        }
        guard activeBluetoothVoiceDeviceIdentifier == nil else {
            AppLogger.shared.write("ATVV STREAM phase=ignored reason=duplicate_start")
            return
        }
        startBluetoothVoice(bridge, identifier: identifier, diagnostic: diagnostic)
    }

    private func rejectBluetoothVoice(
        _ bridge: XiaomiBluetoothBridge, diagnostic: ATVVAudioDiagnostics, reason: String
    ) {
        if bridge.audioDiagnostics === diagnostic { _ = bridge.requestMicrophoneClose() }
        diagnostic.awaitsOutputConfiguration = false
        diagnostic.rejectStart(reason: reason)
        AppLogger.shared.write(
            "ATVV STREAM phase=rejected reason=\(reason) operation_id=\(diagnostic.operationID)"
        )
        recordDiagnosticEvent(
            component: "voice", action: "session", phase: "rejected",
            result: "failed", reason: reason, source: "bluetooth", remoteModelFamily: "xiaomi"
        )
    }

    private func startBluetoothVoice(
        _ bridge: XiaomiBluetoothBridge, identifier: UUID, diagnostic: ATVVAudioDiagnostics,
        replayReleasedVoiceKey: Bool = false
    ) {
        if isOnboardingXiaomiSelectionLocked,
           let selectedModel = settings.onboardingXiaomiRemoteModel,
           let profileID = registerBluetoothBridgeIfNeeded(bridge) {
            let disposition = onboardingXiaomiDisposition(
                for: profileID,
                selectedModel: selectedModel
            )
            if disposition != .accept {
                if bridge.audioDiagnostics === diagnostic { _ = bridge.requestMicrophoneClose() }
                diagnostic.rejectStart(
                    reason: disposition == .pendingIdentity
                        ? "onboarding_model_identity_pending"
                        : "onboarding_profile_mismatch"
                )
                AppLogger.shared.write(
                    "ONBOARDING VOICE rejected reason=\(disposition.logValue)"
                )
                return
            }
        }
        let typesItself = usesBuiltInVoiceTyping
        let outputReadyAtStart = typesItself || audioOutput.isOutputReady
        let profileID = activateRemoteProfile(for: bridge)
        if typesItself {
            // A voice key that still presses Fn is a nuisance, but no reason to lose what is being said.
            if !voiceFunctionMapper.isVoiceKeyNeutralized { applyHIDSettings(allowVoiceKeyModeFallback: false) }
        } else if settings.voiceKeyMode != .function || settings.voiceFnTapModeEnabled || softwareFnHoldRequested {
            applyHIDSettings(allowVoiceKeyModeFallback: false)
        }
        guard typesItself || Self.canStartBluetoothVoice(
            mode: settings.voiceKeyMode,
            voiceFnTapModeEnabled: settings.voiceFnTapModeEnabled,
            isVoiceKeyNeutralized: voiceFunctionMapper.isVoiceKeyNeutralized
        ) else {
            if bridge.audioDiagnostics === diagnostic { _ = bridge.requestMicrophoneClose() }
            diagnostic.rejectStart(reason: "voice_key_not_neutralized")
            AppLogger.shared.write(
                "ATVV STREAM rejected reason=voice_key_not_neutralized " +
                    "mode=\(settings.voiceKeyMode.rawValue)"
            )
            recordDiagnosticEvent(
                component: "voice",
                action: "session",
                phase: "rejected",
                result: "failed",
                reason: "voice_key_not_neutralized",
                source: "bluetooth",
                remoteModelFamily: "xiaomi"
            )
            return
        }
        if outputReadyAtStart, !typesItself {
            guard ensureVirtualAudioOutputReady(reason: "bluetooth_voice_start") else {
                if bridge.audioDiagnostics === diagnostic { _ = bridge.requestMicrophoneClose() }
                diagnostic.rejectStart(reason: "audio_output_unavailable")
                AppLogger.shared.write("ATVV STREAM rejected_audio_output")
                recordDiagnosticEvent(
                    component: "voice",
                    action: "session",
                    phase: "rejected",
                    result: "failed",
                    reason: "audio_output_unavailable",
                    source: "bluetooth",
                    remoteModelFamily: "xiaomi"
                )
                return
            }
        }
        if voiceKeyLatch.isHeld {
            _ = releaseVoiceKeyIfNeeded(forceSoftware: false, audioDiagnostic: diagnostic)
            AppLogger.shared.write("VOICE KEY stale_release reason=new_bluetooth_session")
        }
        diagnostic.awaitsOutputConfiguration = !outputReadyAtStart
        if !outputReadyAtStart {
            pendingBluetoothVoiceStartIdentifier = identifier
            pendingBluetoothVoiceAudioDiagnostic = diagnostic
            pendingBluetoothVoiceAudio.begin()
        }
        cancelPendingCommandVoiceAudio(reason: "new_stream")
        activeBluetoothVoiceDeviceIdentifier = identifier
        activeBluetoothVoiceDiagnostic = diagnostic
        loggedBluetoothVoiceAudioDeviceIdentifier = nil
        bluetoothVoiceActive = true
        var voiceKeyFailure: VoiceKeyPressFailure?
        guard updateVoiceKeyState(
            streaming: true,
            forceSoftware: replayReleasedVoiceKey && !settings.voiceFnTapModeEnabled,
            audioDiagnostic: diagnostic,
            failureSink: { voiceKeyFailure = $0 }
        ) else {
            let loggedReason = voiceKeyFailure?.rawValue ?? "voice_key_press_failed"
            if bridge.audioDiagnostics === diagnostic { _ = bridge.requestMicrophoneClose() }
            cancelVoiceSessionWarningTracking()
            bluetoothVoiceActive = false
            activeBluetoothVoiceDeviceIdentifier = nil
            activeBluetoothVoiceDiagnostic = nil
            pendingBluetoothVoiceStartIdentifier = nil
            cancelPendingBluetoothVoiceAudio(reason: loggedReason)
            pendingBluetoothVoiceStopReason = nil
            diagnostic.rejectStart(reason: loggedReason)
            AppLogger.shared.write(
                "ATVV STREAM rejected reason=voice_key detail=\(loggedReason) " +
                    "mode=\(settings.voiceKeyMode.rawValue)"
            )
            recordDiagnosticEvent(
                component: "voice",
                action: "session",
                phase: "rejected",
                result: "failed",
                reason: loggedReason,
                source: "bluetooth",
                remoteModelFamily: "xiaomi"
            )
            return
        }
        let model = profileID
            .flatMap { id in settings.remoteDeviceProfiles.first(where: { $0.id == id })?.model }
            ?? .unknown
        startVoiceSessionWarningTracking(for: model)
        bluetoothVoiceTraceCounter &+= 1
        activeBluetoothVoiceTraceID = bluetoothVoiceTraceCounter
        bluetoothVoiceTraceStartedAt = Date()
        bluetoothVoiceTraceModel = model
        bluetoothVoiceDecodedBatchCount = 0
        bluetoothVoiceDecodedSampleCount = 0
        resetCurrentVoiceSampleReceipt()
        bluetoothVoiceEnqueueFailureCount = 0
        bluetoothVoiceIdentifierDropCount = 0
        bluetoothVoiceTraceRoute = "none"
        bluetoothVoiceTailDiagnostics.reset()
        AppLogger.shared.write(
            "ATVV STREAM accepted trace=\(bluetoothVoiceTraceCounter) model=\(model.rawValue) operation_id=\(diagnostic.operationID)"
        )
        recordDiagnosticEvent(
            operationID: "voice_bluetooth_\(bluetoothVoiceTraceCounter)",
            component: "voice",
            action: "session",
            phase: "started",
            result: "accepted",
            reason: "trigger_observed",
            source: "bluetooth",
            remoteModelFamily: "xiaomi"
        )
        cancelVirtualAudioReleaseIfPending(trigger: "bluetooth_voice_start")
        _ = voiceFnTapSession.startVoice()
        beginVoiceSessionIfNeeded(audioDiagnosticOperationID: diagnostic.operationID)
        if !outputReadyAtStart {
            let configurationTraceID = activeBluetoothVoiceTraceID
            AppLogger.shared.write(
                "SYSTEM AUDIO voice_start_recovery configured=pending " +
                    "suspended=\(systemAudioSuspensionState.isSuspended) " +
                    "reasons=\(systemAudioSuspensionState.diagnostic)"
            )
            ensureVirtualAudioOutputReady(reason: "bluetooth_voice_start") { [weak self, weak bridge] ready in
                guard let self, let bridge,
                      self.pendingBluetoothVoiceStartIdentifier == identifier,
                      self.activeBluetoothVoiceTraceID == configurationTraceID
                else { return }
                guard ready else {
                    self.failBluetoothVoiceConfiguration(bridge, reason: "audio_output_unavailable")
                    return
                }
                let stopReason = self.pendingBluetoothVoiceStopReason
                self.pendingBluetoothVoiceStopReason = nil
                self.pendingBluetoothVoiceStartIdentifier = nil
                diagnostic.awaitsOutputConfiguration = false
                let bufferedAudio = self.pendingBluetoothVoiceAudio.drain()
                if !bufferedAudio.isEmpty {
                    AppLogger.shared.write(
                        "ATVV AUDIO flush_after_configuration samples=\(bufferedAudio.count)"
                    )
                    self.routeBluetoothVoiceSamples(
                        bufferedAudio,
                        from: bridge,
                        identifier: identifier
                    )
                }
                if let stopReason {
                    self.finishBluetoothVoice(bridge, reason: stopReason)
                }
            }
        }
        let generation = voiceAudioDeliveryDiagnostic.generation
        let operationID = diagnostic.operationID
        if latestBluetoothAudioDiagnosticGeneration == generation {
            sharedBluetoothAudioDiagnosticGenerations.append(generation)
            if sharedBluetoothAudioDiagnosticGenerations.count > 32 {
                sharedBluetoothAudioDiagnosticGenerations.removeFirst()
            }
        }
        let initiallyIsolated = audioOutput.diagnosticSnapshot(deliveryGeneration: generation).pendingSamples == 0
        latestBluetoothAudioDiagnosticOperationID = operationID
        latestBluetoothAudioDiagnosticGeneration = generation
        diagnostic.bindOutput(
            generation: generation,
            snapshot: { [weak self] in
                guard let self else { return nil }
                var observation = self.audioOutput.atvvPlaybackObservation(deliveryGeneration: generation)
                observation.sessionIsolated = initiallyIsolated &&
                    !self.sharedBluetoothAudioDiagnosticGenerations.contains(generation) &&
                    (self.latestBluetoothAudioDiagnosticOperationID == operationID ||
                     self.voiceAudioDeliveryDiagnostic.generation != generation)
                return observation
            },
            fnSource: "session_tap_unattributed",
            fn: {
                ShortcutEventSequence.hardwareModifierState.functionObservationForDiagnostics
            }
        )
        diagnostic.voiceKeyContext(
            mode: settings.voiceKeyMode,
            fnTapEnabled: settings.voiceFnTapModeEnabled,
            mappingOperationID: voiceFunctionMapper.mappingOperationID,
            mappingApplied: voiceFunctionMapper.isApplied,
            readbackMatched: voiceFunctionMapper.voiceMappingReadbackMatched,
            matchingServices: voiceFunctionMapper.matchedServiceCount,
            eventTapRunning: hidEventSuppressor.isRunning,
            softwareFnHoldEnabled: softwareFnHoldRequested && voiceFunctionMapper.isVoiceKeyNeutralized
        )
        flushPendingCommandVoiceAudio(for: bridge)
    }

    func bluetoothBridgeDidStopVoice(_ bridge: XiaomiBluetoothBridge) {
        guard let identifier = bridge.deviceIdentifier else { return }
        guard let reason = bridge.lastVoiceStopReason else { return }
        if bluetoothVoiceStartupQueueOwner == identifier,
           bluetoothVoiceStartupQueue.stop(bridge.audioDiagnostics, reason: reason) {
            return
        }
        guard activeBluetoothVoiceDeviceIdentifier == identifier,
              activeBluetoothVoiceDiagnostic === bridge.audioDiagnostics else { return }
        if pendingBluetoothVoiceStartIdentifier == identifier {
            pendingBluetoothVoiceStopReason = reason
            bluetoothVoiceStartupQueueOwner = identifier
            AppLogger.shared.write(
                "ATVV STREAM stop_deferred_until_audio_ready result=pending_tail " +
                    "pending_samples=\(pendingBluetoothVoiceAudio.bufferedSampleCount)"
            )
            return
        }
        finishBluetoothVoice(bridge, reason: reason)
    }

    /// After TIS confirms the target input source, the input method still needs
    /// a short bounded window to become ready for synthetic Fn. The target's
    /// consumption of Fn is not observable through public APIs, so this remains
    /// a fixed post-switch readiness window and is skipped when already target.
    private static let softwareFnSourceSettleMilliseconds = 120

    private func waitForSoftwareFnSourceReady() {
        let startedAt = ProcessInfo.processInfo.systemUptime
        let deadline = Date().addingTimeInterval(
            Double(Self.softwareFnSourceSettleMilliseconds) / 1_000
        )
        while Date() < deadline {
            _ = RunLoop.main.run(
                mode: .default,
                before: min(deadline, Date().addingTimeInterval(0.02))
            )
        }
        let elapsed = max(
            0,
            Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1_000)
        )
        AppLogger.shared.write(
            "VOICE INPUT source_ready_settle mode=automatic settle_ms=\(elapsed)"
        )
    }

    /// The target input method may consume the software voice key release
    /// before the session tap sees it, so tap observation is not a reliable
    /// delivery signal. Keep the target input source active for a bounded
    /// commit window after posting the release, then allow restore.
    ///
    /// Restoring the previous source 338–382 ms after a software Fn release is
    /// too early: the target can still show marked text, and typing then clears
    /// that uncommitted text. Targets take up to about 0.9 s from release to
    /// commit, so keep a 1.5 s safety margin.
    private static let softwareVoiceKeyReleaseSettleMilliseconds = 1_500

    private struct SoftwareVoiceKeyRelease {
        let generation: UInt64
        let at: TimeInterval
        let mode: VoiceKeyMode
    }

    private func beginVoiceInputSessionGeneration() {
        voiceInputSessionGeneration &+= 1
        softwareVoiceKeyCommitWindowWorkItem?.cancel()
        softwareVoiceKeyCommitWindowWorkItem = nil
        softwareVoiceKeyCommitWindowGeneration = nil
        softwareVoiceKeyRelease = nil
    }

    private func recordSoftwareVoiceKeyReleaseIfNeeded(mode: VoiceKeyMode) {
        guard settings.voiceInputTool == .other,
              settings.automaticInputSourceSwitchEnabled,
              SoftwareVoiceKeyReleaseWindowPolicy.shouldWait(
                  mode: mode,
                  softwareFnHoldRequested: softwareFnHoldRequested,
                  switchedInputSource: preferredInputSourceMonitor.lastExplicitSessionSwitchedInputSource
                      || preferredInputSourceMonitor.hasActiveManagedInputSourceSwitch,
                  restoresPrevious: settings.restorePreviousInputSourceEnabled
              ) else { return }
        softwareVoiceKeyRelease = SoftwareVoiceKeyRelease(
            generation: voiceInputSessionGeneration,
            at: ProcessInfo.processInfo.systemUptime,
            mode: mode
        )
    }

    /// Opens the bounded commit window after a software voice key release, then
    /// lets the input source restore proceed. The generation token prevents a
    /// timer from an older session from finishing a newer session's audio drain.
    @discardableResult
    private func scheduleInputSourceRestoreAfterSoftwareVoiceKeyReleaseIfNeeded(
        generation: UInt64,
        reason: String,
        completion: (() -> Void)? = nil
    ) -> Bool {
        guard let release = softwareVoiceKeyRelease,
              release.generation == generation,
              generation == voiceInputSessionGeneration
        else { return false }
        softwareVoiceKeyRelease = nil
        let settleMilliseconds = Self.softwareVoiceKeyReleaseSettleMilliseconds
        let settleSeconds = Double(settleMilliseconds) / 1_000
        let remaining = release.at + settleSeconds - ProcessInfo.processInfo.systemUptime
        let delayMilliseconds = max(0, Int((remaining * 1_000).rounded(.up)))
        AppLogger.shared.write(
            "VOICE INPUT voice_key_release phase=scheduled mode=\(release.mode.rawValue) " +
                "settle_ms=\(settleMilliseconds) delay_ms=\(delayMilliseconds) reason=\(reason)"
        )
        softwareVoiceKeyCommitWindowGeneration = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.voiceInputSessionGeneration == generation else {
                AppLogger.shared.write(
                    "VOICE INPUT voice_key_release phase=aborted mode=\(release.mode.rawValue) " +
                        "reason=session_superseded"
                )
                return
            }
            if self.softwareVoiceKeyCommitWindowGeneration == generation {
                self.softwareVoiceKeyCommitWindowGeneration = nil
            }
            self.softwareVoiceKeyCommitWindowWorkItem = nil
            let elapsed = max(
                0,
                Int((ProcessInfo.processInfo.systemUptime - release.at) * 1_000)
            )
            AppLogger.shared.write(
                "VOICE INPUT voice_key_release phase=settled mode=\(release.mode.rawValue) " +
                    "elapsed_ms=\(elapsed) reason=\(reason)"
            )
            if let completion {
                completion()
            } else {
                self.preferredInputSourceMonitor.finishAfterAudioDrain(reason: reason)
                self.objectWillChange.send()
            }
        }
        softwareVoiceKeyCommitWindowWorkItem?.cancel()
        softwareVoiceKeyCommitWindowWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(delayMilliseconds),
            execute: work
        )
        return true
    }

    private func waitForSoftwareVoiceKeyReleaseBeforeRestore(
        generation: UInt64,
        reason: String,
        release: () -> Void,
        completion: @escaping () -> Void
    ) {
        release()
        guard scheduleInputSourceRestoreAfterSoftwareVoiceKeyReleaseIfNeeded(
            generation: generation,
            reason: reason,
            completion: completion
        ) else {
            completion()
            return
        }
    }

    private func finishBluetoothVoice(_ bridge: XiaomiBluetoothBridge, reason: BluetoothVoiceStopReason?) {
        let diagnostic = activeBluetoothVoiceDiagnostic
        activeBluetoothVoiceDiagnostic = nil
        let voiceKeyMode = heldVoiceKeyMode ?? pendingVoiceKeyMode ?? settings.voiceKeyMode
        if !builtInVoiceSessionActive, BluetoothVoiceStopPolicy.shouldForceHardwareVoiceKeyRelease(
            mode: voiceKeyMode,
            fnTapEnabled: settings.voiceFnTapModeEnabled,
            isHeldByLatch: voiceKeyLatch.isHeld,
            reason: reason
        ) {
            forceHardwareVoiceKeyRelease(
                mode: voiceKeyMode,
                audioDiagnostic: diagnostic
            )
        }
        activeBluetoothVoiceDeviceIdentifier = nil
        loggedBluetoothVoiceAudioDeviceIdentifier = nil
        cancelVoiceSessionWarningTracking()
        bluetoothVoiceActive = false
        pendingBluetoothVoiceStartIdentifier = nil
        cancelPendingBluetoothVoiceAudio(reason: "remote_stop")
        pendingBluetoothVoiceStopReason = nil
        cancelPendingCommandVoiceAudio(reason: "remote_stop")
        let handledByFnTapMode = voiceFnTapSession.stopVoice()
        let traceID = activeBluetoothVoiceTraceID ?? 0
        let durationMilliseconds = bluetoothVoiceTraceStartedAt.map {
            max(0, Int(Date().timeIntervalSince($0) * 1_000))
        } ?? 0
        let shouldFlushAudio = BluetoothVoiceStopPolicy.shouldFlushAudio(
            handledByFnTapMode: handledByFnTapMode
        )
        let pendingBuffers = audioOutput.pendingVoiceBufferCountForDiagnostics
        let tailSnapshot = bluetoothVoiceTailDiagnostics.snapshot(
            at: ProcessInfo.processInfo.systemUptime
        )
        let frameSamples = bridge.audioFrameSampleCount
        let expectedBatches = ATVVProtocol.expectedFrameCount(
            durationMilliseconds: durationMilliseconds,
            frameSamples: frameSamples
        )
        let coveragePercent = ATVVProtocol.audioCoveragePercent(
            receivedSamples: bluetoothVoiceDecodedSampleCount,
            durationMilliseconds: durationMilliseconds
        )
        AppLogger.shared.write(
            "ATVV STREAM summary trace=\(traceID) model=\(bluetoothVoiceTraceModel.rawValue) " +
                "duration_ms=\(durationMilliseconds) batches=\(bluetoothVoiceDecodedBatchCount) " +
                "samples=\(bluetoothVoiceDecodedSampleCount) " +
                "enqueue_failures=\(bluetoothVoiceEnqueueFailureCount) " +
                "route=\(bluetoothVoiceTraceRoute) pending_buffers=\(pendingBuffers) " +
                "flush=\(shouldFlushAudio) audio_ready=\(audioOutput.isOutputReady) " +
                "expected_batches=\(expectedBatches) " +
                "coverage_pct=\(String(format: "%.1f", coveragePercent)) " +
                "operation_id=\(diagnostic?.operationID ?? 0) " +
                "summary_phase=stop_requested coverage_basis=main_callback_processing " +
                "identifier_drops=\(bluetoothVoiceIdentifierDropCount) " +
                "audio_state={\(audioOutput.diagnosticState())}"
        )
        AppLogger.shared.write(
            "ATVV STREAM tail trace=\(traceID) model=\(bluetoothVoiceTraceModel.rawValue) " +
                "route=\(bluetoothVoiceTraceRoute) " +
                "fn_pressed_at_stop=\(preferredInputSourceMonitor.functionKeyIsPressedForDiagnostics) " +
                "last_audio_age_ms=\(tailSnapshot.lastAudioAgeMilliseconds.map(String.init) ?? "none") " +
                "tail_ms=\(tailSnapshot.durationMilliseconds) " +
                "tail_samples=\(tailSnapshot.sampleCount) " +
                "tail_nonzero=\(tailSnapshot.nonZeroSampleCount) " +
                "tail_peak=\(tailSnapshot.peak) tail_rms=\(tailSnapshot.rms) " +
                "final_window_ms=\(tailSnapshot.finalWindowDurationMilliseconds) " +
                "final_window_samples=\(tailSnapshot.finalWindowSampleCount) " +
                "final_window_nonzero=\(tailSnapshot.finalWindowNonZeroSampleCount) " +
                "final_window_peak=\(tailSnapshot.finalWindowPeak) " +
                "final_window_rms=\(tailSnapshot.finalWindowRMS) " +
                "session_samples=\(tailSnapshot.sessionSampleCount) " +
                "session_peak_dbfs=\(BluetoothVoiceTailDiagnostics.decibelsText(tailSnapshot.sessionPeak)) " +
                "session_rms_dbfs=\(BluetoothVoiceTailDiagnostics.decibelsText(tailSnapshot.sessionRMS)) " +
                "session_level_pct_above=" +
                zip(
                    BluetoothVoiceTailDiagnostics.sessionLevelThresholdsDBFS,
                    tailSnapshot.sessionLevelPercents
                ).map { "\($0):\(String(format: "%.1f", $1))" }.joined(separator: ",")
        )
        audioOutput.logWhenPendingVoiceAudioDrains(
            context: "trace=\(traceID) model=\(bluetoothVoiceTraceModel.rawValue)"
        )
        // Keep the voice key held until the already queued tail has actually
        // reached the virtual microphone. Flush is still false, so
        // pending audio is preserved rather than discarded.
        let restoreGeneration = voiceInputSessionGeneration
        endVoiceAfterDraining(
            source: "bluetooth_voice_stop",
            operationID: UInt64(traceID)
        ) { [weak self, weak bridge] outcome in
            guard let self,
                  self.voiceInputSessionGeneration == restoreGeneration,
                  self.activeBluetoothVoiceDeviceIdentifier == nil,
                  !self.bluetoothVoiceActive
            else { return }
            let releaseVoice: () -> Void = {
                self.releaseVoiceKeyIfNeeded(
                    forceSoftware: self.heldVoiceKeyMode == .function,
                    audioDiagnostic: diagnostic
                )
                AppLogger.shared.write(
                    "VOICE KEY tail_release trace=\(traceID) completion=\(outcome.rawValue)"
                )
            }
            let finishRestore: () -> Void = { [weak self, weak bridge] in
                guard let self,
                      self.voiceInputSessionGeneration == restoreGeneration,
                      self.activeBluetoothVoiceDeviceIdentifier == nil,
                      !self.bluetoothVoiceActive
                else { return }
                self.preferredInputSourceMonitor.finishAfterAudioDrain(
                    reason: "bluetooth_voice_stop"
                )
                self.objectWillChange.send()
                DispatchQueue.main.async { [weak self, weak bridge] in
                    guard let self, let bridge,
                          self.voiceInputSessionGeneration == restoreGeneration,
                          self.activeBluetoothVoiceDeviceIdentifier == nil,
                          !self.bluetoothVoiceActive
                    else { return }
                    self.replayQueuedBluetoothVoice(bridge)
                }
            }
            self.waitForSoftwareVoiceKeyReleaseBeforeRestore(
                generation: restoreGeneration,
                reason: "bluetooth_voice_stop",
                release: releaseVoice,
                completion: finishRestore
            )
        }
        let delivery = voiceAudioDeliveryDiagnosticSnapshot()
        let loggedVoiceResult: (phase: String, result: String, reason: String) =
            bluetoothVoiceDecodedSampleCount == 0
                ? ("failed", "failed", "no_samples")
                : bluetoothVoiceEnqueueFailureCount > 0
                    ? ("failed", "failed", "audio_enqueue_failed")
                    : ("stopping", "pending", "voice_stopped")
        recordDiagnosticEvent(
            operationID: "voice_bluetooth_\(traceID)",
            component: "voice",
            action: "session",
            phase: loggedVoiceResult.phase,
            result: loggedVoiceResult.result,
            reason: loggedVoiceResult.reason,
            source: "bluetooth",
            remoteModelFamily: "xiaomi",
            elapsedMS: durationMilliseconds,
            receivedSamples: delivery.receivedSamples,
            scheduledSamples: delivery.scheduledSamples,
            playedSamples: delivery.playedSamples,
            interruptedSamples: delivery.interruptedSamples,
            pendingSamples: delivery.outputAtObservation.pendingSamples,
            failureCount: delivery.enqueueFailures
        )
        activeBluetoothVoiceTraceID = nil
        bluetoothVoiceTraceStartedAt = nil
        bluetoothVoiceTailDiagnostics.reset()
        endVoiceSessionIfNeeded(flushAudio: shouldFlushAudio)
        if systemAudioSuspensionState.isSuspended {
            releaseVirtualAudioOutputIfUnused(reason: "system_suspended_after_bluetooth_voice")
        }
        if HIDMonitorRebuildPolicy.shouldRetryAfterVoiceStop(
            wasDeferred: hidMonitorRebuildPending,
            started: started,
            customMappingEnabled: settings.customMappingEnabled
        ) {
            scheduleHIDMonitorRebuildAfterDiscoveryAdoption()
        }
    }

    func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didDecode samples: [Int16]) {
        guard let identifier = bridge.deviceIdentifier else {
            bridge.audioDiagnostics?.reject(.identifier, samples: samples.count)
            return
        }
        if bluetoothVoiceStartupQueueOwner == identifier,
           let accepted = bluetoothVoiceStartupQueue.append(samples, to: bridge.audioDiagnostics) {
            if accepted {
                bridge.audioDiagnostics?.buffered(samples: samples.count)
            } else if let entry = bluetoothVoiceStartupQueue.cancelLast(bridge.audioDiagnostics) {
                abortQueuedBluetoothVoice(entry, reason: "startup_queue_overflow", extraSamples: samples.count)
                _ = bridge.requestMicrophoneClose()
            }
            return
        }
        guard activeBluetoothVoiceDeviceIdentifier == identifier,
              activeBluetoothVoiceDiagnostic === bridge.audioDiagnostics else {
            bridge.audioDiagnostics?.reject(.identifier, samples: samples.count)
            return
        }
        acceptBluetoothVoiceSamples(samples, from: bridge, identifier: identifier)
    }

    private func acceptBluetoothVoiceSamples(
        _ samples: [Int16], from bridge: XiaomiBluetoothBridge, identifier: UUID
    ) {
        let diagnostic = activeBluetoothVoiceDiagnostic
        let configurationSamplesBefore = pendingBluetoothVoiceAudio.bufferedSampleCount
        if identifier == pendingBluetoothVoiceStartIdentifier,
           pendingBluetoothVoiceAudio.appendIfWaiting(samples) {
            let overflow = configurationSamplesBefore + samples.count -
                pendingBluetoothVoiceAudio.bufferedSampleCount
            if overflow > 0 {
                diagnostic?.bufferLost(
                    samples: overflow, stage: "configuration", reason: "overflow"
                )
                failBluetoothVoiceConfiguration(
                    bridge, reason: "configuration_buffer_overflow", overflowSamples: overflow
                )
            } else {
                diagnostic?.buffered(samples: samples.count)
            }
            return
        }
        let commandSamplesBefore = pendingCommandVoiceAudio.bufferedSampleCount
        if pendingCommandVoiceAudio.appendIfWaiting(samples) {
            diagnostic?.bufferLost(
                samples: commandSamplesBefore + samples.count - pendingCommandVoiceAudio.bufferedSampleCount,
                stage: "command", reason: "overflow"
            )
            diagnostic?.buffered(samples: samples.count)
            return
        }
        routeBluetoothVoiceSamples(samples, from: bridge, identifier: identifier)
    }

    private func failBluetoothVoiceConfiguration(
        _ bridge: XiaomiBluetoothBridge,
        reason: String,
        overflowSamples: Int = 0
    ) {
        let interruptedSamples = pendingBluetoothVoiceAudio.bufferedSampleCount + overflowSamples
        let diagnostic = activeBluetoothVoiceDiagnostic
        let stopReason = pendingBluetoothVoiceStopReason
        pendingBluetoothVoiceStartIdentifier = nil
        cancelPendingBluetoothVoiceAudio(reason: reason)
        if stopReason == nil, bridge.audioDiagnostics === diagnostic {
            _ = bridge.requestMicrophoneClose()
        }
        diagnostic?.rejectStart(reason: reason)
        AppLogger.shared.write(
            "ATVV STREAM phase=failed result=failed reason=\(reason) completion=forced " +
                "operation_id=\(diagnostic?.operationID ?? 0) " +
                "interrupted_samples=\(interruptedSamples)"
        )
        if let current = bluetoothVoiceStartupQueue.entries.last,
           current.diagnostic === bridge.audioDiagnostics, current.stopReason == nil {
            _ = bridge.requestMicrophoneClose()
        }
        cancelQueuedBluetoothVoice(reason: reason)
        finishBluetoothVoice(bridge, reason: stopReason)
    }

    private func replayQueuedBluetoothVoice(_ bridge: XiaomiBluetoothBridge) {
        guard started, let identifier = bridge.deviceIdentifier,
              bluetoothVoiceStartupQueueOwner == identifier,
              activeBluetoothVoiceDeviceIdentifier == nil else { return }
        guard case .ready = bridge.state, !systemAudioSuspensionState.isSuspended,
              !isStreaming, !macMicrophoneState.isActive else {
            cancelQueuedBluetoothVoice(reason: "voice_link_unavailable")
            return
        }
        while let entry = bluetoothVoiceStartupQueue.takeFirst() {
            if bluetoothVoiceStartupQueue.entries.isEmpty { bluetoothVoiceStartupQueueOwner = nil }
            startBluetoothVoice(
                bridge, identifier: identifier, diagnostic: entry.diagnostic,
                replayReleasedVoiceKey: entry.stopReason != nil
            )
            guard activeBluetoothVoiceDiagnostic === entry.diagnostic else {
                abortQueuedBluetoothVoice(entry, reason: "replay_start_rejected")
                continue
            }
            if !entry.samples.isEmpty {
                acceptBluetoothVoiceSamples(entry.samples, from: bridge, identifier: identifier)
            }
            if let reason = entry.stopReason {
                if pendingBluetoothVoiceStartIdentifier == identifier {
                    pendingBluetoothVoiceStopReason = reason
                } else if activeBluetoothVoiceDiagnostic === entry.diagnostic {
                    finishBluetoothVoice(bridge, reason: reason)
                }
            }
            return
        }
        bluetoothVoiceStartupQueueOwner = nil
    }

    private func cancelQueuedBluetoothVoice(reason: String) {
        while let entry = bluetoothVoiceStartupQueue.takeFirst() {
            abortQueuedBluetoothVoice(entry, reason: reason)
        }
        bluetoothVoiceStartupQueueOwner = nil
    }

    private func abortQueuedBluetoothVoice(
        _ entry: BluetoothVoiceStartupQueue.Entry, reason: String, extraSamples: Int = 0
    ) {
        let interruptedSamples = entry.samples.count + extraSamples
        entry.diagnostic.bufferLost(samples: interruptedSamples, stage: "configuration", reason: reason)
        entry.diagnostic.awaitsOutputConfiguration = false
        entry.diagnostic.rejectStart(reason: reason)
        AppLogger.shared.write(
            "ATVV STREAM phase=failed completion=forced reason=\(reason) " +
                "operation_id=\(entry.diagnostic.operationID) interrupted_samples=\(interruptedSamples)"
        )
    }

    private func cancelPendingBluetoothVoiceAudio(reason: String) {
        pendingBluetoothVoiceAudioDiagnostic?.awaitsOutputConfiguration = false
        pendingBluetoothVoiceAudioDiagnostic?.bufferLost(
            samples: pendingBluetoothVoiceAudio.bufferedSampleCount,
            stage: "configuration", reason: "cancelled", cause: reason
        )
        pendingBluetoothVoiceAudio.cancel()
        pendingBluetoothVoiceAudioDiagnostic = nil
    }

    private func cancelPendingCommandVoiceAudio(reason: String) {
        pendingCommandVoiceAudioDiagnostic?.bufferLost(
            samples: pendingCommandVoiceAudio.bufferedSampleCount,
            stage: "command", reason: "cancelled", cause: reason
        )
        pendingCommandVoiceAudio.cancel()
        pendingCommandVoiceAudioDiagnostic = nil
    }

    private func flushPendingCommandVoiceAudio(for bridge: XiaomiBluetoothBridge) {
        let samples = pendingCommandVoiceAudio.drain()
        guard !samples.isEmpty, let identifier = bridge.deviceIdentifier else { return }
        AppLogger.shared.write("ATVV AUDIO flush_before_command samples=\(samples.count)")
        routeBluetoothVoiceSamples(samples, from: bridge, identifier: identifier)
    }

    private func routeBluetoothVoiceSamples(
        _ original: [Int16],
        from bridge: XiaomiBluetoothBridge,
        identifier: UUID
    ) {
        guard identifier == activeBluetoothVoiceDeviceIdentifier else {
            bluetoothVoiceIdentifierDropCount += 1
            activeBluetoothVoiceDiagnostic?.reject(.identifier, samples: original.count)
            return
        }
        let samples = microphoneLeveler.process(original)
        recordingAssetCoordinator.append(samples: samples)
        let deliveryGeneration = voiceAudioDeliveryDiagnostic.generation
        let typesItself = builtInVoiceSessionActive
        let handledByFnTapMode = !typesItself && voiceFnTapSession.receive(samples)
        let enqueued: Bool
        if typesItself {
            onMain { self.builtInVoiceTyping.append(samples, original: original) }
            sendRemoteVoiceToRecordingApps(samples)
            enqueued = true
        } else if handledByFnTapMode {
            enqueued = true
        } else {
            enqueued = audioOutput.enqueue(
                samples: samples,
                deliveryGeneration: deliveryGeneration
            )
            recordVoiceAudioEnqueueOutcome(
                accepted: enqueued,
                deliveryGeneration: deliveryGeneration
            )
        }
        recordVoiceAudioReceipt(
            samples: samples,
            route: typesItself ? .builtIn : handledByFnTapMode ? .virtualAudioViaFnTap : .virtualAudioDirect
        )
        activeBluetoothVoiceDiagnostic?.routed(samples: samples.count, enqueued: enqueued)
        bluetoothVoiceDecodedBatchCount += 1
        bluetoothVoiceDecodedSampleCount += samples.count
        bluetoothVoiceTailDiagnostics.append(original, at: ProcessInfo.processInfo.systemUptime)
        publishCurrentVoiceSampleReceiptIfNeeded(sampleCount: samples.count)
        if !enqueued {
            bluetoothVoiceEnqueueFailureCount += 1
        }
        bluetoothVoiceTraceRoute = typesItself ? "built_in" : handledByFnTapMode ? "fn_tap" : "virtual_audio"
        if loggedBluetoothVoiceAudioDeviceIdentifier != identifier {
            loggedBluetoothVoiceAudioDeviceIdentifier = identifier
            let model = settings.profileID(forBluetoothIdentifier: identifier)
                .flatMap { id in settings.remoteDeviceProfiles.first(where: { $0.id == id })?.model }
                ?? .unknown
            AppLogger.shared.write(
                "ATVV AUDIO routed trace=\(activeBluetoothVoiceTraceID ?? 0) " +
                    "model=\(model.rawValue) route=\(bluetoothVoiceTraceRoute) " +
                    "accepted=\(enqueued) first_batch_samples=\(samples.count) " +
                    "pending_buffers=\(audioOutput.pendingVoiceBufferCountForDiagnostics)"
            )
            audioOutput.logRouteIODiagnostic(context: "reason=atvv_audio_first_batch")
        }
    }

    func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didUpdateBatteryLevel level: Int?) {
        guard let profileID = remoteProfileID(for: bridge) else {
            if let identifier = bluetoothIdentifier(for: bridge) {
                pendingRemoteBatteryLevels[identifier] = level
                AppLogger.shared.write(
                    "REMOTE PROFILE_TELEMETRY phase=buffered " +
                        "result=\(level == nil ? "invalidated" : "deferred") " +
                        "reason=handshake_pending kind=battery"
                )
            }
            return
        }
        if let level {
            remoteBatteryLevels[profileID] = min(100, max(0, level))
        } else {
            remoteBatteryLevels.removeValue(forKey: profileID)
        }
    }

    func bluetoothBridge(
        _ bridge: XiaomiBluetoothBridge,
        didIdentifyRemoteModel model: XiaomiRemoteModel
    ) {
        guard let profileID = remoteProfileID(for: bridge) else {
            if let identifier = bluetoothIdentifier(for: bridge) {
                pendingRemoteModels[identifier] = model
                AppLogger.shared.write(
                    "REMOTE PROFILE_TELEMETRY phase=buffered result=deferred " +
                        "reason=handshake_pending kind=model"
                )
            }
            return
        }
        settings.updateRemoteProfileModel(profileID, model: model)
        refreshRemoteDeviceNames(reason: .connection)
    }

    func bluetoothBridge(
        _ bridge: XiaomiBluetoothBridge,
        didUpdatePowerState state: RemotePowerState?
    ) {
        guard let profileID = remoteProfileID(for: bridge) else {
            if let identifier = bluetoothIdentifier(for: bridge) {
                pendingRemotePowerStates[identifier] = state
                AppLogger.shared.write(
                    "REMOTE PROFILE_TELEMETRY phase=buffered " +
                        "result=\(state == nil ? "invalidated" : "deferred") " +
                        "reason=handshake_pending kind=power"
                )
            }
            return
        }
        if let state {
            remotePowerStates[profileID] = state
        } else {
            remotePowerStates.removeValue(forKey: profileID)
        }
    }

    func batteryLevel(for profileID: UUID) -> Int? {
        remoteBatteryLevels[profileID]
    }

    func powerState(for profileID: UUID) -> RemotePowerState? {
        remotePowerStates[profileID]
    }

    func remoteCardStatus(for profile: RemoteDeviceProfile, history: Bool = false) -> RemoteDeviceCardStatus {
        remoteCardReadiness(for: profile, history: history).status
    }

    private func remoteCardReadiness(
        for profile: RemoteDeviceProfile,
        history: Bool = false
    ) -> RemoteCardReadinessSnapshot {
        let hidMonitor = hidMonitors.values.first(where: { $0.profileID == profile.id })
        let hidMonitorPresent = hidMonitor != nil
        let buttonReadinessCached = remoteButtonReadiness[profile.id] != nil
        let bridgeState = bluetoothBridgeStateClass(profile.bluetoothIdentifier)

        func snapshot(
            status: RemoteDeviceCardStatus,
            connected: Bool,
            buttons: RemoteFunctionReadiness,
            buttonReason: String,
            voice: RemoteFunctionReadiness,
            voiceReason: String
        ) -> RemoteCardReadinessSnapshot {
            RemoteCardReadinessSnapshot(
                status: status,
                model: profile.model.rawValue,
                connected: connected,
                history: history,
                buttons: buttons,
                buttonReason: buttonReason,
                voice: voice,
                voiceReason: voiceReason,
                profileHasHID: profile.hidFingerprint != nil,
                profileHasBluetooth: profile.bluetoothIdentifier != nil,
                hidMonitorPresent: hidMonitorPresent,
                buttonReadinessCached: buttonReadinessCached,
                audioStatusKey: audioStatus.key,
                audioReady: isAudioOutputReady,
                audioSelected: !settings.selectedAudioDeviceUID.isEmpty,
                bridgeState: bridgeState,
                profileCount: settings.remoteDeviceProfiles.count,
                connectedProfileCount: connectedRemoteProfileIDs.count
            )
        }

        if let status = screenshotCardStatuses[profile.id] {
            return snapshot(
                status: status, connected: isRemoteConnected(profile.id),
                buttons: .unknown, buttonReason: "screenshot_override",
                voice: .unknown, voiceReason: "screenshot_override"
            )
        }
        guard isRemoteConnected(profile.id) else {
            let status: RemoteDeviceCardStatus
            if history {
                switch remoteRecoveryStates[profile.id] {
                case .recovering: status = .connecting
                case .notFound: status = .notFound
                case .paused: status = .paused
                case .cancelled: status = .cancelled
                default: status = .disconnected
                }
            } else {
                status = .disconnected
            }
            return snapshot(
                status: status, connected: false,
                buttons: .unknown, buttonReason: "not_connected",
                voice: .unknown, voiceReason: "not_connected"
            )
        }

        let permissions = appliedHIDPermissionSnapshot ?? .current
        let buttons: RemoteFunctionReadiness
        let buttonReason: String
        if !settings.customMappingEnabled {
            buttons = .ready
            buttonReason = "custom_mapping_disabled"
        } else if !permissions.inputMonitoringGranted || !permissions.accessibilityGranted {
            buttons = .failed
            buttonReason = "permission_missing"
        } else if let cached = remoteButtonReadiness[profile.id] {
            buttons = cached
            buttonReason = "button_cache"
        } else if let hidMonitor {
            buttons = .buttons(statusKey: hidMonitor.status.key)
            buttonReason = "hid_monitor_status"
        } else {
            buttons = .unknown
            buttonReason = "hid_monitor_missing"
        }

        let voice: RemoteFunctionReadiness
        let voiceReason: String
        let typesItself = usesBuiltInVoiceTyping
        if !typesItself, settings.selectedAudioDeviceUID.isEmpty {
            voice = .failed
            voiceReason = "audio_selection_empty"
        } else if !typesItself, audioStatus.key.contains("failed") || audioStatus.key.contains("unavailable") {
            voice = .failed
            voiceReason = "audio_status_error"
        } else if !typesItself, !Self.canStartBluetoothVoice(
            mode: settings.voiceKeyMode, voiceFnTapModeEnabled: settings.voiceFnTapModeEnabled,
            isVoiceKeyNeutralized: voiceFunctionMapper.isVoiceKeyNeutralized
        ) {
            if voiceFunctionMapper.voiceMappingReadbackMatched == false {
                voice = .failed
                voiceReason = "voice_key_mapping_failed"
            } else {
                voice = .checking
                voiceReason = "voice_key_mapping_checking"
            }
        } else if !typesItself, audioStatus.key != "audio.output.current_format" && !isAudioOutputReady {
            voice = .unknown
            voiceReason = "audio_not_ready"
        } else if profile.bluetoothIdentifier == nil {
            voice = .unknown
            voiceReason = "bluetooth_identifier_missing"
        } else if let bridge = profile.bluetoothIdentifier.flatMap({ bluetoothBridges[$0] }) {
            if case .ready = bridge.state {
                voice = .ready
                voiceReason = "bluetooth_bridge_ready"
            } else {
                voice = .unknown
                voiceReason = "bluetooth_bridge_not_ready"
            }
        } else {
            voice = .unknown
            voiceReason = "bluetooth_bridge_missing"
        }

        let status = RemoteDeviceCardStatus.resolve(
            connected: true, buttons: buttons, voice: voice
        )
        return snapshot(
            status: status, connected: true,
            buttons: buttons, buttonReason: buttonReason,
            voice: voice, voiceReason: voiceReason
        )
    }

    private func bluetoothBridgeStateClass(_ identifier: UUID?) -> String {
        guard let identifier else { return "missing_identifier" }
        guard let bridge = bluetoothBridges[identifier] else { return "missing_bridge" }
        switch bridge.state {
        case .stopped: return "stopped"
        case .bluetoothUnavailable: return "unavailable"
        case .scanning: return "scanning"
        case .connecting: return "connecting"
        case .discovering: return "discovering"
        case .ready: return "ready"
        case .reconnecting: return "reconnecting"
        case .failed: return "failed"
        }
    }

    func remoteCardCanRecoverAudio(
        for profile: RemoteDeviceProfile,
        status: RemoteDeviceCardStatus,
        history: Bool = false
    ) -> Bool {
        return RemoteVoiceRecoveryPolicy.shouldOfferAudioRecovery(
            connected: isRemoteConnected(profile.id),
            history: history,
            cardStatus: status,
            audioOutputReady: isAudioOutputReady,
            selectedAudioDeviceUID: settings.selectedAudioDeviceUID,
            audioStatusKey: audioStatus.key
        )
    }

    /// Last-resort recovery from the card. Normal voice starts already retry
    /// the bounded configuration first; this action is for a user who cannot
    /// start a new voice session.
    func recoverRemoteVoiceAudio() {
        guard !isRemoteVoiceRecoveryInFlight else {
            AppLogger.shared.write(
                "REMOTE CARD_ACTION phase=cancelled action=recover_voice result=blocked reason=already_in_flight"
            )
            return
        }
        guard !isStreaming else {
            AppLogger.shared.write(
                "REMOTE CARD_ACTION phase=cancelled action=recover_voice result=blocked reason=audio_in_use"
            )
            return
        }
        isRemoteVoiceRecoveryInFlight = true
        AppLogger.shared.write("REMOTE CARD_ACTION phase=requested action=recover_voice source=user")
        ensureVirtualAudioOutputReady(reason: "user_requested_voice_recovery") { [weak self] ready in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRemoteVoiceRecoveryInFlight = false
                AppLogger.shared.write(
                    "REMOTE CARD_ACTION phase=completed action=recover_voice " +
                        "result=\(ready ? "ready" : "failed")"
                )
            }
        }
    }

    /// Screenshot-only presentation override; production returns nil and lets
    /// the live settling policy decide.
    func remoteCardStatusDisplayOverride(for profileID: UUID) -> RemoteDeviceCardStatusDisplay? {
        screenshotCardStatusDisplayOverrides[profileID]
    }

    private func logRemoteCardStatusChanges() {
        for (index, profile) in settings.remoteDeviceProfiles.enumerated() {
            let readiness = remoteCardReadiness(for: profile, history: true)
            let statusChanged = lastLoggedCardStatuses[profile.id] != readiness.status
            let readinessChanged = lastLoggedCardReadiness[profile.id] != readiness
            guard statusChanged || readinessChanged else { continue }
            lastLoggedCardStatuses[profile.id] = readiness.status
            lastLoggedCardReadiness[profile.id] = readiness
            cardStatusOperation &+= 1
            if statusChanged {
                AppLogger.shared.write(
                    "REMOTE CARD_STATUS operation_id=card_\(cardStatusOperation) " +
                        "phase=observed state=\(readiness.status.rawValue) " +
                        "scope=local_readiness external_result=unknown"
                )
            }
            AppLogger.shared.write(
                readiness.diagnosticLine(
                    cardIndex: index,
                    operationID: cardStatusOperation
                )
            )
        }
    }

    func systemDeviceName(for profile: RemoteDeviceProfile) -> String? {
        remoteSystemDeviceNames[profile.id]
            ?? profile.lastKnownBluetoothName
            ?? RemoteDeviceNamePolicy.observedSystemName(from: profile.customName)
    }

    func configureMacMicrophoneForSettingsScreenshot(_ state: String) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        let builtInName = settings.applicationLanguage == .simplifiedChinese
            ? "MacBook Pro 麦克风" : "MacBook Pro Microphone"
        macMicrophoneDevices = [
            AudioDeviceInfo(id: 0, uid: "screenshot-mic", name: builtInName),
        ]
        audioDevices = [AudioDeviceInfo(id: 0, uid: "BlackHole2ch_UID", name: "BlackHole 2ch")]
        settings.macMicrophoneInputUID = "screenshot-mic"
        settings.selectedAudioDeviceUID = "BlackHole2ch_UID"
        audioStatus = LocalizedMessage("audio.output.current_format", arguments: ["BlackHole 2ch"])
        switch state {
        case "armed": macMicrophoneState = .armed; macMicrophoneEnabled = true
        case "recording": macMicrophoneState = .recording; macMicrophoneEnabled = true
        case "preparing": macMicrophoneState = .preparing
        case "stopping": macMicrophoneState = .stopping
        case "permission": macMicrophoneState = .failed(.permission)
        case "no_device":
            macMicrophoneDevices = []
            settings.macMicrophoneInputUID = ""
            macMicrophoneState = .idle
        default: macMicrophoneState = .idle
        }
    }

    func configureVoiceOutputForSettingsScreenshot(_ state: String) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        switch state {
        case "missing":
            audioDevices = [AudioDeviceInfo(
                id: 0,
                uid: "screenshot-speaker",
                name: settings.applicationLanguage == .simplifiedChinese ? "Mac 扬声器" : "Mac Speakers"
            )]
            settings.selectedAudioDeviceUID = ""
            audioStatus = LocalizedMessage("audio.output.none_selected")
        case "compatible":
            audioDevices = [AudioDeviceInfo(
                id: 0,
                uid: VirtualMicrophonePolicy.deviceUID,
                name: VirtualMicrophonePolicy.deviceName
            )]
            settings.selectedAudioDeviceUID = VirtualMicrophonePolicy.deviceUID
            audioStatus = LocalizedMessage(
                "audio.output.current_format",
                arguments: [VirtualMicrophonePolicy.deviceName]
            )
        default:
            break
        }
    }

    func configureRemoteCardsForSettingsScreenshot(
        profileIDs: Set<UUID>,
        systemNames: [UUID: String],
        batteryLevels: [UUID: Int],
        powerStates: [UUID: RemotePowerState]
    ) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else {
            return
        }
        connectedRemoteProfileIDs = profileIDs
        remoteSystemDeviceNames = systemNames
        remoteBatteryLevels = batteryLevels
        remotePowerStates = powerStates
    }

    func configureHeldButtonsForSettingsScreenshot(_ buttons: Set<RemoteButton>) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        activeRemoteButtons = buttons
    }

    func configureRemoteRecoveryForSettingsScreenshot(_ scenario: String) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        let first = settings.registerBluetoothRemote(identifier: UUID())
        let second = settings.registerBluetoothRemote(identifier: UUID())
        settings.updateRemoteProfileModel(first, model: .rc003)
        settings.updateRemoteProfileModel(second, model: .rc001)
        settings.selectRemoteProfile(first)
        remoteSystemDeviceNames = [first: "客厅遥控器", second: "书房遥控器"]
        remoteBatteryLevels = [first: 81]
        let offline = ["offline", "bluetooth", "permission"].contains(scenario)
        connectedRemoteProfileIDs = offline ? [] : [first]
        remoteRecoveryStates = [second: scenario == "failed" ? .notFound : scenario == "paused" ? .paused : scenario == "recovering" ? .recovering : .waiting]
        if offline { remoteRecoveryStates[first] = .waiting }
        isConnected = !offline
        connectionStatus = LocalizedMessage(offline ? "connection.history.empty" : "connection.status.connected_to_device")
        voiceShortcutStatus = LocalizedMessage(
            usesBuiltInVoiceTyping ? voiceButtonReadyKey : "connection.history.voice_key_ready"
        )
        if scenario == "bluetooth" { screenshotBluetoothConnectionBlock = LocalizedMessage("bluetooth.status.off") }
        if scenario == "permission" { screenshotBluetoothConnectionBlock = LocalizedMessage("bluetooth.status.permission_denied") }
    }

    func configureUnifiedRemoteCardsForSettingsScreenshot(_ scenario: String) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        let xiaomi = settings.registerBluetoothRemote(identifier: UUID())
        settings.updateRemoteProfileModel(xiaomi, model: .rc003)
        settings.bindHIDFingerprint("settings-unified-xiaomi", to: xiaomi)
        remoteSystemDeviceNames = [xiaomi: settings.applicationLanguage == .simplifiedChinese ? "客厅遥控器" : "Living Room"]
        remoteBatteryLevels = [xiaomi: 81]
        remotePowerStates = [xiaomi: scenario == "charging" ? .charging : .onBattery]
        let active = xiaomi
        connectedRemoteProfileIDs = scenario == "offline" ? [] : [active]
        let status: RemoteDeviceCardStatus
        switch scenario {
        case "buttons": status = .buttonsFailed
        case "voice", "audio": status = .voiceFailed
        case "device": status = .deviceFailed
        case "checking": status = .checking
        case "confirming", "verifying": status = .confirming
        default: status = .connected
        }
        screenshotCardStatuses = [active: connectedRemoteProfileIDs.contains(active) ? status : .disconnected]
        screenshotCardStatusDisplayOverrides = scenario == "verifying" && connectedRemoteProfileIDs.contains(active)
            ? [active: .verifyingConnection]
            : [:]
        settings.selectRemoteProfile(active)
        isConnected = !connectedRemoteProfileIDs.isEmpty
        settings.selectedAudioDeviceUID = "screenshot-output"
        audioDevices = [AudioDeviceInfo(id: 0, uid: "screenshot-output", name: "BlackHole 2ch")]
        if scenario == "audio" {
            audioStatus = LocalizedMessage("audio.output.selected_unavailable")
            isAudioOutputReady = false
        } else {
            audioStatus = LocalizedMessage("audio.output.current_format", arguments: ["BlackHole 2ch"])
            isAudioOutputReady = true
        }
        connectionStatus = LocalizedMessage(isConnected ? "common.status.connected" : "connection.history.empty")
        voiceShortcutStatus = LocalizedMessage(
            usesBuiltInVoiceTyping ? voiceButtonReadyKey : "connection.history.voice_key_ready"
        )
    }

    func isRemoteConnected(_ profileID: UUID) -> Bool {
        connectedRemoteProfileIDs.contains(profileID)
    }

    /// 「按住执行」开始：把方向键真正按下去，由系统按键盘节奏重复，直到松键。
    private func beginHeldKeyExecution(_ configured: ConfiguredButtonAction) -> Bool {
        guard let key = configured.holdableKey, KeyboardInjector.isAccessibilityTrusted
        else { return false }
        return KeyboardHoldExecution.shared.begin(.init(key))
    }

    private func endHeldKeyExecution(reason: String) {
        KeyboardHoldExecution.shared.end(reason: reason)
    }

    @discardableResult
    func performConfiguredAction(_ configured: ConfiguredButtonAction) -> Bool {
        let configured = configured.normalizedForExecution
        guard configured.action != .disabled else { return true }
        guard !configured.action.requiresAccessibilityForAction
                || KeyboardInjector.isAccessibilityTrusted else {
            return requireAccessibilityForAction(configured)
        }
        if configured.action.isPageScroll ||
            configured.action == .scrollUp ||
            configured.action == .scrollDown {
            mousePointerMotion.stopAll(reason: "scroll_action")
        }
        if configured.action == .lockScreen {
            mousePointerMotion.stopAll(reason: "lock_screen")
        }

        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        let strings = ActionFeedbackStrings(localization: localization)
        let actionID = configured.action.rawValue
        let actionName = actionFeedbackName(for: configured, localization: localization)
        let presentsSuccess = settings.showActionFeedback
            && settings.showActionSuccessFeedback
            && configured.showsActionSuccessFeedback
        let presentsFailure = settings.showActionFeedback
        let handlers = actionFeedbackHandlers(for: configured)
        let operationID = UUID().uuidString
        let startedUptime = ProcessInfo.processInfo.systemUptime
        let completionGate = ActionFeedbackCompletionGate()

        func elapsedMilliseconds() -> Int {
            max(0, Int((ProcessInfo.processInfo.systemUptime - startedUptime) * 1_000))
        }

        func report(_ result: ActionFeedbackResult) {
            guard completionGate.take() else { return }
            let event = ActionFeedbackEvent(
                operationID: operationID,
                actionID: actionID,
                actionName: actionName,
                result: result,
                elapsedMilliseconds: elapsedMilliseconds(),
                presentsSuccess: presentsSuccess,
                presentsFailure: presentsFailure
            )
            Task { @MainActor in
                ActionFeedbackCenter.shared.record(
                    event,
                    strings: strings,
                    handlers: handlers
                )
            }
        }

        func reportFailure(_ kind: ActionFeedbackFailureKind) {
            report(.failure(kind))
        }

        if configured.action.presetApplication != nil,
           actionFeedbackApplicationURL(for: configured) == nil {
            reportFailure(.targetMissing)
            return false
        }

        let applicationProfile = settings.customApplicationProfile(
            id: configured.applicationProfileID
        )
        if configured.action == .openCustomApplication {
            let applicationURL = applicationProfile.flatMap {
                customApplicationURLResolver($0.bundleIdentifier)
            }
            switch CustomApplicationLaunchPlan.resolve(
                profile: applicationProfile,
                applicationURL: applicationURL
            ) {
            case .unavailable:
                AppLogger.shared.write(
                    "BUTTON ACTION action=openCustomApplication phase=failed " +
                        "result=unavailable reason=profile_or_application_missing"
                )
                reportFailure(
                    applicationProfile == nil ? .configurationUnavailable : .targetMissing
                )
                return false
            case .open:
                break
            }
        }
        if configured.action == .toggleDarkMode {
            appearanceToggle(operationID) { outcome in
                switch outcome {
                case .toggled:
                    report(.success)
                case .permissionDenied:
                    reportFailure(.automationPermissionDenied)
                case .timedOut, .failed:
                    // 命令超时为 60 秒（含首次授权等待），不复用 10 秒的聚焦超时文案。
                    reportFailure(.executionFailed)
                }
            }
            return true
        }
        let requestID = settings.voiceFnTapModeEnabled
            ? VoiceInputDestinationIntent.resolve(
                configured: configured,
                applicationProfile: applicationProfile
            ).map { voiceInputDestinationCoordinator.beginTargetSwitch(intent: $0) }
            : nil
        let handled = actionSender(
            configured.action,
            configured.shortcut,
            configured.mouseMoveDistance,
            applicationProfile
        ) { success in
            if success, configured.action.isMouseMove {
                self.mousePointerMotion.recordSuccessfulMove()
                DispatchQueue.main.async {
                    self.mouseCursorIndicator.show()
                }
            }
            report(
                success
                    ? .success
                    : self.actionFeedbackFailure(
                        for: configured,
                        elapsedMilliseconds: elapsedMilliseconds()
                    )
            )
        }
        guard handled else {
            report(actionFeedbackFailure(
                for: configured,
                elapsedMilliseconds: elapsedMilliseconds()
            ))
            if let requestID {
                voiceInputDestinationCoordinator.cancel(
                    requestID: requestID,
                    reason: .actionFailed
                )
            }
            return false
        }
        return true
    }

    private func actionFeedbackName(
        for configured: ConfiguredButtonAction,
        localization: LocalizationStore
    ) -> String {
        switch configured.action {
        case .customShortcut:
            return localization.text("action.custom_shortcut")
        case .openCustomApplication:
            guard let profile = settings.customApplicationProfile(
                id: configured.applicationProfileID
            ) else {
                return localization.text("custom_application.not_configured")
            }
            return String(
                format: localization.text("action_feedback.open_application_name"),
                locale: localization.locale,
                arguments: [profile.displayName]
            )
        default:
            return configured.action.displayName(using: localization)
        }
    }

    private func actionFeedbackApplicationURL(
        for configured: ConfiguredButtonAction
    ) -> URL? {
        if let preset = configured.action.presetApplication {
            if preset == .remoteMic { return Bundle.main.bundleURL }
            return NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: preset.bundleIdentifier
            )
        }
        guard configured.action == .openCustomApplication,
              let profile = settings.customApplicationProfile(
                  id: configured.applicationProfileID
              )
        else { return nil }
        return customApplicationURLResolver(profile.bundleIdentifier)
    }

    private func actionFeedbackHandlers(
        for configured: ConfiguredButtonAction
    ) -> ActionFeedbackActionHandlers {
        var handlers = ActionFeedbackActionHandlers()
        handlers.retry = { [weak self] in
            self?.performConfiguredAction(configured)
        }
        if let url = actionFeedbackApplicationURL(for: configured) {
            handlers.openApplication = {
                if !NSWorkspace.shared.open(url) {
                    AppLogger.shared.write(
                        "ACTION FEEDBACK phase=open_application result=failed " +
                            "action_id=\(configured.action.rawValue)"
                    )
                }
            }
        }
        return handlers
    }

    private func actionFeedbackFailure(
        for configured: ConfiguredButtonAction,
        elapsedMilliseconds: Int
    ) -> ActionFeedbackResult {
        if configured.action == .focusInput, elapsedMilliseconds >= 9_000 {
            return .timedOut
        }
        switch configured.action {
        case .customShortcut:
            return .failure(.shortcutNotDelivered)
        case .openCustomApplication:
            return .failure(.targetUnavailable)
        case .focusInput:
            return .failure(.executionFailed)
        case .pageUp, .pageDown, .pageUpHalf, .pageDownHalf,
             .scrollToTop, .scrollToBottom:
            return .failure(.executionFailed)
        case .appSwitcher:
            return .failure(.executionFailed)
        case .toggleDarkMode:
            return .failure(.executionFailed)
        default:
            if configured.action.presetApplication != nil {
                return .failure(.targetUnavailable)
            }
            return .failure(.shortcutNotDelivered)
        }
    }

    private func requireAccessibilityForAction(
        _ configured: ConfiguredButtonAction
    ) -> Bool {
        guard !KeyboardInjector.isAccessibilityTrusted else { return true }
        _ = KeyboardInjector.requestAccessibilityAccess()
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        let strings = ActionFeedbackStrings(localization: localization)
        let event = ActionFeedbackEvent(
            operationID: UUID().uuidString,
            actionID: configured.action.rawValue,
            actionName: actionFeedbackName(for: configured, localization: localization),
            result: .failure(.permissionDenied),
            elapsedMilliseconds: 0,
            presentsSuccess: false,
            presentsFailure: settings.showActionFeedback
        )
        let handlers = actionFeedbackHandlers(for: configured)
        Task { @MainActor in
            ActionFeedbackCenter.shared.record(
                event,
                strings: strings,
                handlers: handlers
            )
        }
        return false
    }

    private func handleVoiceInputDestinationState(_ state: VoiceInputDestinationState) {
        guard settings.voiceFnTapModeEnabled else { return }
        switch state {
        case .waiting:
            voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting_for_input")
        case .ready:
            voiceShortcutStatus = LocalizedMessage("voice_button.status.input_ready")
        case .cancelled:
            voiceShortcutStatus = LocalizedMessage("voice_button.status.input_unavailable")
        }
    }

    /// The microphone only supplies audio; the user starts dictation with their own voice key.
    private func startMicrophoneVoice() -> Bool {
        microphoneVoiceOperationCounter &+= 1
        let operationID = "mac_microphone_\(microphoneVoiceOperationCounter)"
        guard !microphoneVoice.isActive else {
            AppLogger.shared.write("MICROPHONE VOICE start_rejected operation_id=\(operationID) reason=busy")
            recordDiagnosticEvent(
                operationID: operationID,
                component: "voice",
                action: "session",
                phase: "rejected",
                result: "busy",
                reason: "busy",
                source: Self.microphoneSourceName
            )
            return false
        }
        cancelVirtualAudioReleaseIfPending(trigger: "microphone_voice_start")
        resetCurrentVoiceSampleReceipt()
        microphoneVoice.start()
        microphoneVoiceAudioBatchCount = 0
        microphoneVoiceAudioEnqueuedSampleCount = 0
        microphoneVoiceAudioEnqueueFailureCount = 0
        microphoneVoiceAudioSignalMetrics = AudioSignalMetrics()
        loggedMicrophoneVoiceFirstBatch = false
        beginVoiceSessionIfNeeded()
        activeMicrophoneVoiceOperationID = operationID
        activeMicrophoneVoiceStartedAt = Date()
        recordDiagnosticEvent(
            operationID: operationID,
            component: "voice",
            action: "session",
            phase: "started",
            result: "accepted",
            reason: "voice_start",
            source: Self.microphoneSourceName
        )
        AppLogger.shared.write("MICROPHONE VOICE started operation_id=\(operationID) trigger=none")
        return true
    }

    /// Waits until the virtual microphone has played the last words. ClickMic's own voice typing has them
    /// already, and the backup microphone may keep the virtual one playing for as long as an app records.
    private func endVoiceAfterDraining(
        source: String, operationID: UInt64, completion: @escaping (VirtualAudioDrainOutcome) -> Void
    ) {
        if builtInVoiceSessionActive {
            completion(.normal)
            return
        }
        audioOutput.endSessionAfterDraining(
            source: source, operationID: operationID, maximumDelay: nil, completion: completion
        )
    }

    private func stopMicrophoneVoice() {
        guard let generation = microphoneVoice.beginStop() else {
            AppLogger.shared.write(
                "MICROPHONE VOICE stop_ignored active=\(microphoneVoice.isActive) " +
                    "stopping=\(microphoneVoice.isStopping)"
            )
            return
        }
        logMicrophoneVoiceAudioSummary()
        let operationID = activeMicrophoneVoiceOperationID ?? "none"
        endVoiceAfterDraining(
            source: Self.microphoneSourceName,
            operationID: generation
        ) { [weak self] outcome in
            AppLogger.shared.write(
                "MICROPHONE VOICE playback_stop phase=completed operation_id=\(operationID) " +
                    "completion=\(outcome.rawValue)"
            )
            self?.finishMicrophoneVoiceStop(generation: generation, outcome: outcome)
        }
    }

    private func finishMicrophoneVoiceStop(generation: UInt64, outcome: VirtualAudioDrainOutcome) {
        guard microphoneVoice.completeStop(generation: generation) else { return }
        _ = scheduleInputSourceRestoreAfterSoftwareVoiceKeyReleaseIfNeeded(
            generation: voiceInputSessionGeneration,
            reason: "microphone_voice_stop"
        )
        endVoiceSessionIfNeeded(flushAudio: false)
        if let operationID = activeMicrophoneVoiceOperationID {
            recordVoiceSessionCompletion(
                operationID: operationID,
                source: Self.microphoneSourceName,
                remoteModelFamily: nil,
                startedAt: activeMicrophoneVoiceStartedAt,
                receivedSamples: microphoneVoiceAudioSignalMetrics.sampleCount,
                failureCount: microphoneVoiceAudioEnqueueFailureCount + (outcome == .forced ? 1 : 0)
            )
        }
        AppLogger.shared.write(
            "MICROPHONE VOICE stopped operation_id=\(activeMicrophoneVoiceOperationID ?? "none")"
        )
        activeMicrophoneVoiceOperationID = nil
        activeMicrophoneVoiceStartedAt = nil
        releaseVirtualAudioOutputIfUnused(reason: "microphone_voice_stopped")
        let completion = macMicrophoneDrainCompletion
        macMicrophoneDrainCompletion = nil
        completion?(outcome == .normal)
    }

    private var readyBluetoothBridgeCount: Int {
        bluetoothBridgeStates.values.reduce(into: 0) { count, state in
            if case .ready = state {
                count += 1
            }
        }
    }

    /// 空闲多久后释放虚拟音频设备。
    ///
    /// 遥控器保持 ready 时音频引擎会一直运行，CoreAudio 因此为它持有
    /// `PreventUserIdleSystemSleep` / `PreventUserIdleDisplaySleep`。这两条断言在用户
    /// 一直在机器前时无意义，却会让空闲睡眠与显示器休眠无法触发——而显示器不休眠时
    /// `screensDidSleep` 也不会到达，既有的释放路径就永远无法执行。
    /// 这里补上“人在机器前但没说话”这一档，超时后走与休眠释放完全相同的排空 + 停止路径。
    private static let idleVirtualAudioReleaseDelay: TimeInterval = 600

    private func scheduleIdleVirtualAudioRelease() {
        idleVirtualAudioReleaseWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self,
                  self.started,
                  !self.hasActiveVirtualAudioSource,
                  !self.systemAudioSuspensionState.isSuspended
            else { return }
            AppLogger.shared.write(
                "AUDIO IDLE release_due delay_s=\(Int(Self.idleVirtualAudioReleaseDelay)) " +
                    "ready_bridges=\(self.readyBluetoothBridgeCount) " +
                    "state={\(self.audioOutput.diagnosticState())}"
            )
            self.releaseVirtualAudioOutputIfUnused(
                reason: "idle_timeout",
                allowingIdleBridgeRelease: true
            )
        }
        idleVirtualAudioReleaseWorkItem = item
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.idleVirtualAudioReleaseDelay,
            execute: item
        )
    }

    private func cancelIdleVirtualAudioRelease() {
        idleVirtualAudioReleaseWorkItem?.cancel()
        idleVirtualAudioReleaseWorkItem = nil
    }

    /// 用户停留于 Onboarding 音频页时持有虚拟音频输出的临时租约。
    ///
    /// 音乐/语音都没有开始时，正常生命周期只靠 Ready 的蓝牙桥保持输出。遥控器的
    /// HID 普通按键可用、但语音 BLE 链路尚未连接时，桥的每次重连状态变化都会释放
    /// 输出，音频页就会在「已选择设备」和「输出未就绪」之间反复，用户只能反复点
    /// 重试。该租约只在音频页停留期间成立，离开页面、系统挂起或 App 退出都会解除。
    private var onboardingAudioPreparationActive = false

    /// 进入 Onboarding 音频页时主动配置所选虚拟音频输出。
    ///
    /// 正常设置页只在用户改选设备时配置；音频页是首次使用验收，不能要求
    /// 用户先点一次「重试音频设置」。配置完成后由页面现有的 Ready 门禁判断，不改变
    /// 页面元素或文案。
    func prepareOnboardingAudioOutput(reason: String) {
        guard started else { return }
        let selected = !settings.selectedAudioDeviceUID.isEmpty
        let available = selectedAudioDeviceIsAvailable
        guard selected, available else {
            // 设备尚未枚举、被移除或未选择时不能持有租约，否则旧输出会被无必要地保留。
            endOnboardingAudioPreparation(reason: "\(reason)_unavailable")
            AppLogger.shared.write(
                "AUDIO ONBOARDING prepare deferred reason=\(reason) selected=\(selected) " +
                    "available=\(available) state={\(audioOutput.diagnosticState())}"
            )
            return
        }
        onboardingAudioPreparationActive = true
        cancelVirtualAudioReleaseIfPending(trigger: "onboarding_prepare")
        cancelIdleVirtualAudioRelease()
        isAudioOutputReady = audioOutput.isOutputReady
        guard !isAudioOutputReady else {
            AppLogger.shared.write("AUDIO ONBOARDING prepare ready reason=\(reason)")
            return
        }
        AppLogger.shared.write(
            "AUDIO ONBOARDING prepare begin reason=\(reason) " +
                "ready_bridges=\(readyBluetoothBridgeCount) state={\(audioOutput.diagnosticState())}"
        )
        configureVirtualAudioOutput(reason: "onboarding_\(reason)") { [weak self] configured in
            guard let self else { return }
            AppLogger.shared.write(
                "AUDIO ONBOARDING prepare finished reason=\(reason) configured=\(configured) " +
                    "ready=\(self.isAudioOutputReady) state={\(self.audioOutput.diagnosticState())}"
            )
        }
    }

    /// 离开 Onboarding 音频页后解除临时租约。若没有语音或 Ready 的桥继续
    /// 需要输出，会走既有释放路径。
    func endOnboardingAudioPreparation(reason: String) {
        guard onboardingAudioPreparationActive else { return }
        onboardingAudioPreparationActive = false
        AppLogger.shared.write(
            "AUDIO ONBOARDING prepare end reason=\(reason) state={\(audioOutput.diagnosticState())}"
        )
        releaseVirtualAudioOutputIfUnused(reason: "onboarding_\(reason)")
    }

    private var shouldKeepVirtualAudioActive: Bool {
        shouldKeepVirtualAudioActive(allowingIdleBridgeRelease: false)
    }

    private func shouldKeepVirtualAudioActive(allowingIdleBridgeRelease: Bool) -> Bool {
        if usesBuiltInVoiceTyping, !onboardingAudioPreparationActive, !backupMicrophoneHoldsVirtualAudio { return false }
        return VirtualAudioConnectionLifecyclePolicy.shouldBeActive(
            readyBluetoothBridgeCount: readyBluetoothBridgeCount,
            bluetoothVoiceActive: bluetoothVoiceActive,
            microphoneVoiceActive: macMicrophoneEnabled || backupMicrophoneHoldsVirtualAudio ||
                microphoneVoice.isActive,
            systemSuspended: systemAudioSuspensionState.isSuspended,
            idleBridgeReleaseDue: allowingIdleBridgeRelease,
            onboardingPreparationActive: onboardingAudioPreparationActive
        )
    }

    private var hasActiveVirtualAudioSource: Bool {
        bluetoothVoiceActive || microphoneVoice.isActive
    }

    private func resumeVirtualAudioOutputIfNeeded(reason: String) {
        guard shouldKeepVirtualAudioActive else {
            AppLogger.shared.write(
                "SYSTEM AUDIO resume_skipped reason=\(reason) required=false " +
                    "ready_bridges=\(readyBluetoothBridgeCount) selected=\(!settings.selectedAudioDeviceUID.isEmpty)"
            )
            return
        }
        cancelVirtualAudioReleaseIfPending(trigger: "resume_\(reason)")
        guard !settings.selectedAudioDeviceUID.isEmpty else {
            AppLogger.shared.write("SYSTEM AUDIO resume_skipped reason=\(reason) selected=false")
            return
        }
        isAudioOutputReady = audioOutput.isOutputReady
        guard !isAudioOutputReady else {
            invalidatePendingAudioRecovery()
            AppLogger.shared.write(
                "SYSTEM AUDIO resume_skipped reason=\(reason) already_ready=true " +
                    "state={\(audioOutput.diagnosticState())}"
            )
            return
        }
        configureVirtualAudioOutput(reason: reason) { [weak self] configured in
            guard let self else { return }
            AppLogger.shared.write(
                "SYSTEM AUDIO resume_completed reason=\(reason) configured=\(configured) " +
                    "selected_available=\(self.selectedAudioDeviceIsAvailable) " +
                    "state={\(self.audioOutput.diagnosticState())}"
            )
        }
    }

    private var selectedAudioDeviceIsAvailable: Bool {
        let selectedUID = settings.selectedAudioDeviceUID
        return !selectedUID.isEmpty && audioDevices.contains { $0.uid == selectedUID }
    }

    private func releaseVirtualAudioOutputIfUnused(
        reason: String,
        allowingIdleBridgeRelease: Bool = false
    ) {
        guard !shouldKeepVirtualAudioActive(allowingIdleBridgeRelease: allowingIdleBridgeRelease) else {
            scheduleIdleVirtualAudioRelease()
            AppLogger.shared.write(
                "AUDIO RELEASE skipped reason=\(reason) still_required=true " +
                    "system_suspended=\(systemAudioSuspensionState.isSuspended) " +
                    "bluetooth_voice=\(bluetoothVoiceActive) " +
                    "microphone_voice=\(microphoneVoice.isActive)"
            )
            return
        }
        guard pendingVirtualAudioRelease == nil else { return }
        switchDefaultInputToFallbackIfNeeded(reason: reason)
        let pendingVoiceBufferCount = audioOutput.pendingVoiceBufferCountForDiagnostics
        guard VirtualAudioConnectionLifecyclePolicy.shouldScheduleRelease(
            hasPendingRelease: pendingVirtualAudioRelease != nil,
            hasAllocatedOutputResources: audioOutput.hasAllocatedOutputResources,
            pendingVoiceBufferCount: pendingVoiceBufferCount
        ) else {
            isAudioOutputReady = false
            return
        }
        virtualAudioReleaseGeneration &+= 1
        let generation = virtualAudioReleaseGeneration
        pendingVirtualAudioRelease = (generation, reason)
        AppLogger.shared.write(
            "AUDIO RELEASE requested reason=\(reason) generation=\(generation) " +
                "system_suspended=\(systemAudioSuspensionState.isSuspended) " +
                "pending_buffers=\(pendingVoiceBufferCount) " +
                "state={\(audioOutput.diagnosticState())}"
        )
        audioOutput.endSessionAfterDraining(
            source: "audio_release",
            operationID: generation
        ) { [weak self] outcome in
            guard let self else { return }
            guard self.virtualAudioReleaseGeneration == generation else {
                return
            }
            self.pendingVirtualAudioRelease = nil
            guard !self.shouldKeepVirtualAudioActive(
                allowingIdleBridgeRelease: allowingIdleBridgeRelease
            ) else {
                self.scheduleIdleVirtualAudioRelease()
                AppLogger.shared.write(
                    "AUDIO RELEASE cancelled reason=\(reason) generation=\(generation) " +
                        "cause=required_again system_suspended=\(self.systemAudioSuspensionState.isSuspended) " +
                        "bluetooth_voice=\(self.bluetoothVoiceActive) " +
                        "microphone_voice=\(self.microphoneVoice.isActive)"
                )
                return
            }
            self.audioOutput.stop()
            self.cancelIdleVirtualAudioRelease()
            self.isAudioOutputReady = false
            AppLogger.shared.write(
                "AUDIO RELEASE completed reason=\(reason) completion=\(outcome.rawValue) generation=\(generation) " +
                    "system_suspended=\(self.systemAudioSuspensionState.isSuspended) " +
                    "ready_bridges=\(self.readyBluetoothBridgeCount) " +
                    "state={\(self.audioOutput.diagnosticState())}"
            )
        }
    }

    private func cancelVirtualAudioReleaseIfPending(
        trigger: String,
        cause: String = "required_again"
    ) {
        guard let pendingVirtualAudioRelease else { return }
        virtualAudioReleaseGeneration &+= 1
        self.pendingVirtualAudioRelease = nil
        audioOutput.cancelPendingDrain()
        AppLogger.shared.write(
            "AUDIO RELEASE cancelled reason=\(pendingVirtualAudioRelease.reason) " +
                "generation=\(pendingVirtualAudioRelease.generation) " +
                "current_generation=\(virtualAudioReleaseGeneration) cause=\(cause) " +
                "trigger=\(trigger) system_suspended=\(systemAudioSuspensionState.isSuspended) " +
                "ready_bridges=\(readyBluetoothBridgeCount) " +
                "bluetooth_voice=\(bluetoothVoiceActive) " +
                "microphone_voice=\(microphoneVoice.isActive)"
        )
    }

    private func switchDefaultInputToFallbackIfNeeded(reason: String) {
        guard !macMicrophoneState.isActive, !backupMicrophoneCanAnswer else { return }
        guard managedDefaultInputTransition == nil else { return }
        let selectedUID = settings.selectedAudioDeviceUID
        guard !selectedUID.isEmpty,
              CoreAudioDeviceCatalog.defaultInputDevice()?.uid == selectedUID
        else { return }
        guard let fallback = preferredFallbackInput(excludingUID: selectedUID) else {
            AppLogger.shared.write("AUDIO DEFAULT_INPUT fallback_failed reason=\(reason) no_candidate")
            return
        }
        let result = CoreAudioDeviceCatalog.setDefaultInputDevice(fallback)
        guard result == noErr else {
            AppLogger.shared.write(
                "AUDIO DEFAULT_INPUT fallback_failed reason=\(reason) " +
                    "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(fallback))} " +
                    AppLogger.errorFields(domain: "os_status", code: Int(result))
            )
            return
        }
        managedDefaultInputTransition = ManagedDefaultInputTransition(
            virtualUID: selectedUID,
            fallbackUID: fallback.uid
        )
        AppLogger.shared.write(
            "AUDIO DEFAULT_INPUT fallback_applied reason=\(reason) " +
                "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(fallback))}"
        )
    }

    private func preferredFallbackInput(excludingUID: String) -> AudioDeviceInfo? {
        CoreAudioDeviceCatalog.preferredFallbackInput(
            excludingUID: excludingUID,
            preferredUID: settings.lastUserSelectedInputDeviceUID
        )
    }

    private func rememberCurrentUserInputDeviceIfNeeded(reason: String) {
        let current = CoreAudioDeviceCatalog.defaultInputDevice()
        let decision = DefaultInputFallbackPolicy.observationDecision(
            currentUID: current?.uid,
            selectedVirtualUID: settings.selectedAudioDeviceUID,
            managedFallbackUID: managedDefaultInputTransition?.fallbackUID,
            lastRememberedUID: settings.lastUserSelectedInputDeviceUID
        )
        switch decision {
        case .ignore:
            return
        case .clearManagedTransition:
            managedDefaultInputTransition = nil
            return
        case let .remember(uid, clearManagedTransition):
            if clearManagedTransition {
                managedDefaultInputTransition = nil
            }
            settings.lastUserSelectedInputDeviceUID = uid
        }
        AppLogger.shared.write(
            "AUDIO DEFAULT_INPUT remembered reason=\(reason) target={\(CoreAudioDeviceCatalog.deviceDiagnostic(current))}"
        )
    }

    private func restoreManagedDefaultInputIfAppropriate(reason: String) {
        guard !macMicrophoneState.isActive else { return }
        guard let transition = managedDefaultInputTransition else { return }
        let currentDefault = CoreAudioDeviceCatalog.defaultInputDevice()
        guard DefaultInputFallbackPolicy.shouldRestoreVirtualInput(
            managedVirtualUID: transition.virtualUID,
            selectedVirtualUID: settings.selectedAudioDeviceUID,
            managedFallbackUID: transition.fallbackUID,
            currentDefaultUID: currentDefault?.uid
        ) else {
            managedDefaultInputTransition = nil
            AppLogger.shared.write(
                "AUDIO DEFAULT_INPUT restore_skipped reason=\(reason) current={\(CoreAudioDeviceCatalog.deviceDiagnostic(currentDefault))}"
            )
            return
        }
        guard let virtualInput = CoreAudioDeviceCatalog.inputDevices().first(where: {
            $0.uid == transition.virtualUID
        }) else {
            AppLogger.shared.write("AUDIO DEFAULT_INPUT restore_failed reason=\(reason) virtual_unavailable")
            return
        }
        let result = CoreAudioDeviceCatalog.setDefaultInputDevice(virtualInput)
        if result == noErr {
            managedDefaultInputTransition = nil
            AppLogger.shared.write(
                "AUDIO DEFAULT_INPUT restore_applied reason=\(reason) " +
                    "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(virtualInput))}"
            )
        } else {
            AppLogger.shared.write(
                "AUDIO DEFAULT_INPUT restore_failed reason=\(reason) " +
                    "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(virtualInput))} " +
                    AppLogger.errorFields(domain: "os_status", code: Int(result))
            )
        }
    }

    private func receiveMicrophoneAudio(_ original: [Int16]) {
        guard microphoneVoice.isActive else { return }
        let samples = microphoneLeveler.process(original)
        recordingAssetCoordinator.append(samples: samples)
        publishCurrentVoiceSampleReceiptIfNeeded(sampleCount: samples.count)
        microphoneVoiceAudioBatchCount += 1
        microphoneVoiceAudioSignalMetrics.append(original)
        let accepted = enqueueMicrophoneVoiceAudio(samples, original: original)
        if microphoneVoiceAudioBatchCount == 1 || microphoneVoiceAudioBatchCount.isMultiple(of: 20) {
            AppLogger.shared.write(
                "MICROPHONE VOICE audio operation_id=\(activeMicrophoneVoiceOperationID ?? "none") " +
                    "batches=\(microphoneVoiceAudioBatchCount) " +
                    "samples=\(microphoneVoiceAudioSignalMetrics.sampleCount) " +
                    "nonzero=\(microphoneVoiceAudioSignalMetrics.nonZeroSampleCount) " +
                    "peak=\(microphoneVoiceAudioSignalMetrics.peak) rms=\(microphoneVoiceAudioSignalMetrics.rms) " +
                    "accepted=\(accepted) " +
                    "enqueued_samples=\(microphoneVoiceAudioEnqueuedSampleCount) " +
                    "enqueue_failures=\(microphoneVoiceAudioEnqueueFailureCount) " +
                    "pending_buffers=\(audioOutput.pendingVoiceBufferCountForDiagnostics)"
            )
        }
    }

    private func enqueueMicrophoneVoiceAudio(_ samples: [Int16], original: [Int16]) -> Bool {
        let deliveryGeneration = voiceAudioDeliveryDiagnostic.generation
        if builtInVoiceSessionActive {
            onMain { self.builtInVoiceTyping.append(samples, original: original) }
            recordVoiceAudioReceipt(samples: samples, route: .builtIn)
            microphoneVoiceAudioEnqueuedSampleCount += samples.count
            return true
        }
        let accepted = audioOutput.enqueue(
            samples: samples,
            deliveryGeneration: deliveryGeneration
        )
        recordVoiceAudioReceipt(
            samples: samples,
            route: .virtualAudioDirect
        )
        recordVoiceAudioEnqueueOutcome(accepted: accepted, deliveryGeneration: deliveryGeneration)
        if !loggedMicrophoneVoiceFirstBatch {
            loggedMicrophoneVoiceFirstBatch = true
            audioOutput.logRouteIODiagnostic(context: "reason=microphone_voice_audio_first_batch")
        }
        if accepted {
            microphoneVoiceAudioEnqueuedSampleCount += samples.count
        } else {
            microphoneVoiceAudioEnqueueFailureCount += 1
            macMicrophoneSession.stop(failure: .capture)
        }
        return accepted
    }

    private func logMicrophoneVoiceAudioSummary() {
        AppLogger.shared.write(
            "MICROPHONE VOICE audio_summary " +
                "operation_id=\(activeMicrophoneVoiceOperationID ?? "none") " +
                "batches=\(microphoneVoiceAudioBatchCount) " +
                "samples=\(microphoneVoiceAudioSignalMetrics.sampleCount) " +
                "enqueued_samples=\(microphoneVoiceAudioEnqueuedSampleCount) " +
                "nonzero=\(microphoneVoiceAudioSignalMetrics.nonZeroSampleCount) " +
                "peak=\(microphoneVoiceAudioSignalMetrics.peak) rms=\(microphoneVoiceAudioSignalMetrics.rms) " +
                "enqueue_failures=\(microphoneVoiceAudioEnqueueFailureCount) " +
                "pending_buffers=\(audioOutput.pendingVoiceBufferCountForDiagnostics)"
        )
    }

    private func resetCurrentVoiceSampleReceipt() {
        guard hasReceivedCurrentVoiceSamples else { return }
        hasReceivedCurrentVoiceSamples = false
    }

    private func publishCurrentVoiceSampleReceiptIfNeeded(sampleCount: Int) {
        guard VoiceSamplePresentationPolicy.shouldPublishReceipt(
            hasReceivedSamples: hasReceivedCurrentVoiceSamples,
            sampleCount: sampleCount
        ) else { return }
        hasReceivedCurrentVoiceSamples = true
    }

    func voiceAudioDeliveryDiagnosticSnapshot() -> VoiceAudioDeliveryDiagnostic {
        var diagnostic = voiceAudioDeliveryDiagnostic
        diagnostic.outputAtObservation = audioOutput.diagnosticSnapshot(
            deliveryGeneration: diagnostic.generation
        )
        return diagnostic
    }

    private func recordVoiceAudioReceipt(
        samples: [Int16],
        route: VoiceAudioDeliveryRoute
    ) {
        guard !samples.isEmpty, voiceAudioDeliveryDiagnostic.generation > 0 else { return }
        // Keep the realtime path to counters only. Local usage bookkeeping and the
        // output snapshot are batched at session end so they do not run every 15 ms
        // on the main thread while CoreBluetooth is delivering audio notifications.
        voiceAudioDeliveryDiagnostic.route = route
        voiceAudioDeliveryDiagnostic.receivedBatches += 1
        voiceAudioDeliveryDiagnostic.receivedSamples += samples.count
    }

    private func recordVoiceAudioEnqueueOutcome(
        accepted: Bool,
        deliveryGeneration: Int
    ) {
        guard !accepted,
              deliveryGeneration > 0,
              voiceAudioDeliveryDiagnostic.generation == deliveryGeneration
        else { return }
        voiceAudioDeliveryDiagnostic.enqueueFailures += 1
        voiceAudioDeliveryDiagnostic.outputAtObservation = audioOutput.diagnosticSnapshot(
            deliveryGeneration: deliveryGeneration
        )
    }

    private func enqueueVoiceFnTapAudio(_ samples: [Int16]) {
        let deliveryGeneration = voiceAudioDeliveryDiagnostic.generation
        let accepted = audioOutput.enqueue(
            samples: samples,
            deliveryGeneration: deliveryGeneration
        )
        recordVoiceAudioEnqueueOutcome(
            accepted: accepted,
            deliveryGeneration: deliveryGeneration
        )
        if !accepted {
            bluetoothVoiceEnqueueFailureCount += 1
        }
    }

    private func archiveCapturedTranscript(_ capture: CapturedTranscript) {
        let transcript = capture.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = transcriptDiagnosticOperations.firstIndex(where: { $0.sessionID == capture.sessionID }) {
            let diagnostic = transcriptDiagnosticOperations.remove(at: index)
            AppLogger.shared.write(
                "TRANSCRIPT OBSERVATION operation_id=\(diagnostic.operationID) phase=observed " +
                    "text_present=\(!transcript.isEmpty) observation_source=existing_capture " +
                    "external_capture=unknown trigger_down_to_first_transcript_observation_ms=unknown"
            )
        }
        recordingAssetCoordinator.updateApplication(
            sessionID: capture.sessionID,
            applicationName: capture.applicationName,
            bundleIdentifier: capture.bundleIdentifier
        )
        guard settings.transcriptAccessPolicy.isAllowed(
            bundleIdentifier: capture.bundleIdentifier
        ), !transcript.isEmpty else { return }
        let record = TranscriptRecord(
            sessionID: capture.sessionID,
            startedAt: capture.startedAt,
            endedAt: capture.endedAt,
            applicationName: capture.applicationName,
            bundleIdentifier: capture.bundleIdentifier,
            source: capture.source,
            originalTranscript: transcript
        )
        updateTranscriptArchive {
            try self.transcriptArchiveStore.append(record)
        }
    }

    private func updateTranscriptArchive(_ operation: @escaping () throws -> Void) {
        transcriptArchiveOperationQueue.async { [weak self] in
            guard let self else { return }
            do {
                try operation()
                let records = try transcriptArchiveStore.loadAll()
                DispatchQueue.main.async { [weak self] in
                    self?.transcriptRecords = records
                }
            } catch {
                AppLogger.shared.write("TRANSCRIPT ARCHIVE update_failed")
            }
        }
    }

    private func startVoiceSessionWarningTracking(for model: XiaomiRemoteModel) {
        cancelVoiceSessionWarningTracking()
        guard model == .rc001 || model == .rc003 else { return }

        voiceSessionWarningGeneration &+= 1
        let generation = voiceSessionWarningGeneration
        let startedAt = Date()
        let thresholds: [(TimeInterval, VoiceSessionWarningLevel)] = [
            (53, .warning),
            (57, .critical),
        ]
        for (delay, _) in thresholds {
            let task = DispatchWorkItem { [weak self] in
                guard let self,
                      self.voiceSessionWarningGeneration == generation,
                      let voiceSessionWarningStartedAt = self.voiceSessionWarningStartedAt
                else { return }
                let level = VoiceSessionWarningLevel.resolve(
                    elapsed: Date().timeIntervalSince(voiceSessionWarningStartedAt),
                    model: model
                )
                guard level != .none, level != self.voiceSessionWarningLevel else { return }
                self.voiceSessionWarningLevel = level
                if level == .warning {
                    NSSound.beep()
                    AppLogger.shared.write(
                        "UI VOICE_WARNING phase=completed result=system_alert_sound " +
                            "model=\(model.rawValue) level=\(level.rawValue)"
                    )
                }
                AppLogger.shared.write(
                    "UI VOICE_WARNING phase=completed result=applied " +
                        "model=\(model.rawValue) level=\(level.rawValue)"
                )
            }
            voiceSessionWarningTasks.append(task)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
        }
        voiceSessionWarningStartedAt = startedAt
    }

    private func cancelVoiceSessionWarningTracking() {
        voiceSessionWarningGeneration &+= 1
        voiceSessionWarningTasks.forEach { $0.cancel() }
        voiceSessionWarningTasks.removeAll()
        voiceSessionWarningStartedAt = nil
        if voiceSessionWarningLevel != .none {
            AppLogger.shared.write(
                "UI VOICE_WARNING phase=completed result=reset cause=session_end"
            )
        }
        voiceSessionWarningLevel = .none
    }

    private func beginVoiceSessionIfNeeded(audioDiagnosticOperationID: UInt64? = nil) {
        guard !isStreaming else { return }
        // 系统禁用 event tap 后的恢复只在新的语音会话开始时重试一次，
        // 避免在输入投递路径上原地重启用引发超时循环。
        hidEventSuppressor.reenableAfterSystemDisable()
        mousePointerMotion.stopAll(reason: "voice_started")
        let startedAt = Date()
        let source = currentVoiceUsageSource
        let sessionID = UUID()
        voiceAudioDeliveryGeneration &+= 1
        let audioSnapshot = audioOutput.diagnosticSnapshot(
            deliveryGeneration: voiceAudioDeliveryGeneration
        )
        voiceAudioDeliveryDiagnostic = VoiceAudioDeliveryDiagnostic(
            generation: voiceAudioDeliveryGeneration,
            source: source.rawValue,
            outputAtStart: audioSnapshot,
            outputAtObservation: audioSnapshot,
            countersAtStart: audioSnapshot.counters
        )
        activeVoiceSource = source
        settings.recordButtonPress(control: .voice, at: startedAt)
        voiceSessionStartedAt = startedAt
        settings.beginLocalVoiceUsage(at: startedAt)
        voiceSessionID = sessionID
        if let audioDiagnosticOperationID {
            transcriptDiagnosticOperations.append((sessionID, audioDiagnosticOperationID))
            if transcriptDiagnosticOperations.count > 32 { transcriptDiagnosticOperations.removeFirst() }
        }
        voiceSessionUsageSource = source
        let frontmostApplication = FrontmostApplicationMetadata.current()
        voiceSessionApplicationName = frontmostApplication?.applicationName
        let accessPolicy = settings.transcriptAccessPolicy
        let targetBundleIdentifier = frontmostApplication?.bundleIdentifier ?? ""
        let canCapture = accessPolicy.isAllowed(bundleIdentifier: targetBundleIdentifier)
        let canRecord = accessPolicy.canRecord(bundleIdentifier: targetBundleIdentifier)
        voiceSessionTargetBundleIdentifier = (canCapture || canRecord)
            ? targetBundleIdentifier
            : nil
        if canRecord {
            recordingAssetCoordinator.start(
                sessionID: sessionID,
                startedAt: startedAt,
                source: source,
                applicationMetadata: frontmostApplication,
                diagnosticOperationID: audioDiagnosticOperationID
            )
            if let frontmostApplication {
                AppLogger.shared.write(
                    "RECORDING ASSET application_fallback " +
                        "name_present=\(!frontmostApplication.applicationName.isEmpty) " +
                        "bundle=\(frontmostApplication.bundleIdentifier)"
                )
            } else {
                AppLogger.shared.write("RECORDING ASSET application_fallback unavailable")
            }
        } else {
            AppLogger.shared.write("RECORDING ASSET skipped reason=not_allowed")
        }
        if settings.levelsMicrophones {
            microphoneLeveler.start(
                activeBluetoothVoiceDeviceIdentifier?.uuidString ?? macMicrophoneSelectedDevice?.uid ?? "")
        }
        if usesBuiltInVoiceTyping {
            // The text is known here, so nothing has to be read back from the text field.
            builtInVoiceSessionActive = true
            onMain {
                self.builtInVoiceTyping.begin(.init(
                    sessionID: sessionID, startedAt: startedAt, source: source, application: frontmostApplication
                ), gain: self.microphoneLeveler.firstGain)
            }
        } else if canCapture {
            transcriptCaptureCoordinator.startSession(
                sessionID: sessionID,
                startedAt: startedAt,
                source: source
            )
        } else {
            AppLogger.shared.write("TRANSCRIPT CAPTURE skipped reason=not_allowed")
        }
        isStreaming = true
    }

    private func endVoiceSessionIfNeeded(flushAudio: Bool = true) {
        guard !bluetoothVoiceActive, !microphoneVoice.isActive, isStreaming
        else { return }
        let endedAt = Date()
        if let voiceSessionStartedAt {
            // The receive path only counts samples; hand them to the settings store
            // once here so the bookkeeping stays off the realtime path.
            let receivedSamples = voiceAudioDeliveryDiagnostic.receivedSamples
            if receivedSamples > 0 {
                settings.recordLocalVoiceSamples(receivedSamples, endingAt: endedAt)
            }
            settings.recordVoiceDuration(
                endedAt.timeIntervalSince(voiceSessionStartedAt),
                startedAt: voiceSessionStartedAt,
                source: voiceSessionUsageSource ?? .unknown,
                applicationName: voiceSessionApplicationName,
                at: endedAt
            )
            self.voiceSessionStartedAt = nil
        }
        voiceSessionUsageSource = nil
        voiceSessionApplicationName = nil
        voiceSessionTargetBundleIdentifier = nil
        let sessionID = voiceSessionID
        voiceSessionID = nil
        voiceAudioDeliveryDiagnostic.sessionEnded = true
        voiceAudioDeliveryDiagnostic.outputAtObservation = audioOutput.diagnosticSnapshot(
            deliveryGeneration: voiceAudioDeliveryDiagnostic.generation
        )
        isStreaming = false
        activeVoiceSource = nil
        if let levels = microphoneLeveler.stop() { AppLogger.shared.write("MICROPHONE LEVEL \(levels)") }
        if builtInVoiceSessionActive {
            builtInVoiceSessionActive = false
            onMain { self.builtInVoiceTyping.finish() }
        }
        if flushAudio {
            audioOutput.endSession()
        }
        transcriptCaptureCoordinator.finishSession(endedAt: endedAt)
        if sessionID != nil {
            recordingAssetCoordinator.finish(endedAt: endedAt)
        }
        preferredInputSourceMonitor.endVoiceSession()
        if audioOutput.pendingVoiceBufferCountForDiagnostics == 0,
           !softwareVoiceKeyCommitWindowPending {
            preferredInputSourceMonitor.finishAfterAudioDrain(reason: "voice_session_end")
            objectWillChange.send()
        }
    }

    private var currentVoiceUsageSource: UsageEventSource {
        if bluetoothVoiceActive {
            return .bluetoothRemote
        }
        return .unknown
    }

    @discardableResult
    private func applyVoiceFunctionMapping(neutralizeVoiceKey: Bool) -> Bool {
        let applied = voiceFunctionMapper.apply(
            suppressPowerKey: false,
            neutralizeVoiceKey: neutralizeVoiceKey,
            preservePowerKeyMapping: true
        )
        if !isStreaming {
            voiceShortcutStatus = LocalizedMessage(
                applied
                    ? voiceButtonReadyKey
                    : "voice_button.status.waiting"
            )
        }
        guard settings.customMappingEnabled else { return true }
        let voiceActive = VoiceMappingHealthPolicy.voiceKeyIsActive(
            isStreaming: isStreaming,
            bluetoothVoiceActive: bluetoothVoiceActive,
            isVoiceKeyHeld: voiceKeyLatch.isHeld,
            isVoiceUsageActive: isVoiceUsageActive
        )
        return remoteNativeKeyMapper.prepare(rewriteMatchingMappings: !voiceActive)
    }

    @discardableResult
    private func updateVoiceKeyState(
        streaming: Bool,
        forceSoftware: Bool,
        audioDiagnostic: ATVVAudioDiagnostics? = nil,
        failureSink: ((VoiceKeyPressFailure) -> Void)? = nil
    ) -> Bool {
        if streaming {
            beginVoiceInputSessionGeneration()
        } else {
            voiceKeyReleaseGeneration &+= 1
        }
        // ClickMic's own voice typing needs no key. One that is still held has to go up as usual.
        if usesBuiltInVoiceTyping, !voiceKeyLatch.isHeld { return true }
        let releaseGeneration = voiceKeyReleaseGeneration
        let keyDiagnostic = audioDiagnostic ?? (streaming ? nil : heldSoftwareVoiceKeyDiagnostic)
        let edge = streaming ? "down" : "up"
        let mode = streaming
            ? settings.voiceKeyMode
            : (heldVoiceKeyMode ?? pendingVoiceKeyMode ?? settings.voiceKeyMode)
        let autoSwitchEnabled = settings.automaticInputSourceSwitchEnabled
        let softwareFnTap = mode == .function &&
            settings.voiceFnTapModeEnabled &&
            settings.voiceInputTool.requiresFunctionTap
        let softwareFnHold = mode == .function &&
            settings.voiceInputTool == .other &&
            autoSwitchEnabled &&
            !settings.voiceFnTapModeEnabled &&
            voiceFunctionMapper.isVoiceKeyNeutralized
        if streaming, autoSwitchEnabled {
            // Switch before any software-emitted voice key. Generic Fn hold uses
            // neutralized HID mapping + software Fn after source activation;
            // other hardware-mapped paths remain best-effort and log the boundary.
            let canBlockTrigger = forceSoftware || !mode.usesHardwareMapping || softwareFnTap || softwareFnHold
            let prepared = preferredInputSourceMonitor.beginVoiceSession()
            guard releaseGeneration == voiceKeyReleaseGeneration else {
                AppLogger.shared.write(
                    "VOICE INPUT source_ready_settle result=aborted reason=voice_key_released"
                )
                preferredInputSourceMonitor.endVoiceSession()
                preferredInputSourceMonitor.finishAfterAudioDrain(reason: "source_ready_aborted")
                objectWillChange.send()
                return false
            }
            automaticInputSourceSwitchFailed = !prepared
            if !prepared {
                keyDiagnostic?.softwareKey(
                    edge: edge,
                    mode: mode.rawValue,
                    result: "source_prepare_failed"
                )
                let failureReason = preferredInputSourceMonitor.lastPreparationFailureReason
                    ?? "unknown"
                AppLogger.shared.write(
                    "VOICE INPUT source_prepare_failed mode=\(mode.rawValue) " +
                        "blocked=\(canBlockTrigger) reason=\(failureReason)"
                )
                if canBlockTrigger {
                    failureSink?(.sourcePrepare)
                    return false
                }
            } else {
                if softwareFnHold,
                   preferredInputSourceMonitor.lastExplicitSessionSwitchedInputSource {
                    waitForSoftwareFnSourceReady()
                    guard releaseGeneration == voiceKeyReleaseGeneration else {
                        AppLogger.shared.write(
                            "VOICE INPUT source_ready_settle result=aborted " +
                                "reason=voice_key_released"
                        )
                        preferredInputSourceMonitor.endVoiceSession()
                        preferredInputSourceMonitor.finishAfterAudioDrain(reason: "source_ready_aborted")
                        return false
                    }
                }
                let triggerPath = softwareFnHold
                    ? "software_fn_hold"
                    : softwareFnTap
                        ? "software_fn_tap"
                        : (mode.usesHardwareMapping ? "hardware_mapping" : "software_modifier")
                AppLogger.shared.write(
                    "VOICE INPUT source_ready mode=\(mode.rawValue) trigger=\(triggerPath) " +
                        "source_switched=\(preferredInputSourceMonitor.lastExplicitSessionSwitchedInputSource) " +
                        "fn_neutralized=\(voiceFunctionMapper.isVoiceKeyNeutralized)"
                )
            }
        }
        guard forceSoftware || softwareFnHold || !mode.usesHardwareMapping else {
            keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: "hardware_path_unobserved")
            return true
        }
        if VoiceKeyPendingDownPolicy.shouldRejectStart(
            streaming: streaming,
            pendingDown: pendingVoiceKeyMode != nil
        ) {
            keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: "pending_down_rejected")
            AppLogger.shared.write(
                "VOICE KEY start_rejected reason=pending_down"
            )
            preferredInputSourceMonitor.endVoiceSession()
            preferredInputSourceMonitor.finishAfterAudioDrain(reason: "pending_down_rejected")
            failureSink?(.pendingDown)
            return false
        }
        guard let transition = voiceKeyLatch.transition(streaming: streaming) else {
            keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: "shared_latch_no_event")
            return true
        }
        let shouldHold = transition == .press
        if shouldHold, mode != .function, !autoSwitchEnabled {
            pendingVoiceKeyMode = mode
            pendingCommandVoiceAudioDiagnostic = keyDiagnostic
            pendingCommandVoiceAudio.begin()
        }
        if !shouldHold, mode != .function,
           heldVoiceKeyMode == nil, pendingVoiceKeyMode != nil {
            keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: "pending_down_cancelled")
            pendingVoiceKeyMode = nil
            cancelPendingCommandVoiceAudio(reason: "pending_down_cancelled")
            preferredInputSourceMonitor.endVoiceSession()
            preferredInputSourceMonitor.finishAfterAudioDrain(reason: "pending_down_cancelled")
            objectWillChange.send()
            AppLogger.shared.write(
                "VOICE KEY mode=\(mode.rawValue) pending_down_cancelled"
            )
            return true
        }
        guard KeyboardInjector.setVoiceKeyPressed(mode, isPressed: shouldHold) else {
            keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: "event_submit_failed")
            if shouldHold {
                pendingVoiceKeyMode = nil
                cancelPendingCommandVoiceAudio(reason: "event_submit_failed")
                preferredInputSourceMonitor.endVoiceSession()
                preferredInputSourceMonitor.finishAfterAudioDrain(reason: "event_submit_failed")
            }
            voiceKeyLatch.rollback(transition)
            AppLogger.shared.write(
                "VOICE KEY \(mode.rawValue) \(shouldHold ? "DOWN" : "UP") failed"
            )
            // `CGEvent` 构造几乎不会失败；这里返回 false 基本等价于辅助功能没生效。
            failureSink?(KeyboardInjector.isAccessibilityTrusted ? .injectFailed : .injectDenied)
            return false
        }
        keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: "event_submitted")
        if !streaming, !shouldHold {
            recordSoftwareVoiceKeyReleaseIfNeeded(mode: mode)
        }
        if softwareFnHold {
            AppLogger.shared.write(
                "VOICE INPUT fn_hold phase=\(shouldHold ? "triggered" : "released") " +
                    "result=event_submitted source=software mode=fn"
            )
        }
        heldSoftwareVoiceKeyDiagnostic = shouldHold ? keyDiagnostic : nil
        if !shouldHold, settings.automaticInputSourceSwitchEnabled || mode != .function {
            preferredInputSourceMonitor.endVoiceSession()
        }
        if shouldHold {
            pendingVoiceKeyMode = nil
            heldVoiceKeyMode = mode
        } else {
            heldVoiceKeyMode = nil
        }
        voiceShortcutStatus = LocalizedMessage(
            shouldHold
                ? "voice_button.status.\(mode.rawValue)_pressed"
                : "voice_button.status.\(mode.rawValue)_released"
        )
        let eventType = KeyboardInjector.keyStateEventTypeName(
            for: mode.keyCode,
            isDown: shouldHold
        )
        AppLogger.shared.write(
            "VOICE KEY mode=\(mode.rawValue) edge=\(shouldHold ? "down" : "up") " +
                "result=event_submitted event_type=\(eventType) " +
                "event_flags=\(ShortcutEventSequence.diagnosticFlags(shouldHold ? mode.eventFlags : [])) " +
                "target_response=unknown"
        )
        return true
    }

    private func forceHardwareVoiceKeyRelease(
        mode: VoiceKeyMode,
        audioDiagnostic: ATVVAudioDiagnostics?
    ) {
        guard mode.usesHardwareMapping else { return }
        let submitted = KeyboardInjector.setVoiceKeyPressed(mode, isPressed: false)
        if submitted {
            audioDiagnostic?.softwareKey(edge: "up", mode: mode.rawValue, result: "event_submitted")
            AppLogger.shared.write(
                "VOICE KEY mode=\(mode.rawValue) edge=up result=event_submitted " +
                    "reason=remote_timeout_commit target_response=unknown"
            )
        } else {
            audioDiagnostic?.softwareKey(edge: "up", mode: mode.rawValue, result: "event_submit_failed")
            AppLogger.shared.write(
                "VOICE KEY mode=\(mode.rawValue) edge=up failed reason=remote_timeout_commit"
            )
        }
    }

    @discardableResult
    private func releaseVoiceKeyIfNeeded(
        forceSoftware: Bool,
        audioDiagnostic: ATVVAudioDiagnostics? = nil
    ) -> Bool {
        guard !updateVoiceKeyState(
            streaming: false,
            forceSoftware: forceSoftware,
            audioDiagnostic: audioDiagnostic
        ) else { return true }
        return releaseVoiceKeyIfNeeded(audioDiagnostic: audioDiagnostic)
    }

    @discardableResult
    private func releaseVoiceKeyIfNeeded(audioDiagnostic: ATVVAudioDiagnostics? = nil) -> Bool {
        let keyDiagnostic = audioDiagnostic ?? heldSoftwareVoiceKeyDiagnostic
        guard voiceKeyLatch.isHeld else {
            heldVoiceKeyMode = nil
            pendingVoiceKeyMode = nil
            cancelPendingCommandVoiceAudio(reason: "no_held_key")
            heldSoftwareVoiceKeyDiagnostic = nil
            return true
        }
        guard let heldVoiceKeyMode else {
            guard pendingVoiceKeyMode != nil else { return false }
            voiceKeyLatch.reset()
            pendingVoiceKeyMode = nil
            cancelPendingCommandVoiceAudio(reason: "forced_release")
            objectWillChange.send()
            keyDiagnostic?.softwareKey(edge: "up", mode: "unknown", result: "pending_down_cancelled")
            heldSoftwareVoiceKeyDiagnostic = nil
            AppLogger.shared.write("VOICE KEY pending_down_cancelled reason=forced_release")
            return true
        }

        var forcedAfterPermissionChange = false
        var released = KeyboardInjector.setVoiceKeyPressed(
            heldVoiceKeyMode,
            isPressed: false
        )
        if !released {
            forcedAfterPermissionChange = true
            released = KeyboardInjector.setVoiceKeyPressed(
                heldVoiceKeyMode,
                isPressed: false,
                accessibilityTrusted: { true }
            )
        }
        guard released else {
            keyDiagnostic?.softwareKey(edge: "up", mode: heldVoiceKeyMode.rawValue, result: "event_submit_failed")
            return false
        }
        keyDiagnostic?.softwareKey(edge: "up", mode: heldVoiceKeyMode.rawValue, result: "event_submitted")
        heldSoftwareVoiceKeyDiagnostic = nil
        recordSoftwareVoiceKeyReleaseIfNeeded(mode: heldVoiceKeyMode)

        voiceKeyLatch.reset()
        self.heldVoiceKeyMode = nil
        if settings.automaticInputSourceSwitchEnabled || heldVoiceKeyMode != .function {
            preferredInputSourceMonitor.endVoiceSession()
        }
        voiceShortcutStatus = LocalizedMessage(
            "voice_button.status.\(heldVoiceKeyMode.rawValue)_released"
        )
        let eventType = KeyboardInjector.keyStateEventTypeName(
            for: heldVoiceKeyMode.keyCode,
            isDown: false
        )
        AppLogger.shared.write(
            "VOICE KEY mode=\(heldVoiceKeyMode.rawValue) edge=up " +
                "result=event_submitted event_type=\(eventType) event_flags=0 target_response=unknown" +
                (forcedAfterPermissionChange ? " forced_after_permission_change=true" : "")
        )
        return true
    }

}
