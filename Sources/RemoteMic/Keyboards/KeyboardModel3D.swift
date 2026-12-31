import AppKit
import Metal
import SceneKit

/// A loaded keyboard as it is shown: its keys can be pressed and coloured.
final class KeyboardModel3D {
    enum Look: Equatable {
        case normal
        /// The key does something else now.
        case changed
        case hovered
        case selected
        /// The key is held down on the real keyboard.
        case pressed
    }

    private struct Key {
        let node: SCNNode
        /// Where the key is when it is not down.
        let rest: CGFloat
        /// How far the keycap reaches to the viewer.
        let top: CGFloat
        let cap: [SCNMaterial]
        let legend: [SCNMaterial]
    }

    let asset: KeyboardModelAsset
    /// Everything that turns together.
    let node = SCNNode()

    private var keys: [KeyboardKey.ID: Key] = [:]
    private var ids: [ObjectIdentifier: KeyboardKey.ID] = [:]
    private var looks: [KeyboardKey.ID: Look] = [:]
    private(set) var pushed: Set<KeyboardKey.ID> = []

    init(asset: KeyboardModelAsset) {
        self.asset = asset
        let body = asset.template.clone()
        node.addChildNode(body)
        var named: [String: SCNNode] = [:]
        body.enumerateHierarchy { child, _ in
            if let name = child.name { named[name] = child }
            // The colours change, so they must not be shared with another view or another key.
            guard let geometry = child.geometry?.copy() as? SCNGeometry else { return }
            geometry.materials = geometry.materials.map { $0.copy() as! SCNMaterial }
            child.geometry = geometry
        }
        for id in asset.layout.keys.map(\.id) {
            guard let key = named["key_\(id)"], let cap = named["cap_\(id)"] else { continue }
            // Directly below the keyboard, so that down always means away from the viewer.
            let place = key.convertTransform(SCNMatrix4Identity, to: node)
            node.addChildNode(key)
            key.transform = place
            ids[ObjectIdentifier(key)] = id
            keys[id] = Key(
                node: key, rest: key.position.z, top: key.convertPosition(SCNVector3(0, 0, key.boundingBox.max.z), to: node).z,
                cap: Self.tintable(cap), legend: named["legend_\(id)"].map(Self.tintable) ?? []
            )
        }
    }

    // MARK: - Pointing and pressing

    /// The key under a hit on the model.
    func key(for hit: SCNHitTestResult) -> KeyboardKey.ID? {
        var current: SCNNode? = hit.node
        while let node = current, node !== self.node {
            if let id = ids[ObjectIdentifier(node)] { return id }
            current = node.parent
        }
        return nil
    }

    /// The middle of the top of a key, or a point as far from it as a share of its size, in the coordinates of `node`.
    func surfacePoint(of id: KeyboardKey.ID, x: CGFloat = 0, y: CGFloat = 0) -> SCNVector3 {
        let center = asset.center(of: id), size = asset.keySize(of: id)
        return SCNVector3(center.x + size.width * x, center.y + size.height * y, keys[id]?.top ?? 0)
    }

    func keyNode(_ id: KeyboardKey.ID) -> SCNNode? { keys[id]?.node }

    /// Pushes these keys down and lets all others come back up.
    func push(_ down: Set<KeyboardKey.ID>) {
        for id in down.symmetricDifference(pushed) {
            guard let key = keys[id] else { continue }
            key.node.position.z = key.rest - (down.contains(id) ? asset.travel : 0)
        }
        pushed = down
    }

    // MARK: - Colours

    func look(of id: KeyboardKey.ID) -> Look { looks[id] ?? .normal }

    func setLook(_ look: Look, for id: KeyboardKey.ID, accent: NSColor) {
        guard let key = keys[id], self.look(of: id) != look else { return }
        looks[id] = look
        // How much of the new colour covers the keycap, and how much of it shines without any light.
        let color: NSColor, amount: CGFloat, glow: CGFloat
        switch look {
        case .normal: (color, amount, glow) = (accent, 0, 0)
        case .changed: (color, amount, glow) = (accent, 0.4, 0)
        case .hovered: (color, amount, glow) = (accent, 0.68, 0.06)
        case .selected: (color, amount, glow) = (accent, 1, 0.16)
        case .pressed: (color, amount, glow) = (.systemOrange, 1, 0.16)
        }
        Self.tint(key.cap, color, amount: amount, glow: glow)
        // On a key in full colour the printing is white, whatever its own colour is.
        let isFull = look == .selected || look == .pressed
        Self.tint(key.legend, .white, amount: isFull ? 1 : 0, glow: isFull ? 0.35 : 0)
    }

    /// Colours are mixed while drawing, so that a keycap with a picture works like a plain one,
    /// and the material itself is never changed.
    private static let shader = """
    #pragma arguments
    float3 tintColor;
    float tintAmount;
    float tintGlow;
    #pragma body
    _surface.diffuse.rgb = mix(_surface.diffuse.rgb, tintColor * (1.0 - tintGlow), tintAmount);
    _surface.emission.rgb = mix(_surface.emission.rgb, tintColor * tintGlow, tintAmount);
    """

    private static func tintable(_ node: SCNNode) -> [SCNMaterial] {
        var materials: [SCNMaterial] = []
        node.enumerateHierarchy { child, _ in materials += child.geometry?.materials ?? [] }
        for material in materials {
            material.shaderModifiers = [.surface: shader]
            tint([material], .white, amount: 0, glow: 0)
        }
        return materials
    }

    private static func tint(_ materials: [SCNMaterial], _ color: NSColor, amount: CGFloat, glow: CGFloat) {
        // The shader works with linear colours.
        let srgb = color.usingColorSpace(.sRGB) ?? .white
        func linear(_ value: CGFloat) -> CGFloat { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        let vector = SCNVector3(linear(srgb.redComponent), linear(srgb.greenComponent), linear(srgb.blueComponent))
        for material in materials {
            material.setValue(NSValue(scnVector3: vector), forKey: "tintColor")
            material.setValue(NSNumber(value: Double(amount)), forKey: "tintAmount")
            material.setValue(NSNumber(value: Double(glow)), forKey: "tintGlow")
        }
    }
}

// MARK: - Studio

/// The camera in front of a keyboard, and its lights: those of the remote, turned down, and one from below.
enum KeyboardModelStudio {
    static func makeScene(with model: KeyboardModel3D) -> SCNScene {
        let scene = RemoteModelStudio.makeScene(around: model.node, shadowScale: CGFloat(model.asset.size.x) * 0.6)
        // The flat tops of the keys face the lights. As bright as for the remote, cream keycaps would be plain white.
        scene.lightingEnvironment.intensity = 1.35
        for node in scene.rootNode.childNodes { node.light?.intensity = 290 }
        // The keyboard is seen tilted, so its front side looks down, where hardly any light comes from.
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 260
        fill.position = SCNVector3(0, -160, 100)
        fill.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(fill)
        return scene
    }

    /// Where the camera shows the whole keyboard, however far it is turned, in a view of this size.
    /// It stays there while the keyboard turns, so the keyboard does not grow and shrink.
    static func cameraPosition(for asset: KeyboardModelAsset, in size: CGSize) -> SCNVector3 {
        let aspect = size.width > 0 && size.height > 0 ? size.width / size.height : 3
        let margin: CGFloat = 1.03
        let vertical = tan(RemoteModelStudio.fieldOfView / 2 * .pi / 180) / margin
        let horizontal = vertical * aspect
        var width: CGFloat = 0, high = -CGFloat.infinity, low = CGFloat.infinity
        let limits = RemoteModelPose.keyboardLimits
        for yaw in [limits.yaw.lowerBound, 0, limits.yaw.upperBound] {
            for pitch in [limits.pitch.lowerBound, RemoteModelPose.keyboard.pitch, limits.pitch.upperBound] {
                let turn = RemoteModelPose(yaw: yaw, pitch: pitch).orientation
                for index in 0 ..< 8 {
                    func side(_ bit: Int) -> Float { index & bit == 0 ? -0.5 : 0.5 }
                    let point = turn.act(SIMD3(
                        Float(asset.size.x) * side(1), Float(asset.size.y) * side(2), Float(asset.size.z) * side(4)
                    ))
                    let x = CGFloat(point.x), y = CGFloat(point.y), z = CGFloat(point.z)
                    width = max(width, z + abs(x) / horizontal)
                    high = max(high, y + vertical * z)
                    low = min(low, y - vertical * z)
                }
            }
        }
        // The near edge looks larger than the far one, so the camera is moved a little down.
        return SCNVector3(0, (high + low) / 2, max(width, (high - low) / 2 / vertical))
    }

    static func picture(of model: KeyboardModel3D, pixels: CGSize, device: MTLDevice) -> CGImage? {
        let camera = RemoteModelStudio.makeCamera()
        camera.position = cameraPosition(for: model.asset, in: pixels)
        return RemoteModelStudio.picture(of: makeScene(with: model), from: camera, pixels: pixels, device: device)
    }
}
