import AppKit
import Metal
import SceneKit
import SwiftUI

extension RemoteModelPose {
    /// The far edge is turned away, so that the keys show how high they are.
    static let keyboard = RemoteModelPose(yaw: 0, pitch: -32)
    /// Further than this, the keys are hard to read.
    static let keyboardLimits = (yaw: -8.0 ... 8.0, pitch: -46.0 ... -14.0)

    func tilted(byX x: Double, y: Double) -> RemoteModelPose {
        let limits = Self.keyboardLimits
        return RemoteModelPose(
            yaw: min(limits.yaw.upperBound, max(limits.yaw.lowerBound, yaw + x * 0.08)),
            pitch: min(limits.pitch.upperBound, max(limits.pitch.lowerBound, pitch + y * 0.2))
        )
    }
}

extension KeyboardPictureContent {
    /// What a key looks like. `down` are the keys that were pressed on the real keyboard and are still seen as down.
    func look(of id: KeyboardKey.ID, hovered: KeyboardKey.ID?, clicked: KeyboardKey.ID?, down: Set<KeyboardKey.ID>)
        -> KeyboardModel3D.Look {
        if down.contains(id) { return .pressed }
        if selected == id || clicked == id { return .selected }
        if hovered == id, onSelect != nil { return .hovered }
        return changed.contains(id) ? .changed : .normal
    }
}

/// A keyboard in 3D. Its keys can be pointed at, clicked and reached with the arrow keys or VoiceOver.
struct KeyboardModelView: View {
    let model: KeyboardModelAsset
    let content: KeyboardPictureContent

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: KeyboardModelHover?

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                if RemoteModelStill.isPreferred {
                    if let image = KeyboardModelStill.image(model, content: content, size: geometry.size) {
                        Image(nsImage: image).accessibilityHidden(true)
                    }
                } else {
                    KeyboardModelSceneRepresentable(
                        model: model, content: content, reduceMotion: reduceMotion, onHover: { hovered = $0 }
                    )
                }
                if let hovered, content.onSelect != nil, let key = content.layout.key(withID: hovered.key) {
                    RemoteModelHoverLabel(text: content.label(key))
                        .alignmentGuide(.leading) { size in
                            -min(max(4, hovered.point.x - size.width / 2), max(4, geometry.size.width - size.width - 4))
                        }
                        // Above the key, or below it where there is no room above.
                        .alignmentGuide(.top) { size in
                            let above = hovered.point.y - size.height - 22
                            return -(above >= 4 ? above : hovered.point.y + 22)
                        }
                        .allowsHitTesting(false)
                        // From one key to the next the label changes at once. A fade would show both texts.
                        .animation(nil, value: hovered.key)
                        .transition(.opacity)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered == nil)
    }
}

struct KeyboardModelHover: Equatable {
    let key: KeyboardKey.ID
    let point: CGPoint
}

private struct KeyboardModelSceneRepresentable: NSViewRepresentable {
    let model: KeyboardModelAsset
    let content: KeyboardPictureContent
    let reduceMotion: Bool
    let onHover: (KeyboardModelHover?) -> Void

    func makeNSView(context: Context) -> KeyboardModelSceneView {
        KeyboardModelSceneView(asset: model, animatesEntrance: !reduceMotion)
    }

    func updateNSView(_ view: KeyboardModelSceneView, context: Context) {
        view.reduceMotion = reduceMotion
        view.onHover = onHover
        view.show(asset: model, content: content)
    }
}

/// Only draws. The view around it handles the pointer and the keyboard.
private final class KeyboardModelCanvas: SCNView {
    override var acceptsFirstResponder: Bool { false }
    override func isAccessibilityElement() -> Bool { false }
}

final class KeyboardModelSceneView: NSView {
    var reduceMotion = false
    var onHover: (KeyboardModelHover?) -> Void = { _ in }

    private(set) var model: KeyboardModel3D
    private(set) var content: KeyboardPictureContent
    private let camera = RemoteModelStudio.makeCamera()
    private let canvas = KeyboardModelCanvas(frame: .zero, options: nil)
    /// Shows the canvas, which is larger, at the right size. See `layOutCanvas`.
    private let stage = NSView()
    private var hoveredKey: KeyboardKey.ID?
    /// The key under the mouse button.
    private var clickedKey: KeyboardKey.ID?
    /// The keys that are down on the model, and since when.
    private var downSince: [KeyboardKey.ID: TimeInterval] = [:]
    /// Those of them that were pressed on the real keyboard.
    private var realKeys: Set<KeyboardKey.ID> = []
    private var dragStart: CGPoint?
    private var isDragging = false
    private var tracking: NSTrackingArea?
    /// VoiceOver holds on to these, so each key keeps the same one.
    private var keyElements: [KeyboardKey.ID: KeyboardModelKeyElement] = [:]

    init(asset: KeyboardModelAsset, animatesEntrance: Bool) {
        model = KeyboardModel3D(asset: asset)
        content = KeyboardPictureContent(layout: asset.layout)
        super.init(frame: .zero)
        wantsLayer = true
        canvas.backgroundColor = .clear
        // Smooth edges, as for the remote: four samples per point, a picture larger than its place,
        // and once nothing moves, the average of several slightly shifted pictures.
        canvas.antialiasingMode = .multisampling4X
        canvas.isJitteringEnabled = true
        // Draws only when something changes, so an open page costs no energy.
        canvas.rendersContinuously = false
        canvas.allowsCameraControl = false
        stage.wantsLayer = true
        stage.addSubview(canvas)
        addSubview(stage)
        install()
        if animatesEntrance {
            turn(to: .keyboard.tilted(byX: 0, y: 90), duration: 0)
            DispatchQueue.main.async { [weak self] in self?.turn(to: .keyboard, duration: 0.7) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func install() {
        let scene = KeyboardModelStudio.makeScene(with: model)
        scene.rootNode.addChildNode(camera)
        canvas.scene = scene
        canvas.pointOfView = camera
        turn(to: .keyboard, duration: 0)
        layOutCanvas()
    }

    func show(asset: KeyboardModelAsset, content: KeyboardPictureContent) {
        self.content = content
        if asset !== model.asset {
            model = KeyboardModel3D(asset: asset)
            hoveredKey = nil
            clickedKey = nil
            downSince = [:]
            realKeys = []
            keyElements = [:]
            onHover(nil)
            install()
        }
        updatePushedKeys()
        updateLooks()
    }

    // MARK: Pressing

    /// Moves the keys down and up, for the mouse as well as for the real keyboard.
    private func updatePushedKeys() {
        let now = ProcessInfo.processInfo.systemUptime
        let shortest = RemoteModelSceneView.shortestPress
        let wanted = clickedKey.map { content.pressed.union([$0]) } ?? content.pressed
        for key in wanted where downSince[key] == nil { downSince[key] = now }
        realKeys.formUnion(content.pressed)
        let released = downSince.filter { !wanted.contains($0.key) }
        for (key, since) in released where now - since >= shortest {
            downSince[key] = nil
            realKeys.remove(key)
        }
        // The next look is needed when the first of the others has been down long enough.
        if let wait = released.filter({ downSince[$0.key] != nil }).map({ shortest - (now - $0.value) }).min() {
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, wait)) { [weak self] in
                self?.updatePushedKeys()
                self?.updateLooks()
            }
        }
        let down = Set(downSince.keys)
        guard down != model.pushed else { return }
        let goesDown = !down.isSubset(of: model.pushed)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = reduceMotion ? 0 : goesDown ? 0.07 : 0.3
        // Down at once, and back up with a little spring.
        SCNTransaction.animationTimingFunction = goesDown
            ? CAMediaTimingFunction(name: .easeOut) : CAMediaTimingFunction(controlPoints: 0.3, 1.7, 0.5, 1)
        model.push(down)
        SCNTransaction.commit()
    }

    /// Presses a key and lets it go, for a press that has no length of its own.
    private func tap(_ key: KeyboardKey.ID) {
        clickedKey = key
        updatePushedKeys()
        clickedKey = nil
        updatePushedKeys()
    }

    private func updateLooks() {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = reduceMotion ? 0 : 0.14
        for key in model.asset.layout.keys {
            let look = content.look(of: key.id, hovered: hoveredKey, clicked: clickedKey, down: realKeys)
            model.setLook(look, for: key.id, accent: .controlAccentColor)
        }
        SCNTransaction.commit()
        // Changes to a shader are not always noticed by a view that draws only when asked.
        canvas.needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        canvas.needsDisplay = true
    }

    private func turn(to pose: RemoteModelPose, duration: TimeInterval) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = reduceMotion ? 0 : duration
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        model.node.simdOrientation = pose.orientation
        SCNTransaction.commit()
    }

    /// The canvas has up to twice the pixels that are shown.
    private func layOutCanvas() {
        stage.frame = bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let pixels = convertToBacking(bounds.size)
        // A keyboard is wide. This is enough for a large window without filling up the memory of the graphics chip.
        let scale = min(2, max(1, (6_000_000 / (pixels.width * pixels.height)).squareRoot()))
        let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        camera.position = KeyboardModelStudio.cameraPosition(for: model.asset, in: size)
        SCNTransaction.commit()
        stage.setBoundsSize(size)
        canvas.frame = NSRect(origin: .zero, size: size)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layOutCanvas()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layOutCanvas()
    }

    /// Where a point of the model's world is seen, in the coordinates of this view.
    func projectPoint(_ point: SCNVector3) -> CGPoint {
        let projected = canvas.projectPoint(point)
        return convert(CGPoint(x: projected.x, y: projected.y), from: canvas)
    }

    func snapshot() -> NSImage { canvas.snapshot() }

    // MARK: Pointer

    override var mouseDownCanMoveWindow: Bool { false }

    /// A click also counts when it brings the window to the front.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        tracking = area
    }

    func key(at point: CGPoint) -> KeyboardKey.ID? {
        canvas.hitTest(convert(point, to: canvas), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            .first.flatMap(model.key(for:))
    }

    private func hover(_ key: KeyboardKey.ID?) {
        guard key != hoveredKey else { return }
        hoveredKey = key
        updateLooks()
        guard content.onSelect != nil else { return }
        (key == nil ? NSCursor.arrow : .pointingHand).set()
        onHover(key.map { KeyboardModelHover(key: $0, point: flippedPoint(of: $0)) })
    }

    /// The middle of a key in SwiftUI's coordinates, where y points down.
    private func flippedPoint(of key: KeyboardKey.ID) -> CGPoint {
        let projected = projectPoint(model.node.convertPosition(model.surfacePoint(of: key), to: nil))
        return CGPoint(x: projected.x, y: bounds.height - projected.y)
    }

    override func mouseMoved(with event: NSEvent) {
        hover(key(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) { hover(nil) }

    override func mouseDown(with event: NSEvent) {
        dragStart = event.locationInWindow
        isDragging = false
        guard content.onSelect != nil else { return }
        clickedKey = key(at: convert(event.locationInWindow, from: nil))
        updatePushedKeys()
        updateLooks()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        let x = event.locationInWindow.x - dragStart.x, y = event.locationInWindow.y - dragStart.y
        guard isDragging || hypot(x, y) > 4 else { return }
        isDragging = true
        clickedKey = nil
        updatePushedKeys()
        updateLooks()
        hover(nil)
        turn(to: .keyboard.tilted(byX: x, y: -y), duration: 0)
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil }
        let pushedKey = clickedKey
        clickedKey = nil
        updatePushedKeys()
        updateLooks()
        if isDragging {
            isDragging = false
            turn(to: .keyboard, duration: 0.6)
            return
        }
        // The key may have moved a little under the pointer, so what counts is where the click began.
        guard dragStart != nil, let pushedKey else { return }
        select(pushedKey)
    }

    private func select(_ id: KeyboardKey.ID) {
        guard let key = content.layout.key(withID: id) else { return }
        content.onSelect?(key)
    }

    private func tapAndSelect(_ key: KeyboardKey.ID) {
        guard content.onSelect != nil else { return }
        tap(key)
        select(key)
    }

    // MARK: Keyboard

    override var acceptsFirstResponder: Bool { content.onSelect != nil }

    override func keyDown(with event: NSEvent) {
        guard content.onSelect != nil, let current = hoveredKey ?? startKey else { return super.keyDown(with: event) }
        switch event.specialKey {
        case .upArrow?: hover(model.asset.neighbor(of: current, x: 0, y: 1))
        case .downArrow?: hover(model.asset.neighbor(of: current, x: 0, y: -1))
        case .leftArrow?: hover(model.asset.neighbor(of: current, x: -1, y: 0))
        case .rightArrow?: hover(model.asset.neighbor(of: current, x: 1, y: 0))
        case .carriageReturn?, .enter?: tapAndSelect(current)
        default:
            if event.charactersIgnoringModifiers == " " { tapAndSelect(current) } else { super.keyDown(with: event) }
        }
    }

    /// Where the arrow keys start.
    private var startKey: KeyboardKey.ID? {
        content.selected.flatMap { content.layout.key(withID: $0)?.id } ?? model.asset.layout.keys.first?.id
    }

    /// Shows where the arrow keys start when the keyboard is reached with the Tab key.
    override func becomeFirstResponder() -> Bool {
        let isFocused = super.becomeFirstResponder()
        if isFocused, NSApp.currentEvent?.type == .keyDown { hover(startKey) }
        return isFocused
    }

    override func resignFirstResponder() -> Bool {
        hover(nil)
        return super.resignFirstResponder()
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }

    override func accessibilityChildren() -> [Any]? {
        guard content.onSelect != nil else { return [] }
        return model.asset.layout.keys.map { key in
            let element = keyElements[key.id] ?? KeyboardModelKeyElement()
            keyElements[key.id] = element
            let text = content.label(key)
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel(text.title)
            element.setAccessibilityValue(text.detail)
            element.setAccessibilitySelected(key.id == content.selected)
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(area(of: key.id))
            element.press = { [weak self] in self?.tapAndSelect(key.id) }
            return element
        }
    }

    /// The part of this view that the top of a key covers.
    private func area(of key: KeyboardKey.ID) -> NSRect {
        let corners = [(-0.5, -0.5), (0.5, -0.5), (-0.5, 0.5), (0.5, 0.5)].map { x, y in
            projectPoint(model.node.convertPosition(model.surfacePoint(of: key, x: x, y: y), to: nil))
        }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return NSRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
}

private final class KeyboardModelKeyElement: NSAccessibilityElement {
    var press: () -> Void = {}

    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }
}

extension KeyboardModelAsset {
    /// The nearest key in a direction, or the same key at the edge of the keyboard.
    /// Left and right stay in the row. Up and down take the key that is most nearly above or below.
    func neighbor(of id: KeyboardKey.ID, x: CGFloat, y: CGFloat) -> KeyboardKey.ID {
        let start = center(of: id), size = keySize(of: id)
        let candidates = layout.keys.compactMap { key -> (KeyboardKey.ID, CGFloat)? in
            guard key.id != id else { return nil }
            let point = center(of: key.id), other = keySize(of: key.id)
            let dx = point.x - start.x, dy = point.y - start.y
            let forward = dx * x + dy * y
            let sideways = abs(x == 0 ? dx : dy)
            // How far the two keys are apart sideways, which is nothing for keys that are above each other.
            let gap = max(0, sideways - (x == 0 ? size.width + other.width : size.height + other.height) / 2)
            guard forward > 4, x == 0 || gap == 0 else { return nil }
            return (key.id, forward + gap * 2 + sideways * 0.2)
        }
        return candidates.min { $0.1 < $1.1 }?.0 ?? id
    }
}

// MARK: - Pictures

/// Pictures of the 3D keyboard, for places where a live view is not possible.
enum KeyboardModelStill {
    private static let device = MTLCreateSystemDefaultDevice()

    static func image(
        _ asset: KeyboardModelAsset, content: KeyboardPictureContent, hovered: KeyboardKey.ID? = nil,
        size: CGSize, scale: CGFloat = 2
    ) -> NSImage? {
        guard let device, size.width >= 1, size.height >= 1 else { return nil }
        let model = KeyboardModel3D(asset: asset)
        for key in asset.layout.keys {
            let look = content.look(of: key.id, hovered: hovered, clicked: nil, down: content.pressed)
            model.setLook(look, for: key.id, accent: .controlAccentColor)
        }
        model.push(content.pressed)
        model.node.simdOrientation = RemoteModelPose.keyboard.orientation
        let pixels = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        return KeyboardModelStudio.picture(of: model, pixels: pixels, device: device).map { NSImage(cgImage: $0, size: size) }
    }
}
