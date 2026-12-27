import AppKit
import Combine
import Foundation
import Testing
@testable import RemoteMic

@Suite("Status item connection appearance")
struct StatusItemPresentationTests {
    @MainActor
    @Test(arguments: AppLanguage.translations)
    func statusMenuBatteryFollowsConnectedDevices(language: AppLanguage) throws {
        let localization = localizationStore(language)
        let mappings = RemoteDeviceMappings(buttonBindings: [:], buttonShortcuts: [:], secondaryButtonBindings: [:])
        let desk = RemoteDeviceProfile(model: .rc003, customName: "Desk", mappings: mappings)
        let travel = RemoteDeviceProfile(model: .rc001, customName: "Travel", mappings: mappings)
        let menu = NSMenu()
        menu.addItem(withTitle: "Connection", action: nil, keyEquivalent: "")
        let audio = menu.addItem(withTitle: "Audio", action: nil, keyEquivalent: "")
        // A menu has normal spaces where French texts have no-break spaces.
        func plain(_ text: String) -> String { text.replacingOccurrences(of: "\\s", with: " ", options: .regularExpression) }
        func battery(_ value: String) -> String { plain(text("menu.remote_battery", value, in: language)) }
        func battery(of name: String, _ value: String) -> String {
            plain(text("menu.named_remote_battery", name, value, in: language))
        }

        func update(
            _ connected: Set<UUID>, levels: [UUID: Int], power: [UUID: RemotePowerState] = [:]
        ) -> [String] {
            StatusMenuBatterySection.update(
                in: menu, before: audio, profiles: [desk, travel], connectedIDs: connected,
                levels: levels, powerStates: power, localization: localization
            )
            return menu.items.map(\.title)
        }

        #expect(update([desk.id], levels: [desk.id: 0]) == [
            "Connection", battery(localization.percent(0)), "Audio"
        ])
        #expect(menu.items[1].action == nil && !menu.items[1].isEnabled)
        #expect(update([desk.id], levels: [:]) == [
            "Connection", battery(text("common.value.unknown", in: language)), "Audio"
        ])
        #expect(update([desk.id, travel.id], levels: [desk.id: 73, travel.id: 28]) == [
            "Connection", battery(of: "Desk", localization.percent(73)), battery(of: "Travel", localization.percent(28)), "Audio"
        ])
        #expect(update([], levels: [desk.id: 73]) == ["Connection", "Audio"])
        #expect(update([desk.id], levels: [:], power: [desk.id: .charging]) == [
            "Connection", battery(text("remote.device.power.charging", in: language)), "Audio"
        ])
        #expect(update([desk.id], levels: [desk.id: 81]) == [
            "Connection", battery(localization.percent(81)), "Audio"
        ])
    }

    private final class ConnectionFixture {
        @Published var physical = false
        @Published var streaming = false
        @Published var warning: VoiceSessionWarningLevel = .none

        var presentation: AnyPublisher<StatusItemPresentation, Never> {
            StatusItemPresentation.publisher(
                physicalConnected: $physical.eraseToAnyPublisher(),
                isStreaming: $streaming.eraseToAnyPublisher(),
                voiceWarningLevel: $warning.eraseToAnyPublisher()
            )
        }
    }

    @Test func connectionChangesRefreshWithoutOpeningTheMenu() {
        let fixture = ConnectionFixture()
        var observed: [StatusItemPresentation] = []
        let subscription = fixture.presentation.sink { observed.append($0) }
        defer { subscription.cancel() }

        fixture.physical = true
        fixture.physical = true
        fixture.physical = false
        fixture.physical = true
        #expect(observed == [.disconnected, .connected, .disconnected, .connected])
    }

    @Test func publishedSnapshotDoesNotReadThePreviousModelValue() {
        let fixture = ConnectionFixture()
        var connectedWasPublishedBeforeStorageChanged = false
        let subscription = fixture.presentation.sink { state in
            if state == .connected {
                connectedWasPublishedBeforeStorageChanged = !fixture.physical
            }
        }
        defer { subscription.cancel() }
        fixture.physical = true
        #expect(connectedWasPublishedBeforeStorageChanged)
    }

    @Test func streamingWinsDuringDisconnectAndRestoresCurrentConnectionState() {
        let fixture = ConnectionFixture()
        var observed: [StatusItemPresentation] = []
        let subscription = fixture.presentation.sink { observed.append($0) }
        defer { subscription.cancel() }
        fixture.physical = true
        fixture.streaming = true
        fixture.physical = false
        #expect(observed == [.disconnected, .connected, .streaming])
        fixture.streaming = false
        fixture.streaming = true
        fixture.physical = true
        fixture.streaming = false
        #expect(observed == [
            .disconnected, .connected, .streaming, .disconnected, .streaming, .connected,
        ])
    }

    @Test func subscriptionStartsWithExistingConnectionAndStreamingState() {
        let fixture = ConnectionFixture()
        fixture.physical = true
        var observed: [StatusItemPresentation] = []
        let first = fixture.presentation.sink { observed.append($0) }
        first.cancel()
        fixture.streaming = true
        let second = fixture.presentation.sink { observed.append($0) }
        second.cancel()
        #expect(observed == [.connected, .streaming])
    }

    @Test func warningLevelUsesOnlyRC001AndRC003Thresholds() {
        #expect(VoiceSessionWarningLevel.resolve(elapsed: 52.9, model: .rc001) == .none)
        #expect(VoiceSessionWarningLevel.resolve(elapsed: 53, model: .rc001) == .warning)
        #expect(VoiceSessionWarningLevel.resolve(elapsed: 56.9, model: .rc003) == .warning)
        #expect(VoiceSessionWarningLevel.resolve(elapsed: 57, model: .rc003) == .critical)
    }

    @Test func warningPresentationOnlyAppliesWhileStreaming() {
        let fixture = ConnectionFixture()
        var observed: [StatusItemPresentation] = []
        let subscription = fixture.presentation.sink { observed.append($0) }
        defer { subscription.cancel() }

        fixture.warning = .warning
        fixture.streaming = true
        fixture.warning = .critical
        fixture.streaming = false
        #expect(observed == [.disconnected, .streamingWarning, .streamingCritical, .disconnected])
    }

    @MainActor
    @Test func nativeDimmingPreservesActionsAndUpdatesAccessibleDescription() throws {
        let button = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 24, height: 22))
        let target = NSObject()
        let action = NSSelectorFromString("openSettings:")
        button.target = target
        button.action = action
        for state: StatusItemPresentation in [
            .disconnected, .connected, .streaming, .streamingWarning, .streamingCritical, .disconnected
        ] {
            state.apply(
                to: button,
                description: "ClickMic: \(state.rawValue)",
                showsHoverTooltip: true
            )
            #expect(button.appearsDisabled == (state == .disconnected))
            #expect(button.isEnabled)
            #expect(button.target === target)
            #expect(button.action == action)
            #expect(button.alphaValue == 1)
            #expect(button.toolTip == "ClickMic: \(state.rawValue)")
            #expect(button.accessibilityLabel() == "ClickMic: \(state.rawValue)")
            #expect(button.contentTintColor == nil)
            let image = try #require(button.image)
            if state == .streamingWarning || state == .streamingCritical {
                #expect(!image.isTemplate)
            } else {
                #expect(image.isTemplate)
            }
            #expect(image.size == NSSize(width: 18, height: 18))
        }
        StatusItemPresentation.connected.apply(
            to: button,
            description: "巧麦：设备已连接",
            showsHoverTooltip: false
        )
        #expect(button.toolTip == nil)
        #expect(button.accessibilityLabel() == "巧麦：设备已连接")
        #expect(!button.appearsDisabled)
        StatusItemPresentation.disconnected.apply(
            to: button,
            description: "巧麦：未连接设备",
            showsHoverTooltip: true
        )
        #expect(button.toolTip == "巧麦：未连接设备")
        #expect(button.accessibilityLabel() == "巧麦：未连接设备")
        #expect(button.appearsDisabled)
    }

    @Test func hoverTooltipIsDisabledOnMacOS27AndLater() {
        #expect(StatusItemPresentation.supportsHoverTooltip(
            on: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        ))
        #expect(!StatusItemPresentation.supportsHoverTooltip(
            on: OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0)
        ))
        #expect(!StatusItemPresentation.supportsHoverTooltip(
            on: OperatingSystemVersion(majorVersion: 28, minorVersion: 0, patchVersion: 0)
        ))
    }

    /// The status is about ClickMic, not about the maker of the remote.
    @Test func everyStateNamesTheApp() throws {
        for (language, texts) in try allTexts() {
            let templates = [StatusItemPresentation.disconnected, .connected, .streaming]
                .compactMap { texts[$0.descriptionKey] }
            #expect(Set(templates).count == 3, "\(language)")
            for template in templates {
                #expect(template.contains("%1$@"), "\(language)")
                #expect(!template.contains("Xiaomi") && !template.contains("小米"), "\(language)")
            }
        }
        #expect(StatusItemPresentation.streamingWarning.descriptionKey == StatusItemPresentation.streaming.descriptionKey)
        #expect(StatusItemPresentation.streamingCritical.descriptionKey == StatusItemPresentation.streaming.descriptionKey)
    }
}
