import SwiftUI
import VoiceTyping

extension SpeechLanguage {
    /// The language's name in the language itself, so everyone can find their own.
    var nativeName: String { name(in: Locale(identifier: rawValue), atStart: true) }

    /// `atStart` is for a name that stands alone. Inside a sentence many languages write it with a small letter.
    func name(in locale: Locale, atStart: Bool = false) -> String {
        let name = locale.localizedString(forIdentifier: rawValue) ?? rawValue
        return atStart ? name.prefix(1).uppercased(with: locale) + name.dropFirst() : name
    }

    /// All names in one sentence, without the region or the script: “English, Chinese and Portuguese”.
    static func names(_ languages: [SpeechLanguage], in locale: Locale) -> String {
        languages.map { SpeechLanguage(String($0.rawValue.prefix { $0 != "-" })).name(in: locale) }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .formatted(.list(type: .and).locale(locale))
    }

    /// The language of the app first, or the first one of this Mac that can be recognized. The others keep their order.
    static func suggestedFirst(
        _ languages: [SpeechLanguage], appLanguage: Locale, macLanguages: [String] = Locale.preferredLanguages
    ) -> [SpeechLanguage] {
        // Foundation answers with the first language of the list if none fits, so each wish is checked by itself.
        let wishes = [appLanguage.identifier] + macLanguages
        let suggested = wishes.lazy.compactMap { wish in
            Bundle.preferredLocalizations(from: languages.map(\.rawValue), forPreferences: [wish])
                .first { Locale(identifier: $0).language.languageCode == Locale(identifier: wish).language.languageCode }
        }.first.map(SpeechLanguage.init(_:))
        guard let suggested, languages.contains(suggested) else { return languages }
        return [suggested] + languages.filter { $0 != suggested }
    }
}

extension LocalizationStore {
    /// The size of a download, for example “38 MB”. Parts of a megabyte would only be noise.
    func size(_ bytes: Int64) -> String {
        let megabyte: Int64 = 1_000_000
        let rounded = bytes < 10 * megabyte ? bytes : (bytes + megabyte / 2) / megabyte * megabyte
        return rounded.formatted(.byteCount(style: .file).locale(locale))
    }
}

extension LanguageInstallError {
    /// What did not work and what to do.
    func text(using localization: LocalizationStore) -> String {
        switch self {
        case .offline: return localization.text("voice_typing.language.error.offline")
        case .server: return localization.text("voice_typing.language.error.server")
        case .damaged: return localization.text("voice_typing.language.error.damaged")
        // macOS does not say how much its own languages need.
        case .diskFull(0): return localization.text("voice_typing.language.error.disk_full.unknown")
        case let .diskFull(bytes):
            return String(format: localization.text("voice_typing.language.error.disk_full"), localization.size(bytes))
        case .cancelled, .failed: return localization.text("voice_typing.language.error.failed")
        }
    }
}

/// Every language of a recognizer: add it, switch it on or off, remove it.
struct VoiceTypingLanguageList: View {
    @ObservedObject var library: SpeechLanguageLibrary
    @ObservedObject var settings: AppSettings
    /// Draws the eye to the first language as long as there is none.
    var highlightsSuggestion = true
    @EnvironmentObject private var localization: LocalizationStore
    @State private var languageToRemove: SpeechLanguage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                let languages = SpeechLanguage.suggestedFirst(library.choices, appLanguage: localization.locale)
                    .filter { library.states[$0] != .unsupported }
                ForEach(languages) { language in
                    if language != languages.first { Divider() }
                    row(
                        language,
                        isSuggested: highlightsSuggestion && language == languages.first && library.installed.isEmpty
                    )
                }
            }
            Text(localization.text(library.engine.id.textKey("download")))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task { await library.refresh() }
        .confirmationDialog(
            languageToRemove.map { text("voice_typing.language.remove.title", name(of: $0)) } ?? "",
            isPresented: Binding(get: { languageToRemove != nil }, set: { if !$0 { languageToRemove = nil } }),
            titleVisibility: .visible,
            presenting: languageToRemove
        ) { language in
            Button(localization.text("voice_typing.language.remove.action"), role: .destructive) {
                library.remove(language)
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {}
        } message: { language in
            let others = library.installedTogether(with: language)
            if !others.isEmpty, !knowsEveryLanguage {
                Text(text(
                    "voice_typing.language.remove.shared",
                    others.map { name(of: $0) }.formatted(.list(type: .and).locale(localization.locale))
                ))
            }
        }
    }

    private func text(_ key: String, _ argument: String) -> String {
        String(format: localization.text(key), argument)
    }

    private var knowsEveryLanguage: Bool { library.engine.features.recognizesEveryLanguage }

    private func name(of language: SpeechLanguage) -> String { library.name(of: language, using: localization) }

    private func row(_ language: SpeechLanguage, isSuggested: Bool) -> some View {
        let title = knowsEveryLanguage ? name(of: language) : language.nativeName
        let translated = knowsEveryLanguage ? title : language.name(in: localization.locale, atStart: true)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: title).font(.system(size: 13, weight: .medium))
                    if translated != title {
                        Text(verbatim: translated).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                if knowsEveryLanguage {
                    Text(verbatim: SpeechLanguage.names(library.languages, in: localization.locale))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error = library.errors[language] {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Text(errorText(error, of: language)).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 12))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            controls(language, isSuggested: isSuggested)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 38)
    }

    @ViewBuilder
    private func controls(_ language: SpeechLanguage, isSuggested: Bool) -> some View {
        let name = name(of: language)
        if let other = library.download(bringing: language) {
            note(text("voice_typing.language.shared", self.name(of: other)))
        } else {
            switch library.states[language] {
            case let .installing(progress):
                HStack(spacing: 8) {
                    ProgressView(value: progress)
                        .frame(width: 110)
                        .accessibilityLabel(text("voice_typing.language.downloading", name))
                    note(localization.percent(Int(progress * 100)))
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                    iconButton("xmark", title: localization.text("voice_typing.language.stop")) {
                        library.cancelInstall(of: language)
                    }
                }
            case .installed:
                HStack(spacing: 10) {
                    if library.engine.features.removesLanguages {
                        iconButton("trash", title: text("voice_typing.language.remove", name)) { languageToRemove = language }
                    }
                    if knowsEveryLanguage {
                        EmptyView()
                    } else if library.engine.features.detectsLanguage {
                        onOffSwitch(language)
                    } else {
                        useButton(language)
                    }
                }
            case let .notInstalled(bytes):
                HStack(spacing: 10) {
                    if let bytes { note(localization.size(bytes)) }
                    Button(localization.text(library.errors[language] == nil
                        ? "voice_typing.language.add" : "voice_typing.language.retry")) {
                        library.install(language)
                    }
                    .compatibilityButtonStyle(isSuggested ? .prominent : .standard)
                    .fixedSize()
                    .accessibilityLabel(text("voice_typing.language.add.named", name))
                }
            case .unsupported, nil:
                EmptyView()
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
    }

    private func iconButton(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private func onOffSwitch(_ language: SpeechLanguage) -> some View {
        Toggle("", isOn: Binding(
            get: { settings.voiceTyping.languages.contains(language) },
            set: { settings.voiceTyping.setLanguage(language, on: $0) }
        ))
        .toggleStyle(.switch)
        .controlSize(.small)
        .labelsHidden()
        .accessibilityLabel(name(of: language))
    }

    /// A recognizer that cannot tell languages apart uses one of them.
    private func useButton(_ language: SpeechLanguage) -> some View {
        let isUsed = settings.voiceTyping.languages.first(where: library.isInstalled) == language
        return Button {
            settings.voiceTyping.putFirst(language)
        } label: {
            Image(systemName: isUsed ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 17))
                .foregroundStyle(isUsed ? Color.accentColor : Color.secondary)
                .frame(width: 28, height: 24, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name(of: language))
        .accessibilityAddTraits(isUsed ? .isSelected : [])
    }

    private func errorText(_ error: LanguageInstallError, of language: SpeechLanguage) -> String {
        library.isInstalled(language)
            ? localization.text("voice_typing.language.error.remove") : error.text(using: localization)
    }
}

extension SpeechEngineID {
    /// Texts about an engine: "name", "detail" and "download".
    func textKey(_ part: String) -> String {
        "voice_typing.engine.\(rawValue.replacingOccurrences(of: "-", with: "_")).\(part)"
    }
}
