import Foundation

enum BackupMicrophoneStatus: Equatable {
    /// There is no virtual microphone, or this version of macOS doesn't tell which apps are recording.
    case off
    /// No app is recording from the virtual microphone.
    case waiting
    case starting
    case live
    /// The remote is speaking, so apps hear the remote.
    case remote
    case failed(MacMicrophoneFailure)

    var statusKey: String {
        switch self {
        case .off: return "audio.backup_microphone.status.off"
        case .waiting: return "audio.backup_microphone.status.waiting"
        case .starting: return "audio.backup_microphone.status.starting"
        case .live: return "audio.backup_microphone.status.live"
        case .remote: return "audio.backup_microphone.status.remote"
        case let .failed(failure): return "audio.mac_microphone.error.\(failure.rawValue)"
        }
    }
}

/// Decides what an app hears that records from the virtual microphone: the remote while its
/// voice button is held, otherwise the backup microphone. Nothing captures while no app records.
struct BackupMicrophoneRouting: Equatable {
    /// Who claimed the current stretch of another app recording from the virtual microphone.
    enum Owner: Equatable {
        case none
        /// The remote was already speaking when the app started recording. Most likely the button
        /// started the app's own voice typing, which stops by itself right after the button.
        case remote
        case backup
    }

    struct Decision: Equatable {
        /// The backup microphone should be capturing.
        let capture: Bool
        /// Captured audio may be written to the virtual microphone.
        let feed: Bool
    }

    /// A consumer that pauses briefly is the same recording, not a new one.
    static let consumerReleaseDelay: TimeInterval = 0.5
    /// Voice typing that the remote started stops within 0.2 seconds of the button. An app that
    /// records longer than this wants a microphone without the remote.
    static let remoteHandoverDelay: TimeInterval = 1

    private(set) var owner: Owner = .none
    private var consumerInactiveSince: TimeInterval?
    private var remoteSilentSince: TimeInterval?

    mutating func update(
        isOn: Bool,
        consumerActive: Bool,
        remoteBusy: Bool,
        now: TimeInterval
    ) -> Decision {
        guard isOn else {
            self = Self()
            return Decision(capture: false, feed: false)
        }
        if consumerActive {
            consumerInactiveSince = nil
            if owner == .none { owner = remoteBusy ? .remote : .backup }
        } else if owner != .none {
            let since = consumerInactiveSince ?? now
            consumerInactiveSince = since
            if now - since >= Self.consumerReleaseDelay { self = Self() }
        }
        if owner == .remote, consumerActive, !remoteBusy {
            let since = remoteSilentSince ?? now
            remoteSilentSince = since
            if now - since >= Self.remoteHandoverDelay { owner = .backup }
        } else {
            remoteSilentSince = nil
        }
        let capture = owner == .backup
        return Decision(capture: capture, feed: capture && !remoteBusy)
    }
}
