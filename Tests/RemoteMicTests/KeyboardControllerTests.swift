import Foundation
import Testing
@testable import RemoteMic

private final class Devices: KeyboardDeviceSource {
    var onChange: (() -> Void)?
    var keyboards: [ConnectedKeyboard] = []
    var running = false
    func start() { running = true }
    func stop() { running = false }
    func connectedKeyboards() -> [ConnectedKeyboard] { keyboards }
}

private final class Mapping: KeyboardMapping {
    var applied: [[KeyboardIdentity: [KeyChange]]] = []
    var restored = 0
    func apply(_ changes: [KeyboardIdentity: [KeyChange]]) -> [KeyboardIdentity: KeyboardMappingState] {
        applied.append(changes)
        return changes.mapValues { _ in .active }
    }
    func restoreAll() { restored += 1 }
}

private final class Presses: KeyboardPressSource {
    var onChange: ((Set<KeyboardUsage>) -> Void)?
    var watched: KeyboardIdentity?
    func watch(_ identity: KeyboardIdentity?) { watched = identity }
}

@Suite("Keyboard controller")
struct KeyboardControllerTests {
    private let delete = KeyboardUsage.key(0x4C)
    private let keyboard = ConnectedKeyboard(identity: .test, name: "Test Keyboard", isBluetooth: false)
    private let devices = Devices()
    private let mapping = Mapping()
    private let presses = Presses()

    private func controller(_ settings: AppSettings) -> KeyboardController {
        devices.keyboards = [keyboard]
        return KeyboardController(settings: settings, devices: devices, mapper: mapping, presses: presses)
    }

    @Test func startAppliesWhatWasSavedAndStopRestores() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let settings = AppSettings(defaults: store.defaults)
        let change = KeyChange(source: delete, target: .globe)
        settings.keyboards.keyboards = [KeyboardProfile(identity: .test, name: "Test", changes: [change])]
        let controller = controller(settings)
        controller.start()
        #expect(devices.running)
        #expect(mapping.applied == [[.test: [change]]])
        #expect(controller.states == [.test: .active])
        devices.onChange?()
        #expect(mapping.applied.count == 2)
        controller.stop()
        #expect(!devices.running)
        #expect(mapping.restored == 1)
        #expect(controller.states.isEmpty)
    }

    @Test func aChangedSettingIsAppliedOnceWithItsNewValue() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let settings = AppSettings(defaults: store.defaults)
        let controller = controller(settings)
        controller.start()
        controller.add(keyboard)
        let id = try #require(settings.keyboards.selectedID)
        let count = mapping.applied.count
        controller.setTarget(.globe, of: delete, on: id)
        #expect(mapping.applied.count == count + 1)
        #expect(mapping.applied.last == [.test: [KeyChange(source: delete, target: .globe)]])
        controller.setLayout(.candysign84, of: id)
        #expect(settings.keyboards.selected?.layout == .candysign84)
        controller.select(nil)
        #expect(settings.keyboards.selected == nil)
        #expect(mapping.applied.count == count + 1)
        controller.remove(id)
        #expect(settings.keyboards.keyboards.isEmpty)
        #expect(mapping.applied.last == [:])
        controller.stop()
    }

    @Test func addedKeyboardsAreNotAvailable() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let settings = AppSettings(defaults: store.defaults)
        let controller = controller(settings)
        controller.start()
        #expect(controller.available == [keyboard])
        controller.add(keyboard)
        controller.add(keyboard)
        #expect(controller.available.isEmpty)
        #expect(settings.keyboards.keyboards.count == 1)
        #expect(controller.isConnected(try #require(settings.keyboards.selected)))
        controller.watchPresses(of: settings.keyboards.selected)
        #expect(presses.watched == .test)
        controller.stop()
        #expect(presses.watched == nil)
    }

    @Test func choosingAKeyboardAloneWritesNothing() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox()
        let controller = KeyboardController(
            settings: AppSettings(defaults: store.defaults),
            devices: SystemKeyboards(services: { [box.service] }),
            mapper: KeyboardMapper(
                services: { [box.service] }, defaults: store.defaults, bootSession: "boot-a",
                canWrite: { true }, logger: { _ in }
            ),
            presses: presses
        )
        controller.start()
        controller.add(try #require(controller.available.first))
        controller.refresh()
        controller.stop()
        #expect(box.writes.isEmpty)
    }
}
