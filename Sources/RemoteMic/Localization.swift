import Combine
import Foundation
import SwiftUI

/// Resolves the resource bundle used by the running app and by the SwiftPM
/// screenshot executable. Release apps always win; the repository fallback is
/// only considered when the executable has no localized resources (the normal
/// `swift run` layout).
enum RemoteMicResourceBundle {
    static var mainOrDevelopment: Bundle {
        if hasLocalizedResources(in: .main) {
            return .main
        }

        for candidate in candidates {
            if let bundle = Bundle(path: candidate.path), hasLocalizedResources(in: bundle) {
                return bundle
            }
        }
        return .main
    }

    private static var candidates: [URL] {
        var urls: [URL] = []
        if let explicitPath = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_RESOURCE_ROOT"
        ], !explicitPath.isEmpty {
            urls.append(URL(fileURLWithPath: explicitPath, isDirectory: true))
        }

        let currentDirectory = URL(
            fileURLWithPath: FileManager.default.currentDirectoryPath,
            isDirectory: true
        )
        urls.append(currentDirectory.appendingPathComponent("Resources", isDirectory: true))

#if DEBUG
        // `#filePath` points into Sources/RemoteMic in local SwiftPM builds.
        // Keep this development-only fallback out of Release binaries so a
        // shipped app never embeds the developer's absolute source path.
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        urls.append(sourceRoot.appendingPathComponent("Resources", isDirectory: true))
#endif
        return urls.reduce(into: []) { result, url in
            guard !result.contains(url) else { return }
            result.append(url)
        }
    }

    private static func hasLocalizedResources(in bundle: Bundle) -> Bool {
        bundle.path(forResource: AppLanguage.english.rawValue, ofType: "lproj") != nil
    }
}

/// A language the app can be shown in. There is no list to keep up to date: every
/// `<language>.lproj` folder in Resources is one. Translations/README.md says how to add one.
struct AppLanguage: RawRepresentable, Hashable, Codable, Identifiable {
    static let system = AppLanguage("system")
    static let english = AppLanguage("en")
    static let simplifiedChinese = AppLanguage("zh-Hans")

    /// Every translation, sorted by its own name.
    static let translations: [AppLanguage] = RemoteMicResourceBundle.mainOrDevelopment.localizations
        .filter { $0 != "Base" }
        .map { AppLanguage($0) }
        .sorted {
            $0.nativeDisplayName.compare(
                $1.nativeDisplayName, options: [], range: nil, locale: Locale(identifier: "en")
            ) == .orderedAscending
        }

    /// The choices in the language menus.
    static var allCases: [AppLanguage] { [.system] + translations }

    let rawValue: String
    var id: String { rawValue }

    private init(_ identifier: String) { rawValue = identifier }

    /// A saved language that this version does not have is refused.
    init?(rawValue: String) {
        guard let known = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = known
    }

    /// The language's name in the language itself, so everyone can find their own.
    var nativeDisplayName: String {
        let locale = Locale(identifier: rawValue)
        guard self != .system, let name = locale.localizedString(forIdentifier: rawValue) else {
            return rawValue
        }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }
}

struct LocalizedMessage: Equatable {
    let key: String
    let arguments: [String]

    init(_ key: String, arguments: [String] = []) {
        self.key = key
        self.arguments = arguments
    }

    func text(using localization: LocalizationStore) -> String {
        let template = localization.text(key)
        guard !arguments.isEmpty else { return template }
        return String(
            format: template,
            locale: localization.locale,
            arguments: arguments
        )
    }
}

final class LocalizationStore: ObservableObject {
    @Published private(set) var language: AppLanguage
    @Published private(set) var locale: Locale

    private let settings: AppSettings
    private let resourceBundle: Bundle
    private let accessibilityPermissionEra: AccessibilityPermissionEra
    private var localeObserver: NSObjectProtocol?

    init(
        settings: AppSettings,
        resourceBundle: Bundle = .main,
        operatingSystemVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) {
        self.settings = settings
        self.resourceBundle = resourceBundle
        accessibilityPermissionEra = AccessibilityPermissionEra.resolve(
            operatingSystemVersion: operatingSystemVersion
        )
        language = settings.applicationLanguage
        locale = Self.resolvedLocale(
            for: settings.applicationLanguage,
            resourceBundle: resourceBundle
        )
        localeObserver = NotificationCenter.default.addObserver(
            forName: NSLocale.currentLocaleDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.language == .system else { return }
            self.locale = Self.resolvedLocale(
                for: .system,
                resourceBundle: self.resourceBundle
            )
        }
    }

    deinit {
        if let localeObserver {
            NotificationCenter.default.removeObserver(localeObserver)
        }
    }

    func select(_ language: AppLanguage) {
        guard self.language != language else { return }
        settings.applicationLanguage = language
        self.language = language
        locale = Self.resolvedLocale(for: language, resourceBundle: resourceBundle)
    }

    func text(_ key: String) -> String {
        let template = rawText(key)
        guard template.contains("%{accessibility") else { return template }
        let name = rawText(accessibilityPermissionEra.nameKey)
        let title = accessibilityPermissionEra.isRenamed
            ? rawText("permission.accessibility.renamed").replacingOccurrences(of: "%1$@", with: name)
            : name
        return template
            .replacingOccurrences(of: "%{accessibility_name}", with: name)
            .replacingOccurrences(of: "%{accessibility}", with: title)
    }

    /// “80%”, or “80 %” in languages such as German.
    func percent(_ value: Int) -> String {
        (Double(value) / 100).formatted(.percent.precision(.fractionLength(0)).grouping(.never).locale(locale))
    }

    private func rawText(_ key: String) -> String {
        if let localizedBundle = bundle(for: locale.identifier) {
            let value = localizedBundle.localizedString(
                forKey: key,
                value: nil,
                table: "Localizable"
            )
            if value != key {
                return value
            }
        }

        if locale.identifier != AppLanguage.english.rawValue,
           let englishBundle = bundle(for: AppLanguage.english.rawValue) {
            return englishBundle.localizedString(
                forKey: key,
                value: key,
                table: "Localizable"
            )
        }

        return key
    }

    private func bundle(for localizationIdentifier: String) -> Bundle? {
        guard let path = resourceBundle.path(
            forResource: localizationIdentifier,
            ofType: "lproj"
        ) else {
            return nil
        }
        return Bundle(path: path)
    }

    private static func resolvedLocale(
        for language: AppLanguage,
        resourceBundle: Bundle
    ) -> Locale {
        guard language == .system else { return Locale(identifier: language.rawValue) }
        let supportedLocalizations = resourceBundle.localizations.filter { $0 != "Base" }
        let preferredLocalization = Bundle.preferredLocalizations(
            from: supportedLocalizations,
            forPreferences: Locale.preferredLanguages
        ).first ?? AppLanguage.english.rawValue
        return Locale(identifier: preferredLocalization)
    }
}

extension View {
    /// Numbers and dates, but also quotation marks and Chinese characters look different from language to language.
    /// The language of the app is not always the one of the Mac, so SwiftUI has to be told.
    @ViewBuilder func textLanguage(_ locale: Locale) -> some View {
        if #available(macOS 14, *) {
            environment(\.locale, locale).typesettingLanguage(locale.language)
        } else {
            environment(\.locale, locale)
        }
    }
}
