import Foundation
import Testing
@testable import RemoteMic

// A test names the key of the text it expects, never the wording. So a text can be
// rewritten and a language can be added without touching a test.

let repositoryRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

/// The text files of every language: language code, for example "zh-Hans", then key, then text.
func allTexts(_ table: String = "Localizable") throws -> [String: [String: String]] {
    let folders = try FileManager.default.contentsOfDirectory(
        at: repositoryRoot.appendingPathComponent("Resources"), includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "lproj" }
    var languages: [String: [String: String]] = [:]
    for folder in folders {
        let file = folder.appendingPathComponent("\(table).strings")
        languages[folder.deletingPathExtension().lastPathComponent] = try #require(
            NSDictionary(contentsOf: file) as? [String: String], "\(file.path)"
        )
    }
    return languages
}

func englishTexts(_ table: String = "Localizable") throws -> [String: String] {
    try #require(try allTexts(table)["en"])
}

func localizationStore(
    _ language: AppLanguage,
    bundle: Bundle = RemoteMicResourceBundle.mainOrDevelopment,
    macOS: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
) -> LocalizationStore {
    let settings = AppSettings(defaults: TestUserDefaults(suiteName: "AppTexts.\(UUID().uuidString)")!)
    settings.applicationLanguage = language
    return LocalizationStore(settings: settings, resourceBundle: bundle, operatingSystemVersion: macOS)
}

/// The text the app shows for a key.
func text(_ key: String, _ arguments: String..., in language: AppLanguage = .english) -> String {
    let localization = localizationStore(language)
    if localization.text(key) == key { Issue.record("There is no text for \(key)") }
    return LocalizedMessage(key, arguments: arguments).text(using: localization)
}
