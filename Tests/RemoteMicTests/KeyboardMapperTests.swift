import Foundation
import Testing
@testable import RemoteMic

/// A service with a stored property and, apart from it, the table that macOS delivers keys by.
final class KeyboardServiceBox {
    let id: UInt64
    let identity: KeyboardIdentity
    var name = "Test Keyboard"
    var isBluetooth = false
    var mappings: [HIDUsageMapping]
    var delivered: [HIDUsageMapping]
    var writes: [[HIDUsageMapping]] = []
    /// Refuses a table that says yes to this.
    var rejects: ([HIDUsageMapping]) -> Bool = { _ in false }
    var beforeWrite: () -> Void = {}

    init(id: UInt64 = 1, identity: KeyboardIdentity = .test, mappings: [HIDUsageMapping] = []) {
        self.id = id
        self.identity = identity
        self.mappings = mappings
        delivered = mappings
    }

    var service: KeyboardService {
        KeyboardService(
            registryID: id, identity: identity, name: name, isBluetooth: isBluetooth,
            readMappings: { [self] in mappings },
            setMappings: { [self] value in
                beforeWrite()
                guard !rejects(value) else { return false }
                writes.append(value)
                mappings = value
                delivered = value
                return true
            }
        )
    }
}

extension KeyboardIdentity {
    static let test = KeyboardIdentity(vendorID: 0x1234, productID: 0x5678)
}

func keyboardTestDefaults() throws -> (defaults: UserDefaults, cleanup: () -> Void) {
    let suite = "KeyboardTests.\(UUID().uuidString)"
    let defaults = try #require(TestUserDefaults(suiteName: suite))
    return (defaults, { defaults.removePersistentDomain(forName: suite) })
}

@Suite("Keyboard mapping and recovery")
struct KeyboardMapperTests {
    private let delete = KeyboardUsage.key(0x4C)
    private let insert = KeyboardUsage.key(0x49)
    private var toGlobe: [KeyboardIdentity: [KeyChange]] { [.test: [KeyChange(source: delete, target: .globe)]] }
    private let ours = HIDUsageMapping(source: 0x0000_0007_0000_004C, destination: 0x0000_00FF_0000_0003)
    /// Caps Lock to Control, as another program could write it.
    private let unrelated = HIDUsageMapping(source: 0x0000_0007_0000_0039, destination: 0x0000_0007_0000_00E0)
    private let theirDelete = HIDUsageMapping(source: 0x0000_0007_0000_004C, destination: 0x0000_0007_0000_002A)

    private func mapper(
        _ boxes: @escaping () -> [KeyboardServiceBox], _ defaults: UserDefaults, boot: String? = "boot-a",
        canWrite: Bool = true, writeState: ((Data) -> Bool)? = nil, logger: @escaping (String) -> Void = { _ in }
    ) -> KeyboardMapper {
        KeyboardMapper(
            services: { boxes().map(\.service) }, defaults: defaults, bootSession: boot,
            canWrite: { canWrite }, writeState: writeState, logger: logger
        )
    }

    @Test func deleteBecomesGlobe() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox()
        #expect(mapper({ [box] }, store.defaults).apply(toGlobe) == [.test: .active])
        #expect(box.writes == [[ours]])
        #expect(box.delivered == [ours])
    }

    @Test func twoKeysSwapped() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox()
        _ = mapper({ [box] }, store.defaults).apply(
            [.test: [KeyChange(source: delete, target: insert), KeyChange(source: insert, target: delete)]]
        )
        #expect(box.delivered == [
            HIDUsageMapping(source: delete.rawValue, destination: insert.rawValue),
            HIDUsageMapping(source: insert.rawValue, destination: delete.rawValue),
        ])
    }

    @Test func entriesOfOthersAreKeptAndRestored() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox(mappings: [unrelated, theirDelete])
        let mapper = mapper({ [box] }, store.defaults)
        _ = mapper.apply(toGlobe)
        #expect(box.delivered == [unrelated, ours])
        _ = mapper.apply(toGlobe)
        mapper.restoreAll()
        #expect(box.delivered == [unrelated, theirDelete])
    }

    @Test func aChangeOfAnotherProgramToOurEntryStays() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox()
        let mapper = mapper({ [box] }, store.defaults)
        _ = mapper.apply(toGlobe)
        box.mappings = [theirDelete]
        mapper.restoreAll()
        #expect(box.mappings == [theirDelete])
    }

    @Test func theNextStartKnowsItsOwnEntriesAfterACrash() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox(mappings: [unrelated, theirDelete])
        _ = mapper({ [box] }, store.defaults).apply(toGlobe)
        // Nothing was taken back. The change is not wanted any more.
        _ = mapper({ [box] }, store.defaults).apply([:])
        #expect(box.delivered == [unrelated, theirDelete])
    }

    @Test func aCrashInTheMiddleOfAWriteLosesNothing() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox(mappings: [theirDelete])
        var saved: Data?
        box.beforeWrite = { saved = saved ?? store.defaults.data(forKey: KeyboardMapper.recoveryKey) }
        _ = mapper({ [box] }, store.defaults).apply(toGlobe)
        // Only the record from before the first write is there, and the device has the new table.
        store.defaults.set(try #require(saved), forKey: KeyboardMapper.recoveryKey)
        mapper({ [box] }, store.defaults).restoreAll()
        #expect(box.delivered == [theirDelete])
    }

    @Test func aRecordOfAnotherBootIsIgnored() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox()
        _ = mapper({ [box] }, store.defaults).apply(toGlobe)
        let writes = box.writes.count
        let next = mapper({ [box] }, store.defaults, boot: "boot-b")
        _ = next.apply([:])
        next.restoreAll()
        #expect(box.writes.count == writes)
    }

    @Test func anUnreadableRecordStopsAllWriting() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        store.defaults.set(Data("broken".utf8), forKey: KeyboardMapper.recoveryKey)
        let box = KeyboardServiceBox()
        let mapper = mapper({ [box] }, store.defaults)
        #expect(mapper.apply(toGlobe) == [.test: .failed])
        mapper.restoreAll()
        #expect(box.writes.isEmpty)
    }

    @Test func nothingIsWrittenIfTheRecordCannotBeSaved() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox()
        #expect(mapper({ [box] }, store.defaults, writeState: { _ in false }).apply(toGlobe) == [.test: .failed])
        #expect(box.writes.isEmpty)
    }

    @Test func nothingIsWrittenWithoutAuthorization() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox()
        let mapper = mapper({ [box] }, store.defaults, canWrite: false)
        #expect(mapper.apply(toGlobe) == [.test: .failed])
        mapper.restoreAll()
        #expect(box.writes.isEmpty)
        #expect(store.defaults.data(forKey: KeyboardMapper.recoveryKey) == nil)
    }

    @Test func everyApplyWritesAgain() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox()
        let mapper = mapper({ [box] }, store.defaults)
        _ = mapper.apply(toGlobe)
        // macOS forgot the delivered table and still shows the property.
        box.delivered = []
        _ = mapper.apply(toGlobe)
        #expect(box.delivered == [ours])
    }

    @Test func oneChangeOrAWholeKeyboardIsTakenBack() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let other = KeyboardIdentity(vendorID: 1, productID: 2)
        let first = KeyboardServiceBox(), second = KeyboardServiceBox(id: 2, identity: other)
        let mapper = mapper({ [first, second] }, store.defaults)
        let two = [KeyChange(source: delete, target: .globe), KeyChange(source: insert, target: .nothing)]
        _ = mapper.apply([.test: two, other: two])
        #expect(mapper.apply([.test: [two[0]], other: two]) == [.test: .active, other: .active])
        #expect(first.delivered == [ours])
        _ = mapper.apply([.test: [two[0]]])
        #expect(second.delivered == [])
        let writes = second.writes.count
        _ = mapper.apply([.test: [two[0]]])
        #expect(second.writes.count == writes)
        mapper.restoreAll()
        #expect(first.delivered == [])
    }

    @Test func aKeyboardWithoutChangesIsNotWritten() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox(mappings: [unrelated])
        let mapper = mapper({ [box] }, store.defaults)
        _ = mapper.apply([:])
        mapper.restoreAll()
        #expect(box.writes.isEmpty)
    }

    @Test func aKeyboardThatIsNotThere() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        #expect(mapper({ [] }, store.defaults).apply(toGlobe) == [.test: .notConnected])
    }

    @Test func allServicesOfAKeyboardHaveToTakeIt() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let good = KeyboardServiceBox(), bad = KeyboardServiceBox(id: 2, mappings: [unrelated])
        let mapper = mapper({ [good, bad] }, store.defaults)
        #expect(mapper.apply(toGlobe) == [.test: .active])
        #expect(good.delivered == [ours])
        #expect(bad.delivered == [unrelated, ours])

        bad.rejects = { $0.contains { $0.destination == 0 } }
        let changed = [KeyboardIdentity.test: [KeyChange(source: delete, target: .nothing)]]
        #expect(mapper.apply(changed) == [.test: .failed])
        // The one that failed has its earlier table back, and it is still known as ours.
        #expect(bad.delivered == [unrelated, ours])
        mapper.restoreAll()
        #expect(good.delivered == [])
        #expect(bad.delivered == [unrelated])
    }

    @Test func aReadBackThatDiffersIsAFailure() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox(mappings: [unrelated])
        let ignoring = KeyboardService(
            registryID: 1, identity: .test, name: "", isBluetooth: false,
            readMappings: { box.mappings }, setMappings: { _ in true }
        )
        let mapper = KeyboardMapper(
            services: { [ignoring] }, defaults: store.defaults, bootSession: "boot-a",
            canWrite: { true }, logger: { _ in }
        )
        #expect(mapper.apply(toGlobe) == [.test: .failed])
    }

    @Test func letterKeysAreWrittenInTwoSteps() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        let box = KeyboardServiceBox()
        let changes = [KeyChange(source: .key(0x04), target: .key(0x05)), KeyChange(source: delete, target: .globe)]
        _ = mapper({ [box] }, store.defaults).apply([.test: changes])
        let letter = HIDUsageMapping(source: 0x0000_0007_0000_0004, destination: 0x0000_0007_0000_0005)
        #expect(box.writes == [[ours], [letter, ours]])
    }

    @Test func aReconnectedKeyboardIsANewService() throws {
        let store = try keyboardTestDefaults()
        defer { store.cleanup() }
        var boxes = [KeyboardServiceBox()]
        var lines: [String] = []
        let mapper = mapper({ boxes }, store.defaults, logger: { lines.append($0) })
        _ = mapper.apply(toGlobe)
        _ = mapper.apply(toGlobe)
        #expect(lines.count == 1)
        boxes = [KeyboardServiceBox(id: 9)]
        #expect(mapper.apply(toGlobe) == [.test: .active])
        #expect(boxes[0].delivered == [ours])
        #expect(lines.count == 2)
        #expect(lines.allSatisfy { !$0.contains("Test Keyboard") })
    }
}
