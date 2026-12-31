import Foundation
import SwiftUI
import Testing
@testable import RemoteMic

struct KeyboardPageTests {
    private let delete = KeyboardUsage.key(0x4C)
    private let capsLock = KeyboardUsage.key(0x39)
    private let letterA = KeyboardUsage.key(0x04)

    private func profile(_ changes: [KeyChange] = [], product: Int = 1) -> KeyboardProfile {
        KeyboardProfile(identity: KeyboardIdentity(vendorID: 1, productID: product), name: "Keyboard", changes: changes)
    }

    private func notices(
        connected: Bool = true, state: KeyboardMappingState? = .active, changes: [KeyChange] = [],
        permission: Bool = true, karabiner: Bool = false
    ) -> [KeyboardPageLogic.Notice] {
        KeyboardPageLogic.notices(
            isConnected: connected, state: state, changes: changes,
            inputMonitoringGranted: permission, karabinerRunning: karabiner
        )
    }

    @Test func onlyTheNoticesThatApplyAreShown() {
        let globe = [KeyChange(source: delete, target: .globe)]
        let letter = [KeyChange(source: letterA, target: delete)]
        #expect(notices(changes: globe) == [])
        #expect(notices(connected: false, state: nil) == [.disconnected])
        // A keyboard that is gone did not fail.
        #expect(notices(connected: false, state: .failed) == [.disconnected])
        #expect(notices(state: .failed, changes: globe) == [.failed])
        #expect(notices(changes: globe, permission: false) == [])
        #expect(notices(changes: letter, permission: false) == [.permission])
        #expect(notices(karabiner: true) == [])
        #expect(notices(changes: globe, karabiner: true) == [.karabiner])
    }

    @Test func everyNoticeHasAText() {
        for notice in KeyboardPageLogic.Notice.allCases {
            _ = text("keyboards.notice.\(notice.rawValue)")
        }
    }

    @Test func theCaptionShowsTheHeldKeyBeforeTheHints() throws {
        let layout = KeyboardLayout.candysign84
        let fn = try #require(layout.key(withID: "keyboard_fn"))
        let deleteKey = try #require(layout.key(withID: "delete_forward"))
        #expect(KeyboardPageLogic.caption(layout: layout, pressed: [], selected: nil) == .hint)
        #expect(KeyboardPageLogic.caption(layout: layout, pressed: [], selected: deleteKey) == .hint)
        #expect(KeyboardPageLogic.caption(layout: layout, pressed: [], selected: fn) == .internalKey)
        #expect(KeyboardPageLogic.caption(layout: layout, pressed: [delete], selected: fn) == .pressed(deleteKey))
    }

    @Test func aKeySaysWhatItDoesOnlyIfItWasChanged() throws {
        let localization = localizationStore(.english)
        let keyboard = profile([KeyChange(source: delete, target: .globe)])
        let changed = try #require(KeyboardLayout.keyboard104.key(for: delete))
        let unchanged = try #require(KeyboardLayout.keyboard104.key(for: capsLock))
        #expect(KeyboardPageLogic.label(of: changed, on: keyboard, using: localization).detail
            == text("keyboards.key.works_as", text("keyboards.target.globe")))
        let label = KeyboardPageLogic.label(of: unchanged, on: keyboard, using: localization)
        #expect(label.title == text("keyboards.key.caps_lock"))
        #expect(label.detail == nil)
    }

    @Test func changedKeysAreListedAsTheyAreOnTheKeyboard() {
        let changes = profile([
            KeyChange(source: capsLock, target: delete), KeyChange(source: delete, target: .globe),
            KeyChange(source: .key(0x62), target: .nothing),
        ]).changes
        let full = KeyboardPageLogic.ordered(changes, on: .keyboard104).map(\.source)
        #expect(full == [delete, capsLock, .key(0x62)])
        // The small keyboard has no number pad. Such a key comes last.
        #expect(KeyboardPageLogic.ordered(changes, on: .candysign84).map(\.source) == [delete, capsLock, .key(0x62)])
        #expect(KeyboardPageLogic.key("keypad_0", on: .candysign84)?.usage == .key(0x62))
    }

    @Test func aSecondClickOnTheChosenKeyClosesIt() {
        #expect(KeyboardPageLogic.toggled(nil, clicking: "a") == "a")
        #expect(KeyboardPageLogic.toggled("a", clicking: "b") == "b")
        #expect(KeyboardPageLogic.toggled("a", clicking: "a") == nil)
    }

    @Test func theSidebarListsConnectedKeyboardsAndMarksTheShownDevice() {
        var preferences = KeyboardPreferences()
        preferences.keyboards = [profile(product: 1), profile(product: 2)]
        let second = preferences.keyboards[1]
        let connected = [ConnectedKeyboard(identity: second.identity, name: "Keyboard", isBluetooth: false)]
        #expect(SidebarRemoteBox.rows(preferences, connected: connected) == [second])

        #expect(SidebarRemoteBox.isMarked(keyboard: second.id, selectedKeyboard: second.id, rowCount: 2))
        #expect(!SidebarRemoteBox.isMarked(remoteIsSelected: true, selectedKeyboard: second.id, rowCount: 2))
        #expect(SidebarRemoteBox.isMarked(remoteIsSelected: true, selectedKeyboard: nil, rowCount: 2))
        // With one device there is nothing to choose.
        #expect(!SidebarRemoteBox.isMarked(keyboard: second.id, selectedKeyboard: second.id, rowCount: 1))
        #expect(!SidebarRemoteBox.isMarked(remoteIsSelected: true, selectedKeyboard: nil, rowCount: 1))
    }

    @Test func theWayToConnectARemoteStaysUnlessNoRemoteIsWanted() {
        func shows(_ remotes: Int, _ keyboards: Int, hides: Bool) -> Bool {
            SidebarRemoteBox.showsEmptyState(remoteCount: remotes, keyboardCount: keyboards, hidesEmptyState: hides)
        }
        #expect(shows(0, 0, hides: true))
        #expect(shows(0, 1, hides: false))
        #expect(!shows(0, 1, hides: true))
        #expect(!shows(1, 0, hides: false))
    }

    @Test func aClickOnTheOnlyRemoteShowsItsConnectionOnlyWithoutKeyboards() {
        var preferences = KeyboardPreferences()
        preferences.keyboards = [profile()]
        let connected = [
            ConnectedKeyboard(identity: preferences.keyboards[0].identity, name: "Keyboard", isBluetooth: true),
        ]
        func shows(_ added: KeyboardPreferences, _ connected: [ConnectedKeyboard]) -> Bool {
            SidebarRemoteBox.remoteClickShowsConnection(remoteCount: 1, added: added, connected: connected)
        }
        #expect(shows(KeyboardPreferences(), []))
        #expect(shows(preferences, []))
        #expect(!shows(preferences, connected))
        preferences.selectedID = preferences.keyboards[0].id
        #expect(!shows(preferences, []))
    }

    /// The pages are wired in by a few lines in the large view. A remote that connects changes none of them.
    @Test func theButtonsPageShowsTheChosenKeyboard() throws {
        let source = try String(
            contentsOf: repositoryRoot.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"), encoding: .utf8
        )
        #expect(source.contains("if let keyboard = settings.keyboards.selected {\n                KeyboardMappingPage("))
        #expect(source.contains("KeyboardDevicesPanel(keyboards: model.keyboards, settings: settings)"))
        #expect(source.contains("model.keyboards.select(nil)"))
    }

    @MainActor @Test func theSmallDrawingKeepsItsProportions() {
        let layout = KeyboardLayout.keyboard104
        let renderer = ImageRenderer(content: KeyboardDrawing(content: KeyboardPictureContent(layout: layout))
            .aspectRatio(KeyboardDrawing.aspectRatio(of: layout), contentMode: .fit)
            .frame(width: 480))
        let size = renderer.nsImage?.size ?? .zero
        #expect(size.width == 480)
        #expect(abs(size.width / size.height - KeyboardDrawing.aspectRatio(of: layout)) < 0.02)
    }
}
