import AppKit
import Carbon
import CoreGraphics
import Foundation
import Testing
@testable import RemoteMic

/// A clipboard, a clock, a keyboard and an app with one text field, all in memory.
@MainActor
private final class FakeMac: TextInserterClipboard {
    // The clipboard
    private(set) var changeCount = 1
    private(set) var contents = ClipboardContents()
    private(set) var offers = 0
    private var onRead: (() -> Void)?
    var canBeKept = true
    var readingTakes: TimeInterval = 0
    var writingWorks = true

    // The rest of the Mac
    var isTrusted = true
    var secureInput = false
    var focus = TextInsertionFocus(place: .textField)
    var frontmost: pid_t = 100
    var held: CGEventFlags = []
    var postingWorks = true
    var hasInputMethod = false
    private(set) var inputMethodIsOn = true
    private(set) var log: [String] = []
    private(set) var events: [CGEvent] = []

    // The app in front. It needs this long until it reads the clipboard after a Command-V. Without a text field to
    // put the text into, it never does.
    var appReadsClipboardAfter: TimeInterval? = 0.01
    private(set) var field = ""

    private(set) var now: TimeInterval = 50
    private var timers: [(id: Int, at: TimeInterval, run: () -> Void)] = []
    private var timerCount = 0

    lazy var inserter = TextInserter(clipboard: self, environment: .init(
        isTrusted: { self.isTrusted },
        isSecureInputOn: { self.secureInput },
        focus: { $0(self.focus) },
        frontmostApplication: { self.frontmost },
        heldModifiers: { self.held },
        pasteKeyCode: { 9 },
        leaveInputMethod: {
            guard self.hasInputMethod else { return nil }
            self.inputMethodIsOn = false
            return { self.inputMethodIsOn = true }
        },
        post: { self.post($0) },
        schedule: { self.schedule($0, $1) },
        uptime: { self.now },
        log: { self.log.append($0) }
    ))

    @discardableResult
    func schedule(_ delay: TimeInterval, _ run: @escaping () -> Void) -> VoiceFnTapScheduledTask {
        timerCount += 1
        let id = timerCount
        timers.append((id, now + delay, run))
        return VoiceFnTapScheduledTask { self.timers.removeAll { $0.id == id } }
    }

    func wait(_ duration: TimeInterval) {
        let end = now + duration
        while let next = timers.min(by: { ($0.at, $0.id) < ($1.at, $1.id) }), next.at <= end {
            timers.removeAll { $0.id == next.id }
            now = max(now, next.at)
            next.run()
        }
        now = end
    }

    /// Inserts and runs the clock until there is an outcome.
    func insert(_ text: String) -> TextInserter.Outcome? {
        var outcome: TextInserter.Outcome?
        inserter.insert(text) { outcome = $0 }
        while outcome == nil, !timers.isEmpty { wait(0.005) }
        return outcome
    }

    private func post(_ event: CGEvent) -> Bool {
        guard postingWorks else { return false }
        events.append(event)
        guard event.type == .keyDown else { return true }
        if event.flags.contains(.maskCommand) {
            guard let appReadsClipboardAfter else { return true }
            schedule(appReadsClipboardAfter) {
                self.field += self.text ?? "<no text>"
                self.onRead?()
            }
        } else {
            field += Self.characters(of: event)
        }
        return true
    }

    static func characters(of event: CGEvent) -> String {
        var length = 0
        var characters = [UniChar](repeating: 0, count: 100)
        event.keyboardGetUnicodeString(maxStringLength: 100, actualStringLength: &length, unicodeString: &characters)
        return String(decoding: characters.prefix(length), as: UTF16.self)
    }

    // MARK: Clipboard

    var text: String? {
        contents.items.joined().first { $0.type == .string }.map { String(decoding: $0.data, as: UTF8.self) }
    }

    /// Another app or the person copies something.
    func userCopies(_ items: [[ClipboardContents.Entry]]) {
        changeCount += 1
        onRead = nil
        contents = ClipboardContents(items: items)
    }

    func userCopies(_ text: String) {
        userCopies([[.init(type: .string, data: Data(text.utf8))]])
    }

    func read(completion: @escaping (ClipboardContents?) -> Void) {
        let result = canBeKept ? contents : nil
        guard readingTakes > 0 else { return completion(result) }
        schedule(readingTakes) { completion(result) }
    }

    func write(_ text: String, as writing: ClipboardWriting) -> Int? {
        userCopies(text)
        if !writingWorks { contents = ClipboardContents() }
        return writingWorks ? changeCount : nil
    }

    func offer(_ text: String, onRead: @escaping () -> Void) -> Int? {
        guard let count = write(text, as: .onlyOnThisMac) else { return nil }
        offers += 1
        self.onRead = onRead
        return count
    }

    func restore(_ contents: ClipboardContents) -> Bool {
        changeCount += 1
        onRead = nil
        self.contents = contents
        return true
    }
}

@MainActor
@Suite("TextInserterTests")
struct TextInserterTests {
    private let mac = FakeMac()

    // MARK: With the clipboard

    @Test func pastesTheTextAndGivesTheClipboardBack() {
        let old: [[ClipboardContents.Entry]] = [
            [.init(type: .png, data: Data([1, 2])), .init(type: .string, data: Data("old".utf8))],
            [.init(type: .fileURL, data: Data("file:///tmp/a".utf8))],
        ]
        mac.userCopies(old)

        #expect(mac.insert("Hello there") == .inserted)
        #expect(mac.offers == 1)
        mac.wait(TextInserter.clipboardHold - 0.1)
        #expect(mac.field == "Hello there")
        #expect(mac.text == "Hello there")
        mac.wait(0.2)
        #expect(mac.contents.items == old)
    }

    @Test func aSlowAppStillGetsTheText() {
        mac.userCopies("old")
        mac.appReadsClipboardAfter = TextInserter.readLimit - 0.05
        #expect(mac.insert("Hello") == .inserted)
        mac.wait(3)
        #expect(mac.field == "Hello")
        #expect(mac.text == "old")
    }

    /// Most apps do not say whether a text field is selected.
    @Test func aTextThatNoAppTakesIsNotInserted() {
        mac.userCopies("old")
        mac.focus = TextInsertionFocus(place: .unknown)
        mac.appReadsClipboardAfter = nil
        let start = mac.now
        #expect(mac.insert("Hello") == .noTextField)
        #expect(mac.now - start < TextInserter.readLimit + 0.1)
        // Until the caller copies it for good, it does not leave the clipboard.
        #expect(mac.text == "Hello")
        #expect(mac.inserter.copy("Hello", as: .onlyOnThisMac))
        mac.wait(3)
        #expect(mac.text == "Hello")
        #expect(mac.field.isEmpty)
    }

    @Test func aVerySlowAppFindsTheCopiedText() {
        mac.userCopies("old")
        mac.appReadsClipboardAfter = 1.2
        #expect(mac.insert("Hello") == .noTextField)
        #expect(mac.inserter.copy("Hello", as: .onlyOnThisMac))
        mac.wait(3)
        #expect(mac.field == "Hello")
        #expect(mac.text == "Hello")
    }

    @Test func aTextThatNoAppTakesDoesNotHoldUpTheNextOne() {
        mac.userCopies("old")
        mac.appReadsClipboardAfter = nil
        var outcomes: [TextInserter.Outcome] = []
        for text in ["1", "2"] { mac.inserter.insert(text) { outcomes.append($0) } }
        mac.wait(TextInserter.readLimit + 0.05)
        #expect(outcomes == [.noTextField])
        mac.appReadsClipboardAfter = 0.01
        mac.wait(3)
        #expect(outcomes == [.noTextField, .inserted])
        #expect(mac.field == "2")
        #expect(mac.text == "old")
    }

    @Test func theShortcutIsExactlyCommandAndIsMarkedAsOurs() {
        #expect(mac.insert("Hello") == .inserted)
        #expect(mac.events.map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
        let modifiers: CGEventFlags = [
            .maskCommand, .maskShift, .maskControl, .maskAlternate, .maskSecondaryFn, .maskAlphaShift,
        ]
        for event in mac.events.dropLast() {
            #expect(event.flags.intersection(modifiers) == .maskCommand)
        }
        #expect(mac.events.last?.flags.intersection(modifiers) == [])
        #expect(mac.events[1].getIntegerValueField(.keyboardEventKeycode) == 9)
        for event in mac.events {
            #expect(event.getIntegerValueField(.eventSourceUserData) == KeyboardInjector.syntheticEventMarker)
        }
    }

    @Test func theEventTapOfClickMicLetsTheShortcutThrough() throws {
        #expect(mac.insert("Hello") == .inserted)
        let suppressor = KeyboardEventSuppressor(logger: { _ in })
        suppressor.arm(nativeEvents: [.keyboard(keyCode: 9)], edge: .down)
        suppressor.arm(nativeEvents: [.keyboard(keyCode: 9)], edge: .up)
        for event in mac.events {
            #expect(!suppressor.handle(type: event.type, event: event))
        }
        // The same key from the remote would have been held back.
        let fromRemote = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true))
        #expect(suppressor.handle(type: .keyDown, event: fromRemote))
    }

    @Test func whatThePersonCopiesMeanwhileStays() {
        mac.userCopies("old")
        #expect(mac.insert("Hello") == .inserted)
        mac.wait(0.5)
        mac.userCopies("new")
        mac.wait(3)
        #expect(mac.text == "new")
    }

    @Test func twoTextsInARowKeepTheFirstClipboard() {
        mac.userCopies("old")
        mac.appReadsClipboardAfter = 0.6
        #expect(mac.insert("One.") == .inserted)
        mac.wait(0.1)
        #expect(mac.insert("Two.") == .inserted)
        mac.wait(3)
        #expect(mac.field == "One.Two.")
        #expect(mac.text == "old")
    }

    @Test func textsThatComeAtOnceAreInsertedInOrder() {
        mac.userCopies("old")
        var outcomes: [TextInserter.Outcome] = []
        for text in ["1", "2", "3"] { mac.inserter.insert(text) { outcomes.append($0) } }
        mac.wait(6)
        #expect(outcomes == [.inserted, .inserted, .inserted])
        #expect(mac.field == "123")
        #expect(mac.text == "old")
    }

    @Test func aCopyBetweenTwoTextsComesBack() {
        mac.userCopies("old")
        #expect(mac.insert("One.") == .inserted)
        mac.wait(0.2)
        mac.userCopies("new")
        #expect(mac.insert("Two.") == .inserted)
        mac.wait(3)
        #expect(mac.field == "One.Two.")
        #expect(mac.text == "new")
    }

    @Test func aCopyWhileTheClipboardIsReadComesBack() {
        mac.userCopies("old")
        mac.readingTakes = 0.1
        mac.inserter.insert("Hello") { _ in }
        mac.wait(0.05)
        mac.userCopies("new")
        mac.wait(3)
        #expect(mac.field == "Hello")
        #expect(mac.text == "new")
    }

    @Test func aFailedKeyPressGivesTheClipboardBackAtOnce() {
        mac.userCopies("old")
        mac.postingWorks = false
        #expect(mac.insert("Hello") == .failed)
        #expect(mac.text == "old")
    }

    @Test func quittingGivesTheClipboardBackAtOnce() {
        mac.userCopies("old")
        #expect(mac.insert("Hello") == .inserted)
        mac.inserter.cleanUp()
        #expect(mac.text == "old")
        let count = mac.changeCount
        mac.wait(3)
        #expect(mac.changeCount == count)
    }

    @Test func anOrdinaryCopyStaysOnTheClipboard() {
        mac.userCopies("old")
        #expect(mac.insert("Hello") == .inserted)
        #expect(mac.inserter.copy("Keep this"))
        mac.wait(3)
        #expect(mac.text == "Keep this")
        #expect(mac.offers == 1)
    }

    @Test func appKitUnderstandsTheEvents() throws {
        #expect(mac.insert("Hello") == .inserted)
        let press = mac.events[1]
        // On the keyboard layout of this Mac, whichever it is.
        press.setIntegerValueField(.keyboardEventKeycode, value: Int64(PasteKey.code()))
        let shortcut = try #require(NSEvent(cgEvent: press))
        #expect(shortcut.charactersIgnoringModifiers == "v")
        #expect(shortcut.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command)

        mac.wait(3)
        mac.canBeKept = false
        #expect(mac.insert("é 中文 👨‍👩‍👧‍👦") == .inserted)
        #expect(NSEvent(cgEvent: mac.events[4])?.characters == "é 中文 👨‍👩‍👧‍👦")
    }

    // MARK: Modifier keys

    @Test func waitsUntilOtherModifiersAreUp() {
        mac.held = [.maskShift, .maskAlternate]
        mac.inserter.insert("Hello") { _ in }
        mac.wait(0.3)
        #expect(mac.events.isEmpty)
        mac.held = []
        mac.wait(0.05)
        #expect(mac.field == "Hello")
    }

    @Test func aModifierThatStaysDownDoesNotGetIntoTheShortcut() {
        mac.held = [.maskShift, .maskSecondaryFn]
        let start = mac.now
        #expect(mac.insert("Hello") == .inserted)
        #expect(mac.now - start < TextInserter.modifierLimit + 0.1)
        #expect(mac.events[1].flags.intersection([.maskCommand, .maskShift, .maskSecondaryFn]) == .maskCommand)
    }

    @Test func aCommandKeyThatStaysDownIsNotReleased() {
        mac.held = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x10)
        #expect(mac.insert("Hello") == .inserted)
        #expect(mac.events.map(\.type) == [.keyDown, .keyUp])
        #expect(mac.events[0].flags.contains(.maskCommand))
    }

    @Test func theFnFlagOfNavigationKeysIsNotAHeldKey() {
        let state = ShortcutHardwareModifierState()
        let held = { TextInserter.Environment.heldModifiers(state, $0) }
        #expect(held([.maskSecondaryFn, .maskAlphaShift]) == [])
        #expect(held([.maskShift, .maskAlphaShift]) == .maskShift)
    }

    // MARK: Where nothing may be inserted

    @Test(arguments: [
        (TextInsertionFocus.Place.passwordField, false, TextInserter.Outcome.passwordField),
        (.noTextField, false, .noTextField),
        (.unknown, true, .passwordField),
        (.unknown, false, .inserted),
        // Another app, or the setting of a terminal, has secure input on.
        (.textField, true, .inserted),
    ])
    func theFieldDecides(_ place: TextInsertionFocus.Place, _ secureInput: Bool, _ outcome: TextInserter.Outcome) {
        mac.userCopies("old")
        let count = mac.changeCount
        mac.focus = TextInsertionFocus(place: place)
        mac.secureInput = secureInput
        #expect(mac.insert("Hello") == outcome)
        #expect((mac.changeCount == count) == (outcome != .inserted))
        #expect(mac.events.isEmpty == (outcome != .inserted))
    }

    @Test func aTerminalWithSecureKeyboardEntryTakesText() {
        mac.focus = TextInsertionFocus(place: .unknown, isTerminal: true)
        mac.secureInput = true
        #expect(mac.insert("ls") == .inserted)
    }

    @Test func nothingHappensWithoutThePermission() {
        mac.userCopies("old")
        mac.isTrusted = false
        #expect(mac.insert("Hello") == .noAccessibilityPermission)
        #expect(mac.events.isEmpty)
        #expect(mac.text == "old")
    }

    @Test(arguments: [
        ("AXTextField", "AXSecureTextField", false, "", TextInsertionFocus.Place.passwordField),
        ("AXTextField", "", false, "Password", .passwordField),
        ("AXTextField", "AXSearchField", false, "Search", .textField),
        ("AXTextArea", "", false, "tokenizer.swift", .textField),
        ("AXComboBox", "", true, "", .textField),
        ("AXButton", "", false, "", .noTextField),
        ("AXLink", "", true, "", .noTextField),
        ("AXOutline", "", false, "", .noTextField),
        // The suggestions below the search field of a web page.
        ("AXMenuItem", "", true, "", .unknown),
        ("AXWebArea", "", true, "", .unknown),
        ("AXGroup", "", false, "", .unknown),
        ("", "", false, "", .unknown),
    ])
    func placesAreRecognized(_ role: String, _ subrole: String, _ web: Bool, _ label: String, _ place: TextInsertionFocus.Place) {
        let element = TextInsertionFocus.Element(role: role, subrole: subrole, label: label, isInWebPage: web)
        #expect(TextInsertionFocus.place(of: element, bundleIdentifier: "com.example.app") == place)
    }

    @Test func fieldsThatCannotBeChangedAreNoPlace() {
        let place = { TextInsertionFocus.place(of: $0, bundleIdentifier: nil) }
        #expect(place(.init(role: "AXTextArea", isEditable: false)) == .noTextField)
        #expect(place(.init(role: "AXTextField", isEnabled: false)) == .noTextField)
        #expect(place(.init(role: "AXTextArea", isProtected: true)) == .passwordField)
        #expect(place(nil) == .unknown)
    }

    @Test func theFinderOnlyTakesTextInItsFields() {
        let place = { TextInsertionFocus.place(of: $0, bundleIdentifier: "com.apple.finder") }
        #expect(place(nil) == .noTextField)
        #expect(place(.init(role: "AXGroup")) == .noTextField)
        #expect(place(.init(role: "AXTextField")) == .textField)
    }

    @Test func theFieldsOfClickMicItselfAreReadWithoutAccessibility() {
        let field = NSTextView(frame: .zero)
        field.string = "Hello world"
        field.setSelectedRange(NSRange(location: 5, length: 0))
        #expect(TextInsertionFocusReader.ownFocus(field) == .init(place: .textField, textBefore: "ello"))
        field.isEditable = false
        #expect(TextInsertionFocusReader.ownFocus(field).place == .noTextField)
        #expect(TextInsertionFocusReader.ownFocus(nil).place == .noTextField)
    }

    // MARK: With the keyboard

    @Test func typesIfTheClipboardCannotBeKept() {
        mac.userCopies("old")
        let count = mac.changeCount
        mac.canBeKept = false
        let text = "你好, this text is longer than one keyboard event can carry 👨‍👩‍👧‍👦👨‍👩‍👧‍👦."
        #expect(mac.insert(text) == .inserted)
        #expect(mac.field == text)
        #expect(mac.changeCount == count)
        #expect(mac.events.allSatisfy { event in
            event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]) == []
                && event.getIntegerValueField(.eventSourceUserData) == KeyboardInjector.syntheticEventMarker
                && FakeMac.characters(of: event).utf16.count <= TextInserter.pieceLength
        })
    }

    @Test func typesIfTheClipboardCannotBeWritten() {
        mac.userCopies("old")
        mac.writingWorks = false
        #expect(mac.insert("Hello") == .inserted)
        #expect(mac.field == "Hello")
        #expect(mac.text == "old")
    }

    @Test func typingStopsWhenAnotherAppComesToTheFront() {
        mac.canBeKept = false
        var outcome: TextInserter.Outcome?
        mac.inserter.insert(String(repeating: "word ", count: 40)) { outcome = $0 }
        mac.wait(0.035)
        mac.frontmost = 200
        mac.wait(1)
        #expect(outcome == .failed)
        #expect(mac.field.count == 80)
    }

    @Test func typingStopsAtAPasswordField() {
        mac.canBeKept = false
        var outcome: TextInserter.Outcome?
        mac.inserter.insert(String(repeating: "word ", count: 40)) { outcome = $0 }
        mac.wait(0.035)
        mac.secureInput = true
        mac.wait(1)
        #expect(outcome == .failed)
        #expect(mac.field.count == 80)
    }

    @Test func theInputMethodIsOffWhileLatinLettersAreTyped() {
        mac.canBeKept = false
        mac.hasInputMethod = true
        mac.inserter.insert("打开 Xcode") { _ in }
        #expect(!mac.inputMethodIsOn)
        mac.wait(0.1)
        #expect(mac.field.isEmpty)
        mac.wait(0.1)
        #expect(mac.field == "打开 Xcode")
        #expect(!mac.inputMethodIsOn)
        mac.wait(1)
        #expect(mac.inputMethodIsOn)

        mac.inserter.insert("你好。") { _ in }
        #expect(mac.inputMethodIsOn)
        #expect(mac.field == "打开 Xcode你好。")
    }

    @Test func piecesNeverCutACharacter() {
        let family = "👨‍👩‍👧‍👦"
        let text = "ab" + family + family + "é🇩🇪" + "中文" + String(repeating: "x", count: 30)
        let pieces = TextInserter.pieces(of: text)
        #expect(pieces.joined() == text)
        #expect(pieces.allSatisfy { !$0.isEmpty && $0.utf16.count <= 20 })
        #expect(pieces.reduce(0) { $0 + $1.count } == text.count)
        #expect(TextInserter.pieces(of: "").isEmpty)
    }

    @Test func aCharacterLongerThanAPieceIsCutBetweenItsParts() {
        let long = "e" + String(repeating: "\u{301}", count: 45)
        #expect(long.count == 1)
        let pieces = TextInserter.pieces(of: long)
        #expect(pieces.allSatisfy { $0.utf16.count <= 20 })
        #expect(pieces.flatMap(\.utf16) == Array(long.utf16))
    }

    @Test func typingNeverPressesReturnOrTab() {
        #expect(TextInserter.typeable("one\ntwo\tthree\r\nfour\u{1B}") == "one two three four ")
        #expect(TextInserter.typeable("é 👨‍👩‍👧‍👦 中文") == "é 👨‍👩‍👧‍👦 中文")
    }

    // MARK: Space

    @Test(arguments: [
        ("Hello", "world", " world"),
        ("Hello.", "Next", " Next"),
        ("(see above)", "and", " and"),
        ("50%", "of it", " of it"),
        ("he said \"yes\"", "and", " and"),
        ("Hola.", "¿Cómo estás?", " ¿Cómo estás?"),
        ("Seite 3", "4 Bilder", " 4 Bilder"),
        ("안녕하세요.", "오늘은", " 오늘은"),
        // Already separated, or meant to touch.
        ("Hello ", "world", "world"),
        ("Hello\n", "world", "world"),
        ("", "Hello", "Hello"),
        ("(", "see", "see"),
        ("he said \"", "yes", "yes"),
        ("@", "name", "name"),
        ("Hello", ", world", ", world"),
        ("Hello", " world", " world"),
        // Chinese and Japanese are written without spaces.
        ("你好", "world", "world"),
        ("你好。", "Next", "Next"),
        ("「はい」", "OK", "OK"),
        ("カタカナ", "abc", "abc"),
        ("Hello", "世界", "世界"),
        ("Hello.", "こんにちは", "こんにちは"),
        ("Hello", "，然后", "，然后"),
    ])
    func aSpaceGoesBetweenWords(_ before: String, _ text: String, _ expected: String) {
        #expect(TextInserter.spaced(text, after: before) == expected)
    }

    @Test func aFieldThatCannotBeReadGetsTheTextUnchanged() {
        #expect(TextInserter.spaced("Hello", after: nil) == "Hello")
        mac.focus.textBefore = "end"
        #expect(mac.insert("start") == .inserted)
        mac.wait(0.1)
        #expect(mac.field == " start")
    }

    // MARK: Log and keyboard layout

    @Test func theLogHoldsNoText() {
        mac.userCopies("clipboardword")
        #expect(mac.insert("spokenword") == .inserted)
        mac.wait(3)
        mac.canBeKept = false
        #expect(mac.insert("spokenword") == .inserted)
        mac.focus.place = .passwordField
        #expect(mac.insert("spokenword") == .passwordField)
        let log = mac.log.joined(separator: "\n")
        #expect(log.contains("TEXT INSERT result=inserted way=paste characters=10"))
        #expect(log.contains("TEXT INSERT result=inserted way=type characters=10"))
        #expect(log.contains("TEXT INSERT CLIPBOARD result=restored items=1 bytes=13"))
        #expect(!log.contains("spoken") && !log.contains("clipboardword"))
    }

    @Test(arguments: [
        ("com.apple.keylayout.US", 9), ("com.apple.keylayout.German", 9), ("com.apple.keylayout.French", 9),
        ("com.apple.keylayout.Russian", 9), ("com.apple.keylayout.DVORAK-QWERTYCMD", 9),
        ("com.apple.keylayout.Dvorak", 47),
    ])
    func theShortcutUsesTheKeyOfTheKeyboardLayout(_ name: String, _ code: CGKeyCode) throws {
        let filter = [kTISPropertyInputSourceID as String: name] as CFDictionary
        let layouts = TISCreateInputSourceList(filter, true).takeRetainedValue() as? [TISInputSource]
        #expect(PasteKey.code(in: try #require(layouts?.first)) == code)
    }
}

/// These use pasteboards of their own, never the clipboard.
@MainActor
@Suite("TextInserterTests clipboard")
struct TextInserterTestsClipboard {
    private let pasteboard = NSPasteboard.withUniqueName()

    private func read(byteLimit: Int = 1_000_000) async -> ClipboardContents? {
        let clipboard = SystemClipboard(pasteboard: pasteboard, byteLimit: byteLimit, timeLimit: 60)
        return await withCheckedContinuation { done in clipboard.read { done.resume(returning: $0) } }
    }

    private func put(_ items: [[(String, Data)]]) {
        pasteboard.clearContents()
        pasteboard.writeObjects(items.map { entries in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: .init(type)) }
            return item
        })
    }

    @Test func everyItemAndTypeComesBack() async throws {
        defer { pasteboard.releaseGlobally() }
        put([
            [("public.png", Data([1, 2, 3])), ("public.utf8-plain-text", Data("old".utf8)), ("com.example.own", Data())],
            [("public.file-url", Data("file:///tmp/a".utf8))],
            [("public.file-url", Data("file:///tmp/b".utf8)), ("org.nspasteboard.ConcealedType", Data())],
        ])
        let old = try #require(await read())
        #expect(old.items.map(\.count) == [3, 1, 2])

        let clipboard = SystemClipboard(pasteboard: pasteboard)
        let count = try #require(clipboard.offer("spoken", onRead: {}))
        #expect(count == pasteboard.changeCount)
        #expect(pasteboard.string(forType: .string) == "spoken")
        let types = try #require(pasteboard.types)
        #expect(SystemClipboard.temporaryMarks.allSatisfy(types.contains))

        #expect(clipboard.restore(old))
        #expect(await read() == old)
    }

    @Test func onlyTakingTheTextCounts() async throws {
        defer { pasteboard.releaseGlobally() }
        var reads = 0
        let clipboard = SystemClipboard(pasteboard: pasteboard)
        #expect(clipboard.offer("spoken", onRead: { reads += 1 }) != nil)
        // Apps look at the kinds of content all the time, for example for their Paste menu item.
        #expect(pasteboard.types?.contains(.string) == true)
        #expect(pasteboard.canReadObject(forClasses: [NSString.self]))
        try await Task.sleep(for: .milliseconds(50))
        #expect(reads == 0)
        #expect(pasteboard.string(forType: .string) == "spoken")
        for _ in 0..<200 where reads == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(reads == 1)
    }

    @Test func anOrdinaryCopyHasNoMarks() throws {
        defer { pasteboard.releaseGlobally() }
        #expect(SystemClipboard(pasteboard: pasteboard).write("copied", as: .copy) != nil)
        #expect(pasteboard.string(forType: .string) == "copied")
        #expect(pasteboard.pasteboardItems?.first?.types == [.string])
    }

    @Test func anEmptyClipboardComesBackEmpty() async throws {
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        let old = try #require(await read())
        #expect(old.items.isEmpty)
        let clipboard = SystemClipboard(pasteboard: pasteboard)
        _ = clipboard.offer("spoken", onRead: {})
        #expect(clipboard.restore(old))
        #expect(pasteboard.pasteboardItems?.isEmpty == true)
    }

    @Test func contentThatCannotBeGivenBackIsNotTaken() async {
        defer { pasteboard.releaseGlobally() }
        put([[("public.png", Data(count: 2_000))]])
        #expect(await read(byteLimit: 1_999) == nil)
        #expect(await read(byteLimit: 2_000) != nil)
        put([[("com.apple.pasteboard.promised-file-content-type", Data("public.png".utf8))]])
        #expect(await read() == nil)
        // A picture on the clipboard of an iPhone.
        put([[("public.png", Data([1])), ("com.apple.is-remote-clipboard", Data())]])
        #expect(await read() == nil)
        put([[("public.utf8-plain-text", Data("a".utf8)), ("public.png", Data([1])), ("com.apple.is-remote-clipboard", Data())]])
        #expect(await read() == nil)
    }

    /// Otherwise every text would be typed for as long as it is there, and typing does not tell whether a text field
    /// takes the text.
    @Test func aLinkFromAnIPhoneIsKept() async throws {
        defer { pasteboard.releaseGlobally() }
        let link = Data("https://example.com".utf8)
        put([[("public.url", link), ("public.utf8-plain-text", link), ("com.apple.is-remote-clipboard", Data())]])
        let old = try #require(await read())
        // Once ClickMic gives it back, it is a copy on this Mac.
        #expect(old.items.map { $0.map(\.type.rawValue) } == [["public.url", "public.utf8-plain-text"]])
        let clipboard = SystemClipboard(pasteboard: pasteboard)
        _ = clipboard.offer("spoken", onRead: {})
        #expect(clipboard.restore(old))
        #expect(pasteboard.string(forType: .string) == "https://example.com")
    }

    @Test func dataThatIsOnlyMadeOnRequestIsKept() async throws {
        defer { pasteboard.releaseGlobally() }
        let owner = PromisingOwner()
        let item = NSPasteboardItem()
        item.setDataProvider(owner, forTypes: [.tiff, .init("com.example.nothing")])
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        #expect(try #require(await read()).items == [[.init(type: .tiff, data: Data([7]))]])
    }

    @Test func anAppThatDoesNotAnswerIsLeftBehind() async {
        let question = TimeLimitedQuestion<Int>(label: "test")
        let hanging = DispatchSemaphore(value: 0)
        var answers: [Int?] = []
        await withCheckedContinuation { done in
            question.ask(limit: 0.05, { hanging.wait(); return 1 }, answer: { answers.append($0); done.resume() })
        }
        #expect(answers == [nil])
        // As long as the app hangs, there is nothing to wait for.
        question.ask(limit: 60, { 2 }, answer: { answers.append($0) })
        #expect(answers == [nil, nil])
        hanging.signal()
    }
}

private final class PromisingOwner: NSObject, NSPasteboardItemDataProvider {
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if type == .tiff { item.setData(Data([7]), forType: type) }
    }
}
