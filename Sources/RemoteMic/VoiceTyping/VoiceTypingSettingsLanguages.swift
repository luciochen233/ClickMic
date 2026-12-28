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

/// Every language of a recognizer: add it, switch it on or off, remove it.
struct VoiceTypingLanguageList: View {
    @ObservedObject var library: SpeechLanguageLibrary
    @ObservedObject var settings: AppSettings
    @EnvironmentObject private var localization: LocalizationStore
    @State private var languageToRemove: SpeechLanguage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                let languages = SpeechLanguage.suggestedFirst(library.languages, appLanguage: localization.locale)
                    .filter { library.states[$0] != .unsupported }
                ForEach(languages) { language in
                    if language != languages.first { Divider() }
                    row(language, isSuggested: language == languages.first && library.installed.isEmpty)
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
            if !others.isEmpty {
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

    private func name(of language: SpeechLanguage) -> String { language.name(in: localization.locale) }

    private func row(_ language: SpeechLanguage, isSuggested: Bool) -> some View {
        let title = language.nativeName
        let translated = language.name(in: localization.locale, atStart: true)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: title).font(.system(size: 13, weight: .medium))
                    if translated != title {
                        Text(verbatim: translated).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                if let error = library.errors[language] {
                    Text(errorText(error, of: language))
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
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
                    iconButton("trash", title: text("voice_typing.language.remove", name)) { languageToRemove = language }
                    onOffSwitch(language)
                }
            case let .notInstalled(bytes):
                HStack(spacing: 10) {
                    if let bytes { note(bytes.formatted(.byteCount(style: .file).locale(localization.locale))) }
                    Button(localization.text(library.errors[language] == nil
                        ? "voice_typing.language.add" : "voice_typing.language.retry")) {
                        library.install(language)
                    }
                    .compatibilityButtonStyle(isSuggested ? .prominent : .standard)
                    .fixedSize()
                    .accessibilityLabel(text("voice_typing.language.add.label", name))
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

    private func errorText(_ error: LanguageInstallError, of language: SpeechLanguage) -> String {
        if library.isInstalled(language) { return localization.text("voice_typing.language.error.remove") }
        switch error {
        case .offline: return localization.text("voice_typing.language.error.offline")
        case .server: return localization.text("voice_typing.language.error.server")
        case .damaged: return localization.text("voice_typing.language.error.damaged")
        case let .diskFull(bytes):
            return text(
                "voice_typing.language.error.disk_full",
                bytes.formatted(.byteCount(style: .file).locale(localization.locale))
            )
        case .cancelled, .failed: return localization.text("voice_typing.language.error.failed")
        }
    }
}

extension SpeechEngineID {
    /// Texts about an engine: "name", "detail" and "download".
    func textKey(_ part: String) -> String {
        "voice_typing.engine.\(rawValue.replacingOccurrences(of: "-", with: "_")).\(part)"
    }
}
