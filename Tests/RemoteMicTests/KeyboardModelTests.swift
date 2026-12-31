import AppKit
import SceneKit
import Testing
@testable import RemoteMic

/// A made-up keyboard of plain boxes for every key of the 104-key layout.
/// Its keycaps alternate between dark with light printing and cream with dark printing.
private enum TestKeyboard {
    static let pitch = 19.05
    static let id = KeyboardLayoutID.keyboard104
    static let layout = KeyboardLayout.layout(id)
    static let size = SCNVector3(layout.size.width * pitch + 8, layout.size.height * pitch + 8, 20)

    static let folder: URL = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClickMicTestKeyboard-\(UUID().uuidString)")
        try! write(to: folder)
        atexit { try? FileManager.default.removeItem(at: TestKeyboard.folder) }
        return folder
    }()

    static let asset = RemoteModelLibrary(folder: folder, log: { _ in }).keyboard(id)!

    static func center(of key: KeyboardKey) -> CGPoint {
        CGPoint(
            x: (key.frame.midX - layout.size.width / 2) * pitch,
            y: (layout.size.height / 2 - key.frame.midY) * pitch
        )
    }

    static func capSize(of key: KeyboardKey) -> CGSize {
        CGSize(width: key.frame.width * pitch - 1, height: key.frame.height * pitch - 1)
    }

    static func write(
        to parent: URL, changing change: (inout [String: Any]) -> Void = { _ in }, spoilingModel spoil: (SCNNode) -> Void = { _ in }
    ) throws {
        let folder = parent.appendingPathComponent(id.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var keys: [String: Any] = [:]
        for key in layout.keys {
            let place = center(of: key), size = capSize(of: key)
            keys[key.id] = ["center": [place.x, place.y], "size": [size.width, size.height]]
        }
        var json: [String: Any] = [
            "formatVersion": 1, "id": id.rawValue, "model": "model.usdz",
            "size": [size.x, size.y, size.z], "travel": 2.4, "keys": keys,
        ]
        change(&json)
        try JSONSerialization.data(withJSONObject: json).write(to: folder.appendingPathComponent("keyboard.json"))
        let scene = SCNScene()
        let keyboard = model()
        spoil(keyboard)
        scene.rootNode.addChildNode(keyboard)
        guard scene.write(to: folder.appendingPathComponent("model.usdz"), options: nil, delegate: nil, progressHandler: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private static func box(_ width: CGFloat, _ height: CGFloat, _ depth: CGFloat, chamfer: CGFloat, white: CGFloat) -> SCNBox {
        let box = SCNBox(width: width, height: height, length: depth, chamferRadius: chamfer)
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = NSColor(srgbRed: white, green: white, blue: white * 0.94, alpha: 1)
        material.roughness.contents = 0.55
        material.metalness.contents = 0.0
        box.materials = [material]
        return box
    }

    /// The body is 12 mm thick in the middle of the depth of 20, and the caps reach to the front.
    private static func model() -> SCNNode {
        let body = SCNNode(geometry: box(CGFloat(size.x), CGFloat(size.y), 10, chamfer: 2, white: 0.45))
        body.position.z = -5
        let keyboard = SCNNode()
        keyboard.name = "keyboard"
        keyboard.addChildNode(body)
        for (index, key) in layout.keys.enumerated() {
            let place = center(of: key), size = capSize(of: key)
            let isDark = index % 2 == 0 || key.id == "space"
            let node = SCNNode()
            node.name = "key_\(key.id)"
            node.position = SCNVector3(place.x, place.y, 5)
            let cap = SCNNode(geometry: box(size.width, size.height, 10, chamfer: 1.5, white: isDark ? 0.13 : 0.9))
            cap.name = "cap_\(key.id)"
            node.addChildNode(cap)
            if key.id != "space" {
                let legend = SCNNode(geometry: box(5, 7, 0.1, chamfer: 0, white: isDark ? 0.85 : 0.15))
                legend.name = "legend_\(key.id)"
                legend.position.z = 5.05
                node.addChildNode(legend)
            }
            keyboard.addChildNode(node)
        }
        return keyboard
    }
}

private func content(
    selected: String? = nil, pressed: Set<String> = [], changed: Set<String> = [], onSelect: ((KeyboardKey) -> Void)? = nil
) -> KeyboardPictureContent {
    KeyboardPictureContent(
        layout: TestKeyboard.layout, selected: selected, pressed: pressed, changed: changed,
        label: { ("Key \($0.id)", "Action") }, onSelect: onSelect
    )
}

@MainActor
private func makeView(_ size: CGSize = CGSize(width: 1000, height: 340), in window: NSWindow? = nil) -> KeyboardModelSceneView {
    let view = KeyboardModelSceneView(asset: TestKeyboard.asset, animatesEntrance: false)
    view.reduceMotion = true
    view.frame = NSRect(origin: .zero, size: size)
    window?.contentView = view
    return view
}

@MainActor
private func makeWindow() -> NSWindow {
    NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 340), styleMask: .borderless, backing: .buffered, defer: false)
}

@MainActor
private func point(_ key: String, in view: KeyboardModelSceneView) -> CGPoint {
    view.projectPoint(view.model.node.convertPosition(view.model.surfacePoint(of: key), to: nil))
}

@MainActor
private func mouse(_ type: NSEvent.EventType, at point: CGPoint, in view: KeyboardModelSceneView) throws {
    let event = try #require(NSEvent.mouseEvent(
        with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
        windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
    ))
    switch type {
    case .leftMouseDown: view.mouseDown(with: event)
    case .leftMouseDragged: view.mouseDragged(with: event)
    default: view.mouseUp(with: event)
    }
}

@Suite("3D keyboard")
struct KeyboardModelTests {
    @MainActor @Test(arguments: [CGSize(width: 1000, height: 340), CGSize(width: 560, height: 200)])
    func clicksReachTheKeyUnderThePointer(size: CGSize) throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let window = makeWindow()
        let view = makeView(size, in: window)
        view.frame = NSRect(origin: .zero, size: size)
        var clicked: [String] = []
        view.show(asset: TestKeyboard.asset, content: content { clicked.append($0.id) })
        _ = view.snapshot()
        for key in TestKeyboard.layout.keys {
            let place = point(key.id, in: view)
            #expect(view.key(at: place) == key.id)
            try mouse(.leftMouseDown, at: place, in: view)
            try mouse(.leftMouseUp, at: place, in: view)
        }
        #expect(clicked == TestKeyboard.layout.keys.map(\.id))
        #expect(view.key(at: NSPoint(x: 2, y: 2)) == nil)
    }

    @MainActor @Test func turningTheKeyboardIsNotAClickAndItTurnsBack() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let window = makeWindow()
        let view = makeView(in: window)
        view.show(asset: TestKeyboard.asset, content: content { _ in Issue.record("A drag must not choose a key") })
        let resting = view.model.node.simdOrientation.vector
        let start = point("g", in: view)
        try mouse(.leftMouseDown, at: start, in: view)
        try mouse(.leftMouseDragged, at: CGPoint(x: start.x + 300, y: start.y + 300), in: view)
        #expect(simd_distance(view.model.node.simdOrientation.vector, resting) > 0.05)
        try mouse(.leftMouseUp, at: CGPoint(x: start.x + 300, y: start.y + 300), in: view)
        #expect(simd_distance(view.model.node.simdOrientation.vector, resting) < 0.001)
    }

    /// At rest and turned as far as it goes, no corner of the keyboard is cut off, and it uses the room.
    @MainActor @Test(arguments: [CGSize(width: 560, height: 200), CGSize(width: 1000, height: 340), CGSize(width: 1200, height: 460)])
    func theKeyboardStaysInView(size: CGSize) {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let asset = TestKeyboard.asset
        let limits = RemoteModelPose.keyboardLimits
        var poses = [RemoteModelPose.keyboard]
        for x in [-5000.0, 0, 5000] {
            for y in [-5000.0, 0, 5000] { poses.append(RemoteModelPose.keyboard.tilted(byX: x, y: y)) }
        }
        var widest: CGFloat = 0
        for pose in poses {
            #expect(limits.yaw.contains(pose.yaw) && limits.pitch.contains(pose.pitch))
            let view = makeView(size)
            view.model.node.simdOrientation = pose.orientation
            // Positions are only up to date once a picture has been drawn.
            _ = view.snapshot()
            for index in 0 ..< 8 {
                func side(_ bit: Int) -> CGFloat { index & bit == 0 ? -0.5 : 0.5 }
                let corner = SCNVector3(CGFloat(asset.size.x) * side(1), CGFloat(asset.size.y) * side(2), CGFloat(asset.size.z) * side(4))
                let place = view.projectPoint(view.model.node.convertPosition(corner, to: nil))
                #expect(view.bounds.contains(place), "\(pose) \(corner) lands at \(place)")
                widest = max(widest, abs(place.x - size.width / 2) * 2)
            }
        }
        #expect(widest > size.width * 0.9)
    }

    @Test func pressingMovesOnlyThatKey() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let model = KeyboardModel3D(asset: TestKeyboard.asset)
        func heights() throws -> [String: CGFloat] {
            try Dictionary(uniqueKeysWithValues: TestKeyboard.layout.keys.map {
                ($0.id, try #require(model.keyNode($0.id)).position.z)
            })
        }
        let rest = try heights()
        model.push(["delete_forward"])
        var expected = rest
        expected["delete_forward"] = rest["delete_forward"]! - 2.4
        let down = try heights()
        #expect(down.allSatisfy { abs($0.value - expected[$0.key]!) < 0.001 })
        model.push([])
        #expect(try heights() == rest)
    }

    @Test func theLookOfAKeyFollowsWhatHappensToIt() {
        let clickable = content(selected: "a", changed: ["a", "b", "c", "d"]) { _ in }
        func look(_ id: String) -> KeyboardModel3D.Look {
            clickable.look(of: id, hovered: "b", clicked: nil, down: ["c"])
        }
        #expect(look("a") == .selected && look("b") == .hovered && look("c") == .pressed)
        #expect(look("d") == .changed && look("e") == .normal)
        // A picture that cannot be clicked has nothing under the pointer.
        #expect(content().look(of: "b", hovered: "b", clicked: nil, down: []) == .normal)
    }

    /// Every look can be told from the others on dark and on cream keycaps, and the old colour comes back.
    @MainActor @Test func looksShowUpOnTheKeysAndGoAwayAgain() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let size = CGSize(width: 1000, height: 340)
        let model = KeyboardModel3D(asset: TestKeyboard.asset)
        model.node.simdOrientation = RemoteModelPose.keyboard.orientation
        let view = makeView(size)
        _ = view.snapshot()
        /// The colour of a keycap beside its printing.
        func color(_ id: String) throws -> NSColor {
            let picture = NSBitmapImageRep(cgImage: try #require(KeyboardModelStudio.picture(of: model, pixels: size, device: device)))
            let place = view.projectPoint(view.model.node.convertPosition(view.model.surfacePoint(of: id, x: 0.3), to: nil))
            return try #require(picture.colorAt(x: Int(place.x), y: Int(size.height - place.y))?.usingColorSpace(.sRGB))
        }
        func distance(_ a: NSColor, _ b: NSColor) -> CGFloat {
            abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent)
        }
        let ids = TestKeyboard.layout.keys.map(\.id)
        for id in ["q", "w"] {
            #expect(ids.contains(id))
            let plain = try color(id)
            var seen = [plain]
            for look in [KeyboardModel3D.Look.changed, .hovered, .selected, .pressed] {
                model.setLook(look, for: id, accent: .systemBlue)
                let now = try color(id)
                for earlier in seen { #expect(distance(now, earlier) > 0.12, "\(id) \(look) \(now) \(earlier)") }
                seen.append(now)
            }
            #expect(seen[3].blueComponent > 0.7 && seen[3].redComponent < 0.35, "selected is \(seen[3])")
            #expect(seen[4].redComponent > 0.8 && seen[4].blueComponent < 0.35, "pressed is \(seen[4])")
            model.setLook(.normal, for: id, accent: .systemBlue)
            #expect(distance(try color(id), plain) < 0.02)
        }
    }

    @MainActor @Test func theViewFollowsTheRealKeyboard() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let view = makeView()
        view.show(asset: TestKeyboard.asset, content: content(selected: "home", pressed: ["a"], changed: ["b"]))
        #expect(view.model.pushed == ["a"])
        #expect(view.model.look(of: "a") == .pressed && view.model.look(of: "home") == .selected)
        #expect(view.model.look(of: "b") == .changed)
        // A very short press is still seen.
        view.show(asset: TestKeyboard.asset, content: content())
        #expect(view.model.pushed == ["a"])
        for _ in 0 ..< 100 where !view.model.pushed.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(view.model.pushed.isEmpty)
        #expect(view.model.look(of: "a") == .normal && view.model.look(of: "b") == .normal)
    }

    @Test func arrowKeysMoveBetweenNeighbours() {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let asset = TestKeyboard.asset
        #expect(asset.neighbor(of: "g", x: 1, y: 0) == "h")
        #expect(asset.neighbor(of: "g", x: -1, y: 0) == "f")
        #expect(asset.neighbor(of: "g", x: 0, y: 1) == "t")
        #expect(asset.neighbor(of: "g", x: 0, y: -1) == "b")
        #expect(asset.neighbor(of: "backslash", x: 1, y: 0) == "delete_forward")
        #expect(asset.neighbor(of: "space", x: 0, y: -1) == "space")
        #expect(asset.neighbor(of: "escape", x: -1, y: 0) == "escape")
        var reached: Set<String> = ["escape"], queue = ["escape"]
        while let id = queue.popLast() {
            for (x, y) in [(0, 1), (0, -1), (1, 0), (-1, 0)] as [(CGFloat, CGFloat)] {
                let next = asset.neighbor(of: id, x: x, y: y)
                if reached.insert(next).inserted { queue.append(next) }
            }
        }
        #expect(reached == Set(TestKeyboard.layout.keys.map(\.id)))
    }

    @MainActor @Test func theKeysOfTheMacChooseAKey() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let view = makeView()
        var clicked: [String] = []
        view.show(asset: TestKeyboard.asset, content: content(selected: "g") { clicked.append($0.id) })
        for (code, characters) in [(124, "\u{F703}"), (36, "\r"), (123, "\u{F702}"), (49, " ")] as [(UInt16, String)] {
            view.keyDown(with: try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            )))
        }
        #expect(clicked == ["h", "g"])
    }

    /// VoiceOver sees one button per key, and pressing it does the same as a click.
    @MainActor @Test func voiceOverCanUseEveryKey() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let view = makeView()
        view.show(asset: TestKeyboard.asset, content: content())
        #expect(view.accessibilityChildren()?.isEmpty == true)
        var clicked: [String] = []
        view.show(asset: TestKeyboard.asset, content: content { clicked.append($0.id) })
        let children = try #require(view.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(children.map { $0.accessibilityLabel() } == TestKeyboard.layout.keys.map { "Key \($0.id)" })
        #expect(children.allSatisfy { $0.accessibilityValue() as? String == "Action" })
        for child in children { #expect(child.accessibilityPerformPress()) }
        #expect(clicked == TestKeyboard.layout.keys.map(\.id))
        let again = try #require(view.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(zip(children, again).allSatisfy { $0 === $1 })
    }
}

// MARK: - Files

@Suite("Files of the 3D keyboard")
struct KeyboardModelFileTests {
    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }

    private func expectProblem(
        _ problem: RemoteModelProblem, changing change: (inout [String: Any]) -> Void = { _ in },
        spoilingModel: (SCNNode) -> Void = { _ in }, spoiling spoil: (URL) throws -> Void = { _ in },
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClickMicKeyboardFiles-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try TestKeyboard.write(to: folder, changing: change, spoilingModel: spoilingModel)
        try spoil(folder.appendingPathComponent("keyboard104"))
        let lines = Lines()
        let library = RemoteModelLibrary(folder: folder, log: lines.add)
        #expect(library.keyboard(.keyboard104) == nil, sourceLocation: sourceLocation)
        #expect(library.keyboard(.keyboard104) == nil, sourceLocation: sourceLocation)
        #expect(
            lines.all == ["KEYBOARD MODEL id=keyboard104 result=not_used reason=\(problem.rawValue)"],
            sourceLocation: sourceLocation
        )
    }

    @Test func aCompleteKeyboardIsLoadedOnce() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let lines = Lines()
        let library = RemoteModelLibrary(folder: TestKeyboard.folder, log: lines.add)
        let asset = try #require(library.keyboard(.keyboard104))
        #expect(library.keyboard(.keyboard104) === asset)
        #expect(lines.all == ["KEYBOARD MODEL id=keyboard104 result=loaded"])
        #expect(asset.layout.keys.count == 104 && asset.travel == 2.4)
        let delete = try #require(asset.layout.key(withID: "delete_forward"))
        #expect(abs(asset.center(of: delete.id).x - TestKeyboard.center(of: delete).x) < 0.001)
        #expect(asset.keySize(of: delete.id) == TestKeyboard.capSize(of: delete))
    }

    @Test func withoutAFolderThereIsNoKeyboard() {
        let lines = Lines()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("ClickMicNoKeyboards-\(UUID().uuidString)")
        for library in [RemoteModelLibrary(folder: nil, log: lines.add), RemoteModelLibrary(folder: missing, log: lines.add)] {
            for id in KeyboardLayoutID.allCases { #expect(library.keyboard(id) == nil) }
        }
        #expect(lines.all.isEmpty)
    }

    @Test func theFolderOfTheUserComesBeforeTheKeyboardInTheApp() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let own = FileManager.default.temporaryDirectory.appendingPathComponent("ClickMicOwnKeyboard-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: own) }
        try TestKeyboard.write(to: own, changing: { $0["travel"] = 3 })
        let builtIn = TestKeyboard.folder
        #expect(RemoteModelLibrary(folder: own, builtIn: builtIn, log: { _ in }).keyboard(.keyboard104)?.travel == 3)
        try Data("{".utf8).write(to: own.appendingPathComponent("keyboard104/keyboard.json"))
        #expect(RemoteModelLibrary(folder: own, builtIn: builtIn, log: { _ in }).keyboard(.keyboard104)?.travel == 2.4)
    }

    @Test func missingAndBrokenFilesAreFound() throws {
        try expectProblem(.missing, spoiling: { try FileManager.default.removeItem(at: $0.appendingPathComponent("keyboard.json")) })
        try expectProblem(.missing, spoiling: { try FileManager.default.removeItem(at: $0.appendingPathComponent("model.usdz")) })
        try expectProblem(.unreadable, spoiling: { try Data("{".utf8).write(to: $0.appendingPathComponent("keyboard.json")) })
        try expectProblem(.unreadable, spoiling: { try Data("no model".utf8).write(to: $0.appendingPathComponent("model.usdz")) })
        try expectProblem(.tooLarge, spoiling: { try Data(count: 300 * 1024).write(to: $0.appendingPathComponent("keyboard.json")) })
    }

    @Test func aFileOutsideTheFolderIsNotOpened() throws {
        for name in ["../model.usdz", "/tmp/model.usdz", "a/model.usdz", "", ".usdz", "model.scn"] {
            try expectProblem(.outsideFolder, changing: { $0["model"] = name })
        }
        try expectProblem(.outsideFolder, spoiling: { folder in
            let model = folder.appendingPathComponent("model.usdz")
            let outside = folder.deletingLastPathComponent().appendingPathComponent("outside.usdz")
            try FileManager.default.moveItem(at: model, to: outside)
            try FileManager.default.createSymbolicLink(at: model, withDestinationURL: outside)
        })
    }

    @Test func aWrongDescriptionIsRefused() throws {
        try expectProblem(.version, changing: { $0["formatVersion"] = 2 })
        try expectProblem(.id, changing: { $0["id"] = "candysign84" })
        try expectProblem(.numbers, changing: { $0["size"] = [400, 150] })
        try expectProblem(.numbers, changing: { $0["size"] = [400, 150, 0] })
        try expectProblem(.numbers, changing: { $0["travel"] = -1 })
        try expectProblem(.scale, changing: { $0["size"] = [900, 300, 40] })
        func keys(_ change: @escaping (inout [String: [String: Any]]) -> Void) -> (inout [String: Any]) -> Void {
            { json in
                var keys = json["keys"] as! [String: [String: Any]]
                change(&keys)
                json["keys"] = keys
            }
        }
        try expectProblem(.numbers, changing: keys { $0["a"]!["center"] = [5000, 0] })
        try expectProblem(.numbers, changing: keys { $0["a"]!["size"] = [0, 18] })
        try expectProblem(.numbers, changing: keys { $0["a"]!["size"] = [18] })
        try expectProblem(.keys, changing: keys { $0["a"] = nil })
        try expectProblem(.keys, changing: keys { $0["eject"] = $0["a"] })
    }

    @Test func aModelWithoutItsNodesIsRefused() throws {
        func node(_ root: SCNNode, _ name: String) -> SCNNode { root.childNode(withName: name, recursively: true)! }
        try expectProblem(.parts, spoilingModel: { node($0, "key_a").name = "something" })
        try expectProblem(.parts, spoilingModel: { node($0, "cap_a").name = "something" })
        // A cap that is not inside its key would not move with it.
        try expectProblem(.parts, spoilingModel: { $0.addChildNode(node($0, "cap_a")) })
        try expectProblem(.parts, spoilingModel: { $0.addChildNode(node($0, "legend_a")) })
    }
}
