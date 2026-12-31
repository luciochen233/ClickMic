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
            VoiceTypingWords(settings: settings, features: features)
        }
    }

    private var languagesCard: some View {
        ContentCard {
            VStack(alignment: .leading, spacing: 14) {
                if voiceTyping.libraries.count > 1 {
                    ChoiceGroup("voice_typing.engine.title") {
                        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                            ForEach(engineRows, id: \.self) { row in
                                GridRow {
                                    ForEach(row) { engine in engineButton(engine) }
                                }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.bottom, 4)
                }
                VStack(alignment: .leading, spacing: 6) {
                    CardHeading(
                        title: localization.text("voice_typing.languages.title"),
                        detail: localization.text(languagesDetailKey)
                    )
                    VoiceTypingLanguageList(library: library, settings: settings, highlightsSuggestion: false)
                        .id(library.engine.id)
                    if features.recognizesEveryLanguage { chineseRow }
                }
            }
        }
    }

    /// Up to three engines fit next to each other. More take two rows.
    private var engineRows: [[SpeechEngineID]] {
        let engines = voiceTyping.libraries.map(\.engine.id)
        let columns = engines.count == 4 ? 2 : min(max(engines.count, 1), 3)
        return stride(from: 0, to: engines.count, by: columns).map {
            Array(engines[$0 ..< min($0 + columns, engines.count)])
        }
    }

    private var languagesDetailKey: String {
        if features.recognizesEveryLanguage { return "voice_typing.languages.detail_every" }
        return features.detectsLanguage ? "voice_typing.languages.detail" : "voice_typing.languages.detail_one"
    }

    private var chineseRow: some View {
        SettingRow(localization.text("voice_typing.chinese.title")) {
            Picker("voice_typing.chinese.title", selection: Binding(
                get: { settings.voiceTyping.chinese() },
                set: { settings.voiceTyping.writesTraditionalChinese = $0 == .traditionalChinese }
            )) {
                ForEach([SpeechLanguage.simplifiedChinese, .traditionalChinese]) { variant in
                    Text(localization.text(variant == .traditionalChinese
                        ? "voice_typing.chinese.traditional" : "voice_typing.chinese.simplified")).tag(variant)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .padding(.top, 4)
        .padding(.bottom, -8)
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
                SettingRow(
                    localization.text("voice_typing.preview.title"),
                    detail: localization.text("voice_typing.preview.detail")
                ) {
                    Toggle("voice_typing.preview.title", isOn: $settings.voiceTyping.showsPreview)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                if features.modes.count > 1 {
                    HStack(spacing: 8) {
                        ForEach(RecognitionMode.allCases, id: \.self, content: modeButton)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                }
                // Without the text on the screen, nobody sees when a part of it appears.
                if mode == .recording, settings.voiceTyping.showsPreview {
                    pauseRow.padding(.bottom, -8)
                }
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
                // Nobody sees every word at once if the text on the screen is off.
                detail: mode == .live && !settings.voiceTyping.showsPreview
                    ? nil : localization.text("voice_typing.mode.\(mode.rawValue).detail"),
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
        case .cohereTranscribeNano: "text.bubble"
        case .cohereTranscribe2: "text.bubble.fill"
        default: "bolt"
        }
    }
}
