import Foundation

/// Writes the changed keys into the `UserKeyMapping` of every service of a keyboard. Runs on the main thread.
final class KeyboardMapper: KeyboardMapping {
    static let recoveryKey = "clickmic.keyboard-mapping-recovery.v1"

    /// What we did to one service, so that it can be taken back, also after a crash.
    private struct Record: Codable, Equatable {
        /// Entries of others whose keys we took.
        var replaced: [HIDUsageMapping]
        /// Entries that are ours.
        var written: [HIDUsageMapping]
    }

    private struct RecoveryState: Codable {
        let bootSession: String
        /// By registry ID.
        var services: [UInt64: Record]
    }

    private let services: () -> [KeyboardService]
    private let bootSession: String?
    private let canWrite: () -> Bool
    private let writeState: (Data) -> Bool
    private let logger: (String) -> Void
    private var records: [UInt64: Record] = [:]
    private var recoveryAvailable = true
    private var lastLine = ""

    init(
        services: @escaping () -> [KeyboardService] = KeyboardService.system,
        defaults: UserDefaults = .standard,
        bootSession: String? = RemoteNativeKeyMapper.systemBootSession(),
        canWrite: @escaping () -> Bool = { HardwareMappingWriteAuthorization.isAuthorized },
        writeState: ((Data) -> Bool)? = nil,
        logger: @escaping (String) -> Void = AppLogger.shared.write
    ) {
        self.services = services
        self.bootSession = bootSession
        self.canWrite = canWrite
        self.logger = logger
        self.writeState = writeState ?? { data in
            defaults.set(data, forKey: Self.recoveryKey)
            // The record has to be saved before the keyboard is changed.
            return defaults.synchronize() && defaults.data(forKey: Self.recoveryKey) == data
        }
        if let data = defaults.data(forKey: Self.recoveryKey) {
            if let state = try? JSONDecoder().decode(RecoveryState.self, from: data) {
                // Registry IDs mean the same service only until the Mac starts again.
                if state.bootSession == bootSession { records = state.services }
            } else {
                recoveryAvailable = false
            }
        }
    }

    func apply(_ changes: [KeyboardIdentity: [KeyChange]]) -> [KeyboardIdentity: KeyboardMappingState] {
        let found = services()
        var states = changes.mapValues { _ in KeyboardMappingState.notConnected }
        var written: [UInt64] = []
        var failed: [UInt64] = []
        for service in found {
            let wanted = (changes[service.identity] ?? []).map {
                HIDUsageMapping(source: $0.source.rawValue, destination: $0.target.rawValue)
            }
            var accepted = true
            // A keyboard that we never changed and do not change now is left alone.
            if !wanted.isEmpty || records[service.registryID] != nil {
                accepted = set(wanted, on: service)
                if accepted { written.append(service.registryID) } else { failed.append(service.registryID) }
            }
            if changes[service.identity] != nil, states[service.identity] != .failed {
                states[service.identity] = accepted && canWrite() && recoveryAvailable ? .active : .failed
            }
        }
        log(
            "apply", written: written, failed: failed,
            detail: "keyboards=\(changes.count) not_connected=\(states.values.filter { $0 == .notConnected }.count)"
        )
        return states
    }

    func restoreAll() {
        var written: [UInt64] = []
        var failed: [UInt64] = []
        for service in services() where records[service.registryID] != nil {
            if set([], on: service) { written.append(service.registryID) } else { failed.append(service.registryID) }
        }
        guard !written.isEmpty || !failed.isEmpty else { return }
        log("restore", written: written, failed: failed, detail: "pending=\(records.count)")
    }

    /// Gives one service its table: what others have on other keys, and ours. Writes even if it reads the same,
    /// because macOS can forget the delivered table after a reconnect or a wake.
    private func set(_ wanted: [HIDUsageMapping], on service: KeyboardService) -> Bool {
        guard canWrite(), recoveryAvailable, bootSession != nil else { return false }
        let id = service.registryID
        let current = service.readMappings()
        let previous = records[id]
        let others = previous.map { Self.withoutOurs(current, $0) } ?? current
        let taken = Set(wanted.map(\.source))
        let desired = others.filter { !taken.contains($0.source) } + wanted
        let next = wanted.isEmpty ? nil : Record(replaced: others.filter { taken.contains($0.source) }, written: wanted)

        // Until the write is through, the record has to cover the old entries and the new ones.
        let oldSources = Set((previous?.written ?? []).map(\.source))
        records[id] = Record(
            replaced: others.filter { taken.contains($0.source) || oldSources.contains($0.source) },
            written: (previous?.written ?? []).filter { !wanted.contains($0) } + wanted
        )
        guard save() else {
            records[id] = previous
            return false
        }
        guard write(desired, to: service) else {
            if write(current, to: service) {
                records[id] = previous
                _ = save()
            }
            return false
        }
        records[id] = next
        _ = save()
        return true
    }

    /// The table as it would be without us. An entry that another program put on one of our keys stays.
    private static func withoutOurs(_ current: [HIDUsageMapping], _ record: Record) -> [HIDUsageMapping] {
        let ours = Set(record.written.map(\.source))
        let theirs = current.filter { !ours.contains($0.source) || !record.written.contains($0) }
        let kept = Set(theirs.map(\.source))
        return theirs + record.replaced.filter { !kept.contains($0.source) }
    }

    private func write(_ mappings: [HIDUsageMapping], to service: KeyboardService) -> Bool {
        // macOS can drop a whole table with a letter or sign on the left side (see `RemoteVoiceFunctionMapper`).
        // The other entries are written alone first, so that they stay when that happens.
        let others = mappings.filter { !KeyboardUsage(rawValue: $0.source).isCharacter }
        if others.count != mappings.count { _ = service.setMappings(others) }
        guard service.setMappings(mappings) else { return false }
        let order: (HIDUsageMapping, HIDUsageMapping) -> Bool = {
            ($0.source, $0.destination) < ($1.source, $1.destination)
        }
        return service.readMappings().sorted(by: order) == mappings.sorted(by: order)
    }

    private func save() -> Bool {
        guard let bootSession,
              let data = try? JSONEncoder().encode(RecoveryState(bootSession: bootSession, services: records))
        else { return false }
        return writeState(data)
    }

    /// One line for each change, not one for each refresh. Counts, registry IDs and results only.
    private func log(_ phase: String, written: [UInt64], failed: [UInt64], detail: String) {
        func list(_ ids: [UInt64]) -> String {
            ids.isEmpty ? "none" : ids.sorted().map { String(format: "0x%llx", $0) }.joined(separator: ",")
        }
        let reason = !canWrite() ? "write_not_authorized"
            : !recoveryAvailable || bootSession == nil ? "recovery_unavailable" : "readback"
        let line = "KEYBOARD MAPPING phase=\(phase) reason=\(reason) \(detail) " +
            "written=\(list(written)) failed=\(list(failed))"
        let isIdle = written.isEmpty && failed.isEmpty && detail == "keyboards=0 not_connected=0"
        // Having nothing to do is only worth a line after something was done.
        guard line != lastLine, !isIdle || !lastLine.isEmpty else { return }
        lastLine = line
        logger(line)
    }
}
