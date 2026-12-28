import Foundation

/// What the Connection page says about the remote: one sentence, a hint and at most one thing to do.
struct ConnectionSummary: Equatable {
    enum Tone { case good, busy, neutral, problem }

    enum Fix {
        case addRemote, openBluetoothSettings
        case connect, cancelConnect, find, cancelSearch
        case recoverVoice, recheckVoiceKey, recheck, allowAccessibility, showPermissions, openVoiceTyping
    }

    let tone: Tone
    let title: LocalizedMessage
    var detail: LocalizedMessage?
    var fix: Fix?

    private init(_ tone: Tone, _ title: String, _ detail: String? = nil, _ fix: Fix? = nil) {
        self.init(tone, LocalizedMessage(title), detail.map { LocalizedMessage($0) }, fix)
    }

    private init(_ tone: Tone, _ title: LocalizedMessage, _ detail: LocalizedMessage?, _ fix: Fix?) {
        self.tone = tone
        self.title = title
        self.detail = detail
        self.fix = fix
    }

    // MARK: - Connected

    static func connected(
        _ display: RemoteDeviceCardStatusDisplay,
        isRecognized: Bool,
        isStreaming: Bool,
        voiceButton: LocalizedMessage,
        voiceKeyWarning: VoiceKeyCompatibilityWarning?,
        hasPermissions: Bool,
        outputHasProblem: Bool,
        canRecoverVoice: Bool,
        needsLanguage: Bool = false
    ) -> Self {
        if isStreaming { return Self(.good, "connection.status.voice_streaming") }
        if let voiceKeyWarning {
            return Self(.problem, "connection.voice_key_compatibility.title", voiceKeyWarning.messageKey, .recheckVoiceKey)
        }
        switch display.status {
        case .buttonsFailed, .deviceFailed:
            let title = display.status == .buttonsFailed
                ? "connection.summary.buttons_failed" : "connection.summary.device_failed"
            return hasPermissions
                ? Self(.problem, title, "connection.summary.recheck", .recheck)
                : Self(.problem, title, "connection.summary.permissions", .showPermissions)
        case .voiceFailed:
            let title = "connection.summary.voice_failed"
            if canRecoverVoice { return Self(.problem, title, "connection.summary.output", .recoverVoice) }
            return outputHasProblem
                ? Self(.problem, title, "connection.summary.output")
                : Self(.problem, title, "connection.summary.recheck", .recheck)
        default:
            break
        }
        if voiceButton.key == "connection.voice_key_mode.command_permission" {
            return Self(.problem, voiceButton, nil, .allowAccessibility)
        }
        // A model that nobody has tested must never read as ready.
        guard isRecognized else {
            return Self(.problem, "connection.summary.unrecognized", "connection.summary.unrecognized.detail")
        }
        guard display == .settled(.connected) else {
            return Self(.busy, "remote.card.status.connected", "connection.summary.checking")
        }
        // The buttons work. Speaking has to wait for a language.
        if needsLanguage {
            return Self(.good, "connection.summary.ready", "connection.summary.language_needed", .openVoiceTyping)
        }
        switch voiceButton.key {
        case "voice_button.status.preparing", "voice_button.status.waiting":
            return Self(.busy, "remote.card.status.connected", voiceButton.key)
        case "voice_button.status.waiting_for_input", "voice_button.status.input_ready",
             "voice_button.status.input_unavailable":
            return Self(.good, "connection.summary.ready", voiceButton.key)
        default:
            return Self(.good, "connection.summary.ready", "connection.status.voice_ready")
        }
    }

    // MARK: - Not connected

    /// - Parameter recovery: how the last attempt to reach the selected remote went. Nil when no remote is known.
    static func disconnected(
        isUsedWithoutRemote: Bool,
        bluetoothBlock: LocalizedMessage?,
        connectionStatus: LocalizedMessage,
        recovery: RemoteDeviceCardStatus?,
        isSearching: Bool
    ) -> Self {
        if isUsedWithoutRemote {
            return Self(.neutral, "connection.summary.no_remote", "connection.no_remote.detail", .addRemote)
        }
        if let bluetoothBlock {
            let detail: String?
            switch bluetoothBlock.key {
            case "bluetooth.status.off": detail = "connection.summary.bluetooth_off"
            case "bluetooth.status.permission_denied": detail = "connection.summary.bluetooth_denied"
            default: detail = nil
            }
            return Self(.problem, bluetoothBlock, detail.map { LocalizedMessage($0) }, .openBluetoothSettings)
        }
        if connectionStatus.key.hasPrefix("connection.error.") {
            return Self(
                .problem, LocalizedMessage("connection.summary.failed"), connectionStatus,
                recovery == nil ? .find : .connect
            )
        }
        guard let recovery else {
            return Self(
                isSearching ? .busy : .neutral, connectionStatus, LocalizedMessage("connection.summary.wake"),
                isSearching ? .cancelSearch : .find
            )
        }
        switch recovery {
        case .connecting:
            return Self(.busy, "connection.status.connecting", "connection.summary.wake", .cancelConnect)
        case .notFound:
            return Self(.problem, "connection.summary.not_found", "connection.summary.wake_and_connect", .connect)
        case .paused, .cancelled:
            return Self(.neutral, "connection.summary.offline", "connection.summary.wake_and_connect", .connect)
        default:
            // These states end by themselves, in a connection or in one of the states above.
            let isLooking = connectionStatus.key.hasPrefix("connection.status.")
            return Self(
                isLooking ? .busy : .neutral,
                isLooking ? "connection.summary.searching" : "connection.summary.offline",
                "connection.summary.wake", .connect
            )
        }
    }
}
