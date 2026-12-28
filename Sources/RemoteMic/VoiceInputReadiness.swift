import Foundation

/// What the Voice Input page says first: that speaking works, or the one thing to fix.
enum VoiceInputReadiness: Equatable {
    case ready(usesMacMicrophone: Bool)
    /// This build has no recognizer for ClickMic's own voice typing.
    case engineMissing
    case languageNeeded
    case languageOnItsWay
    case toolMissing
    case functionKeyNeeded
    case accessibilityNeeded
    case remoteDisconnected
    case remoteVoiceFailed
    case macMicrophoneOff
    case macMicrophoneFailed
    case voiceOutputMissing
    case inputSourceUnavailable
    case toolClosed

    enum MacMicrophone {
        case off, on, failed
    }

    /// The languages of ClickMic's own voice typing.
    enum Languages {
        case ready, downloading, missing
    }

    struct Facts {
        /// These two only matter for ClickMic's own voice typing.
        var hasEngine = true
        var languages = Languages.ready
        var isToolInstalled = true
        /// Nil for a tool that ClickMic cannot detect.
        var isToolRunning: Bool?
        var needsFunctionKey = false
        var needsAccessibility = false
        var isUsedWithoutRemote = false
        var isRemoteConnected = false
        var hasRemoteVoiceFailed = false
        var macMicrophone = MacMicrophone.off
        var hasVoiceOutput = true
        var isInputSourceUnavailable = false
    }

    /// Looks at the settings on this page first, then at the microphone, then at the tool.
    static func resolve(_ facts: Facts) -> Self {
        if !facts.hasEngine { return .engineMissing }
        if facts.languages == .missing { return .languageNeeded }
        if !facts.isToolInstalled { return .toolMissing }
        if facts.needsFunctionKey { return .functionKeyNeeded }
        if facts.needsAccessibility { return .accessibilityNeeded }
        let usesMacMicrophone = !facts.isRemoteConnected && facts.macMicrophone == .on
        if !facts.isRemoteConnected, !usesMacMicrophone {
            guard facts.isUsedWithoutRemote else { return .remoteDisconnected }
            return facts.macMicrophone == .failed ? .macMicrophoneFailed : .macMicrophoneOff
        }
        if !facts.hasVoiceOutput { return .voiceOutputMissing }
        if facts.isRemoteConnected, facts.hasRemoteVoiceFailed { return .remoteVoiceFailed }
        if facts.isInputSourceUnavailable { return .inputSourceUnavailable }
        if facts.isToolRunning == false { return .toolClosed }
        // Last, so that everything else can be put right while the download runs.
        if facts.languages == .downloading { return .languageOnItsWay }
        return .ready(usesMacMicrophone: usesMacMicrophone)
    }

    /// Working without a remote is a choice, so an idle microphone there is not a problem.
    /// Neither is a language that nobody has asked for yet.
    var isProblem: Bool {
        switch self {
        case .ready, .macMicrophoneOff, .languageNeeded, .languageOnItsWay: return false
        default: return true
        }
    }
}
