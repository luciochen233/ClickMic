import Foundation

/// ClickMic's own identity: everything that tells macOS or the user which app this is.
enum AppIdentity {
    static let bundleIdentifier = "com.luciochen.clickmic"

    /// Folder under ~/Library/Logs and ~/Library/Application Support.
    static let dataDirectoryName = "ClickMic"

    static let repository = URL(string: "https://github.com/luciochen233/remote-mic-app")!
}
