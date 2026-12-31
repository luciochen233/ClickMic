import Metal
import SceneKit

/// What `keyboard.json` says about the 3D model next to it. All sizes are in millimetres.
///
/// The keyboard lies flat facing the viewer. Its middle is the origin, x points to the right,
/// y towards the function keys and z to the viewer. One key pitch is 19.05 mm.
///
/// In the model every key is a node `key_<id>` whose position is the middle of the key. Inside it, `cap_<id>`
/// is the keycap and `legend_<id>` the printing on it, which may be missing. Everything else is the body.
struct KeyboardModelDescription: Decodable, Equatable {
    static let currentVersion = 1

    struct Key: Decodable, Equatable {
        /// The middle of the key.
        let center: [Double]
        /// How wide and how high it is.
        let size: [Double]
    }

    let formatVersion: Int
    let id: String
    let model: String
    /// Width, height and depth of the whole keyboard.
    let size: [Double]
    /// How far a key goes down.
    let travel: Double
    let keys: [String: Key]
}

/// A 3D keyboard that was loaded from a folder and passed every check.
final class KeyboardModelAsset {
    let layout: KeyboardLayout
    let size: SCNVector3
    let travel: CGFloat
    /// Never shown itself. Each view makes its own copy.
    let template: SCNNode
    private let descriptions: [String: KeyboardModelDescription.Key]

    /// The middle of a key, measured from the middle of the keyboard.
    func center(of id: KeyboardKey.ID) -> CGPoint {
        descriptions[id].map { CGPoint(x: $0.center[0], y: $0.center[1]) } ?? .zero
    }

    func keySize(of id: KeyboardKey.ID) -> CGSize {
        descriptions[id].map { CGSize(width: $0.size[0], height: $0.size[1]) } ?? .zero
    }

    /// Reads one folder with a `keyboard.json` and its model. The folder has the name of the layout.
    init(folder: URL) throws {
        let json = try RemoteModelAsset.contents(of: "keyboard.json", type: "json", in: folder, limit: 256 * 1024)
        let description: KeyboardModelDescription
        do { description = try JSONDecoder().decode(KeyboardModelDescription.self, from: Data(contentsOf: json)) } catch {
            throw RemoteModelProblem.unreadable
        }
        layout = try Self.check(description, folderName: folder.lastPathComponent)

        let url = try RemoteModelAsset.contents(of: description.model, type: "usdz", in: folder, limit: 64 * 1024 * 1024)
        let template = try RemoteModelAsset.shapes(in: url)
        try Self.check(template, against: description)
        RemoteModelAsset.correctColors(of: template)

        size = SCNVector3(description.size[0], description.size[1], description.size[2])
        travel = CGFloat(description.travel)
        descriptions = description.keys
        self.template = template
    }

    /// Everything that can be checked without the model. Returns the layout that the keyboard is for.
    private static func check(_ description: KeyboardModelDescription, folderName: String) throws -> KeyboardLayout {
        guard description.formatVersion == KeyboardModelDescription.currentVersion else { throw RemoteModelProblem.version }
        guard description.id == folderName, let id = KeyboardLayoutID(rawValue: description.id) else {
            throw RemoteModelProblem.id
        }

        func require(_ value: Double, in range: ClosedRange<Double>) throws {
            guard value.isFinite, range.contains(value) else { throw RemoteModelProblem.numbers }
        }
        guard description.size.count == 3 else { throw RemoteModelProblem.numbers }
        for side in description.size { try require(side, in: 1 ... 1000) }
        try require(description.travel, in: 0 ... 10)
        for key in description.keys.values {
            guard key.center.count == 2, key.size.count == 2 else { throw RemoteModelProblem.numbers }
            for (middle, side) in zip(key.center, description.size) { try require(middle, in: -side / 2 ... side / 2) }
            for (length, side) in zip(key.size, description.size) {
                try require(length, in: 1 ... 500)
                try require(length, in: 0 ... side)
            }
        }

        let layout = KeyboardLayout.layout(id)
        guard Set(description.keys.keys) == Set(layout.keys.map(\.id)) else { throw RemoteModelProblem.keys }
        return layout
    }

    private static func check(_ template: SCNNode, against description: KeyboardModelDescription) throws {
        var named: [String: [SCNNode]] = [:]
        template.enumerateHierarchy { node, _ in
            if let name = node.name { named[name, default: []].append(node) }
        }
        for id in description.keys.keys {
            guard let keys = named["key_\(id)"], keys.count == 1, let caps = named["cap_\(id)"], caps.count == 1 else {
                throw RemoteModelProblem.parts
            }
            let legends = named["legend_\(id)"] ?? []
            // The cap and its printing go down with their key, so they have to be inside it.
            for node in caps + legends {
                var parent = node.parent
                while parent != nil, parent !== keys[0] { parent = parent?.parent }
                guard parent != nil else { throw RemoteModelProblem.parts }
            }
            guard legends.count <= 1 else { throw RemoteModelProblem.parts }
        }

        // A model in other units would be a dot or fill the window.
        let (low, high) = template.boundingBox
        let lengths = [high.x - low.x, high.y - low.y, high.z - low.z]
        for (length, side) in zip(lengths, description.size) {
            guard (0.8 ... 1.25).contains(Double(length) / side) else { throw RemoteModelProblem.scale }
        }
    }
}

extension RemoteModelLibrary {
    /// The 3D keyboard for a layout, or nil if there is none on this Mac.
    func keyboard(_ id: KeyboardLayoutID) -> KeyboardModelAsset? {
        lock.lock()
        defer { lock.unlock() }
        if let known = loadedKeyboards[id] { return known }
        let asset = loadKeyboard(id)
        loadedKeyboards[id] = .some(asset)
        return asset
    }

    private func loadKeyboard(_ id: KeyboardLayoutID) -> KeyboardModelAsset? {
        // Without a graphics chip nothing could be drawn.
        guard MTLCreateSystemDefaultDevice() != nil else { return nil }
        for folder in folders {
            let place = folder.appendingPathComponent(id.rawValue, isDirectory: true)
            guard FileManager.default.fileExists(atPath: place.path) else { continue }
            do {
                let asset = try KeyboardModelAsset(folder: place)
                log("KEYBOARD MODEL id=\(id.rawValue) result=loaded")
                return asset
            } catch {
                let reason = (error as? RemoteModelProblem)?.rawValue ?? "unreadable"
                log("KEYBOARD MODEL id=\(id.rawValue) result=not_used reason=\(reason)")
            }
        }
        return nil
    }
}
