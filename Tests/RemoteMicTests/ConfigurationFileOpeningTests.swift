import Foundation
import AppKit
import SwiftUI
import Testing
@testable import RemoteMic

@Suite("Settings file opening", .serialized)
struct ConfigurationFileOpeningTests {
    @MainActor
    @Test(arguments: [false, true])
    func consumesFinderRequestsBeforeAndAfterMounting(queuedBeforeMount: Bool) async throws {
        let suite = "ClickMic.FileOpening.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.completeOnboarding()
        let model = BridgeAppModel(settings: settings)
        let requests = ConfigurationImportRequestStore()
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClickMicFileOpeningTests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.trashItem(at: directory, resultingItemURL: nil) }
        let url = directory.appendingPathComponent("configuration.clickmic")
        let source = AppSettings(defaults: try #require(TestUserDefaults(suiteName: "\(suite).source")))
        source.gainDB = 7
        // A plain settings file is applied at once; a full backup would wait in a dialog.
        try source.exportedConfigurationData().write(to: url)
        if queuedBeforeMount { requests.enqueue(url: url) }
        var viewDidAppear = false
        let controller = NSHostingController(rootView: SettingsView(
            model: model,
            configurationImportRequests: requests,
            initialSection: .connection
        ).environmentObject(LocalizationStore(settings: settings))
            .onAppear {
                if !queuedBeforeMount { requests.enqueue(url: url) }
                viewDidAppear = true
            })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 772),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        let mounted = try await waitForUIUpdate { viewDidAppear }
        try #require(mounted, "SettingsView must mount before testing later Finder requests")

        _ = try await waitForUIUpdate { requests.pendingRequest == nil }

        try #require(requests.pendingRequest == nil)
        #expect(settings.gainDB == 7)

        // A new request for the same file must also be consumed.
        settings.gainDB = 0
        requests.enqueue(url: url)
        _ = try await waitForUIUpdate { requests.pendingRequest == nil }
        #expect(requests.pendingRequest == nil)
        #expect(settings.gainDB == 7)
    }

    @MainActor
    @Test(arguments: ["plain.clickmic", "plain.json"])
    func importsPlainConfigurationQueuedFromSettingsDrop(fileName: String) async throws {
        let suite = "RemoteMic.ConfigurationDrop.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.completeOnboarding()
        let model = BridgeAppModel(settings: settings)
        let requests = ConfigurationImportRequestStore()
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClickMicConfigurationDropTests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.trashItem(at: directory, resultingItemURL: nil) }
        let source = AppSettings(defaults: try #require(TestUserDefaults(suiteName: "\(suite).source")))
        source.selectedAudioDeviceUID = "synthetic-audio-device"
        source.customMappingEnabled = true
        source.buttonShortcuts[.power] = .init(keyCode: 55, modifierFlags: .command, keyLabel: "⌘")
        let url = directory.appendingPathComponent(fileName)
        try source.exportedConfigurationData().write(to: url)
        let request = requests.enqueue(url: url, source: "settings_drop")
        #expect(request.source == "settings_drop")

        var viewDidAppear = false
        let controller = NSHostingController(rootView: SettingsView(
            model: model,
            configurationImportRequests: requests,
            initialSection: .connection
        ).environmentObject(LocalizationStore(settings: settings))
            .onAppear { viewDidAppear = true })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 772),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        let mounted = try await waitForUIUpdate { viewDidAppear }
        try #require(mounted, "SettingsView must mount before testing the dropped file")

        _ = try await waitForUIUpdate { requests.pendingRequest == nil }
        try #require(requests.pendingRequest == nil)
        #expect(settings.selectedAudioDeviceUID == "synthetic-audio-device")
        #expect(settings.customMappingEnabled)
        #expect(settings.buttonShortcuts[.power]?.keyCode == 55)
    }

    @Test func queuesAndClearsFinderRequests() throws {
        let store = ConfigurationImportRequestStore()
        let url = URL(fileURLWithPath: "/Users/test/settings.CLICKMIC")

        let request = store.enqueue(url: url)

        #expect(request.url == url)
        #expect(request.operationID == 1)
        #expect(request.source == "finder_file")
        #expect(store.pendingRequest == request)

        let dropRequest = store.enqueue(url: url, source: "settings_drop")
        #expect(dropRequest.source == "settings_drop")
        #expect(store.pendingRequest == dropRequest)

        store.clear()

        #expect(store.pendingRequest == nil)
    }

    @MainActor
    @Test func retainsFinderRequestDuringOnboarding() async throws {
        let suite = "ClickMic.FileOpening.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)
        let requests = ConfigurationImportRequestStore()
        let request = requests.enqueue(url: URL(fileURLWithPath: "/Users/test/settings.clickmic"))
        var viewDidAppear = false
        let controller = NSHostingController(rootView: RemoteMicRootView(
            model: model,
            configurationImportRequests: requests,
            setDockIconVisible: { _ in },
            setStatusBarIconVisible: { _ in },
            syncEntryPointVisibility: {}
        ).environmentObject(LocalizationStore(settings: settings))
            .onAppear { viewDidAppear = true })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 772),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        let mounted = try await waitForUIUpdate { viewDidAppear }
        try #require(mounted, "The onboarding view must mount before checking the pending request")

        #expect(!settings.isOnboardingComplete)
        #expect(requests.pendingRequest == request)
        #expect(!settings.customMappingEnabled)
    }

    @MainActor
    private func waitForUIUpdate(until condition: () -> Bool) async throws -> Bool {
        // This deadline bounds a stalled test; it is not a product response-time requirement.
        // All tests share the main queue, so time alone does not show that nothing happens.
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        var turns = 0
        while !condition(), turns < 100 || ContinuousClock.now < deadline {
            // Suspend the test so AppKit and SwiftUI can process the production view updates.
            try await Task.sleep(for: .milliseconds(10))
            turns += 1
        }
        return condition()
    }

    @Test func appInfoRegistersTheSettingsFileType() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let plist = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let declaration = try #require((plist["UTExportedTypeDeclarations"] as? [[String: Any]])?.first)
        let identifier = try #require(declaration["UTTypeIdentifier"] as? String)
        #expect(identifier == "\(AppIdentity.bundleIdentifier).settings")
        let documentTypes = try #require(plist["CFBundleDocumentTypes"] as? [[String: Any]])
        #expect(documentTypes.contains { ($0["LSItemContentTypes"] as? [String]) == [identifier] })
    }
}
