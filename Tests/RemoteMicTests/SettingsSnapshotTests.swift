import AppKit
import Foundation
import Testing
@testable import RemoteMic

@Suite("Settings snapshot")
struct SettingsSnapshotTests {
    private func settings() throws -> (AppSettings, () -> Void) {
        let name = "SettingsSnapshotTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        return (AppSettings(defaults: defaults), { defaults.removePersistentDomain(forName: name) })
    }

    @Test func snapshotRestoresExactSettingsWithoutImportFiltering() throws {
        let (current,cleanup) = try settings(); defer { cleanup() }
        let app = CustomApplicationProfile(displayName: "Synthetic",bundleIdentifier: "com.example.synthetic",applicationPath: "")
        current.addCustomApplicationProfile(app)
        current.gainDB = 8
        let before = try current.settingsSnapshot()
        current.gainDB = 3
        current.showDockIcon.toggle()
        try current.applySettingsSnapshot(before)
        #expect(try current.settingsSnapshot() == before)
    }
    @Test func versionTwoSnapshotRestoresBindingsForEveryDeviceExactly() throws {
        let (current, cleanup) = try settings(); defer { cleanup() }
        let first = current.selectedRemoteProfileID, second = UUID()
        current.setBaseBinding(.init(action: .openCodex, shortcut: nil),
            for: .home, trigger: .doubleClick, profileID: first)
        current.setBaseBinding(.init(action: .commandCopy, shortcut: nil),
            for: .menu, trigger: .longPress, profileID: second)
        let before = try current.settingsSnapshot()
        current.unifiedBaseBindings = []
        try current.applySettingsSnapshot(before)
        #expect(try current.settingsSnapshot() == before)
        #expect(current.configuredBaseAction(for: .home, trigger: .doubleClick).action == .openCodex)
    }
}
