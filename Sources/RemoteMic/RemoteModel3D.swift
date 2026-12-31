import AppKit
import Metal
import SceneKit

/// A loaded remote as it is shown: its parts can be pressed and its keys can be highlighted.
final class RemoteModel3D {
    enum Highlight: Equatable {
        case none
        case hovered
        case selected
        /// The key is held down on the real remote.
        case pressed
    }

    /// A part that moves, and where it is when nothing is pressed.
    private struct Part {
        let node: SCNNode
        let rest: SCNVector3
        let keys: [RemoteModelKey]
        let description: RemoteModelDescription.Part
    }

    let remote: RemoteModelAsset
    /// Everything that turns together.
    let node = SCNNode()

    private let front: CGFloat
    private var parts: [Part] = []
    /// Which part a node belongs to. The insides of the holes count as well.
    private var partIndex: [ObjectIdentifier: Int] = [:]
    /// The key, or the end of a shared part, that gets darker when it is down.
    private var faces: [RemoteModelKey: [SCNMaterial]] = [:]
    private var glows: [RemoteModelKey: SCNMaterial] = [:]
    private var highlights: [RemoteModelKey: Highlight] = [:]
    /// The keys that are pushed into the remote.
    private(set) var pushed: Set<RemoteModelKey> = []

    init(remote: RemoteModelAsset) {
        self.remote = remote
        front = CGFloat(remote.size.z) / 2
        let body = remote.template.clone()
        node.addChildNode(body)
        var named: [String: SCNNode] = [:]
        body.enumerateHierarchy { child, _ in
            if let name = child.name { named[name] = child }
            // The colours change, so they must not be shared with another view.
            guard let geometry = child.geometry?.copy() as? SCNGeometry else { return }
            geometry.materials = geometry.materials.map { $0.copy() as! SCNMaterial }
            child.geometry = geometry
        }
        for description in remote.parts {
            guard let part = named[description.part] else { continue }
            // Directly below the remote, so that down always means away from the viewer.
            let place = part.convertTransform(SCNMatrix4Identity, to: node)
            node.addChildNode(part)
            part.transform = place
            partIndex[ObjectIdentifier(part)] = parts.count
            parts.append(Part(
                node: part, rest: part.position,
                keys: description.keys.compactMap(RemoteModelKey.init(rawValue:)), description: description
            ))
        }
        for part in parts {
            for key in part.keys {
                let face = remote.faceName(of: key).flatMap { named[$0] } ?? (part.keys.count == 1 ? part.node : nil)
                let glow = remote.glowName(of: key).flatMap { named[$0] } ?? addCover(to: part.node)
                glows[key] = makeGlow(on: glow)
                face?.enumerateHierarchy { child, _ in
                    guard child.renderingOrder != Order.glows else { return }
                    faces[key, default: []] += child.geometry?.materials ?? []
                }
            }
        }
        let holes = parts.indices.filter { parts[$0].description.hole != nil }
        guard !holes.isEmpty else { return }
        // The holes are cut by drawing order, see `addHole`. A shadow of the front would darken what is inside them.
        body.enumerateHierarchy { child, _ in child.castsShadow = false }
        for part in parts {
            part.node.enumerateHierarchy { child, _ in
                if child.renderingOrder == 0 { child.renderingOrder = Order.keys }
            }
        }
        holes.forEach(addHole)
    }

    // MARK: - Pointing and pressing

    /// The key under a hit on the model. Keys that share a part are told apart by their places.
    func key(for hit: SCNHitTestResult) -> RemoteModelKey? {
        var current: SCNNode? = hit.node
        while let node = current, node !== self.node {
            if let index = partIndex[ObjectIdentifier(node)] {
                let keys = parts[index].keys
                if keys.count == 1 { return keys[0] }
                let point = self.node.convertPosition(hit.worldCoordinates, from: nil)
                func distance(_ key: RemoteModelKey) -> CGFloat {
                    let center = remote.center(of: key)
                    return hypot(CGFloat(point.x) - center.x, CGFloat(point.y) - center.y)
                }
                // Inside a ring there can be another key.
                return remote.keys.first { !keys.contains($0) && distance($0) < remote.radius(of: $0) }
                    ?? keys.min { distance($0) < distance($1) }
            }
            current = node.parent
        }
        return nil
    }

    /// Where a label for the key belongs, in the coordinates of `node`.
    func surfacePoint(of key: RemoteModelKey) -> SCNVector3 {
        let center = remote.center(of: key)
        return SCNVector3(center.x, center.y, front + 1)
    }

    func setHighlight(_ highlight: Highlight, for key: RemoteModelKey, accent: NSColor) {
        guard highlights[key, default: .none] != highlight else { return }
        highlights[key] = highlight
        let color: NSColor
        let strength: CGFloat
        switch highlight {
        case .none: (color, strength) = (accent, 0)
        case .hovered: (color, strength) = (accent, 0.45)
        case .selected: (color, strength) = (accent, 0.95)
        case .pressed: (color, strength) = (.systemOrange, 1)
        }
        if let glow = glows[key] {
            if highlight != .none {
                // The sign stays white on the coloured key.
                glow.emission.contents = remote.signs[key].flatMap { Self.picture(of: $0, on: color) } ?? color
            }
            glow.transparency = strength
        }
    }

    private static func picture(of sign: CGImage, on color: NSColor) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: sign.width, height: sign.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let area = CGRect(x: 0, y: 0, width: sign.width, height: sign.height)
        context.setFillColor(color.cgColor)
        context.fill(area)
        context.draw(sign, in: area)
        return context.makeImage()
    }

    /// Pushes these keys into the remote and lets all others come back up.
    func push(_ keys: Set<RemoteModelKey>) {
        guard keys != pushed else { return }
        pushed = keys
        for part in parts {
            let down = part.keys.filter(keys.contains)
            part.node.position.z = part.rest.z - (down.isEmpty ? 0 : CGFloat(part.description.travel))
            switch part.description.motion {
            case .push:
                // Seen straight from the front, only a smaller and darker face tells that a key is down.
                part.node.scale = down.isEmpty ? SCNVector3(1, 1, 1) : SCNVector3(0.965, 0.965, 1)
            case .tilt:
                // It tips towards the end that is pressed. Opposite ends cancel each other out.
                var x: CGFloat = 0, y: CGFloat = 0
                for key in down {
                    let center = remote.center(of: key)
                    let dx = center.x - CGFloat(part.rest.x), dy = center.y - CGFloat(part.rest.y)
                    let length = max(0.001, hypot(dx, dy))
                    x += dx / length
                    y += dy / length
                }
                let angle = CGFloat(part.description.tilt ?? 0) * .pi / 180
                part.node.eulerAngles = SCNVector3(-y * angle, x * angle, 0)
            }
        }
        for (key, materials) in faces {
            for face in materials { face.multiply.contents = NSColor(white: keys.contains(key) ? 0.68 : 1, alpha: 1) }
        }
    }

    // MARK: - Holes

    private static let holeDepth: CGFloat = 2.6

    /// What is drawn first stays in front. The keys and the inside of a hole come first, then an invisible lid
    /// that keeps the body from being drawn over them. So the hole needs no opening in the body itself.
    private enum Order {
        static let inside = -4, keys = -3, glows = -2, lids = -1
    }

    /// The hole that a part sinks into.
    private func addHole(for index: Int) {
        guard let hole = parts[index].description.hole else { return }
        let geometry: SCNGeometry
        if let radius = hole.radius {
            let cylinder = SCNCylinder(radius: CGFloat(radius), height: Self.holeDepth)
            cylinder.radialSegmentCount = 96
            geometry = cylinder
        } else {
            let width = CGFloat(hole.width ?? 0), height = CGFloat(hole.height ?? 0)
            let round = min(width, height) / 2
            let path = NSBezierPath(
                roundedRect: NSRect(x: -width / 2, y: -height / 2, width: width, height: height), xRadius: round, yRadius: round
            )
            path.flatness = 0.02
            geometry = SCNShape(path: path, extrusionDepth: Self.holeDepth)
        }
        let inside = SCNMaterial()
        inside.lightingModel = .physicallyBased
        inside.diffuse.contents = NSColor(white: 0.02, alpha: 1)
        inside.metalness.contents = 0.0
        inside.roughness.contents = 0.9
        // Only the far walls are drawn, as if one looked into the shape.
        inside.cullMode = .front
        let lid = SCNMaterial()
        lid.colorBufferWriteMask = []
        for (material, order, lift) in [(inside, Order.inside, 0), (lid, Order.lids, 0.012)] as [(SCNMaterial, Int, CGFloat)] {
            let shape = geometry.copy() as! SCNGeometry
            shape.materials = [material]
            let node = SCNNode(geometry: shape)
            node.renderingOrder = order
            node.castsShadow = false
            if geometry is SCNCylinder { node.eulerAngles.x = .pi / 2 }
            let rest = parts[index].rest
            node.position = SCNVector3(rest.x, rest.y, front - Self.holeDepth / 2 + lift)
            partIndex[ObjectIdentifier(node)] = index
            self.node.addChildNode(node)
        }
    }

    // MARK: - Highlights

    /// Covers a whole part, for a model that has no cover of its own for a key.
    private func addCover(to part: SCNNode) -> SCNNode {
        let cover = SCNNode(geometry: part.flattenedClone().geometry)
        cover.position.z = 0.05
        part.addChildNode(cover)
        return cover
    }

    /// Makes a node a coloured layer that is invisible until its key is highlighted.
    private func makeGlow(on glowNode: SCNNode) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = NSColor.black
        material.emission.contents = NSColor.controlAccentColor
        material.transparency = 0
        material.transparencyMode = .aOne
        material.blendMode = .alpha
        material.writesToDepthBuffer = false
        glowNode.enumerateHierarchy { child, _ in
            child.geometry?.materials = [material]
            child.castsShadow = false
            child.renderingOrder = Order.glows
        }
        return material
    }
}

// MARK: - Studio

/// Lights and camera around the remote.
enum RemoteModelStudio {
    static func makeScene(with model: RemoteModel3D) -> SCNScene { makeScene(around: model.node) }

    /// `shadowScale` is half of the longest side that throws shadows, in millimetres, and a little more.
    static func makeScene(around node: SCNNode, shadowScale: CGFloat = 90) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = NSColor.clear
        scene.lightingEnvironment.contents = softboxes
        scene.lightingEnvironment.intensity = 2.1
        scene.rootNode.addChildNode(node)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 420
        key.light?.castsShadow = true
        key.light?.shadowMapSize = CGSize(width: 2048, height: 2048)
        key.light?.shadowSampleCount = 16
        key.light?.shadowRadius = 4
        key.light?.shadowColor = NSColor(white: 0, alpha: 0.45)
        key.light?.orthographicScale = shadowScale
        key.position = SCNVector3(-60, 90, 140)
        key.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(key)
        return scene
    }

    static let fieldOfView: CGFloat = 16

    static func makeCamera() -> SCNNode {
        let node = SCNNode()
        let camera = SCNCamera()
        camera.fieldOfView = fieldOfView
        camera.projectionDirection = .vertical
        camera.zNear = 50
        camera.zFar = 3000
        camera.wantsHDR = false
        node.camera = camera
        return node
    }

    /// How far away the camera has to be to show this many millimetres from top to bottom.
    static func distance(showing height: CGFloat) -> CGFloat {
        height / 2 / tan(fieldOfView / 2 * .pi / 180)
    }

    /// The bright panels that the metal and the keys reflect.
    private static let softboxes: CGImage? = {
        let width = 1024, height = 512
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let colors = [CGColor(gray: 0.10, alpha: 1), CGColor(gray: 0.57, alpha: 1), CGColor(gray: 0.62, alpha: 1)]
        if let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 0.55, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height), options: [])
        }
        func panel(_ rect: CGRect, _ gray: CGFloat, blur: CGFloat) {
            context.saveGState()
            context.setShadow(offset: .zero, blur: blur, color: CGColor(gray: gray, alpha: 1))
            context.setFillColor(CGColor(gray: gray, alpha: 1))
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 18, cornerHeight: 18, transform: nil))
            context.fillPath()
            context.restoreGState()
        }
        panel(CGRect(x: 120, y: 300, width: 190, height: 150), 1, blur: 40)
        panel(CGRect(x: 640, y: 330, width: 260, height: 120), 1, blur: 50)
        panel(CGRect(x: 420, y: 60, width: 120, height: 90), 0.2, blur: 40)
        return context.makeImage()
    }()
}

extension RemoteModelStudio {
    /// The height, in millimetres, that has to fit into a view of this size.
    static func visibleHeight(for remote: RemoteModelAsset, in size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return CGFloat(remote.size.y) }
        let tall = CGFloat(remote.size.y) * 1.07
        let wide = CGFloat(remote.size.x) * 1.35 * size.height / size.width
        return max(tall, wide)
    }

    /// A picture of the model, drawn at twice its size and then made smaller, so that its edges are smooth.
    static func picture(of model: RemoteModel3D, pixels: CGSize, device: MTLDevice) -> CGImage? {
        let camera = makeCamera()
        camera.position = cameraPosition(for: model.remote, in: pixels)
        return picture(of: makeScene(with: model), from: camera, pixels: pixels, device: device)
    }

    static func picture(of scene: SCNScene, from camera: SCNNode, pixels: CGSize, device: MTLDevice) -> CGImage? {
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.scene?.rootNode.addChildNode(camera)
        renderer.pointOfView = camera
        let large = renderer.snapshot(
            atTime: 0, with: CGSize(width: pixels.width * 2, height: pixels.height * 2), antialiasingMode: .multisampling4X
        )
        guard let picture = large.cgImage(forProposedRect: nil, context: nil, hints: nil), let context = CGContext(
            data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(origin: .zero, size: pixels))
        return context.makeImage()
    }

    static func cameraPosition(for remote: RemoteModelAsset, in size: CGSize) -> SCNVector3 {
        SCNVector3(0, 0, distance(showing: visibleHeight(for: remote, in: size)) + CGFloat(remote.size.z) / 2)
    }
}
