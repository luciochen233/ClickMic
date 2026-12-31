import AppKit
import SceneKit
@testable import RemoteMic

/// A made-up remote of plain cylinders and bars, so that the tests need no model from outside.
enum TestRemote {
    static let library = RemoteModelLibrary(folder: folder, log: { _ in })
    static var rc001: RemoteModelAsset { library.remote(for: .rc001)! }
    static var rc003: RemoteModelAsset { library.remote(for: .rc003)! }

    static var isMadeUp: Bool { realFolder == nil }
    private static let realFolder = ProcessInfo.processInfo.environment["REMOTE_MIC_REMOTES_FOLDER"]

    /// Two remotes in a temporary folder, which is made once for all tests.
    /// To try the tests of the 3D view with real remotes, set REMOTE_MIC_REMOTES_FOLDER to their folder.
    static let folder: URL = {
        if let realFolder { return URL(fileURLWithPath: realFolder) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClickMicTestRemotes-\(UUID().uuidString)")
        for id in ["rc001", "rc003"] { try! write(id: id, to: folder) }
        atexit { try? FileManager.default.removeItem(at: TestRemote.folder) }
        return folder
    }()

    static let size = SCNVector3(40, 150, 10)
    private static let ring: CGFloat = 11

    static func center(of key: RemoteModelKey) -> CGPoint {
        switch key {
        case .power: return CGPoint(x: -10, y: 60)
        case .voice: return CGPoint(x: 10, y: 60)
        case .ok: return CGPoint(x: 0, y: 35)
        case .up: return CGPoint(x: 0, y: 35 + ring)
        case .down: return CGPoint(x: 0, y: 35 - ring)
        case .left: return CGPoint(x: -ring, y: 35)
        case .right: return CGPoint(x: ring, y: 35)
        case .back: return CGPoint(x: -10, y: 10)
        case .volumeUp: return CGPoint(x: 10, y: 10)
        case .home: return CGPoint(x: -10, y: -5)
        case .volumeDown: return CGPoint(x: 10, y: -5)
        case .menu: return CGPoint(x: -10, y: -20)
        case .tv: return CGPoint(x: 10, y: -20)
        }
    }

    /// Writes one remote. A test can change the description first, to see that a mistake is found.
    static func write(id: String, to parent: URL, scale: CGFloat = 1, changing change: (inout [String: Any]) -> Void = { _ in }) throws {
        let folder = parent.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var json = description(id: id)
        change(&json)
        try JSONSerialization.data(withJSONObject: json).write(to: folder.appendingPathComponent("remote.json"))
        try sign().write(to: folder.appendingPathComponent("sign.png"))
        let scene = SCNScene()
        let remote = model()
        remote.scale = SCNVector3(scale, scale, scale)
        scene.rootNode.addChildNode(remote)
        guard scene.write(to: folder.appendingPathComponent("model.usdz"), options: nil, delegate: nil, progressHandler: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private static let alone: [RemoteModelKey] = [.power, .voice, .ok, .back, .home, .menu, .tv]

    private static func description(id: String) -> [String: Any] {
        var parts: [[String: Any]] = alone.map { key in
            var part: [String: Any] = ["part": "button_\(key.rawValue)", "keys": [key.rawValue], "motion": "push", "travel": 1.5]
            if key != .ok { part["hole"] = ["radius": 5.3] }
            return part
        }
        parts.append(["part": "dial", "keys": ["up", "down", "left", "right"], "motion": "tilt", "tilt": 5, "travel": 0.4, "hole": ["radius": 15.3]])
        parts.append(["part": "volume", "keys": ["volume_up", "volume_down"], "motion": "tilt", "tilt": 6, "travel": 0.6, "hole": ["width": 10.6, "height": 25.6]])
        var keys: [String: Any] = [:]
        for key in RemoteModelKey.allCases {
            let center = center(of: key)
            var entry: [String: Any] = ["center": [center.x, center.y], "radius": key == .ok ? 6 : key.isArrow ? 3 : 5]
            // The keys with a part of their own show that a cover can also be left out.
            if !alone.contains(key) { entry["glow"] = "glow_\(key.rawValue)" }
            if key == .home { entry["sign"] = "sign.png"; entry["glow"] = "glow_home" }
            keys[key.rawValue] = entry
        }
        return ["formatVersion": 1, "id": id, "model": "model.usdz", "size": [size.x, size.y, size.z], "parts": parts, "keys": keys]
    }

    private static func model() -> SCNNode {
        let front = CGFloat(size.z) / 2
        let body = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: 0)
        paint(body, white: 0.7)
        let node = SCNNode(geometry: body)
        node.name = "body"
        func add(_ geometry: SCNGeometry, to parent: SCNNode, at place: SCNVector3, named name: String? = nil) {
            paint(geometry, white: 0.03)
            let child = SCNNode(geometry: geometry)
            // Cylinders stand upright. Here they point to the viewer.
            if !(geometry is SCNBox) { child.eulerAngles.x = .pi / 2 }
            child.position = place
            child.name = name
            parent.addChildNode(child)
        }
        func part(_ name: String, at place: CGPoint) -> SCNNode {
            let part = SCNNode()
            part.name = name
            part.position = SCNVector3(place.x, place.y, front)
            node.addChildNode(part)
            return part
        }
        for key in alone {
            let button = part("button_\(key.rawValue)", at: center(of: key))
            add(SCNCylinder(radius: key == .ok ? 6 : 5, height: 3.4), to: button, at: SCNVector3(0, 0, -0.9))
            if key == .home { add(SCNCylinder(radius: 4.9, height: 0.02), to: button, at: SCNVector3(0, 0, 0.85), named: "glow_home") }
        }
        let dial = part("dial", at: center(of: .ok))
        add(SCNTube(innerRadius: 6.3, outerRadius: 15, height: 3.4), to: dial, at: SCNVector3(0, 0, -0.9))
        let volume = part("volume", at: CGPoint(x: 10, y: 2.5))
        add(SCNBox(width: 10, height: 25, length: 3.4, chamferRadius: 0), to: volume, at: SCNVector3(0, 0, -0.9))
        for key in RemoteModelKey.allCases where !alone.contains(key) {
            let place = center(of: key), parent = key.isArrow ? dial : volume
            add(
                SCNCylinder(radius: key.isArrow ? 3 : 4.5, height: 0.02), to: parent,
                at: SCNVector3(place.x - CGFloat(parent.position.x), place.y - CGFloat(parent.position.y), 0.85),
                named: "glow_\(key.rawValue)"
            )
        }
        return node
    }

    private static func paint(_ geometry: SCNGeometry, white: CGFloat) {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = NSColor(white: white, alpha: 1)
        geometry.paint(with: material)
    }

    /// A white dot in the middle of a clear picture.
    private static func sign() throws -> Data {
        let context = CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.setFillColor(.white)
        context?.fillEllipse(in: CGRect(x: 24, y: 24, width: 16, height: 16))
        guard let image = context?.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}

extension SCNGeometry {
    /// Gives every surface of a simple shape its own entry. Older versions of SceneKit crash when they save a shape with
    /// fewer. A box has the most, six. With `elementCount` instead, the crash still came back now and then.
    func paint(with material: SCNMaterial) { materials = Array(repeating: material, count: 6) }
}

private extension RemoteModelKey {
    var isArrow: Bool { [.up, .down, .left, .right].contains(self) }
}
