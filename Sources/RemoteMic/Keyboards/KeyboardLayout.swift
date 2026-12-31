import CoreGraphics
import Foundation

/// What a key reports, as `UserKeyMapping` writes it: the HID usage page and the usage.
struct KeyboardUsage: RawRepresentable, Hashable, Codable {
    let rawValue: UInt64

    init(rawValue: UInt64) { self.rawValue = rawValue }

    init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(UInt64.self) }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// A usage of the keyboard page.
    static func key(_ usage: UInt64) -> KeyboardUsage { KeyboardUsage(rawValue: 0x07 << 32 | usage) }

    /// The Globe key of a Mac keyboard, also called Fn. No other keyboard can send it on its own.
    static let globe = KeyboardUsage(rawValue: 0x0000_00FF_0000_0003)
    /// A key that is sent here does nothing.
    static let nothing = KeyboardUsage(rawValue: 0)

    /// Letters, digits and signs. macOS can drop a whole table with one of these on the left side
    /// if the app may not use Input Monitoring.
    var isCharacter: Bool {
        guard rawValue >> 32 == 0x07 else { return false }
        let usage = rawValue & 0xFFFF_FFFF
        return (0x04 ... 0x27).contains(usage) || (0x2D ... 0x38).contains(usage) || usage == 0x64
    }
}

/// A key and where it is on its keyboard.
struct KeyboardKey: Identifiable, Hashable {
    /// The same key has the same id on every keyboard. The 3D models use it too.
    let id: String
    /// Nil for a key that works only inside the keyboard. The Mac never hears of it.
    let usage: KeyboardUsage?
    /// What is printed on it.
    let legend: String
    /// In key widths. The top left corner of the keyboard is the origin, and y goes down.
    let frame: CGRect
}

enum KeyboardLayoutID: String, CaseIterable, Codable {
    case keyboard104
    case candysign84

    /// The look that fits a keyboard best. The name is the one that the keyboard reports.
    static func suggested(forName name: String) -> KeyboardLayoutID {
        name.localizedCaseInsensitiveContains("candysign") ? .candysign84 : .keyboard104
    }
}

/// The keys of a keyboard, as they are drawn.
struct KeyboardLayout {
    let id: KeyboardLayoutID
    /// In key widths.
    let size: CGSize
    /// From left to right and from top to bottom.
    let keys: [KeyboardKey]

    static func layout(_ id: KeyboardLayoutID) -> KeyboardLayout {
        switch id {
        case .keyboard104: return keyboard104
        case .candysign84: return candysign84
        }
    }

    func key(for usage: KeyboardUsage) -> KeyboardKey? { keys.first { $0.usage == usage } }
    func key(withID id: String) -> KeyboardKey? { keys.first { $0.id == id } }

    /// A full-size American keyboard for Windows.
    static let keyboard104 = KeyboardLayout(id: .keyboard104, rows: [
        Row(y: 0, [
            .key("escape", "Esc"), .gap(1), .key("f1"), .key("f2"), .key("f3"), .key("f4"),
            .gap(0.5), .key("f5"), .key("f6"), .key("f7"), .key("f8"),
            .gap(0.5), .key("f9"), .key("f10"), .key("f11"), .key("f12"),
            .gap(0.25), .key("print_screen", "PrtSc"), .key("scroll_lock", "ScrLk"), .key("pause", "Pause"),
        ]),
        Row(y: 1.5, [
            .key("grave"), .key("1"), .key("2"), .key("3"), .key("4"), .key("5"), .key("6"), .key("7"), .key("8"),
            .key("9"), .key("0"), .key("minus"), .key("equal"), .key("backspace", "Backspace", width: 2),
            .gap(0.25), .key("insert", "Ins"), .key("home", "Home"), .key("page_up", "PgUp"),
            .gap(0.25), .key("num_lock", "Num"), .key("keypad_divide"), .key("keypad_multiply"), .key("keypad_minus"),
        ]),
        Row(y: 2.5, [
            .key("tab", "Tab", width: 1.5), .key("q"), .key("w"), .key("e"), .key("r"), .key("t"), .key("y"), .key("u"),
            .key("i"), .key("o"), .key("p"), .key("left_bracket"), .key("right_bracket"), .key("backslash", width: 1.5),
            .gap(0.25), .key("delete_forward", "Del"), .key("end", "End"), .key("page_down", "PgDn"),
            .gap(0.25), .key("keypad_7"), .key("keypad_8"), .key("keypad_9"), .key("keypad_plus", height: 2),
        ]),
        Row(y: 3.5, [
            .key("caps_lock", "Caps", width: 1.75), .key("a"), .key("s"), .key("d"), .key("f"), .key("g"), .key("h"),
            .key("j"), .key("k"), .key("l"), .key("semicolon"), .key("quote"), .key("return", "Enter", width: 2.25),
            .gap(3.5), .key("keypad_4"), .key("keypad_5"), .key("keypad_6"),
        ]),
        Row(y: 4.5, [
            .key("left_shift", "Shift", width: 2.25), .key("z"), .key("x"), .key("c"), .key("v"), .key("b"), .key("n"),
            .key("m"), .key("comma"), .key("period"), .key("slash"), .key("right_shift", "Shift", width: 2.75),
            .gap(1.25), .key("up"),
            .gap(1.25), .key("keypad_1"), .key("keypad_2"), .key("keypad_3"), .key("keypad_enter", "Enter", height: 2),
        ]),
        Row(y: 5.5, [
            .key("left_control", "Ctrl", width: 1.25), .key("left_command", "Win", width: 1.25),
            .key("left_option", "Alt", width: 1.25), .key("space", "", width: 6.25),
            .key("right_option", "Alt", width: 1.25), .key("right_command", "Win", width: 1.25),
            .key("menu", "Menu", width: 1.25), .key("right_control", "Ctrl", width: 1.25),
            .gap(0.25), .key("left"), .key("down"), .key("right"),
            .gap(0.25), .key("keypad_0", width: 2), .key("keypad_decimal"),
        ]),
    ])

    /// The small Candysign keyboard with wooden sides. Its Fn key and its light key work only inside the keyboard.
    static let candysign84 = KeyboardLayout(id: .candysign84, rows: [
        Row(y: 0, [
            .key("escape", "esc"), .key("f1"), .key("f2"), .key("f3"), .key("f4"), .key("f5"), .key("f6"), .key("f7"),
            .key("f8"), .key("f9"), .key("f10"), .key("f11"), .key("f12"), .key("print_screen", "⛶"),
            .key("delete_forward", "del"), .key("backlight", "☼"),
        ]),
        Row(y: 1, [
            .key("grave"), .key("1"), .key("2"), .key("3"), .key("4"), .key("5"), .key("6"), .key("7"), .key("8"),
            .key("9"), .key("0"), .key("minus"), .key("equal"), .key("backspace", "←", width: 2),
            .key("page_up", "pgup"),
        ]),
        Row(y: 2, [
            .key("tab", "tab", width: 1.5), .key("q"), .key("w"), .key("e"), .key("r"), .key("t"), .key("y"), .key("u"),
            .key("i"), .key("o"), .key("p"), .key("left_bracket"), .key("right_bracket"), .key("backslash", width: 1.5),
            .key("page_down", "pgdn"),
        ]),
        Row(y: 3, [
            .key("caps_lock", "caps", width: 1.75), .key("a"), .key("s"), .key("d"), .key("f"), .key("g"), .key("h"),
            .key("j"), .key("k"), .key("l"), .key("semicolon"), .key("quote"), .key("return", "enter", width: 2.25),
            .key("home", "home"),
        ]),
        Row(y: 4, [
            .key("left_shift", "shift", width: 2.25), .key("z"), .key("x"), .key("c"), .key("v"), .key("b"), .key("n"),
            .key("m"), .key("comma"), .key("period"), .key("slash"), .key("right_shift", "shift", width: 1.75),
            .key("up"), .key("end", "end"),
        ]),
        Row(y: 5, [
            .key("left_control", "ctrl", width: 1.25), .key("left_option", "opt", width: 1.25),
            .key("left_command", "cmd", width: 1.25), .key("space", "", width: 6.25),
            .key("right_command", "cmd"), .key("keyboard_fn", "fn"), .key("right_control", "ctrl"),
            .key("left"), .key("down"), .key("right"),
        ]),
    ])
}

private extension KeyboardLayout {
    enum Item {
        case gap(CGFloat)
        case key(id: String, legend: String?, width: CGFloat, height: CGFloat)

        static func key(_ id: String, _ legend: String? = nil, width: CGFloat = 1, height: CGFloat = 1) -> Item {
            .key(id: id, legend: legend, width: width, height: height)
        }
    }

    struct Row {
        let y: CGFloat
        let items: [Item]

        init(y: CGFloat, _ items: [Item]) {
            self.y = y
            self.items = items
        }
    }

    init(id: KeyboardLayoutID, rows: [Row]) {
        var keys: [KeyboardKey] = []
        for row in rows {
            var x: CGFloat = 0
            for item in row.items {
                switch item {
                case let .gap(width): x += width
                case let .key(id, legend, width, height):
                    let known = KeyboardKeyCatalog.keys[id]
                    keys.append(KeyboardKey(
                        id: id, usage: known.map { .key($0.usage) }, legend: legend ?? known?.legend ?? "",
                        frame: CGRect(x: x, y: row.y, width: width, height: height)
                    ))
                    x += width
                }
            }
        }
        self.id = id
        self.keys = keys
        size = CGSize(width: keys.map(\.frame.maxX).max() ?? 0, height: keys.map(\.frame.maxY).max() ?? 0)
    }
}

/// Every key that a Mac can hear of, with its usage on the keyboard page. `backlight` and `keyboard_fn` are left out on purpose.
enum KeyboardKeyCatalog {
    static let keys: [String: (usage: UInt64, legend: String)] = {
        var keys: [String: (usage: UInt64, legend: String)] = [
            "return": (0x28, "Return"), "escape": (0x29, "Esc"), "backspace": (0x2A, "⌫"), "tab": (0x2B, "Tab"),
            "space": (0x2C, ""), "minus": (0x2D, "-"), "equal": (0x2E, "="), "left_bracket": (0x2F, "["),
            "right_bracket": (0x30, "]"), "backslash": (0x31, "\\"), "semicolon": (0x33, ";"), "quote": (0x34, "'"),
            "grave": (0x35, "`"), "comma": (0x36, ","), "period": (0x37, "."), "slash": (0x38, "/"),
            "caps_lock": (0x39, "Caps"), "print_screen": (0x46, "PrtSc"), "scroll_lock": (0x47, "ScrLk"),
            "pause": (0x48, "Pause"), "insert": (0x49, "Ins"), "home": (0x4A, "Home"), "page_up": (0x4B, "PgUp"),
            "delete_forward": (0x4C, "Del"), "end": (0x4D, "End"), "page_down": (0x4E, "PgDn"), "right": (0x4F, "→"),
            "left": (0x50, "←"), "down": (0x51, "↓"), "up": (0x52, "↑"), "num_lock": (0x53, "Num"),
            "keypad_divide": (0x54, "/"), "keypad_multiply": (0x55, "*"), "keypad_minus": (0x56, "-"),
            "keypad_plus": (0x57, "+"), "keypad_enter": (0x58, "Enter"), "keypad_0": (0x62, "0"),
            "keypad_decimal": (0x63, "."), "menu": (0x65, "Menu"), "left_control": (0xE0, "Ctrl"),
            "left_shift": (0xE1, "Shift"), "left_option": (0xE2, "Alt"), "left_command": (0xE3, "Win"),
            "right_control": (0xE4, "Ctrl"), "right_shift": (0xE5, "Shift"), "right_option": (0xE6, "Alt"),
            "right_command": (0xE7, "Win"),
        ]
        for (index, letter) in "abcdefghijklmnopqrstuvwxyz".enumerated() {
            keys[String(letter)] = (0x04 + UInt64(index), letter.uppercased())
        }
        for digit in 1 ... 9 {
            keys["\(digit)"] = (0x1D + UInt64(digit), "\(digit)")
            keys["keypad_\(digit)"] = (0x58 + UInt64(digit), "\(digit)")
        }
        keys["0"] = (0x27, "0")
        for number in 1 ... 12 { keys["f\(number)"] = (0x39 + UInt64(number), "F\(number)") }
        return keys
    }()

    static let idsByUsage = Dictionary(uniqueKeysWithValues: keys.map { (KeyboardUsage.key($0.value.usage), $0.key) })

    /// What a key can be changed to.
    static func isTarget(_ usage: KeyboardUsage) -> Bool {
        usage == .globe || usage == .nothing || idsByUsage[usage] != nil
    }
}

extension LocalizationStore {
    /// The name of a key, or of what it was changed to.
    func keyName(_ usage: KeyboardUsage) -> String {
        if usage == .globe { return text("keyboards.target.globe") }
        if usage == .nothing { return text("keyboards.target.nothing") }
        return KeyboardKeyCatalog.idsByUsage[usage].map(keyName(withID:)) ?? ""
    }

    func keyName(_ key: KeyboardKey) -> String { keyName(withID: key.id) }

    private func keyName(withID id: String) -> String {
        if id.hasPrefix("keypad_"), let legend = KeyboardKeyCatalog.keys[id]?.legend {
            return LocalizedMessage(
                "keyboards.key.number_pad", arguments: [id == "keypad_enter" ? text("keyboard.key.enter") : legend]
            ).text(using: self)
        }
        switch id {
        case "left_control", "left_shift", "left_option", "left_command",
             "right_control", "right_shift", "right_option", "right_command":
            return text("shortcut.standalone_modifier.\(id)")
        case "escape", "tab", "space", "return", "home", "end", "page_up", "page_down", "left", "right", "up", "down":
            return text("keyboard.key.\(id)")
        case "backspace", "delete_forward", "caps_lock", "insert", "print_screen", "scroll_lock", "pause", "num_lock",
             "menu", "backlight", "keyboard_fn":
            return text("keyboards.key.\(id)")
        default:
            return KeyboardKeyCatalog.keys[id]?.legend ?? id
        }
    }
}
