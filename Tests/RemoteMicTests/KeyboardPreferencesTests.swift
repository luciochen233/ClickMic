import CoreGraphics
import Foundation
import Testing
@testable import RemoteMic

@Suite struct KeyboardLayoutTests {
    @Test(arguments: [(KeyboardLayoutID.keyboard104, 104, CGSize(width: 22.5, height: 6.5)),
                      (.candysign84, 84, CGSize(width: 16, height: 6))])
    func everyKeyIsThereOnceAndNoneOverlap(id: KeyboardLayoutID, count: Int, size: CGSize) {
        let layout = KeyboardLayout.layout(id)
        #expect(layout.id == id)
        #expect(layout.keys.count == count)
        #expect(layout.size == size)
        #expect(Set(layout.keys.map(\.id)).count == count)
        let usages = layout.keys.compactMap(\.usage)
        #expect(Set(usages).count == usages.count)
        for (index, key) in layout.keys.enumerated() {
            for other in layout.keys[(index + 1)...] {
                #expect(!key.frame.insetBy(dx: 0.01, dy: 0.01).intersects(other.frame), "\(key.id) and \(other.id)")
            }
        }
    }

    @Test func theKeysThatOnlyTheKeyboardKnowsHaveNoUsage() {
        #expect(KeyboardLayout.keyboard104.keys.allSatisfy { $0.usage != nil })
        #expect(KeyboardLayout.candysign84.keys.filter { $0.usage == nil }.map(\.id) == ["backlight", "keyboard_fn"])
    }

    @Test func usagesAreTheOnesOfTheHIDStandard() {
        let layout = KeyboardLayout.keyboard104
        let expected: [String: UInt64] = [
            "a": 0x04, "z": 0x1D, "1": 0x1E, "9": 0x26, "0": 0x27, "return": 0x28, "f1": 0x3A, "f12": 0x45,
            "delete_forward": 0x4C, "keypad_1": 0x59, "keypad_9": 0x61, "keypad_0": 0x62, "right_command": 0xE7,
        ]
        for (id, usage) in expected { #expect(layout.key(withID: id)?.usage == .key(usage), "\(id)") }
        #expect(KeyboardUsage.key(0x4C).rawValue == 0x0000_0007_0000_004C)
        #expect(KeyboardUsage.globe.rawValue == RemoteVoiceFunctionMappingPolicy.remoteVoiceKey.destination)
    }

    @Test func aCandysignKeyboardGetsItsOwnLook() {
        #expect(KeyboardLayoutID.suggested(forName: "CANDYSIGN KB1") == .candysign84)
        #expect(KeyboardLayoutID.suggested(forName: "USB Keyboard") == .keyboard104)
    }

    @Test func everyKeyHasANameInTheTexts() {
        let localization = localizationStore(.english)
        for id in KeyboardLayoutID.allCases {
            for key in KeyboardLayout.layout(id).keys {
                let name = localization.keyName(key)
                #expect(!name.isEmpty && !name.contains("keyboards.") && !name.contains("shortcut."), "\(key.id): \(name)")
            }
        }
    }
}

@Suite struct KeyboardPreferencesTests {
    private let delete = KeyboardUsage.key(0x4C)
    private let identity = KeyboardIdentity(vendorID: 0x1234, productID: 0x5678)

    @Test func aKeyCanBecomeGlobeAndGoBack() {
        var profile = KeyboardProfile(identity: identity, name: "Keyboard")
        #expect(profile.target(of: delete) == delete)
        profile.setTarget(.globe, of: delete)
        #expect(profile.changes == [KeyChange(source: delete, target: .globe)])
        profile.setTarget(.nothing, of: delete)
        #expect(profile.target(of: delete) == .nothing)
        profile.setTarget(delete, of: delete)
        #expect(profile.changes.isEmpty)
    }

    @Test func unknownKeysAreNotTaken() {
        var profile = KeyboardProfile(identity: identity, name: "Keyboard")
        profile.setTarget(KeyboardUsage(rawValue: 0x0000_0001_0000_0081), of: delete)
        profile.setTarget(.globe, of: KeyboardUsage(rawValue: 0x0000_000C_0000_00E9))
        #expect(profile.changes.isEmpty)
    }

    @Test func preferencesSurviveSavingAndSkipWhatCannotBeRead() throws {
        var preferences = KeyboardPreferences()
        preferences.keyboards = [KeyboardProfile(
            identity: identity, name: "CANDYSIGN KB1", changes: [KeyChange(source: delete, target: .globe)]
        )]
        preferences.selectedID = preferences.keyboards[0].id
        let data = try JSONEncoder().encode(preferences)
        #expect(try JSONDecoder().decode(KeyboardPreferences.self, from: data) == preferences)

        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var keyboards = try #require(object["keyboards"] as? [[String: Any]])
        keyboards[0]["layout"] = "from_the_future"
        object["keyboards"] = [["id": "broken"]] + keyboards
        let changed = try JSONDecoder().decode(
            KeyboardPreferences.self, from: JSONSerialization.data(withJSONObject: object)
        )
        #expect(changed.keyboards.map(\.layout) == [.keyboard104])
        #expect(changed.keyboards[0].changes == preferences.keyboards[0].changes)
    }

    @Test func settingsAndTheirExportKeepTheKeyboards() throws {
        let first = "KeyboardPreferencesTests.\(UUID().uuidString)", second = first + ".second"
        defer { [first, second].forEach(TestUserDefaults.cleanupForTesting) }
        let settings = AppSettings(defaults: try #require(TestUserDefaults(suiteName: first)))
        settings.keyboards.keyboards = [KeyboardProfile(
            identity: identity, name: "Keyboard", changes: [KeyChange(source: delete, target: .globe)]
        )]
        #expect(AppSettings(defaults: try #require(TestUserDefaults(suiteName: first))).keyboards == settings.keyboards)

        let other = AppSettings(defaults: try #require(TestUserDefaults(suiteName: second)))
        try other.importConfiguration(from: settings.exportedConfigurationData())
        #expect(other.keyboards == settings.keyboards)
    }
}
