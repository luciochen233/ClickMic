import Combine
import Foundation

/// A keyboard that is connected now.
struct ConnectedKeyboard: Identifiable, Equatable {
    let identity: KeyboardIdentity
    /// The name that the keyboard reports. Never written to the log.
    let name: String
    let isBluetooth: Bool

    var id: KeyboardIdentity { identity }
}

/// Whether the changed keys of a keyboard were handed to macOS.
enum KeyboardMappingState: Equatable {
    case active
    case notConnected
    /// macOS did not take them.
    case failed
}

/// Finds keyboards and tells when one comes or goes.
protocol KeyboardDeviceSource: AnyObject {
    /// Called on the main thread.
    var onChange: (() -> Void)? { get set }
    func start()
    func stop()
    /// Real keyboards only. The remote and the keyboards of other programs are left out.
    func connectedKeyboards() -> [ConnectedKeyboard]
}

/// Hands changed keys to macOS and takes them back.
protocol KeyboardMapping: AnyObject {
    /// Makes the tables of all keyboards match. A keyboard that is not named gets its own keys back.
    /// Writes again even if nothing is different: macOS can forget a table and still show it.
    func apply(_ changes: [KeyboardIdentity: [KeyChange]]) -> [KeyboardIdentity: KeyboardMappingState]
    /// Gives every keyboard its own keys back.
    func restoreAll()
}

/// Tells which keys of one keyboard are held down, before any change of ours.
protocol KeyboardPressSource: AnyObject {
    /// Called on the main thread. What is pressed is only shown, never logged or saved.
    var onChange: ((Set<KeyboardUsage>) -> Void)? { get set }
    /// Nil stops it. Does nothing without the Input Monitoring permission, and never asks for it.
    func watch(_ identity: KeyboardIdentity?)
}

/// Connects the added keyboards in the settings with the real ones. Everything here runs on the main thread.
final class KeyboardController: ObservableObject {
    @Published private(set) var connected: [ConnectedKeyboard] = []
    @Published private(set) var states: [KeyboardIdentity: KeyboardMappingState] = [:]
    /// The keys that are held down on the keyboard that the Buttons page shows.
    @Published private(set) var pressed: Set<KeyboardUsage> = []

    private let settings: AppSettings
    private let devices: KeyboardDeviceSource
    private let mapper: KeyboardMapping
    private let presses: KeyboardPressSource
    private var subscription: AnyCancellable?
    private var applied: [KeyboardIdentity: [KeyChange]] = [:]
    private var isRunning = false

    init(settings: AppSettings, devices: KeyboardDeviceSource, mapper: KeyboardMapping, presses: KeyboardPressSource) {
        self.settings = settings
        self.devices = devices
        self.mapper = mapper
        self.presses = presses
    }

    // MARK: - Life

    func start() {
        guard !isRunning else { return }
        isRunning = true
        devices.onChange = { [weak self] in self?.refresh() }
        presses.onChange = { [weak self] in self?.pressed = $0 }
        devices.start()
        refresh()
        // A published value is announced before it is set, so the new one is passed on.
        subscription = settings.$keyboards.dropFirst().sink { [weak self] in self?.apply($0, always: false) }
    }

    /// Gives every keyboard its own keys back. After a crash the next start does it.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        subscription = nil
        devices.stop()
        presses.watch(nil)
        pressed = []
        applied = [:]
        mapper.restoreAll()
        states = [:]
    }

    /// After a keyboard came or went, and after the Mac woke up.
    func refresh() {
        guard isRunning else { return }
        let found = devices.connectedKeyboards()
        if found != connected { connected = found }
        apply(settings.keyboards, always: true)
    }

    private func apply(_ preferences: KeyboardPreferences, always: Bool) {
        guard isRunning else { return }
        var changes: [KeyboardIdentity: [KeyChange]] = [:]
        for keyboard in preferences.keyboards where !keyboard.changes.isEmpty { changes[keyboard.identity] = keyboard.changes }
        guard always || changes != applied else { return }
        applied = changes
        let result = mapper.apply(changes)
        if result != states { states = result }
    }

    /// Shows keyboards in pictures of the pages, without looking for real ones.
    func configureForSettingsScreenshot(
        connected: [ConnectedKeyboard], states: [KeyboardIdentity: KeyboardMappingState], pressed: Set<KeyboardUsage>
    ) {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil else { return }
        self.connected = connected
        self.states = states
        self.pressed = pressed
    }

    // MARK: - What the pages need

    /// Connected keyboards that were not added yet.
    var available: [ConnectedKeyboard] { connected.filter { settings.keyboards.profile(for: $0.identity) == nil } }

    func isConnected(_ keyboard: KeyboardProfile) -> Bool { connected.contains { $0.identity == keyboard.identity } }

    /// Adds a keyboard and shows it on the Buttons page.
    func add(_ keyboard: ConnectedKeyboard) {
        var preferences = settings.keyboards
        let profile = preferences.profile(for: keyboard.identity)
            ?? KeyboardProfile(identity: keyboard.identity, name: keyboard.name)
        if preferences.profile(for: keyboard.identity) == nil { preferences.keyboards.append(profile) }
        preferences.selectedID = profile.id
        settings.keyboards = preferences
    }

    func remove(_ id: UUID) {
        var preferences = settings.keyboards
        preferences.keyboards.removeAll { $0.id == id }
        if preferences.selectedID == id { preferences.selectedID = nil }
        settings.keyboards = preferences
    }

    /// Nil goes back to the remote.
    func select(_ id: UUID?) {
        guard settings.keyboards.selectedID != id else { return }
        settings.keyboards.selectedID = id
    }

    func setTarget(_ target: KeyboardUsage, of source: KeyboardUsage, on id: UUID) {
        change(id) { $0.setTarget(target, of: source) }
    }

    func resetAll(on id: UUID) { change(id) { $0.resetAll() } }

    func setLayout(_ layout: KeyboardLayoutID, of id: UUID) { change(id) { $0.layout = layout } }

    /// Shows pressed keys while the page of this keyboard is open.
    func watchPresses(of keyboard: KeyboardProfile?) { presses.watch(isRunning ? keyboard?.identity : nil) }

    private func change(_ id: UUID, _ edit: (inout KeyboardProfile) -> Void) {
        guard let index = settings.keyboards.keyboards.firstIndex(where: { $0.id == id }) else { return }
        edit(&settings.keyboards.keyboards[index])
    }
}
