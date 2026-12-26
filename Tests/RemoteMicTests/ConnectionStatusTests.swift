import Foundation
import Testing
@testable import RemoteMic

@Suite("Selected remote connection status")
struct ConnectionStatusTests {
    @Test @MainActor func searchingFollowsSelectedModelAndLanguage() throws {
        let suite = "ConnectionStatus.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let bundle = try #require(Bundle(path: root.appendingPathComponent("Resources").path))
        let localization = LocalizationStore(settings: settings, resourceBundle: bundle)
        for remoteModel in XiaomiRemoteModel.allCases {
            let profileID = settings.registerHIDRemote(
                fingerprint: "connection-status-\(remoteModel.rawValue)"
            )
            settings.updateRemoteProfileModel(profileID, model: remoteModel)
            model.selectRemoteProfile(profileID)
            #expect(settings.selectedRemoteProfile?.model == remoteModel)
            for language in [AppLanguage.simplifiedChinese, .english] {
                localization.select(language)
                let nameKey = remoteModel.localizationKey
                let hasKnownName = nameKey != "remote.device.model.unknown"
                let expected: String
                if language == .english {
                    expected = hasKnownName
                        ? "Looking for \(localization.text(nameKey))"
                        : "Looking for a remote"
                } else {
                    expected = hasKnownName
                        ? "正在查找\(localization.text(nameKey))"
                        : "正在查找遥控器"
                }
                #expect(model.connectionStatusText(using: localization) == expected)
            }
        }
    }

    @Test @MainActor func searchingWithLegacyUnknownProfileUsesGenericCopy() throws {
        let suite = "ConnectionStatusEmpty.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)
        model.selectRemoteProfile(UUID())
        #expect(model.connectionStatus.key == "connection.status.searching")
        #expect(settings.selectedRemoteProfile?.model == .unknown)
    }

    @MainActor
    @Test func connectionPageSelectsAnOnlineRemoteWhenTheSavedSelectionIsOffline() throws {
        let suite = "ConnectionStatusConnectionPage.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)

        let offline = settings.registerBluetoothRemote(identifier: UUID())
        settings.updateRemoteProfileModel(offline, model: .rc001)
        model.selectRemoteProfile(offline)
        let identifier = UUID()
        let online = settings.registerBluetoothRemote(identifier: identifier)
        settings.updateRemoteProfileModel(online, model: .rc003)
        let bridge = XiaomiBluetoothBridge(delegate: model, targetIdentifier: identifier)
        model.bluetoothBridge(bridge, didChange: .ready("小米蓝牙语音遥控器"))

        #expect(model.isRemoteConnected(online))
        #expect(settings.selectedRemoteProfileID == offline)

        model.selectConnectedRemoteForConnectionPage()

        #expect(settings.selectedRemoteProfileID == online)
        #expect(model.connectionStatus.key == "connection.status.connected_to_device")
        #expect(defaults.string(forKey: "selectedRemoteProfileID") == offline.uuidString)
    }

    @MainActor
    @Test func connectionPageKeepsAManualOfflineSelection() throws {
        let suite = "ConnectionStatusConnectionPageManual.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)

        let offline = settings.registerBluetoothRemote(identifier: UUID())
        settings.updateRemoteProfileModel(offline, model: .rc001)
        model.selectRemoteProfile(offline)
        model.noteManualRemoteProfileSelection()
        let identifier = UUID()
        let online = settings.registerBluetoothRemote(identifier: identifier)
        settings.updateRemoteProfileModel(online, model: .rc003)
        let bridge = XiaomiBluetoothBridge(delegate: model, targetIdentifier: identifier)
        model.bluetoothBridge(bridge, didChange: .ready("小米蓝牙语音遥控器"))

        model.selectConnectedRemoteForConnectionPage()

        #expect(model.isRemoteConnected(online))
        #expect(settings.selectedRemoteProfileID == offline)
    }

    @MainActor
    @Test func connectionPageKeepsAnOnlineSelection() throws {
        let suite = "ConnectionStatusConnectionPageOnline.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)

        let identifier = UUID()
        let online = settings.registerBluetoothRemote(identifier: identifier)
        settings.updateRemoteProfileModel(online, model: .rc003)
        let bridge = XiaomiBluetoothBridge(delegate: model, targetIdentifier: identifier)
        model.bluetoothBridge(bridge, didChange: .ready("小米蓝牙语音遥控器"))
        model.selectRemoteProfile(online)

        model.selectConnectedRemoteForConnectionPage()

        #expect(settings.selectedRemoteProfileID == online)
        #expect(model.connectionStatus.key == "connection.status.connected_to_device")
    }

    @MainActor
    @Test func connectionPageKeepsThePreviousRemoteReconnectWindow() throws {
        let suite = "ConnectionStatusConnectionPageGrace.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)

        let offline = settings.registerBluetoothRemote(identifier: UUID())
        settings.updateRemoteProfileModel(offline, model: .rc001)
        model.selectRemoteProfile(offline)
        let identifier = UUID()
        let online = settings.registerBluetoothRemote(identifier: identifier)
        settings.updateRemoteProfileModel(online, model: .rc003)
        let bridge = XiaomiBluetoothBridge(delegate: model, targetIdentifier: identifier)
        model.bluetoothBridge(bridge, didChange: .ready("小米蓝牙语音遥控器"))
        model.selectDefaultMappingRemoteIfAvailable()

        model.selectConnectedRemoteForConnectionPage()

        #expect(settings.selectedRemoteProfileID == offline)
    }
}
