import AppKit
import SwiftUI

/// What the page of a keyboard shows, decided without a window.
enum KeyboardPageLogic {
    enum Notice: String, CaseIterable {
        case disconnected, failed, permission, karabiner
    }

    static func notices(
        isConnected: Bool, state: KeyboardMappingState?, changes: [KeyChange],
        inputMonitoringGranted: Bool, karabinerRunning: Bool
    ) -> [Notice] {
        var notices: [Notice] = []
        if !isConnected || state == .notConnected {
            notices.append(.disconnected)
        } else if state == .failed {
            notices.append(.failed)
        }
        if !inputMonitoringGranted, changes.contains(where: { $0.source.isCharacter }) { notices.append(.permission) }
        if karabinerRunning, !changes.isEmpty { notices.append(.karabiner) }
        return notices
    }

    /// What stands below the picture.
    enum Caption: Equatable {
        case pressed(KeyboardKey)
        case internalKey
        case hint
    }

    static func caption(layout: KeyboardLayout, pressed: Set<KeyboardUsage>, selected: KeyboardKey?) -> Caption {
        if let key = layout.keys.first(where: { $0.usage.map(pressed.contains) ?? false }) { return .pressed(key) }
        if let selected, selected.usage == nil { return .internalKey }
        return .hint
    }

    /// The name of a key, and what it does now if that is something else.
    static func label(
        of key: KeyboardKey, on keyboard: KeyboardProfile, using localization: LocalizationStore
    ) -> (title: String, detail: String?) {
        let target = key.usage.map(keyboard.target(of:))
        let detail = target == key.usage ? nil : target.map {
            LocalizedMessage("keyboards.key.works_as", arguments: [localization.keyName($0)]).text(using: localization)
        }
        return (localization.keyName(key), detail)
    }

    /// A second click on the chosen key closes its settings.
    static func toggled(_ selected: KeyboardKey.ID?, clicking key: KeyboardKey.ID) -> KeyboardKey.ID? {
        selected == key ? nil : key
    }

    /// The changed keys in the order in which they are on the keyboard. Keys that this look does not have come last.
    static func ordered(_ changes: [KeyChange], on layout: KeyboardLayout) -> [KeyChange] {
        func place(_ change: KeyChange) -> Int {
            layout.keys.firstIndex { $0.usage == change.source } ?? layout.keys.count
        }
        return changes.sorted {
            (place($0), $0.source.rawValue) < (place($1), $1.source.rawValue)
        }
    }

    /// The key with this id, also if the chosen look does not have it.
    static func key(_ id: KeyboardKey.ID, on layout: KeyboardLayout) -> KeyboardKey? {
        layout.key(withID: id) ?? KeyboardLayout.keyboard104.key(withID: id)
    }
}

/// The Buttons page for a keyboard: the keyboard, and what its keys do.
struct KeyboardMappingPage: View {
    let keyboard: KeyboardProfile
    @ObservedObject var keyboards: KeyboardController
    /// Goes to the page with the permissions.
    let onOpenSettings: () -> Void

    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: KeyboardKey.ID?
    @State private var inputMonitoringGranted = true
    @State private var karabinerRunning = false
    @State private var confirmsReset = false

    /// Pictures of the page show a chosen key and notices without anything to click.
    private static func pictureValue(_ name: String) -> String? {
        guard LiquidGlass.isDrawingPictures else { return nil }
        return ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_KEYBOARD_\(name)"]
    }

    init(keyboard: KeyboardProfile, keyboards: KeyboardController, onOpenSettings: @escaping () -> Void) {
        self.keyboard = keyboard
        self.keyboards = keyboards
        self.onOpenSettings = onOpenSettings
        _selected = State(initialValue: Self.pictureValue("KEY"))
    }

    private var layout: KeyboardLayout { .layout(keyboard.layout) }

    private var selectedKey: KeyboardKey? { selected.flatMap { KeyboardPageLogic.key($0, on: layout) } }

    var body: some View {
        GeometryReader { page in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 12) {
                        VStack(spacing: 6) {
                            picture(width: page.size.width - 44, pageHeight: page.size.height)
                            caption
                        }
                        ForEach(notices, id: \.self, content: notice)
                        if let key = selectedKey, let usage = key.usage {
                            editor(key, usage: usage)
                                .id("keyboard-editor")
                        } else {
                            changedKeys
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 22)
                }
                .pageBar {
                    PageHeader(title: localization.text("button_mapping.page.title")) { lookMenu }
                }
                // Brings the settings of the key into view in a low window.
                .onChange(of: selected) { key in
                    guard key != nil else { return }
                    DispatchQueue.main.async {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                            proxy.scrollTo("keyboard-editor", anchor: .bottom)
                        }
                    }
                }
            }
        }
        .onAppear {
            keyboards.watchPresses(of: keyboard)
            checkSystem()
        }
        .onChange(of: keyboard.id) { _ in
            selected = nil
            keyboards.watchPresses(of: keyboard)
        }
        .onDisappear { keyboards.watchPresses(of: nil) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            checkSystem()
        }
    }

    private func checkSystem() {
        if LiquidGlass.isDrawingPictures {
            // The same picture on every Mac.
            let shown = Self.pictureValue("NOTICES")?.split(separator: ",").map(String.init) ?? []
            inputMonitoringGranted = !shown.contains("permission")
            karabinerRunning = shown.contains("karabiner")
        } else {
            inputMonitoringGranted = HIDRemoteMonitor.isInputMonitoringGranted
            karabinerRunning = HIDRemoteMonitor.isKarabinerElementsRunning()
        }
    }

    // MARK: The keyboard

    private func picture(width: CGFloat, pageHeight: CGFloat) -> some View {
        // Lower in a low window, so that the settings of a key stay close.
        var height = min(320, max(220, pageHeight * 0.44))
        // The drawing is flat, so more room than its shape needs would only be empty.
        if RemoteModelLibrary.shared.keyboard(layout.id) == nil {
            height = min(height, max(0, width) / KeyboardDrawing.aspectRatio(of: layout))
        }
        let changed = keyboard.changes.compactMap { layout.key(for: $0.source)?.id }
        let pressed = keyboards.pressed.compactMap { layout.key(for: $0)?.id }
        return KeyboardPicture(content: KeyboardPictureContent(
            layout: layout, selected: selected, pressed: Set(pressed), changed: Set(changed),
            label: keyLabel,
            onSelect: { selected = KeyboardPageLogic.toggled(selected, clicking: $0.id) }
        ))
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LocalizedMessage("keyboards.picture.accessibility", arguments: [keyboard.name])
            .text(using: localization))
        .accessibilityIdentifier("keyboard-picture")
    }

    private func keyLabel(_ key: KeyboardKey) -> (title: String, detail: String?) {
        KeyboardPageLogic.label(of: key, on: keyboard, using: localization)
    }

    private var caption: some View {
        Group {
            switch KeyboardPageLogic.caption(layout: layout, pressed: keyboards.pressed, selected: selectedKey) {
            case let .pressed(key):
                let label = keyLabel(key)
                Text([label.title, label.detail].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.orange)
            case .internalKey:
                Text(localization.text("keyboards.hint.internal")).foregroundStyle(.secondary)
            case .hint:
                Text(localization.text("keyboards.hint.click")).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13))
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 20)
    }

    private var lookMenu: some View {
        Menu {
            Picker(
                localization.text("keyboards.look.title"),
                selection: Binding(get: { keyboard.layout }, set: { keyboards.setLayout($0, of: keyboard.id) })
            ) {
                ForEach(KeyboardLayoutID.allCases, id: \.self) { look in
                    Text(localization.text("keyboards.look.\(look.rawValue)")).tag(look)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Label(localization.text("keyboards.look.title"), systemImage: "keyboard")
        }
        .menuStyle(.button)
        .compatibilityButtonStyle(.standard)
        .controlSize(.large)
        .fixedSize()
        .accessibilityIdentifier("keyboard-look")
    }

    // MARK: Notices

    private var notices: [KeyboardPageLogic.Notice] {
        KeyboardPageLogic.notices(
            isConnected: keyboards.isConnected(keyboard), state: keyboards.states[keyboard.identity],
            changes: keyboard.changes, inputMonitoringGranted: inputMonitoringGranted,
            karabinerRunning: karabinerRunning
        )
    }

    private func notice(_ notice: KeyboardPageLogic.Notice) -> some View {
        HStack(spacing: 12) {
            Label {
                Text(localization.text("keyboards.notice.\(notice.rawValue)"))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(notice == .failed ? Color.red : Color.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
            if notice == .permission {
                Button(localization.text("button_mapping.permission_prompt.open"), action: onOpenSettings)
                    .compatibilityButtonStyle(.standard)
                    .fixedSize()
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: All changed keys

    private var changedKeys: some View {
        let changes = KeyboardPageLogic.ordered(keyboard.changes, on: layout)
        return ContentCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    CardHeading(title: localization.text("keyboards.changed.title"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !changes.isEmpty {
                        Button(localization.text("keyboards.reset.action")) { confirmsReset = true }
                            .compatibilityButtonStyle(.standard)
                            .fixedSize()
                    }
                }
                if changes.isEmpty {
                    Text(localization.text("keyboards.changed.none"))
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 0) {
                        ForEach(changes, id: \.source) { change in
                            Divider()
                            changedRow(change)
                        }
                        Divider()
                    }
                }
                Text(localization.text("keyboards.changed.while_open"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .confirmationDialog(
            localization.text("keyboards.reset.title"), isPresented: $confirmsReset, titleVisibility: .visible
        ) {
            Button(localization.text("keyboards.reset.action"), role: .destructive) {
                keyboards.resetAll(on: keyboard.id)
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {}
        } message: {
            Text(localization.text("keyboards.reset.detail"))
        }
    }

    private func changedRow(_ change: KeyChange) -> some View {
        let source = localization.keyName(change.source), target = localization.keyName(change.target)
        return Button { selected = KeyboardKeyCatalog.idsByUsage[change.source] } label: {
            HStack(spacing: 12) {
                Text(source)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 190, alignment: .leading)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(target)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(source), \(LocalizedMessage("keyboards.key.works_as", arguments: [target]).text(using: localization))")
    }

    // MARK: One key

    private func editor(_ key: KeyboardKey, usage: KeyboardUsage) -> some View {
        let target = keyboard.target(of: usage)
        let choose: (KeyboardUsage) -> Void = { keyboards.setTarget($0, of: usage, on: keyboard.id) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "keyboard")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(LocalizedMessage("keyboards.editor.title", arguments: [localization.keyName(key)])
                    .text(using: localization))
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                LayerButton(title: localization.text("button_mapping.panel.close"), symbol: "xmark") { selected = nil }
                    // Escape.
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("keyboard-panel-close")
            }
            HStack(spacing: 8) {
                choice(
                    "keyboards.target.globe", detail: "keyboards.target.globe.detail", symbol: "globe",
                    isSelected: target == .globe
                ) { choose(.globe) }
                // Narrower than Globe, which gets the rest.
                choice("keyboards.target.nothing", symbol: "nosign", isSelected: target == .nothing) { choose(.nothing) }
                    .frame(maxWidth: 210)
                if target != usage {
                    choice("keyboards.editor.original", symbol: "arrow.uturn.backward", isSelected: false) { choose(usage) }
                        .frame(maxWidth: 230)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(localization.text("keyboards.editor.other"))
                .font(.system(size: 13, weight: .medium))
                .accessibilityAddTraits(.isHeader)
            otherKeys(target: target, choose: choose)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .floatingGlass()
    }

    private func choice(
        _ titleKey: String, detail: String? = nil, symbol: String, isSelected: Bool, action: @escaping () -> Void
    ) -> some View {
        ChoiceButton(isSelected: isSelected, action: action) {
            ChoiceLabel(
                title: localization.text(titleKey), detail: detail.map(localization.text), symbol: symbol,
                isSelected: isSelected
            )
            .frame(minHeight: 36)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Every key there is, as a small full-size keyboard.
    private func otherKeys(target: KeyboardUsage, choose: @escaping (KeyboardUsage) -> Void) -> some View {
        let all = KeyboardLayout.keyboard104
        return KeyboardDrawing(content: KeyboardPictureContent(
            layout: all, selected: all.key(for: target)?.id,
            label: { (localization.keyName($0), nil) },
            onSelect: { if let usage = $0.usage { choose(usage) } }
        ))
        .aspectRatio(KeyboardDrawing.aspectRatio(of: all), contentMode: .fit)
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
    }
}
