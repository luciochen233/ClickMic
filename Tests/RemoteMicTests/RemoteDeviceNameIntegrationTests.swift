import Foundation
import Testing
@testable import RemoteMic

@Suite("Remote device name integration")
struct RemoteDeviceNameIntegrationTests {
    @Test func renamedKnownDeviceCanBeRediscoveredWithoutNameOrServiceAdvertisement() {
        let target = UUID()
        #expect(VoiceRemoteAdmission.decide(
            identifier: target, targetIdentifier: target, advertisesVoiceService: false,
            name: "Office", advertisedName: nil
        ).isAdopted)
        #expect(!VoiceRemoteAdmission.decide(
            identifier: UUID(), targetIdentifier: target, advertisesVoiceService: true,
            name: "MI RC", advertisedName: "MI RC"
        ).isAdopted)
    }

    /// 收紧点：ATVV 是通用服务，「广播语音服务」不再足以证明型号。
    /// App 内置每款遥控器的真机图，没有型号证据就采用等于给未验证设备套上别的型号的图，
    /// 因此新设备必须报出**已验证的型号名**（或已有保存身份，见上一个用例）。
    @Test func newDeviceNeedsAVerifiedModelNameNotJustTheVoiceService() {
        // 已验证型号名（设备自报的出厂名，不受系统改名影响）→ 采用。
        #expect(VoiceRemoteAdmission.decide(
            identifier: UUID(), targetIdentifier: nil, advertisesVoiceService: false,
            name: "Office", advertisedName: "MI RC"
        ).isAdopted)
        // 只有通用语音服务、名字是用户自己起的 → 不采用。
        #expect(!VoiceRemoteAdmission.decide(
            identifier: UUID(), targetIdentifier: nil, advertisesVoiceService: true,
            name: "Office", advertisedName: nil
        ).isAdopted)
        // 既没有服务也没有名字 → 与本桥无关。
        #expect(!VoiceRemoteAdmission.decide(
            identifier: UUID(), targetIdentifier: nil, advertisesVoiceService: false,
            name: "Office", advertisedName: nil
        ).isAdopted)
    }

    @Test func systemNameChangesOnlyTheMatchingProfileAndSurvivesRestart() throws {
        let suite = "RemoteNames.\(UUID())"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let first = settings.registerBluetoothRemote(identifier: UUID())
        let second = settings.registerBluetoothRemote(identifier: UUID())
        settings.updateRemoteProfileModel(first, model: .rc001)
        settings.updateRemoteProfileModel(second, model: .rc001)
        let original = settings.remoteDeviceProfiles
        #expect(settings.updateRemoteProfileSystemName(first, name: "Office"))
        #expect(!settings.updateRemoteProfileSystemName(first, name: "Office"))
        #expect(!settings.updateRemoteProfileSystemName(first, name: nil))
        #expect(!settings.updateRemoteProfileSystemName(first, name: " \n"))
        let restored = AppSettings(defaults: defaults)
        #expect(restored.remoteDeviceProfiles.first { $0.id == first }?.customName == "Office")
        #expect(restored.remoteDeviceProfiles.first { $0.id == second }?.customName == "")
        #expect(restored.remoteDeviceProfiles.map(\.id) == original.map(\.id))
        #expect(restored.remoteDeviceProfiles.map(\.bluetoothIdentifier) == original.map(\.bluetoothIdentifier))
        #expect(restored.remoteDeviceProfiles.actionMappings == original.actionMappings)
        #expect(settings.updateRemoteProfileSystemName(first, name: "MI RC"))
        #expect(settings.remoteDeviceProfiles.first { $0.id == first }?.customName == "")
        #expect(!settings.updateRemoteProfileSystemName(UUID(), name: "Unknown device"))
    }

    @Test func replacingStaleBluetoothIdentifierPreservesTheProfileAndRejectsConflicts() throws {
        let suite = "RemoteIdentity.\(UUID())"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let oldIdentifier = UUID()
        let currentIdentifier = UUID()
        let profileID = settings.registerBluetoothRemote(identifier: oldIdentifier)
        settings.updateRemoteProfileModel(profileID, model: .rc003)
        settings.bindHIDFingerprint("identity-fingerprint", to: profileID)
        settings.updateRemoteProfileSystemName(profileID, name: "Office")
        settings.selectRemoteProfile(profileID)
        let original = try #require(settings.remoteDeviceProfiles.first { $0.id == profileID })
        let originalCount = settings.remoteDeviceProfiles.count

        #expect(settings.replaceBluetoothIdentifier(
            for: profileID,
            with: currentIdentifier
        ) == oldIdentifier)

        let updated = try #require(settings.remoteDeviceProfiles.first { $0.id == profileID })
        #expect(settings.remoteDeviceProfiles.count == originalCount)
        #expect(updated.id == original.id)
        #expect(updated.bluetoothIdentifier == currentIdentifier)
        #expect(updated.hidFingerprint == original.hidFingerprint)
        #expect(updated.model == original.model)
        #expect(updated.customName == original.customName)
        #expect(updated.lastKnownBluetoothName == original.lastKnownBluetoothName)
        #expect(updated.hardwareIdentity == original.hardwareIdentity)
        #expect(settings.selectedRemoteProfileID == profileID)
        #expect(updated.mappings == original.mappings)

        // 已被其他档案占用的 identifier 不能被抢走。
        let otherProfileID = settings.registerBluetoothRemote(identifier: UUID())
        #expect(settings.replaceBluetoothIdentifier(
            for: otherProfileID,
            with: currentIdentifier
        ) == nil)
        #expect(settings.remoteDeviceProfiles.first { $0.id == otherProfileID }?
            .bluetoothIdentifier != currentIdentifier)

        let restored = AppSettings(defaults: defaults)
        #expect(restored.remoteDeviceProfiles.first { $0.id == profileID }?
            .bluetoothIdentifier == currentIdentifier)
        #expect(restored.remoteDeviceProfiles.first { $0.id == profileID }?
            .hidFingerprint == original.hidFingerprint)
        #expect(restored.remoteDeviceProfiles.first { $0.id == profileID }?
            .mappings == original.mappings)
    }
}

private extension Array where Element == RemoteDeviceProfile {
    /// 启动迁移会为旧档案补 `interactionSettings`。名称变更只允许改设备名，
    /// 因此这里比较去掉迁移字段后的完整用户动作载荷。
    var actionMappings: [RemoteDeviceMappings] {
        map { profile in
            var mappings = profile.mappings
            mappings.interactionSettings = nil
            return mappings
        }
    }
}
