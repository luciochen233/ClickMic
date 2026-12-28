import AppKit
import ApplicationServices

/// Where the keyboard goes right now, as far as Accessibility tells.
struct TextInsertionFocus: Equatable {
    enum Place: String, Equatable {
        case textField = "text_field"
        case passwordField = "password_field"
        /// Something that takes no text, for example a button or a list of files.
        case noTextField = "no_text_field"
        /// Many apps say nothing about their text fields, for example Electron apps and terminals.
        case unknown
    }

    var place: Place = .unknown
    var isTerminal = false
    /// The last few characters before the cursor, nil if the field does not say.
    var textBefore: String?

    /// Why nothing may be inserted here, nil if it may.
    ///
    /// Secure input alone is no reason, because it is one switch for the whole Mac. A terminal
    /// with "Secure Keyboard Entry" keeps it on for everything that is typed, and some apps
    /// forget to turn it off. So it only decides when the field itself is unknown: an Electron
    /// app turns it on for its password fields. A terminal that asks for a password cannot be
    /// told apart from one with that setting. Nothing is lost there: the text stays invisible
    /// and goes nowhere until the person presses Return.
    func refusal(secureInput: Bool) -> TextInserter.Outcome? {
        switch place {
        case .passwordField: return .passwordField
        case .noTextField: return .noTextField
        case .textField: return nil
        case .unknown: return secureInput && !isTerminal ? .passwordField : nil
        }
    }
}

extension TextInsertionFocus {
    /// What Accessibility says about the focused element.
    struct Element: Equatable {
        var role = ""
        var subrole = ""
        var isEnabled: Bool?
        var isEditable: Bool?
        var isProtected = false
        /// The names of the field. Only needed for fields with one line.
        var label = ""
        var isInWebPage = false
    }

    private static let textRoles: Set = ["AXTextArea", "AXTextField", "AXComboBox"]
    private static let controlRoles: Set = [
        "AXButton", "AXCheckBox", "AXColorWell", "AXDisclosureTriangle", "AXImage", "AXLink",
        "AXMenuButton", "AXPopUpButton", "AXRadioButton", "AXSlider", "AXToolbar",
    ]
    /// In a web page these are also the suggestions below a text field, and the field has the keyboard.
    private static let listRoles: Set = ["AXBrowser", "AXList", "AXMenu", "AXMenuBarItem", "AXMenuItem", "AXOutline"]
    private static let terminals: Set = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "com.cmuxterm.app",
        "com.github.wez.wezterm", "net.kovidgoyal.kitty", "org.alacritty", "dev.warp.Warp-Stable",
        "co.zeit.hyper", "org.tabby", "dev.commandline.waveterm",
    ]

    static func isTerminal(_ bundleIdentifier: String?) -> Bool {
        bundleIdentifier.map(terminals.contains) ?? false
    }

    /// Says "no text field" only when that is certain. If it is wrong, nobody can dictate into
    /// that app at all, while Command-V in the wrong place does nothing.
    static func place(of element: Element?, bundleIdentifier: String?) -> Place {
        let element = element ?? Element()
        if element.isProtected || [element.role, element.subrole].contains("AXSecureTextField") {
            return .passwordField
        }
        if textRoles.contains(element.role) {
            if element.isEnabled == false || element.isEditable == false { return .noTextField }
            // Secrets go into fields with one line. In a long text the same words are ordinary.
            if element.role != "AXTextArea", TextFieldWords.isSecret(element.label) { return .passwordField }
            return .textField
        }
        if controlRoles.contains(element.role) { return .noTextField }
        if listRoles.contains(element.role), !element.isInWebPage { return .noTextField }
        // Its only text fields are ordinary ones, and the desktop belongs to it.
        if bundleIdentifier == "com.apple.finder" { return .noTextField }
        return .unknown
    }
}

/// Reads the focus of the app in front.
@MainActor
final class TextInsertionFocusReader {
    /// Apps answer within a few milliseconds. One that does not counts as unknown.
    private nonisolated static let timeLimit: TimeInterval = 0.3
    private nonisolated static let charactersBefore = 4

    private let question = TimeLimitedQuestion<TextInsertionFocus>(label: "RemoteMic.text-insertion-focus")

    func read(completion: @escaping (TextInsertionFocus) -> Void) {
        let application = NSWorkspace.shared.frontmostApplication
        // Accessibility must not be used on ClickMic itself, see AXSelfTargetPolicy.
        guard !AXSelfTargetPolicy.isOwnFrontmostApplication(application) else {
            return completion(Self.ownFocus(NSApp.keyWindow?.firstResponder))
        }
        let bundleIdentifier = application?.bundleIdentifier
        question.ask(limit: Self.timeLimit, {
            Self.systemFocus(frontmostBundleIdentifier: bundleIdentifier)
        }, answer: { focus in
            completion(focus ?? TextInsertionFocus(isTerminal: TextInsertionFocus.isTerminal(bundleIdentifier)))
        })
    }

    static func ownFocus(_ responder: NSResponder?) -> TextInsertionFocus {
        guard let field = responder as? NSTextView, field.isEditable else {
            return TextInsertionFocus(place: .noTextField)
        }
        guard !(field.delegate is NSSecureTextField) else { return TextInsertionFocus(place: .passwordField) }
        let range = before(field.selectedRange().location)
        return TextInsertionFocus(place: .textField, textBefore: (field.string as NSString).substring(with: range))
    }

    private nonisolated static func before(_ location: Int) -> NSRange {
        let start = max(0, location - charactersBefore)
        return NSRange(location: start, length: location - start)
    }

    private nonisolated static func systemFocus(frontmostBundleIdentifier: String?) -> TextInsertionFocus {
        let system = AXUIElementCreateSystemWide()
        guard let value = copy(kAXFocusedUIElementAttribute, of: system),
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return focus(nil, bundleIdentifier: frontmostBundleIdentifier) }
        let element = unsafeBitCast(value, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, Float(timeLimit))

        var process: pid_t = 0
        guard AXUIElementGetPid(element, &process) == .success, !AXSelfTargetPolicy.isOwnProcess(process) else {
            return focus(nil, bundleIdentifier: frontmostBundleIdentifier)
        }
        // Not always the app in front: Spotlight takes the keyboard and leaves the other app there.
        let bundleIdentifier = NSRunningApplication(processIdentifier: process)?.bundleIdentifier
            ?? frontmostBundleIdentifier

        var names: CFArray?
        AXUIElementCopyAttributeNames(element, &names)
        var known = TextInsertionFocus.Element(
            role: copy(kAXRoleAttribute, of: element) as? String ?? "",
            subrole: copy(kAXSubroleAttribute, of: element) as? String ?? "",
            isEnabled: copy(kAXEnabledAttribute, of: element) as? Bool,
            isEditable: copy("AXEditable", of: element) as? Bool,
            isProtected: copy("AXProtectedContent", of: element) as? Bool ?? false,
            isInWebPage: (names as? [String] ?? []).contains("AXDOMIdentifier")
        )
        if known.role != "AXTextArea" {
            known.label = [
                kAXIdentifierAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute,
                kAXPlaceholderValueAttribute,
            ].compactMap { copy($0, of: element) as? String }.joined(separator: " ")
        }
        var focus = focus(known, bundleIdentifier: bundleIdentifier)
        if focus.place == .textField { focus.textBefore = textBefore(in: element) }
        return focus
    }

    private nonisolated static func focus(
        _ element: TextInsertionFocus.Element?,
        bundleIdentifier: String?
    ) -> TextInsertionFocus {
        TextInsertionFocus(
            place: TextInsertionFocus.place(of: element, bundleIdentifier: bundleIdentifier),
            isTerminal: TextInsertionFocus.isTerminal(bundleIdentifier)
        )
    }

    /// Asks only for the few characters it needs, never for the whole text.
    private nonisolated static func textBefore(in element: AXUIElement) -> String? {
        guard let value = copy(kAXSelectedTextRangeAttribute, of: element),
              CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(unsafeBitCast(value, to: AXValue.self), .cfRange, &selection),
              selection.location >= 0
        else { return nil }
        guard selection.location > 0 else { return "" }
        let range = before(selection.location)
        var wanted = CFRange(location: range.location, length: range.length)
        guard let parameter = AXValueCreate(.cfRange, &wanted) else { return nil }
        var text: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &text
        ) == .success else { return nil }
        return text as? String
    }

    private nonisolated static func copy(_ attribute: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }
}
