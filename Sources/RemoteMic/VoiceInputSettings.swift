import AppKit
import Foundation

/// Tools exposed by the dedicated Voice Input page.
///
/// The page offers ClickMic's own voice typing, Vokie, Typeless, and the manual “other” entry.
enum VoiceInputTool: String, Codable, CaseIterable, Identifiable {
    /// ClickMic turns speech into text itself, without another app or a virtual microphone.
    case builtIn = "built_in"
    case vokie
    case typeless
    case other

    static let settingsPageTools: [Self] = [.builtIn, .other, .vokie, .typeless]

    var id: String { rawValue }

    /// The tool that a settings file names. A file can name an input method that has
    /// no entry of its own on the page; that counts as “other”.
    static func named(_ name: String) -> Self? {
        switch name {
        case "qianwen", "doubao", "weixin", "chatterfly": .other
        default: Self(rawValue: name)
        }
    }

    var titleKey: String { "voice_input.tool.\(rawValue).title" }
    /// The name inside a sentence. “Other app” is only the name of the choice.
    var nameKey: String { self == .other ? "voice_input.tool.other.in_text" : titleKey }
    var detailKey: String { "voice_input.tool.\(rawValue).detail" }

    var websiteURL: URL? {
        switch self {
        case .vokie: AppLinks.vokieWebsite
        case .typeless: AppLinks.typelessWebsite
        case .builtIn, .other: nil
        }
    }

    /// Applications are detected through Launch Services. No third-party bundle
    /// contents or private preference files are read.
    var applicationBundleIdentifier: String? {
        switch self {
        case .vokie: "com.vokie.desktop"
        case .typeless: "now.typeless.desktop"
        case .builtIn, .other: nil
        }
    }

    var isApplication: Bool { applicationBundleIdentifier != nil }

    var settingsDestination: VoiceInputToolSettingsDestination {
        switch self {
        case .typeless: return .applicationMenu
        case .vokie: return .applicationOnly
        case .builtIn, .other: return .manual
        }
    }

    func installationState(
        applicationURL: (String) -> URL?
    ) -> VoiceInputToolInstallationState {
        guard let applicationBundleIdentifier else { return .manual }
        return applicationURL(applicationBundleIdentifier) == nil ? .notInstalled : .installed
    }

    static func pageTools() -> [VoiceInputTool] {
        settingsPageTools
    }

    var requiresFunctionTap: Bool {
        self == .typeless
    }

    var onboardingTool: OnboardingVoiceTool {
        switch self {
        case .builtIn: .builtIn
        case .vokie: .vokie
        case .typeless: .typeless
        case .other: .other
        }
    }

    static func initial(for onboarding: OnboardingVoiceTool) -> Self {
        switch onboarding {
        case .builtIn: .builtIn
        case .vokie: .vokie
        case .typeless: .typeless
        case .other, .unselected: .other
        }
    }
}

enum VoiceInputMode: String, Codable, CaseIterable, Identifiable {
    case dictation
    case translate
    case ask
    case custom

    var id: String { rawValue }

    var titleKey: String { "voice_input.mode.\(rawValue).title" }
}

enum VoiceInputToolInstallationState: Equatable {
    case installed
    case notInstalled
    case manual
}

enum VoiceInputToolSettingsDestination: Equatable {
    /// The tool exposes a normal Settings/Preferences menu item. ClickMic can
    /// activate the app and press that public menu item through Accessibility.
    case applicationMenu
    /// The app is installed, but no public Settings entry was observed. ClickMic
    /// can open the app and leave the user to its visible UI.
    case applicationOnly
    /// The user supplied a tool ClickMic cannot discover or open.
    case manual
}

/// What a tool needs for one voice session. The caller still gates this on the
/// current voice key mode and Fn-tap preference.
struct VoiceInputTriggerPlan: Equatable {
    let startShortcut: CustomKeyboardShortcut?
    let stopsWithFunctionKey: Bool
    let requiresFunctionTap: Bool

    static let hold = Self(
        startShortcut: nil,
        stopsWithFunctionKey: false,
        requiresFunctionTap: false
    )
}

extension VoiceInputTool {
    func triggerPlan(
        mode: VoiceInputMode,
        customShortcut: CustomKeyboardShortcut?
    ) -> VoiceInputTriggerPlan {
        switch self {
        case .typeless:
            switch mode {
            case .dictation:
                return .init(startShortcut: nil, stopsWithFunctionKey: true, requiresFunctionTap: true)
            case .translate:
                return .init(
                    startShortcut: .typelessTranslateStart,
                    stopsWithFunctionKey: true,
                    requiresFunctionTap: true
                )
            case .ask:
                return .init(
                    startShortcut: .typelessAskStart,
                    stopsWithFunctionKey: true,
                    requiresFunctionTap: true
                )
            case .custom:
                let shortcut = customShortcut?.isValidVoiceTriggerShortcut == true ? customShortcut : nil
                return .init(
                    startShortcut: shortcut,
                    stopsWithFunctionKey: shortcut?.modifierFlags.contains(.function) ?? true,
                    requiresFunctionTap: true
                )
            }
        case .other:
            // 语音输入工具只使用当前语音键的按住/松开语义。
            // 自定义触发快捷键录入暂不提供。
            return .hold
        case .vokie, .builtIn:
            return .hold
        }
    }
}

extension CustomKeyboardShortcut {
    /// Typeless 翻译：Fn + Left Shift 启动，结束时仍发送普通 Fn。
    static let typelessTranslateStart = CustomKeyboardShortcut(
        keyCode: 56,
        modifierFlags: [.function, .shift],
        keyLabel: "Shift"
    )

    /// Typeless 问任何问题：Fn + Space 启动，结束时仍发送普通 Fn。
    static let typelessAskStart = CustomKeyboardShortcut(
        keyCode: 49,
        modifierFlags: [.function],
        keyLabel: "Space"
    )
}
