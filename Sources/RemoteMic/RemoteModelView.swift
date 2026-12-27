import AppKit
import Metal
import SceneKit
import SwiftUI

extension RemoteModelKey {
    init(_ button: RemoteButton) {
        // Both types use the same raw values; a test keeps them in step.
        self = RemoteModelKey(rawValue: button.rawValue) ?? .ok
    }

    /// Nil for the voice key, which has no action of its own.
    var button: RemoteButton? { RemoteButton(rawValue: rawValue) }
}

/// How the remote is turned, in degrees.
struct RemoteModelPose: Equatable {
    var yaw: Double
    var pitch: Double
    /// How far the remote leans to the left.
    var lean = 0.0

    static let front = RemoteModelPose(yaw: 0, pitch: 0)
    static let resting = RemoteModelPose(yaw: 20, pitch: -10, lean: 3.5)

    /// The remote turns around its own length first. That way it stays upright, and in view, however it is turned.
    var orientation: simd_quatf {
        func turn(_ degrees: Double, _ x: Float, _ y: Float, _ z: Float) -> simd_quatf {
            simd_quatf(angle: Float(degrees * .pi / 180), axis: SIMD3(x, y, z))
        }
        return turn(lean, 0, 0, 1) * turn(pitch, 1, 0, 0) * turn(yaw, 0, 1, 0)
    }

    /// The user can look at the sides, but cannot turn the keys out of sight.
    func turned(byX x: Double, y: Double) -> RemoteModelPose {
        RemoteModelPose(yaw: min(52, max(-52, yaw + x * 0.35)), pitch: min(30, max(-30, pitch + y * 0.3)), lean: lean)
    }
}

/// The remote in 3D. Its keys can be pointed at, clicked and reached with the keyboard or VoiceOver.
struct RemoteModelView: View {
    let remote: RemoteModelAsset
    var pose: RemoteModelPose = .resting
    var selected: RemoteModelKey? = nil
    /// Keys that are held down on the real remote.
    var pressed: Set<RemoteModelKey> = []
    /// The name of a key and what it does now, for the label next to the pointer and for VoiceOver.
    var label: (RemoteModelKey) -> (title: String, detail: String?) = { ($0.rawValue, nil) }
    /// Nil makes the remote a picture that cannot be clicked.
    var onSelect: ((RemoteModelKey) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: RemoteModelHover?

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                if RemoteModelStill.isPreferred {
                    RemoteModelStillView(
                        remote: remote, pose: pose, selected: selected, pressed: pressed, size: geometry.size
                    )
                } else {
                    RemoteModelSceneRepresentable(
                        remote: remote, pose: pose, selected: selected, pressed: pressed,
                        reduceMotion: reduceMotion, label: label, onSelect: onSelect,
                        onHover: { hovered = $0 }
                    )
                }
                if let hovered, onSelect != nil {
                    RemoteModelHoverLabel(text: label(hovered.key))
                        .alignmentGuide(.leading) { size in
                            -min(max(4, hovered.point.x - size.width / 2), max(4, geometry.size.width - size.width - 4))
                        }
                        .alignmentGuide(.top) { size in -max(4, hovered.point.y - size.height - 26) }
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

struct RemoteModelHover: Equatable {
    let key: RemoteModelKey
    let point: CGPoint
}

private struct RemoteModelHoverLabel: View {
    let text: (title: String, detail: String?)

    var body: some View {
        VStack(spacing: 1) {
            Text(text.title).font(.system(size: 12, weight: .semibold))
            if let detail = text.detail, !detail.isEmpty {
                Text(detail).font(.system(size: 12)).foregroundStyle(Color(nsColor: .secondaryLabelColor))
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        // A solid colour. On a see-through material the grey text turns black while the label fades in.
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.primary.opacity(0.12))
        }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .fixedSize()
        .accessibilityHidden(true)
    }
}

// MARK: - Live view

private struct RemoteModelSceneRepresentable: NSViewRepresentable {
    let remote: RemoteModelAsset
    let pose: RemoteModelPose
    let selected: RemoteModelKey?
    let pressed: Set<RemoteModelKey>
    let reduceMotion: Bool
    let label: (RemoteModelKey) -> (title: String, detail: String?)
    let onSelect: ((RemoteModelKey) -> Void)?
    let onHover: (RemoteModelHover?) -> Void

    func makeNSView(context: Context) -> RemoteModelSceneView {
        RemoteModelSceneView(remote: remote, pose: pose, animatesEntrance: !reduceMotion)
    }

    func updateNSView(_ view: RemoteModelSceneView, context: Context) {
        view.reduceMotion = reduceMotion
        view.label = label
        view.onSelect = onSelect
        view.onHover = onHover
        view.show(remote: remote, pose: pose, selected: selected, pressed: pressed)
    }
}

/// Only draws. The view around it handles the pointer and the keyboard.
private final class RemoteModelCanvas: SCNView {
    override var acceptsFirstResponder: Bool { false }
    override func isAccessibilityElement() -> Bool { false }
}

final class RemoteModelSceneView: NSView {
    var reduceMotion = false
    var label: (RemoteModelKey) -> (title: String, detail: String?) = { ($0.rawValue, nil) }
    var onSelect: ((RemoteModelKey) -> Void)?
    var onHover: (RemoteModelHover?) -> Void = { _ in }

    private(set) var model: RemoteModel3D
    private let camera = RemoteModelStudio.makeCamera()
    private let canvas = RemoteModelCanvas(frame: .zero, options: nil)
    /// Shows the canvas, which is larger, at the right size. See `layOutCanvas`.
    private let stage = NSView()
    private var pose: RemoteModelPose
    private var selected: RemoteModelKey?
    private var pressed: Set<RemoteModelKey> = []
    private var hoveredKey: RemoteModelKey?
    /// The key under the mouse button.
    private var clickedKey: RemoteModelKey?
    /// The keys that are down on the model, and since when.
    private var downSince: [RemoteModelKey: TimeInterval] = [:]
    /// Those of them that were pressed on the real remote.
    private var remoteKeys: Set<RemoteModelKey> = []
    private var dragStart: CGPoint?
    private var isDragging = false
    private var tracking: NSTrackingArea?
    /// VoiceOver holds on to these, so each key keeps the same one.
    private var keyElements: [RemoteModelKey: RemoteModelKeyElement] = [:]

    init(remote: RemoteModelAsset, pose: RemoteModelPose, animatesEntrance: Bool) {
        model = RemoteModel3D(remote: remote)
        self.pose = pose
        super.init(frame: .zero)
        wantsLayer = true
        canvas.backgroundColor = .clear
        // Smooth edges: four samples per point, a picture larger than its place (see `layOutCanvas`),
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
            turn(to: pose.turned(byX: -90, y: 0), duration: 0)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.turn(to: self.pose, duration: 0.7)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func install() {
        let scene = RemoteModelStudio.makeScene(with: model)
        scene.rootNode.addChildNode(camera)
        canvas.scene = scene
        canvas.pointOfView = camera
        turn(to: pose, duration: 0)
        layOutCanvas()
    }

    func show(remote: RemoteModelAsset, pose: RemoteModelPose, selected: RemoteModelKey?, pressed: Set<RemoteModelKey>) {
        if remote !== model.remote {
            model = RemoteModel3D(remote: remote)
            hoveredKey = nil
            clickedKey = nil
            downSince = [:]
            remoteKeys = []
            self.selected = nil
            self.pressed = []
            install()
        }
        if pose != self.pose {
            self.pose = pose
            if !isDragging { turn(to: pose, duration: 0.45) }
        }
        guard selected != self.selected || pressed != self.pressed else { return }
        self.selected = selected
        self.pressed = pressed
        updatePushedKeys()
        updateHighlights()
    }

    // MARK: Pressing

    /// Even the shortest press stays down long enough to be seen.
    static let shortestPress: TimeInterval = 0.13

    /// Moves the keys down and up, for the mouse as well as for the real remote.
    private func updatePushedKeys() {
        let now = ProcessInfo.processInfo.systemUptime
        let wanted = clickedKey.map { pressed.union([$0]) } ?? pressed
        for key in wanted where downSince[key] == nil { downSince[key] = now }
        remoteKeys.formUnion(pressed)
        let released = downSince.filter { !wanted.contains($0.key) }
        for (key, since) in released where now - since >= Self.shortestPress {
            downSince[key] = nil
            remoteKeys.remove(key)
        }
        // The next look is needed when the first of the others has been down long enough.
        if let wait = released.filter({ downSince[$0.key] != nil }).map({ Self.shortestPress - (now - $0.value) }).min() {
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, wait)) { [weak self] in
                self?.updatePushedKeys()
                self?.updateHighlights()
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
    private func tap(_ key: RemoteModelKey) {
        clickedKey = key
        updatePushedKeys()
        clickedKey = nil
        updatePushedKeys()
    }

    private func updateHighlights() {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = reduceMotion ? 0 : 0.14
        for key in model.remote.keys {
            let highlight: RemoteModel3D.Highlight = remoteKeys.contains(key) ? .pressed
                : selected == key || clickedKey == key ? .selected
                : hoveredKey == key && onSelect != nil ? .hovered : .none
            model.setHighlight(highlight, for: key, accent: .controlAccentColor)
        }
        SCNTransaction.commit()
    }

    private func turn(to pose: RemoteModelPose, duration: TimeInterval) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = reduceMotion ? 0 : duration
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        model.node.simdOrientation = pose.orientation
        SCNTransaction.commit()
    }

    /// The canvas covers only the middle, where the remote turns, and has up to twice the pixels that are shown.
    private func layOutCanvas() {
        let width = min(bounds.width, (bounds.height * 0.6).rounded(.up))
        stage.frame = NSRect(x: ((bounds.width - width) / 2).rounded(), y: 0, width: width, height: bounds.height)
        guard width > 0, bounds.height > 0 else { return }
        let pixels = convertToBacking(stage.frame.size)
        // Enough for a very large window without filling up the memory of the graphics chip.
        let scale = min(2, max(1, (9_000_000 / (pixels.width * pixels.height)).squareRoot()))
        let size = NSSize(width: width * scale, height: bounds.height * scale)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        camera.position = RemoteModelStudio.cameraPosition(for: model.remote, in: size)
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

    /// The part of this view that the remote can be drawn in.
    var drawnArea: NSRect { stage.frame }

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

    func key(at point: CGPoint) -> RemoteModelKey? {
        canvas.hitTest(convert(point, to: canvas), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            .first.flatMap(model.key(for:))
    }

    private func hover(_ key: RemoteModelKey?) {
        guard key != hoveredKey else { return }
        hoveredKey = key
        updateHighlights()
        guard onSelect != nil else { return }
        (key == nil ? NSCursor.arrow : .pointingHand).set()
        onHover(key.map { RemoteModelHover(key: $0, point: flippedPoint(of: $0)) })
    }

    /// The middle of a key in SwiftUI's coordinates, where y points down.
    private func flippedPoint(of key: RemoteModelKey) -> CGPoint {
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
        guard onSelect != nil else { return }
        clickedKey = key(at: convert(event.locationInWindow, from: nil))
        updatePushedKeys()
        updateHighlights()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        let x = event.locationInWindow.x - dragStart.x, y = event.locationInWindow.y - dragStart.y
        guard isDragging || hypot(x, y) > 4 else { return }
        isDragging = true
        clickedKey = nil
        updatePushedKeys()
        updateHighlights()
        hover(nil)
        turn(to: pose.turned(byX: x, y: -y), duration: 0)
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil }
        let pushedKey = clickedKey
        clickedKey = nil
        updatePushedKeys()
        updateHighlights()
        if isDragging {
            isDragging = false
            turn(to: pose, duration: 0.6)
            return
        }
        // The key may have moved a little under the pointer, so what counts is where the click began.
        guard dragStart != nil, let pushedKey else { return }
        onSelect?(pushedKey)
    }

    private func tapAndSelect(_ key: RemoteModelKey) {
        guard let onSelect else { return }
        tap(key)
        onSelect(key)
    }

    // MARK: Keyboard

    override var acceptsFirstResponder: Bool { onSelect != nil }

    override func keyDown(with event: NSEvent) {
        guard onSelect != nil else { return super.keyDown(with: event) }
        guard let current = hoveredKey ?? startKey else { return super.keyDown(with: event) }
        switch event.specialKey {
        case .upArrow?: hover(current.neighbor(x: 0, y: 1, on: model.remote))
        case .downArrow?: hover(current.neighbor(x: 0, y: -1, on: model.remote))
        case .leftArrow?: hover(current.neighbor(x: -1, y: 0, on: model.remote))
        case .rightArrow?: hover(current.neighbor(x: 1, y: 0, on: model.remote))
        case .carriageReturn?, .enter?: tapAndSelect(current)
        default:
            if event.charactersIgnoringModifiers == " " { tapAndSelect(current) } else { super.keyDown(with: event) }
        }
    }

    /// Where the arrow keys start.
    private var startKey: RemoteModelKey? {
        let keys = model.remote.keys
        return selected.flatMap { keys.contains($0) ? $0 : nil } ?? (keys.contains(.ok) ? .ok : keys.first)
    }

    /// Shows where the arrow keys start when the remote is reached with the Tab key.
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
        guard onSelect != nil else { return [] }
        return model.remote.keys.map { key in
            let element = keyElements[key] ?? RemoteModelKeyElement()
            keyElements[key] = element
            let text = label(key)
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel(text.title)
            element.setAccessibilityValue(text.detail)
            element.setAccessibilitySelected(key == selected)
            element.setAccessibilityParent(self)
            let point = flippedPoint(of: key)
            element.setAccessibilityFrameInParentSpace(
                NSRect(x: point.x - 18, y: bounds.height - point.y - 18, width: 36, height: 36)
            )
            element.press = { [weak self] in
                self?.tapAndSelect(key)
            }
            return element
        }
    }
}

private final class RemoteModelKeyElement: NSAccessibilityElement {
    var press: () -> Void = {}

    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }
}

extension RemoteModelKey {
    /// The nearest key in a direction, or the same key at the edge of the remote.
    func neighbor(x: CGFloat, y: CGFloat, on remote: RemoteModelAsset) -> RemoteModelKey {
        let start = remote.center(of: self)
        let candidates = remote.keys.compactMap { key -> (RemoteModelKey, CGFloat)? in
            guard key != self else { return nil }
            let point = remote.center(of: key)
            let forward = (point.x - start.x) * x + (point.y - start.y) * y
            let sideways = abs((point.x - start.x) * y) + abs((point.y - start.y) * x)
            guard forward > 1, sideways <= forward * 1.6 else { return nil }
            return (key, forward + sideways * 1.5)
        }
        return candidates.min { $0.1 < $1.1 }?.0 ?? self
    }
}

// MARK: - Pictures

/// Pictures of the 3D remote, for places where a live view is not possible.
enum RemoteModelStill {
    /// Set while the app draws its pages into image files. A live 3D view would stay empty there.
    @MainActor static var isPreferred = false

    private static let device = MTLCreateSystemDefaultDevice()

    static func image(
        _ remote: RemoteModelAsset, pose: RemoteModelPose, selected: RemoteModelKey? = nil,
        pressed: Set<RemoteModelKey> = [], size: CGSize, scale: CGFloat = 2
    ) -> NSImage? {
        guard let device, size.width >= 1, size.height >= 1 else { return nil }
        let model = RemoteModel3D(remote: remote)
        for key in remote.keys {
            model.setHighlight(
                pressed.contains(key) ? .pressed : selected == key ? .selected : .none,
                for: key, accent: .controlAccentColor
            )
        }
        model.push(pressed)
        model.node.simdOrientation = pose.orientation
        let pixels = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        return RemoteModelStudio.picture(of: model, pixels: pixels, device: device).map { NSImage(cgImage: $0, size: size) }
    }
}

private struct RemoteModelStillView: View {
    let remote: RemoteModelAsset
    let pose: RemoteModelPose
    let selected: RemoteModelKey?
    let pressed: Set<RemoteModelKey>
    let size: CGSize

    var body: some View {
        if let image = RemoteModelStill.image(remote, pose: pose, selected: selected, pressed: pressed, size: size) {
            Image(nsImage: image).accessibilityHidden(true)
        }
    }
}
