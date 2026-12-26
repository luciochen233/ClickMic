import Foundation

/// One synchronous commit and its disk recovery. A failed receipt is not a failed commit.
enum ButtonMappingWriteRecovery {
    enum Outcome: Equatable {
        case saved
        case failed
        case unknown
    }

    static func perform(write: () -> Bool, reload: () -> Bool, matches: () -> Bool) -> Outcome {
        if write() { return .saved }
        guard reload() else { return .unknown }
        return matches() ? .saved : .failed
    }
}

struct ButtonMappingSaveTarget: Equatable {
    let deviceID: UUID?
    let button: RemoteButton
    let trigger: ButtonTrigger?
}

struct ButtonMappingSaveState {
    enum Retry {
        case action(ConfiguredButtonAction?)
        case hold(RemoteButtonHoldMode)
    }

    var target: ButtonMappingSaveTarget?
    var outcome: ButtonMappingWriteRecovery.Outcome?
    var retry: Retry?
    var receipt = UUID()
    var holdActions: [ConfiguredButtonAction] = []
    var holdMode: RemoteButtonHoldMode?
    /// The action was saved and its dependent hold was cleared successfully.
    var holdClearedByActionChange = false
    /// The action was saved but clearing its dependent hold failed.
    var holdClearFailedByActionChange = false

    mutating func record(_ outcome: ButtonMappingWriteRecovery.Outcome, retry: Retry, target: ButtonMappingSaveTarget) {
        self.target = target
        self.outcome = outcome
        self.retry = outcome == .failed ? retry : nil
        holdClearedByActionChange = false
        holdClearFailedByActionChange = false
        receipt = UUID()
    }

    @discardableResult
    func performRetry(target: ButtonMappingSaveTarget,
                      writeAction: (ConfiguredButtonAction?) -> Void,
                      writeHold: (RemoteButtonHoldMode) -> Void) -> Bool {
        guard self.target == target, outcome == .failed, let retry else { return false }
        switch retry {
        case let .action(value): writeAction(value)
        case let .hold(mode): writeHold(mode)
        }
        return true
    }

    mutating func clearSuccess(_ receipt: UUID) {
        guard self.receipt == receipt, outcome == .saved else { return }
        outcome = nil
        holdClearedByActionChange = false
    }
}
