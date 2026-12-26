import Foundation

enum AppLinks {
    static let githubRepository = AppIdentity.repository
    /// Explains how to install a virtual microphone, which other apps then record from.
    static let virtualMicrophoneGuide = URL(string: "\(AppIdentity.repository.absoluteString)#virtual-microphone")!
    static let typelessWebsite = URL(string: "https://www.typeless.com/")!
    static let vokieWebsite = URL(string: "https://vokie.com/")!
}
