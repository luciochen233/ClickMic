import Foundation

enum VoiceFunctionKeyTransition: Equatable {
    case press
    case release
}

/// 记录语音键当前是否由 ClickMic 按住，重复的开始或结束不会再次发送按键。
struct VoiceFunctionKeyLatch {
    private(set) var isHeld = false

    mutating func transition(streaming: Bool) -> VoiceFunctionKeyTransition? {
        guard isHeld != streaming else { return nil }
        isHeld = streaming
        return streaming ? .press : .release
    }

    /// 按键没有发送成功时恢复原来的状态。
    mutating func rollback(_ transition: VoiceFunctionKeyTransition) {
        isHeld = transition == .release
    }

    mutating func reset() {
        isHeld = false
    }
}
