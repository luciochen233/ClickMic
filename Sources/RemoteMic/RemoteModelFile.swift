import AppKit
import Metal
import SceneKit

/// A key that can be pointed at on the 3D remote. The raw values match `RemoteButton`.
enum RemoteModelKey: String, CaseIterable {
    case power, voice, up, left, ok, right, down, back, home, menu, tv
    case volumeUp = "volume_up"
    case volumeDown = "volume_down"
}

/// What `remote.json` says about the 3D model next to it. All sizes are in millimetres.
///
/// The middle of the remote is the origin, x points to the right, y to its top and z to the viewer.
struct RemoteModelDescription: Decodable, Equatable {
    /// A part of the model that moves on its own. Several keys can share one, like the ends of a bar.
    struct Part: Decodable, Equatable {
        enum Motion: String, Decodable {
            /// Goes straight down.
            case push
            /// Tips towards the key that is pressed.
            case tilt
        }

        /// The name of the node in the model.
        let part: String
        let keys: [String]
        let motion: Motion
        /// How far it goes down.
        let travel: Double
        /// How far it tips, in degrees.
        let tilt: Double?
        /// The hole in the front that the part sinks into. A model with real holes leaves this out.
        let hole: Hole?
    }

    /// Round with a radius, or a bar with round ends that has a width and a height.
    struct Hole: Decodable, Equatable {
        let radius: Double?
        let width: Double?
        let height: Double?
    }

    struct Key: Decodable, Equatable {
        /// The middle of the key on the front.
        let center: [Double]
        let radius: Double
        /// The node that gets darker when the key is down. Without it, the whole part does if it has only this key.
        let face: String?
        /// The node that covers the key and is coloured when the key is highlighted.
        let glow: String?
        /// A picture of the sign, white on clear. It stays white on the coloured key.
        let sign: String?
    }

    static let currentVersion = 1

    let formatVersion: Int
    let id: String
    let model: String
    let size: [Double]
    let parts: [Part]
    let keys: [String: Key]
}

/// Why a folder cannot be used. The raw value is written to the log.
enum RemoteModelProblem: String, Error {
    case missing, tooLarge = "too_large", outsideFolder = "outside_folder", unreadable, version, id, numbers, keys, parts, scale
}

/// A 3D remote that was loaded from a folder and passed every check.
final class RemoteModelAsset {
    let id: String
    let size: SCNVector3
    /// The keys of this remote, always in the same order.
    let keys: [RemoteModelKey]
    let parts: [RemoteModelDescription.Part]
    /// Never shown itself. Each view makes its own copy.
    let template: SCNNode
    let signs: [RemoteModelKey: CGImage]
    private let descriptions: [RemoteModelKey: RemoteModelDescription.Key]

    /// The middle of a key on the front, measured from the middle of the remote.
    func center(of key: RemoteModelKey) -> CGPoint {
        descriptions[key].map { CGPoint(x: $0.center[0], y: $0.center[1]) } ?? .zero
    }

    func radius(of key: RemoteModelKey) -> CGFloat { CGFloat(descriptions[key]?.radius ?? 0) }
    func faceName(of key: RemoteModelKey) -> String? { descriptions[key]?.face }
    func glowName(of key: RemoteModelKey) -> String? { descriptions[key]?.glow }

    /// Reads one folder with a `remote.json` and its model. The folder has the name of the remote.
    init(folder: URL) throws {
        let json = try Self.contents(of: "remote.json", type: "json", in: folder, limit: 256 * 1024)
        let description: RemoteModelDescription
        do { description = try JSONDecoder().decode(RemoteModelDescription.self, from: Data(contentsOf: json)) } catch {
            throw RemoteModelProblem.unreadable
        }
        keys = try Self.check(description, folderName: folder.lastPathComponent)

        let modelURL = try Self.contents(of: description.model, type: "usdz", in: folder, limit: 64 * 1024 * 1024)
        let template = try Self.shapes(in: modelURL)
        try Self.check(template, against: description)
        Self.correctColors(of: template)

        var signs: [RemoteModelKey: CGImage] = [:]
        for key in keys {
            guard let name = description.keys[key.rawValue]?.sign else { continue }
            let url = try Self.contents(of: name, type: "png", in: folder, limit: 4 * 1024 * 1024)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  image.width <= 2048, image.height <= 2048
            else { throw RemoteModelProblem.unreadable }
            signs[key] = image
        }

        id = description.id
        size = SCNVector3(description.size[0], description.size[1], description.size[2])
        parts = description.parts
        descriptions = Dictionary(uniqueKeysWithValues: keys.compactMap { key in
            description.keys[key.rawValue].map { (key, $0) }
        })
        self.template = template
        self.signs = signs
    }

    /// What can be seen in a model file, below one node.
    static func shapes(in url: URL) throws -> SCNNode {
        // A file that is not a model can come back as an empty scene.
        guard let scene = try? SCNScene(url: url, options: nil), !scene.rootNode.childNodes.isEmpty else {
            throw RemoteModelProblem.unreadable
        }
        let template = SCNNode()
        scene.rootNode.childNodes.forEach(template.addChildNode)
        // Only shapes are wanted. The app has its own lights, camera and motion.
        template.enumerateHierarchy { node, _ in
            node.light = nil
            node.camera = nil
            node.removeAllAnimations()
        }
        return template
    }

    /// A file of this folder. A name that leads out of the folder, also through a link, is refused.
    static func contents(of name: String, type: String, in folder: URL, limit: Int) throws -> URL {
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix("."),
              (name as NSString).pathExtension.lowercased() == type
        else { throw RemoteModelProblem.outsideFolder }
        let url = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { throw RemoteModelProblem.missing }
        let resolved = url.resolvingSymlinksInPath()
        guard resolved.deletingLastPathComponent().path == folder.resolvingSymlinksInPath().path else {
            throw RemoteModelProblem.outsideFolder
        }
        guard let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize
        else { throw RemoteModelProblem.unreadable }
        guard size <= limit else { throw RemoteModelProblem.tooLarge }
        return resolved
    }

    /// Everything that can be checked without the model. Returns the keys of the remote.
    private static func check(_ description: RemoteModelDescription, folderName: String) throws -> [RemoteModelKey] {
        guard description.formatVersion == RemoteModelDescription.currentVersion else { throw RemoteModelProblem.version }
        guard description.id == folderName else { throw RemoteModelProblem.id }

        func require(_ value: Double?, in range: ClosedRange<Double>) throws {
            guard let value, value.isFinite, range.contains(value) else { throw RemoteModelProblem.numbers }
        }
        guard description.size.count == 3 else { throw RemoteModelProblem.numbers }
        for side in description.size { try require(side, in: 1 ... 1000) }
        for key in description.keys.values {
            guard key.center.count == 2 else { throw RemoteModelProblem.numbers }
            for (middle, side) in zip(key.center, description.size) { try require(middle, in: -side / 2 ... side / 2) }
            try require(key.radius, in: 0.5 ... 500)
        }
        for part in description.parts {
            try require(part.travel, in: 0 ... 20)
            if part.motion == .tilt { try require(part.tilt, in: 0 ... 45) }
            if let hole = part.hole {
                if hole.radius != nil {
                    try require(hole.radius, in: 0.5 ... 500)
                } else {
                    try require(hole.width, in: 1 ... 1000)
                    try require(hole.height, in: 1 ... 1000)
                }
            }
        }

        // Every key is known, belongs to exactly one part and has a place.
        let used = description.parts.flatMap(\.keys)
        guard !used.isEmpty, Set(used).count == used.count, Set(used) == Set(description.keys.keys),
              used.allSatisfy({ RemoteModelKey(rawValue: $0) != nil })
        else { throw RemoteModelProblem.keys }
        for part in description.parts where part.keys.count > 1 {
            // One colour for a shared part would not tell which of its keys is meant.
            guard part.keys.allSatisfy({ description.keys[$0]?.glow != nil }) else { throw RemoteModelProblem.keys }
        }
        return RemoteModelKey.allCases.filter { used.contains($0.rawValue) }
    }

    /// A model file stores linear colors. The SceneKit of macOS 13 calls them sRGB, which makes the remote dark and blue.
    /// An app that is built for macOS 13, such as the one for Intel Macs, gets this on newer systems too.
    static func correctColors(of template: SCNNode) {
        guard let linear = CGColorSpace(name: CGColorSpace.linearDisplayP3) else { return }
        template.enumerateHierarchy { node, _ in
            for material in node.geometry?.materials ?? [] {
                guard let color = material.diffuse.contents as? NSColor, color.type == .componentBased,
                      let name = color.colorSpace.cgColorSpace?.name,
                      name == CGColorSpace.extendedSRGB || name == CGColorSpace.sRGB else { continue }
                var components = [CGFloat](repeating: 0, count: color.numberOfComponents)
                color.getComponents(&components)
                material.diffuse.contents = CGColor(colorSpace: linear, components: components)
            }
        }
    }

    private static func check(_ template: SCNNode, against description: RemoteModelDescription) throws {
        var names: [String: Int] = [:]
        template.enumerateHierarchy { node, _ in
            if let name = node.name { names[name, default: 0] += 1 }
        }
        let parts = description.parts.map(\.part)
        let wanted = parts + description.keys.values.flatMap { [$0.face, $0.glow].compactMap { $0 } }
        guard Set(parts).count == parts.count, wanted.allSatisfy({ names[$0] == 1 }) else { throw RemoteModelProblem.parts }

        // A model in other units would be a dot or fill the window.
        let (low, high) = template.boundingBox
        for (length, side) in [(high.x - low.x, description.size[0]), (high.y - low.y, description.size[1])] {
            guard (0.8 ... 1.25).contains(Double(length) / side) else { throw RemoteModelProblem.scale }
        }
    }
}

/// The 3D remotes and keyboards: one folder for each, with a `remote.json` or a `keyboard.json` and a model.
///
/// They are not open source, so an app that is built from the source code has none. The downloads have them inside.
/// A remote in the folder of the user is used instead of the one inside the app.
/// Without a folder that can be used, the remote is not shown in 3D.
final class RemoteModelLibrary: @unchecked Sendable {
    static let shared = RemoteModelLibrary(folder: defaultFolder, builtIn: builtInFolder)

    let folders: [URL]
    let log: (String) -> Void
    let lock = NSLock()
    /// What `keyboard(_:)` has read, guarded by `lock` as well.
    var loadedKeyboards: [KeyboardLayoutID: KeyboardModelAsset?] = [:]
    private var loaded: [String: RemoteModelAsset?] = [:]

    init(folder: URL?, builtIn: URL? = nil, log: @escaping (String) -> Void = AppLogger.shared.write) {
        folders = [folder, builtIn].compactMap { $0 }
        self.log = log
    }

    /// Only the app itself uses the folder of the user. Tests and pictures name their own.
    private static var defaultFolder: URL? {
        if let path = ProcessInfo.processInfo.environment["REMOTE_MIC_REMOTES_FOLDER"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        guard Bundle.main.bundleIdentifier == AppIdentity.bundleIdentifier else { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(AppIdentity.dataDirectoryName, isDirectory: true)
            .appendingPathComponent("Remotes", isDirectory: true)
    }

    /// Where scripts/build-app.sh puts the remotes. A test or a picture that names its own folder gets only that one.
    private static var builtInFolder: URL? {
        guard ProcessInfo.processInfo.environment["REMOTE_MIC_REMOTES_FOLDER"] == nil else { return nil }
        return Bundle.main.resourceURL?.appendingPathComponent("Remotes", isDirectory: true)
    }

    /// The 3D remote for a model, or nil if there is none on this Mac.
    /// Without a known remote the RC003 is used, only to point out where the keys are.
    func remote(for model: XiaomiRemoteModel?) -> RemoteModelAsset? {
        let id = (model == .rc001 ? XiaomiRemoteModel.rc001 : .rc003).rawValue
        lock.lock()
        defer { lock.unlock() }
        if let known = loaded[id] { return known }
        let asset = load(id)
        loaded[id] = .some(asset)
        return asset
    }

    /// Reads the files before a page needs them, so that no page has to wait.
    func preload() {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            for model in [XiaomiRemoteModel.rc003, .rc001] { _ = remote(for: model) }
            for id in KeyboardLayoutID.allCases { _ = keyboard(id) }
        }
    }

    private func load(_ id: String) -> RemoteModelAsset? {
        // Without a graphics chip nothing could be drawn.
        guard MTLCreateSystemDefaultDevice() != nil else { return nil }
        for folder in folders {
            let place = folder.appendingPathComponent(id, isDirectory: true)
            guard FileManager.default.fileExists(atPath: place.path) else { continue }
            do {
                let asset = try RemoteModelAsset(folder: place)
                log("REMOTE MODEL id=\(id) result=loaded")
                return asset
            } catch {
                log("REMOTE MODEL id=\(id) result=not_used reason=\((error as? RemoteModelProblem)?.rawValue ?? "unreadable")")
            }
        }
        return nil
    }
}
