import AppKit
import Foundation

/// Outcomes are deliberately about the public action ClickMic performed. They do
/// not claim that a third-party tool accepted a setting or rendered a window.
enum VoiceInputToolActionOutcome: Equatable {
    case applicationOpened
    case manual
    case unavailable
    case failed
}

/// Public, best-effort actions for the dedicated Voice Input page.
///
/// Applications are found through Launch Services and activated through
/// `NSWorkspace`. ClickMic does not inspect app bundles or private preference files.
enum VoiceInputToolActionService {
    static func availability(for tool: VoiceInputTool) -> VoiceInputToolInstallationState {
        let scenario = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_TOOL_AVAILABILITY"
        ]
        if !tool.isApplication, scenario != nil {
            return .manual
        }
        switch scenario {
        case "none":
            return .notInstalled
        case "all":
            return .installed
        case "typeless_missing":
            return tool == .typeless ? .notInstalled : .installed
        case "vokie_missing":
            return tool == .vokie ? .notInstalled : .installed
        default:
            break
        }
        return tool.installationState { bundleIdentifier in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
        }
    }

    /// Public Launch Services check for whether the selected voice tool is already running.
    static func isRunning(_ tool: VoiceInputTool) -> Bool {
        guard let bundleIdentifier = tool.applicationBundleIdentifier else { return false }
        return NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == bundleIdentifier
        }
    }

    /// Called when the user selects a tool. Only public app activation is used;
    /// no private data is read.
    static func activate(
        tool: VoiceInputTool,
        completion: @escaping (VoiceInputToolActionOutcome) -> Void
    ) {
        guard let bundleIdentifier = tool.applicationBundleIdentifier,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
        else {
            log(tool: tool, action: "activate", result: tool.isApplication ? "unavailable" : "manual")
            completion(tool.isApplication ? .unavailable : .manual)
            return
        }

        openApplication(at: url, tool: tool, action: "activate") { opened in
            completion(opened ? .applicationOpened : .failed)
        }
    }

    private static func openApplication(
        at url: URL,
        tool: VoiceInputTool,
        action: String,
        completion: @escaping (Bool) -> Void
    ) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            let opened = error == nil && app != nil
            log(tool: tool, action: action, result: opened ? "opened" : "failed")
            DispatchQueue.main.async {
                completion(opened)
            }
        }
    }

    private static func log(
        tool: VoiceInputTool,
        action: String,
        result: String
    ) {
        AppLogger.shared.write(
            "VOICE INPUT TOOL action=\(action) tool=\(tool.rawValue) result=\(result)"
        )
    }
}
