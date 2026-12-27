import Foundation
import Testing
@testable import RemoteMic

/// `scripts/translations.rb check` looks at the wording: word list, lengths, names of buttons.
@Suite("Application localization")
struct LocalizationTests {
    // MARK: - Text files

    /// The same keys and the same places for values, or the app would show English or a wrong value.
    @Test func everyLanguageIsComplete() throws {
        // Counter words such as “次” do not exist in every language.
        let mayBeEmpty = "statistics.metric.count_unit"
        for table in ["Localizable", "InfoPlist"] {
            let english = try englishTexts(table)
            #expect(!english.isEmpty)
            for (language, texts) in try allTexts(table) {
                #expect(Set(texts.keys).symmetricDifference(english.keys).sorted() == [], "\(language)")
                for (key, text) in texts {
                    #expect(placeholders(in: text) == placeholders(in: english[key] ?? ""), "\(language) \(key)")
                    #expect(!text.isEmpty || key == mayBeEmpty, "\(language) \(key)")
                    #expect(!namesTechnology(text), "\(language) \(key)")
                }
            }
            // Another language may need another order, so every value has a number.
            for (key, text) in english {
                #expect(text.range(of: "%[a-zA-Z@]", options: .regularExpression) == nil, "\(key)")
            }
            // A translator sees only the text and the comment above it.
            let lines = try String(
                contentsOf: repositoryRoot.appendingPathComponent("Resources/en.lproj/\(table).strings"),
                encoding: .utf8
            ).split(separator: "\n")
            for (index, line) in lines.enumerated() where line.hasPrefix("\"") {
                #expect(index > 0 && lines[index - 1].hasPrefix("/* "), "\(line.prefix(80))")
            }
        }
    }

    @Test func everyTextKeyUsedInCodeIsTranslated() throws {
        let english = try englishTexts()
        let sources = try FileManager.default.contentsOfDirectory(
            at: repositoryRoot.appendingPathComponent("Sources/RemoteMic"),
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "swift" }
        let usage = try NSRegularExpression(
            pattern: #"(?:localization\.text|LocalizedMessage|Text|Button|Label|Toggle|Picker)\(\s*"([a-z0-9_]+(?:\.[a-z0-9_]+)+)""#
        )
        // Text(isOpen ? "one.key" : "other.key")
        let choice = try NSRegularExpression(
            pattern: #"\b(?:localization\.text|LocalizedMessage|Text)\([^"]{0,200}\?\s*"([a-z0-9_]+(?:\.[a-z0-9_]+)+)"\s*:\s*"([a-z0-9_]+(?:\.[a-z0-9_]+)+)""#
        )
        var checked = 0
        var choices = 0
        for source in sources {
            let text = try String(contentsOf: source, encoding: .utf8)
            for match in usage.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let key = String(text[try #require(Range(match.range(at: 1), in: text))])
                checked += 1
                #expect(english[key] != nil, "\(source.lastPathComponent): \(key)")
            }
            for match in choice.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                choices += 1
                for group in 1...2 {
                    let key = String(text[try #require(Range(match.range(at: group), in: text))])
                    #expect(english[key] != nil, "\(source.lastPathComponent): \(key)")
                }
            }
        }
        #expect(checked > 500)
        #expect(choices > 20)
        // The view builds these keys from the file name of each setup picture.
        for image in ["wechat-app-shortcuts", "feishu-settings-remove-shortcuts", "system-fn", "vokie-step-1", "vokie-step-2"] {
            let key = "onboarding.voice_tool.guide.screenshot." + image.replacingOccurrences(of: "-", with: "_")
            #expect(english[key] != nil, "\(key)")
        }
    }

    @Test func simplifiedChineseCopyAvoidsForwardSlashes() throws {
        for (key, text) in try #require(try allTexts()["zh-Hans"]) {
            #expect(!text.contains("/"), "\(key)")
        }
    }

    /// The permission helper has to call the app by the name that macOS shows in its list.
    @Test func permissionHelperUsesTheNameOfTheApp() throws {
        let names = try allTexts("InfoPlist").compactMapValues { $0["CFBundleDisplayName"] }
        #expect(names["en"] == "ClickMic")
        #expect(names["zh-Hans"] == "巧麦")
        for (language, texts) in try allTexts() {
            let name = try #require(names[language])
            #expect(texts["app.name"] == name, "\(language)")
            #expect(texts["permission.helper.product"] == name, "\(language)")
            #expect(texts["permission.helper.accessibility_label"]?.contains(name) == true, "\(language)")
            #expect(texts["permission.guide.step.choose_app"]?.contains(name) == true, "\(language)")
        }
    }

    /// Info.plist holds the fallback, so it must say the same as the English texts.
    @Test func infoPlistSaysTheSameAsTheEnglishTexts() throws {
        let english = try englishTexts("InfoPlist")
        let info = try #require(NSDictionary(
            contentsOf: repositoryRoot.appendingPathComponent("Resources/Info.plist")
        ) as? [String: Any])
        #expect(english["NSMicrophoneUsageDescription"] != nil)
        for (key, text) in english { #expect(info[key] as? String == text, "\(key)") }
    }

    /// What ClickMic reads and what it keeps has to stay on the screen.
    @Test func privacyFactsArePresentAndShown() throws {
        let english = try englishTexts()
        for (file, keys) in [
            "TranscriptHistorySection": [
                "statistics.transcripts.fact.apps", "statistics.transcripts.fact.local",
                "statistics.transcripts.fact.trash",
            ],
            "SettingsView": ["statistics.transcripts.privacy"],
            "PermissionOverrideGuideView": ["permission.guide.scope.title", "permission.guide.scope.body"],
        ] {
            let source = try String(
                contentsOf: repositoryRoot.appendingPathComponent("Sources/RemoteMic/\(file).swift"), encoding: .utf8
            )
            for key in keys {
                #expect(source.contains("\"\(key)\""), "\(key)")
                #expect(english[key] != nil, "\(key)")
            }
        }
    }

    // MARK: - Languages

    @Test func everyTranslationIsALanguageOfTheApp() throws {
        let folders = try allTexts().keys.sorted()
        #expect(AppLanguage.allCases.first == .system)
        #expect(AppLanguage.allCases.dropFirst().map(\.rawValue).sorted() == folders)
        #expect(AppLanguage(rawValue: "unknown") == nil)
        // Everyone has to find their own language in the menu.
        for language in AppLanguage.translations {
            #expect(language.nativeDisplayName != language.rawValue, "\(language.rawValue)")
        }
        #expect(Set(AppLanguage.translations.map(\.nativeDisplayName)).count == AppLanguage.translations.count)
    }

    /// Settings files of older versions hold the plain code.
    @Test func languagesAreSavedAsPlainCodes() throws {
        let languages: [AppLanguage] = [.system, .english, .simplifiedChinese]
        let codes = ["system", "en", "zh-Hans"]
        #expect(try JSONDecoder().decode([String].self, from: JSONEncoder().encode(languages)) == codes)
        #expect(try JSONDecoder().decode([AppLanguage].self, from: JSONEncoder().encode(codes)) == languages)
    }

    @Test func languageSelectionPersistsAndUpdatesTheTextsImmediately() throws {
        let suiteName = "RemoteMicTests.Localization.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let localization = LocalizationStore(
            settings: AppSettings(defaults: defaults),
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        let texts = try allTexts()
        #expect(localization.language == .system)
        #expect(texts[localization.locale.identifier] != nil, "The app has no such language")

        for language in AppLanguage.translations {
            localization.select(language)
            #expect(localization.language == language)
            #expect(localization.locale.identifier == language.rawValue)
            #expect(localization.text("permission.helper.hint") == texts[language.rawValue]?["permission.helper.hint"])
            #expect(AppSettings(defaults: defaults).applicationLanguage == language)
        }
    }

    @Test func missingTranslationsAreShownInEnglish() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClickMic-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        for (language, texts) in ["en": #""old" = "Old"; "new" = "New";"#, "zh-Hans": #""old" = "旧";"#] {
            let directory = folder.appendingPathComponent("\(language).lproj")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try texts.write(to: directory.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
        }
        let localization = localizationStore(.simplifiedChinese, bundle: try #require(Bundle(path: folder.path)))
        #expect(localization.text("old") == "旧")
        #expect(localization.text("new") == "New")
        #expect(localization.text("unknown") == "unknown")
    }

    /// macOS renamed the Accessibility permission twice. People look for the name their Mac shows.
    @Test func accessibilityPermissionHasTheNameOfThisMacOSVersion() throws {
        let all = try allTexts()
        for (major, minor, name) in [
            (26, 6, "accessibility"),
            (27, 0, "device_control"), (27, 2, "device_control"),
            (27, 3, "protection_override"), (28, 0, "protection_override"),
        ] {
            for language in AppLanguage.translations {
                let texts = try #require(all[language.rawValue])
                let localization = localizationStore(
                    language, macOS: OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
                )
                let original = try #require(texts["permission.accessibility.name.accessibility"])
                let current = try #require(texts["permission.accessibility.name.\(name)"])
                for (key, text) in texts where text.contains("%{") {
                    let shown = localization.text(key)
                    #expect(shown.contains(current), "\(language.rawValue) \(key) on macOS \(major).\(minor)")
                    #expect(!shown.contains("%{"), "\(language.rawValue) \(key) on macOS \(major).\(minor)")
                }
                // The guide names only the page to open. Everywhere else the old name helps too.
                #expect(localization.text("permission.guide.title") == current)
                let title = localization.text("permission.accessibility.title")
                #expect(title.contains(original))
                #expect((title == original) == (current == original))
            }
        }
    }

    // MARK: - Links

    @MainActor @Test func linkInATextStandsInBrackets() throws {
        let parts = try #require(LinkedText.parts(of: "See [Apps] for more"))
        #expect(parts.before == "See ")
        #expect(parts.link == "Apps")
        #expect(parts.after == " for more")
        #expect(LinkedText.parts(of: "See Apps for more") == nil)
        for (language, texts) in try allTexts() {
            let hint = try #require(texts["button_mapping.focus_input.app_adaptation_hint"])
            #expect(LinkedText.parts(of: hint)?.link.isEmpty == false, "\(language)")
        }
    }

    /// Some languages write “100 %”. The texts and the numbers that the app adds have to agree.
    @Test func percentagesLookTheSameInTextsAndNumbers() throws {
        func plain(_ text: String) -> String {
            text.replacingOccurrences(of: "\\s", with: " ", options: .regularExpression)
        }
        #expect(localizationStore(.english).percent(1000) == "1000%")
        for language in AppLanguage.translations {
            let hundred = plain(localizationStore(language).percent(100))
            #expect(plain(text("audio.volume.help", in: language)).contains(hundred), "\(language.rawValue) \(hundred)")
        }
    }
}

/// What has to be the same in every language: places for values, and marks for bold words.
private func placeholders(in text: String) -> [String] {
    let expression = try! NSRegularExpression(pattern: #"%\{[a-z_]+\}|%(?:[0-9]+\$)?[a-zA-Z@]|\*\*"#)
    return expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
        .map { (text as NSString).substring(with: $0.range) }
        .sorted()
}

private func namesTechnology(_ text: String) -> Bool {
    text.range(
        of: #"RC003|ATVV|\bHID\b|\bUUID\b|virtual[ -]transport"#,
        options: [.regularExpression, .caseInsensitive]
    ) != nil
}
