import AppKit
import Carbon

/// Puts spoken text where the cursor is, in any app.
///
/// The text goes on the clipboard for a moment, Command-V is pressed, and the old clipboard comes
/// back. If the old clipboard cannot be kept, the text is typed instead.
@MainActor
final class TextInserter {
    enum Outcome: String, Equatable {
        /// An app took the text from the clipboard, or it was typed.
        case inserted
        case noAccessibilityPermission = "no_accessibility_permission"
        case passwordField = "password_field"
        /// There is no text field, or no app took the text. Then it is still on the clipboard for a moment.
        case noTextField = "no_text_field"
        /// The keys could not be pressed, or typing had to stop on the way.
        case failed
    }

    /// Everything outside of this class. The tests replace all of it.
    struct Environment {
        typealias Scheduler = (TimeInterval, @escaping () -> Void) -> VoiceFnTapScheduledTask

        var isTrusted: () -> Bool
        var isSecureInputOn: () -> Bool
        var focus: (_ completion: @escaping (TextInsertionFocus) -> Void) -> Void
        var frontmostApplication: () -> pid_t?
        /// The modifier keys that are down, without Caps Lock.
        var heldModifiers: () -> CGEventFlags
        var pasteKeyCode: () -> CGKeyCode
        /// Leaves the input method, for example Pinyin. Returns how to go back, nil if there is none.
        var leaveInputMethod: () -> (() -> Void)?
        var post: (CGEvent) -> Bool
        var schedule: Scheduler
        var uptime: () -> TimeInterval
        var log: (String) -> Void
    }

    /// How long the text stays on the clipboard. An app reads the clipboard when it gets to the key
    /// press, not when the key is pressed. Native apps need a few milliseconds, browsers and
    /// Electron apps first ask another process, and a remote desktop first sends the clipboard to
    /// the other computer. If the old content came back too early, the app would paste that in
    /// place of what the person said. Waiting longer costs little: only a Command-V by hand within
    /// this time pastes the spoken text once more.
    static let clipboardHold: TimeInterval = 1.5
    /// When the next text may replace this one on the clipboard. Shorter, because somebody waits.
    static let nextPasteDelay: TimeInterval = 0.8
    /// Most apps do not say whether a text field is selected, but one that pastes reads the clipboard within a few
    /// milliseconds. If nobody has done that by then, the text went nowhere. A slower app still finds it there.
    static let readLimit: TimeInterval = 0.7
    /// How long to wait for the person to let go of Shift, Option and so on.
    static let modifierLimit: TimeInterval = 0.8
    private static let modifierInterval: TimeInterval = 0.02
    /// What a single keyboard event can carry.
    nonisolated static let pieceLength = 20
    private static let pieceInterval: TimeInterval = 0.01
    /// Apps learn a little later that the input method has changed, and handle typed text later too.
    private static let inputMethodDelay: TimeInterval = 0.15
    private static let clipboardAttempts = 3
    /// Command itself and the bits for the left and the right key.
    private static let command = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x18)

    private struct Request {
        let text: String
        let startedAt: TimeInterval
        let completion: (Outcome) -> Void
    }

    /// The old clipboard, and the change count at which it can still be given back.
    private struct Kept {
        let contents: ClipboardContents
        let changeCount: Int
    }

    private let clipboard: TextInserterClipboard
    private let environment: Environment
    private var waiting: [Request] = []
    private var current: Request?
    /// Set while spoken text is on the clipboard.
    private var held: Kept?
    private var pastedAt: TimeInterval = 0
    private var restoreTask: VoiceFnTapScheduledTask?
    /// Set from Command-V until an app has read the text.
    private var unreadTask: VoiceFnTapScheduledTask?
    private var returnToInputMethod: (() -> Void)?

    init(clipboard: TextInserterClipboard? = nil, environment: Environment? = nil) {
        self.clipboard = clipboard ?? SystemClipboard()
        self.environment = environment ?? .system()
    }

    /// Texts are inserted one after the other. `completion` is called exactly once for each, and
    /// if the outcome is not `inserted`, the caller still has the text and can offer to copy it.
    func insert(_ text: String, completion: @escaping (Outcome) -> Void) {
        waiting.append(Request(text: text, startedAt: environment.uptime(), completion: completion))
        startNext()
    }

    /// A copy that stays on the clipboard.
    @discardableResult
    func copy(_ text: String, as writing: ClipboardWriting = .copy) -> Bool {
        restoreTask?.cancel()
        restoreTask = nil
        held = nil
        return clipboard.write(text, as: writing) != nil
    }

    /// Gives back the clipboard and the input method at once. For the moment before ClickMic quits.
    func cleanUp() {
        restoreClipboard()
        leaveTyping()
    }

    // MARK: Steps

    private func startNext() {
        guard current == nil, !waiting.isEmpty else { return }
        let request = waiting.removeFirst()
        current = request
        guard !request.text.isEmpty else { return finish(.inserted, way: "none") }
        guard environment.isTrusted() else { return finish(.noAccessibilityPermission, way: "none") }
        waitForModifiers(until: environment.uptime() + Self.modifierLimit)
    }

    private func finish(_ outcome: Outcome, way: String) {
        guard let request = current else { return }
        current = nil
        environment.log(
            "TEXT INSERT result=\(outcome.rawValue) way=\(way) characters=\(request.text.count) " +
                "elapsed_ms=\(Int((environment.uptime() - request.startedAt) * 1_000))"
        )
        request.completion(outcome)
        startNext()
    }

    private func after(_ delay: TimeInterval, _ step: @escaping () -> Void) {
        _ = environment.schedule(delay, step)
    }

    /// The events carry exactly the modifiers they need. Some apps look at the keys themselves,
    /// so a key that is still down gets a moment to come up.
    private func waitForModifiers(until limit: TimeInterval) {
        guard !environment.heldModifiers().isEmpty, environment.uptime() < limit else {
            return keepClipboard()
        }
        after(Self.modifierInterval) { self.waitForModifiers(until: limit) }
    }

    private func keepClipboard(attempt: Int = 1) {
        if let held, held.changeCount == clipboard.changeCount {
            // Our last text is still there. What has to come back is what was there before it.
            let delay = pastedAt + Self.nextPasteDelay - environment.uptime()
            guard delay <= 0 else { return after(delay) { self.keepClipboard(attempt: attempt) } }
            return checkFocus(kept: held, attempt: attempt)
        }
        let changeCount = clipboard.changeCount
        clipboard.read { contents in
            if contents == nil { self.environment.log("TEXT INSERT CLIPBOARD result=not_kept") }
            let kept = contents.map { Kept(contents: $0, changeCount: changeCount) }
            self.checkFocus(kept: kept, attempt: attempt)
        }
    }

    /// Comes last, right before the text goes out: the person can click elsewhere at any time.
    private func checkFocus(kept: Kept?, attempt: Int) {
        environment.focus { focus in
            guard let request = self.current else { return }
            if let refusal = focus.refusal(secureInput: self.environment.isSecureInputOn()) {
                return self.finish(refusal, way: "none")
            }
            let text = Self.spaced(request.text, after: focus.textBefore)
            guard let kept else { return self.type(text) }
            guard kept.changeCount == self.clipboard.changeCount else {
                // Somebody copied something just now, and that has to be kept instead.
                guard attempt < Self.clipboardAttempts else { return self.type(text) }
                return self.keepClipboard(attempt: attempt + 1)
            }
            self.paste(text, keeping: kept.contents)
        }
    }

    // MARK: With the clipboard

    private func paste(_ text: String, keeping contents: ClipboardContents) {
        restoreTask?.cancel()
        restoreTask = nil
        held = nil
        let offered = clipboard.offer(text) { [weak self] in self?.endPaste(.inserted) }
        guard let changeCount = offered else {
            _ = clipboard.restore(contents)
            return type(text)
        }
        held = Kept(contents: contents, changeCount: changeCount)
        pastedAt = environment.uptime()
        // A Command key that is really down stays down. Nothing else may get into the shortcut.
        let command = environment.heldModifiers().intersection(Self.command)
        let sent = ShortcutEventSequence.send(
            keyCode: environment.pasteKeyCode(),
            modifiers: .maskCommand,
            hardwareFlags: { command },
            modifierState: ShortcutHardwareModifierState(),
            eventPoster: environment.post,
            logger: environment.log
        )
        guard sent else {
            restoreClipboard()
            return finish(.failed, way: "paste")
        }
        // Not weak: the old clipboard comes back also if nobody needs this object any more.
        restoreTask = environment.schedule(Self.clipboardHold) { self.restoreClipboard() }
        unreadTask = environment.schedule(Self.readLimit) { self.endPaste(.noTextField) }
    }

    /// Only the first call counts. An app can read the text several times.
    private func endPaste(_ outcome: Outcome) {
        guard let task = unreadTask else { return }
        task.cancel()
        unreadTask = nil
        finish(outcome, way: "paste")
    }

    private func restoreClipboard() {
        restoreTask?.cancel()
        restoreTask = nil
        guard let kept = held else { return }
        held = nil
        let result: String
        if clipboard.changeCount != kept.changeCount {
            result = "changed_by_others"
        } else {
            result = clipboard.restore(kept.contents) ? "restored" : "failed"
        }
        environment.log(
            "TEXT INSERT CLIPBOARD result=\(result) items=\(kept.contents.items.count) " +
                "bytes=\(kept.contents.byteCount)"
        )
    }

    // MARK: With the keyboard

    private func type(_ text: String) {
        let pieces = Self.pieces(of: Self.typeable(text))
        let application = environment.frontmostApplication()
        let wasSecure = environment.isSecureInputOn()

        func next(_ index: Int) {
            guard index < pieces.count else {
                guard returnToInputMethod != nil else { return finish(.inserted, way: "type") }
                return after(Self.inputMethodDelay) {
                    self.leaveTyping()
                    self.finish(.inserted, way: "type")
                }
            }
            // The rest must not end up in another app or in a password field.
            guard environment.frontmostApplication() == application,
                  wasSecure || !environment.isSecureInputOn(),
                  post(pieces[index])
            else {
                leaveTyping()
                return finish(.failed, way: "type")
            }
            after(Self.pieceInterval) { next(index + 1) }
        }

        // An input method takes Latin letters, digits and punctuation for the start of its own words.
        if text.unicodeScalars.contains(where: \.isASCII) {
            returnToInputMethod = environment.leaveInputMethod()
        }
        guard returnToInputMethod != nil else { return next(0) }
        after(Self.inputMethodDelay) { next(0) }
    }

    private func leaveTyping() {
        returnToInputMethod?()
        returnToInputMethod = nil
    }

    private func post(_ piece: String) -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }
        let characters = Array(piece.utf16)
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown) else { return false }
            event.flags = []
            event.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: characters)
            event.setIntegerValueField(.eventSourceUserData, value: KeyboardInjector.syntheticEventMarker)
            guard environment.post(event) else { return false }
        }
        return true
    }
}

// MARK: Text

extension TextInserter {
    /// The text with a space in front if it would otherwise run into the word before it.
    /// `before` is what stands before the cursor, nil if that is unknown.
    static func spaced(_ text: String, after before: String?) -> String {
        guard let before, endsLikeWord(before), beginsLikeWord(text) else { return text }
        return " " + text
    }

    private static let openingMarks = Set("\"“„«¿¡([{")
    private static let closingMarks = Set(".,;:!?…%)]}»")
    /// They open or close, depending on where they stand. “ opens in English and closes in German.
    private static let quotationMarks = Set("\"'”“’")

    private static func endsLikeWord(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        if quotationMarks.contains(last) {
            // It closes if it stands right behind something.
            guard let previous = text.dropLast().last else { return false }
            return usesSpaces(previous) || closingMarks.contains(previous)
        }
        return usesSpaces(last) || closingMarks.contains(last)
    }

    private static func beginsLikeWord(_ text: String) -> Bool {
        guard let first = text.first(where: { !openingMarks.contains($0) }) else { return false }
        return usesSpaces(first)
    }

    /// A letter or digit of a language that puts spaces between its words, so not Chinese or Japanese.
    private static func usesSpaces(_ character: Character) -> Bool {
        guard character.isLetter || character.isNumber, let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x2E80...0x312F, 0x3190...0x9FFF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF9F, 0x20000...0x3FFFF:
            return false
        default:
            return true
        }
    }

    /// Return would send a message or run a command, and Tab would leave the field.
    static func typeable(_ text: String) -> String {
        String(text.map { character in
            character.isNewline || character.unicodeScalars.allSatisfy { $0.properties.generalCategory == .control }
                ? " " : character
        })
    }

    /// Cuts the text between characters. A character that is too long for one piece, such as an
    /// emoji made of very many parts, is cut between its parts.
    static func pieces(of text: String, length: Int = pieceLength) -> [String] {
        var pieces: [String] = []
        var piece = ""
        func add(_ part: String) {
            if !piece.isEmpty, piece.utf16.count + part.utf16.count > length {
                pieces.append(piece)
                piece = ""
            }
            piece += part
        }
        for character in text {
            if character.utf16.count <= length {
                add(String(character))
            } else {
                character.unicodeScalars.forEach { add(String($0)) }
            }
        }
        if !piece.isEmpty { pieces.append(piece) }
        return pieces
    }
}

// MARK: The Mac

extension TextInserter.Environment {
    @MainActor
    static func system() -> Self {
        let focusReader = TextInsertionFocusReader()
        return Self(
            isTrusted: { KeyboardInjector.isAccessibilityTrusted },
            isSecureInputOn: SecureInputMonitor.isEnabled,
            focus: focusReader.read,
            frontmostApplication: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
            heldModifiers: {
                heldModifiers(ShortcutEventSequence.hardwareModifierState, CGEventSource.flagsState(.hidSystemState))
            },
            pasteKeyCode: { PasteKey.code() },
            leaveInputMethod: InputMethod.leave,
            post: ShortcutEventSequence.post,
            schedule: VoiceFnTapScheduledTask.mainQueue,
            uptime: { ProcessInfo.processInfo.systemUptime },
            log: AppLogger.shared.write
        )
    }

    static func heldModifiers(_ state: ShortcutHardwareModifierState, _ raw: CGEventFlags) -> CGEventFlags {
        let snapshot = state.snapshot(raw)
        var flags = snapshot.flags
        // Keys such as Home report Fn although nobody holds it.
        if snapshot.functionFlagUnverified { flags.remove(.maskSecondaryFn) }
        return flags.intersection([
            .maskCommand, .maskShift, .maskControl, .maskAlternate, .maskSecondaryFn,
            CGEventFlags(rawValue: 0x18),
        ])
    }
}

/// The key that types a "v" while Command is down. It is another key on Dvorak, for example.
enum PasteKey {
    static let usual: CGKeyCode = 9

    static func code() -> CGKeyCode {
        TISCopyCurrentKeyboardLayoutInputSource().map { code(in: $0.takeRetainedValue()) } ?? usual
    }

    static func code(in keyboardLayout: TISInputSource) -> CGKeyCode {
        guard let pointer = TISGetInputSourceProperty(keyboardLayout, kTISPropertyUnicodeKeyLayoutData) else {
            return usual
        }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return usual }
            return ([usual] + (0..<128)).first { character(of: $0, in: layout) == "v" } ?? usual
        }
    }

    private static func character(of code: CGKeyCode, in layout: UnsafePointer<UCKeyboardLayout>) -> String? {
        var deadKeys: UInt32 = 0
        var characters = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = UCKeyTranslate(
            layout, code, UInt16(kUCKeyActionDisplay), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters
        )
        return status == noErr ? String(decoding: characters.prefix(length), as: UTF16.self) : nil
    }
}

private enum InputMethod {
    /// Changes to the keyboard layout for Latin letters if an input method is in use.
    static func leave() -> (() -> Void)? {
        guard let method = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let type = TISGetInputSourceProperty(method, kTISPropertyInputSourceType),
              Unmanaged<CFString>.fromOpaque(type).takeUnretainedValue() != kTISTypeKeyboardLayout,
              let layout = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              TISSelectInputSource(layout) == noErr
        else { return nil }
        return { TISSelectInputSource(method) }
    }
}
