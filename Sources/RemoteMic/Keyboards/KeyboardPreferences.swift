import Foundation

/// The make and the model of a keyboard. The same keyboard has another one with a cable than over Bluetooth, if its maker chose so.
struct KeyboardIdentity: Hashable, Codable {
    let vendorID: Int
    let productID: Int
}

/// One key that does something else than what is printed on it.
struct KeyChange: Hashable, Codable {
    let source: KeyboardUsage
    let target: KeyboardUsage
}

/// A keyboard that the person has added.
struct KeyboardProfile: Identifiable, Equatable, Codable {
    var id = UUID()
    let identity: KeyboardIdentity
    /// The name that the keyboard reports. Never written to the log.
    var name: String
    var layout: KeyboardLayoutID
    /// In the order of their keys. Change them with `setTarget`.
    private(set) var changes: [KeyChange] = []

    init(identity: KeyboardIdentity, name: String, layout: KeyboardLayoutID? = nil, changes: [KeyChange] = []) {
        self.identity = identity
        self.name = name
        self.layout = layout ?? .suggested(forName: name)
        self.changes = Self.cleaned(changes)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        identity = try container.decode(KeyboardIdentity.self, forKey: .identity)
        name = String(((try? container.decode(String.self, forKey: .name)) ?? "").prefix(200))
        // A look from a newer version falls back to the plain one.
        layout = (try? container.decode(KeyboardLayoutID.self, forKey: .layout)) ?? .keyboard104
        changes = Self.cleaned((try? container.decode([KeyChange].self, forKey: .changes)) ?? [])
    }

    /// What a key does now. Its own usage if it was not changed.
    func target(of source: KeyboardUsage) -> KeyboardUsage {
        changes.first { $0.source == source }?.target ?? source
    }

    /// The key itself as its target takes the change back.
    mutating func setTarget(_ target: KeyboardUsage, of source: KeyboardUsage) {
        changes = Self.cleaned(changes.filter { $0.source != source } + [KeyChange(source: source, target: target)])
    }

    mutating func resetAll() { changes = [] }

    /// Only known keys, each one once, and none that stays what it is. Values from a file can be anything.
    private static func cleaned(_ changes: [KeyChange]) -> [KeyChange] {
        var seen = Set<KeyboardUsage>()
        return changes.filter {
            $0.source != $0.target && KeyboardKeyCatalog.idsByUsage[$0.source] != nil
                && KeyboardKeyCatalog.isTarget($0.target) && seen.insert($0.source).inserted
        }
        .sorted { $0.source.rawValue < $1.source.rawValue }
    }
}

/// The keyboards that the person has added, and which one the Buttons page shows.
struct KeyboardPreferences: Equatable, Codable {
    var keyboards: [KeyboardProfile] = []
    /// Nil shows the remote.
    var selectedID: UUID?

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // One keyboard that cannot be read does not take the others with it.
        struct Readable: Decodable {
            let profile: KeyboardProfile?
            init(from decoder: Decoder) throws { profile = try? KeyboardProfile(from: decoder) }
        }
        var ids = Set<UUID>(), identities = Set<KeyboardIdentity>()
        keyboards = ((try? container.decode([Readable].self, forKey: .keyboards)) ?? []).compactMap(\.profile).filter {
            ids.insert($0.id).inserted && identities.insert($0.identity).inserted
        }
        selectedID = try? container.decodeIfPresent(UUID.self, forKey: .selectedID)
        if selected == nil { selectedID = nil }
    }

    var selected: KeyboardProfile? { keyboards.first { $0.id == selectedID } }

    func profile(for identity: KeyboardIdentity) -> KeyboardProfile? { keyboards.first { $0.identity == identity } }
}
