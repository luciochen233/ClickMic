import SwiftUI
import VoiceTyping

extension Vocabulary {
    var isFull: Bool { entries.count >= Self.maximumEntries }

    /// The newest word comes first. A word that is there already takes the new spelling and keeps its corrections.
    /// "Rust, Claude" adds two words, unless there is something to replace.
    mutating func add(_ text: String, replacing misheard: String) {
        let words = Self.spellings(in: misheard).isEmpty ? Self.spellings(in: text) : [Self.tidy(text)]
        for word in words.reversed() where !word.isEmpty { addOne(word, replacing: misheard) }
    }

    private mutating func addOne(_ word: String, replacing misheard: String) {
        var entry = VocabularyEntry(word: word)
        if let index = entries.firstIndex(where: { $0.word.caseInsensitiveCompare(word) == .orderedSame }) {
            entry = entries.remove(at: index)
            entry.word = word
        } else if isFull {
            return
        }
        entry.misheard = Self.spellings(in: (entry.misheard + [misheard]).joined(separator: ","), of: word)
        entries.insert(entry, at: 0)
    }

    /// Returns what was kept: a word that was emptied keeps its old spelling.
    @discardableResult
    mutating func change(_ id: VocabularyEntry.ID, to word: String, replacing misheard: String) -> VocabularyEntry? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
        var entry = entries[index]
        let word = Self.tidy(word)
        if !word.isEmpty { entry.word = word }
        entry.misheard = Self.spellings(in: misheard, of: entry.word)
        if entry != entries[index] { entries[index] = entry }
        return entry
    }

    /// Several spellings can be entered with commas between them. The word itself is not a mistake.
    static func spellings(in text: String, of word: String? = nil) -> [String] {
        text.split(whereSeparator: { ",;，；、\n\r".contains($0) }).map { tidy(String($0)) }.reduce(into: []) { result, spelling in
            let isKnown = result.contains { $0.caseInsensitiveCompare(spelling) == .orderedSame }
            if !spelling.isEmpty, spelling != word, !isKnown { result.append(spelling) }
        }
    }

    private static func tidy(_ text: String) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maximumLength))
    }
}

/// The names and special words the person taught ClickMic.
struct VoiceTypingWords: View {
    @ObservedObject var settings: AppSettings
    let features: SpeechEngineFeatures
    @EnvironmentObject private var localization: LocalizationStore
    @State private var word = ""
    @State private var misheard = ""
    @FocusState private var focus: WordColumn?

    private var words: Vocabulary { settings.voiceTyping.vocabulary }

    /// What the recognizer does with the words.
    static func detail(for words: Vocabulary, features: SpeechEngineFeatures, using localization: LocalizationStore) -> String {
        guard features.usesHotWords else { return localization.text("voice_typing.words.detail_corrections") }
        guard let limit = features.hotWordLimit, words.entries.count > limit else {
            return localization.text("voice_typing.words.detail")
        }
        return String(format: localization.text("voice_typing.words.detail_newest"), limit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeading(
                title: localization.text("voice_typing.words.title"),
                detail: Self.detail(for: words, features: features, using: localization)
            )
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: WordColumns.spacing) {
                    Text("voice_typing.words.word").frame(maxWidth: .infinity, alignment: .leading)
                    Text("voice_typing.words.misheard").frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(width: WordColumns.button, height: 1)
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
                if words.isFull {
                    Text(String(format: localization.text("voice_typing.words.full"), Vocabulary.maximumEntries))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    newWord
                }
            }
            if words.entries.isEmpty {
                Text("voice_typing.words.empty")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(words.entries) { entry in
                        if entry.id != words.entries.first?.id { Divider() }
                        VoiceTypingWordRow(
                            entry: entry,
                            onChange: { settings.voiceTyping.vocabulary.change(entry.id, to: $0, replacing: $1) },
                            onRemove: { settings.voiceTyping.vocabulary.entries.removeAll { $0.id == entry.id } }
                        )
                    }
                }
            }
        }
    }

    private var newWord: some View {
        HStack(spacing: WordColumns.spacing) {
            TextField("voice_typing.words.word", text: $word, prompt: Text("voice_typing.words.word.prompt"))
                .focused($focus, equals: .word)
                .modifier(WordField(isFocused: focus == .word))
            TextField("voice_typing.words.misheard", text: $misheard, prompt: Text("voice_typing.words.misheard.prompt"))
                .focused($focus, equals: .misheard)
                .modifier(WordField(isFocused: focus == .misheard))
            Button(action: add) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(canAdd ? Color.accentColor : Color.secondary.opacity(0.5))
                    .frame(width: WordColumns.button, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canAdd)
            .help(Text("voice_typing.words.add"))
            .accessibilityLabel(Text("voice_typing.words.add"))
        }
        .labelsHidden()
        .onSubmit(add)
    }

    private var canAdd: Bool { !word.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Ready for the next word at once.
    private func add() {
        guard canAdd else { return }
        settings.voiceTyping.vocabulary.add(word, replacing: misheard)
        word = ""
        misheard = ""
        DispatchQueue.main.async { focus = .word }
    }
}

private enum WordColumn { case word, misheard }

/// The same look as the field at the top of the page.
private struct WordField: ViewModifier {
    let isFocused: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        content
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(Color(nsColor: .textBackgroundColor), in: shape)
            .overlay {
                shape.stroke(
                    isFocused ? Color.accentColor.opacity(0.65) : Color(nsColor: .separatorColor),
                    lineWidth: isFocused ? 1.5 : 1
                )
            }
    }
}

private enum WordColumns {
    static let spacing: CGFloat = 10
    static let button: CGFloat = 24
}

/// One word of the list. Both sides can be changed in place.
private struct VoiceTypingWordRow: View {
    let entry: VocabularyEntry
    /// Returns what was kept.
    let onChange: (_ word: String, _ misheard: String) -> VocabularyEntry?
    let onRemove: () -> Void
    @EnvironmentObject private var localization: LocalizationStore
    @State private var word: String
    @State private var misheard: String
    @FocusState private var focus: WordColumn?

    init(entry: VocabularyEntry, onChange: @escaping (String, String) -> VocabularyEntry?, onRemove: @escaping () -> Void) {
        self.entry = entry
        self.onChange = onChange
        self.onRemove = onRemove
        _word = State(initialValue: entry.word)
        _misheard = State(initialValue: Self.list(entry.misheard))
    }

    private static func list(_ spellings: [String]) -> String { spellings.joined(separator: ", ") }

    var body: some View {
        HStack(spacing: WordColumns.spacing) {
            TextField("voice_typing.words.word", text: $word)
                .focused($focus, equals: .word)
                .font(.system(size: 13, weight: .medium))
            TextField("voice_typing.words.misheard", text: $misheard, prompt: Text(verbatim: "–"))
                .focused($focus, equals: .misheard)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: WordColumns.button, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(removeTitle)
            .accessibilityLabel(removeTitle)
        }
        .labelsHidden()
        .textFieldStyle(.plain)
        .frame(minHeight: 34)
        .onSubmit(save)
        .onChange(of: focus) { if $0 == nil { save() } }
        .onChange(of: entry, perform: show)
        .onDisappear(perform: save)
    }

    private var removeTitle: String {
        String(format: localization.text("voice_typing.words.remove"), entry.word)
    }

    private func save() {
        if let kept = onChange(word, misheard) { show(kept) }
    }

    private func show(_ entry: VocabularyEntry) {
        word = entry.word
        misheard = Self.list(entry.misheard)
    }
}
