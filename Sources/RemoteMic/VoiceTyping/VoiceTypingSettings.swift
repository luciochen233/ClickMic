import SwiftUI
import VoiceTyping

/// Draws its content again when a language comes or goes.
struct ObservedLibrary<Content: View>: View {
    @ObservedObject var library: SpeechLanguageLibrary
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// The settings of ClickMic's own voice typing: languages, how the text appears, and the person's words.
struct VoiceTypingSettings: View {
    let voiceTyping: BuiltInVoiceTyping
    @ObservedObject var library: SpeechLanguageLibrary
    @ObservedObject var settings: AppSettings
    @EnvironmentObject private var localization: LocalizationStore

    private var features: SpeechEngineFeatures { library.engine.features }

    var body: some View {
        languagesCard
        textCard
        ContentCard {
            VoiceTypingWords(settings: settings, usesHotWords: features.usesHotWords)
        }
    }

    private var languagesCard: some View {
        ContentCard {
            VStack(alignment: .leading, spacing: 14) {
                if voiceTyping.libraries.count > 1 {
                    ChoiceGroup("voice_typing.engine.title") {
                        HStack(spacing: 8) {
                            ForEach(voiceTyping.libraries.map(\.engine.id)) { engine in
                                engineButton(engine)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.bottom, 4)
                }
                VStack(alignment: .leading, spacing: 6) {
                    CardHeading(
                        title: localization.text("voice_typing.languages.title"),
                        detail: localization.text(features.detectsLanguage
                            ? "voice_typing.languages.detail" : "voice_typing.languages.detail_one")
                    )
                    VoiceTypingLanguageList(library: library, settings: settings, highlightsSuggestion: false)
                        .id(library.engine.id)
                }
            }
        }
    }

    private func engineButton(_ engine: SpeechEngineID) -> some View {
        let isSelected = engine == library.engine.id
        return ChoiceButton(isSelected: isSelected) {
            settings.voiceTyping.engine = engine
        } label: {
            ChoiceLabel(
                title: localization.text(engine.textKey("name")), detail: localization.text(engine.textKey("detail")),
                symbol: engine.symbol, isSelected: isSelected
            )
        }
    }

    // MARK: How the text appears

    /// What is really used: not every engine can listen while someone speaks.
    private var mode: RecognitionMode {
        features.modes.contains(settings.voiceTyping.mode) ? settings.voiceTyping.mode : .recording
    }

    private var textCard: some View {
        ContentCard {
            VStack(alignment: .leading, spacing: 4) {
                CardHeading(title: localization.text("voice_typing.mode.title"))
                if features.modes.count > 1 {
                    HStack(spacing: 8) {
                        ForEach(RecognitionMode.allCases, id: \.self, content: modeButton)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 8)
                }
                if mode == .recording {
                    pauseRow
                    Divider()
                }
                SettingRow(
                    localization.text("voice_typing.preview.title"),
                    detail: localization.text("voice_typing.preview.detail")
                ) {
                    Toggle("voice_typing.preview.title", isOn: $settings.voiceTyping.showsPreview)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(.bottom, -8)
            }
        }
    }

    private func modeButton(_ mode: RecognitionMode) -> some View {
        let isSelected = mode == self.mode
        return ChoiceButton(isSelected: isSelected) {
            settings.voiceTyping.mode = mode
        } label: {
            ChoiceLabel(
                title: localization.text("voice_typing.mode.\(mode.rawValue).title"),
                detail: localization.text("voice_typing.mode.\(mode.rawValue).detail"),
                symbol: mode == .live ? "waveform" : "pause", isSelected: isSelected
            )
        }
    }

    private static let pauses: [TimeInterval] = [0.3, 0.4, 0.5]

    private var pauseRow: some View {
        SettingRow(
            localization.text("voice_typing.pause.title"), detail: localization.text("voice_typing.pause.detail")
        ) {
            Picker("voice_typing.pause.title", selection: Binding(
                // A settings file can hold a value in between.
                get: { Self.pauses.min { abs($0 - settings.voiceTyping.pause) < abs($1 - settings.voiceTyping.pause) } ?? 0.4 },
                set: { settings.voiceTyping.pause = $0 }
            )) {
                ForEach(Self.pauses, id: \.self) { pause in
                    Text(String(
                        format: localization.text("voice_typing.pause.value"),
                        pause.formatted(.number.precision(.fractionLength(1)).locale(localization.locale))
                    )).tag(pause)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }
}

private extension SpeechEngineID {
    var symbol: String {
        switch self {
        case .appleSpeech: "apple.logo"
        case .qwen3ASR: "sparkles"
        default: "bolt"
        }
    }
}

extension BuiltInVoiceTyping.Problem {
    /// One short line for the preview or a notice.
    var textKey: String {
        switch self {
        case .noLanguage, .engine(.languageNotInstalled), .engine(.languageNotSupported): "voice_typing.problem.no_language"
        case .engine(.engineUnavailable): "voice_typing.problem.engine_missing"
        case .engine(.engineStopped), .engine(.timedOut), .engine(.failed): "voice_typing.problem.stopped"
        case .copiedInstead: "voice_typing.problem.copied"
        case .secureField: "voice_typing.problem.secure_field"
        }
    }
}
