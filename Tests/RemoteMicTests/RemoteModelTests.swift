import AppKit
import SceneKit
import Testing
@testable import RemoteMic

@Suite("3D remote")
struct RemoteModelTests {
    @Test func everyButtonOfTheRemoteHasAKeyOnTheModel() {
        #expect(Set(RemoteButton.xiaomiCases.map(\.rawValue)).union(["voice"]) == Set(RemoteModelKey.allCases.map(\.rawValue)))
        for button in RemoteButton.xiaomiCases {
            #expect(RemoteModelKey(button).rawValue == button.rawValue)
            #expect(RemoteModelKey(button).button == button)
        }
        #expect(RemoteModelKey.voice.button == nil)
    }

    /// A click in the middle of a key has to reach that key, however the remote is turned.
    @MainActor @Test(arguments: [
        RemoteModelPose.front, .resting, RemoteModelPose(yaw: -30, pitch: 14), RemoteModelPose(yaw: 40, pitch: -20),
    ])
    func clicksReachTheKeyUnderThePointer(pose: RemoteModelPose) throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let remote = TestRemote.rc003
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        let view = RemoteModelSceneView(remote: remote, pose: pose, animatesEntrance: false)
        view.frame = window.contentLayoutRect
        window.contentView = view
        var clicked: [RemoteModelKey] = []
        view.onSelect = { clicked.append($0) }

        for key in RemoteModelKey.allCases {
            let world = view.model.node.convertPosition(view.model.surfacePoint(of: key), to: nil)
            let projected = view.projectPoint(world)
            let point = NSPoint(x: projected.x, y: projected.y)
            #expect(view.bounds.contains(point))
            #expect(view.key(at: point) == key)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ))
                type == .leftMouseDown ? view.mouseDown(with: event) : view.mouseUp(with: event)
            }
        }
        #expect(clicked == RemoteModelKey.allCases)
        // The bare lower half of the remote and the space around it are not keys.
        let world = view.model.node.convertPosition(SCNVector3(0, -CGFloat(remote.size.y) * 0.3, remote.size.z / 2), to: nil)
        let bare = view.projectPoint(world)
        #expect(view.key(at: NSPoint(x: bare.x, y: bare.y)) == nil)
        #expect(view.key(at: NSPoint(x: 2, y: 2)) == nil)
    }

    @MainActor @Test func turningTheRemoteIsNotAClickAndItTurnsBack() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        let view = RemoteModelSceneView(remote: TestRemote.rc003, pose: .resting, animatesEntrance: false)
        view.reduceMotion = true
        view.frame = window.contentLayoutRect
        window.contentView = view
        view.onSelect = { _ in Issue.record("A drag must not open a button") }
        // Where the front of the remote points: 0 is straight at the viewer.
        func side() -> Float { view.model.node.simdWorldTransform.columns.2.x }
        let resting = side()
        func send(_ type: NSEvent.EventType, x: CGFloat) throws {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: 500), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }
        try send(.leftMouseDown, x: 160)
        try send(.leftMouseDragged, x: 100)
        #expect(side() < resting - 0.2)
        try send(.leftMouseUp, x: 100)
        #expect(abs(side() - resting) < 0.001)
    }

    @Test func theKeysCannotBeTurnedOutOfSight() {
        let far = RemoteModelPose.resting.turned(byX: 5000, y: -5000)
        #expect(abs(far.yaw) < 60 && abs(far.pitch) < 40)
    }

    /// However far the remote is turned, no corner of it is cut off, also in the narrow column next to the settings.
    @MainActor @Test(arguments: [CGSize(width: 236, height: 560), CGSize(width: 236, height: 760), CGSize(width: 800, height: 560)])
    func theTurnedRemoteStaysInView(size: CGSize) {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let remote = TestRemote.rc003
        for (x, y) in [(0, 0), (-5000, -5000), (-5000, 5000), (5000, -5000), (5000, 5000), (0, 5000), (0, -5000)] as [(Double, Double)] {
            let view = RemoteModelSceneView(remote: remote, pose: .resting.turned(byX: x, y: y), animatesEntrance: false)
            view.frame = NSRect(origin: .zero, size: size)
            // Positions are only up to date once a picture has been drawn.
            _ = view.snapshot()
            for index in 0 ..< 8 {
                func side(_ bit: Int) -> CGFloat { index & bit == 0 ? -0.5 : 0.5 }
                let corner = SCNVector3(CGFloat(remote.size.x) * side(1), CGFloat(remote.size.y) * side(2), CGFloat(remote.size.z) * side(4))
                let point = view.projectPoint(view.model.node.convertPosition(corner, to: nil))
                #expect(view.drawnArea.contains(CGPoint(x: point.x, y: point.y)), "\(x) \(y) \(corner) lands at \(point.x) \(point.y)")
            }
        }
    }

    @Test func arrowKeysMoveBetweenNeighbours() {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let remote = TestRemote.rc003
        #expect(RemoteModelKey.ok.neighbor(x: 0, y: 1, on: remote) == .up)
        #expect(RemoteModelKey.ok.neighbor(x: 1, y: 0, on: remote) == .right)
        #expect(RemoteModelKey.back.neighbor(x: 0, y: -1, on: remote) == .home)
        #expect(RemoteModelKey.home.neighbor(x: 1, y: 0, on: remote) == .volumeDown)
        #expect(RemoteModelKey.menu.neighbor(x: 0, y: -1, on: remote) == .menu)
        // Every key can be reached from the middle.
        var reached: Set<RemoteModelKey> = [.ok], queue: [RemoteModelKey] = [.ok]
        while let key = queue.popLast() {
            for (x, y) in [(0, 1), (0, -1), (1, 0), (-1, 0)] as [(CGFloat, CGFloat)] {
                let next = key.neighbor(x: x, y: y, on: remote)
                if reached.insert(next).inserted { queue.append(next) }
            }
        }
        #expect(reached == Set(RemoteModelKey.allCases))
    }

    /// VoiceOver sees one button per key, and pressing it does the same as a click.
    @MainActor @Test func voiceOverCanUseEveryKey() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let view = RemoteModelSceneView(remote: TestRemote.rc001, pose: .resting, animatesEntrance: false)
        view.frame = NSRect(x: 0, y: 0, width: 300, height: 600)
        var clicked: [RemoteModelKey] = []
        view.label = { ("Key \($0.rawValue)", "Action") }
        #expect(view.accessibilityChildren()?.isEmpty == true)
        view.onSelect = { clicked.append($0) }
        let children = try #require(view.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(children.map { $0.accessibilityLabel() } == RemoteModelKey.allCases.map { "Key \($0.rawValue)" })
        for child in children { #expect(child.accessibilityPerformPress()) }
        #expect(clicked == RemoteModelKey.allCases)
        // VoiceOver keeps what it was given, so a key must not get a new object each time.
        let again = try #require(view.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(zip(children, again).allSatisfy { $0 === $1 })
    }

    /// Every key goes down when it is pushed, on its own, and comes back to where it was.
    @Test func everyKeyCanBePushed() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let remote = TestRemote.rc003
        let model = RemoteModel3D(remote: remote)
        /// How high the middle of a key is above the middle of the remote.
        func height(_ key: RemoteModelKey) throws -> Float {
            let place = remote.center(of: key)
            let part = try #require(remote.parts.first { $0.keys.contains(key.rawValue) })
            let node = try #require(model.node.childNode(withName: part.part, recursively: true))
            // Where the middle of the key was on its part before anything moved.
            let x = Float(place.x) - Float(node.position.x), y = Float(place.y) - Float(node.position.y)
            return node.simdConvertPosition(SIMD3(x, y, 0), to: model.node).z
        }
        for key in RemoteModelKey.allCases {
            let before = try height(key)
            model.push([key])
            #expect(try height(key) < before - 0.4, "\(key)")
            // A neighbour stays up, even if it is the other end of the same bar.
            for other in RemoteModelKey.allCases where other != key {
                #expect(try height(other) > height(key) + 0.2, "\(other) goes down with \(key)")
            }
            model.push([])
            #expect(abs(try height(key) - before) < 0.0001, "\(key)")
        }
    }

    /// The keys sink into holes, so a pushed key must still be seen and still be found by the pointer.
    @MainActor @Test func aPushedKeyStaysVisible() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let remote = TestRemote.rc003
        let size = CGSize(width: 512, height: 1024)
        let visible = RemoteModelStudio.visibleHeight(for: remote, in: size)
        for key in RemoteModelKey.allCases {
            let model = RemoteModel3D(remote: remote)
            model.setHighlight(.pressed, for: key, accent: .systemBlue)
            model.push([key])
            let picture = try #require(RemoteModelStudio.picture(of: model, pixels: size, device: device))
            let place = remote.center(of: key), pixel = size.height / visible
            // Beside the sign, which is white.
            let point = CGPoint(x: size.width / 2 + (place.x + 2.4) * pixel, y: size.height / 2 - (place.y + 0.6) * pixel)
            let color = try #require(NSBitmapImageRep(cgImage: picture).colorAt(x: Int(point.x), y: Int(point.y))?.usingColorSpace(.sRGB))
            #expect(color.redComponent > 0.8 && color.blueComponent < 0.5, "\(key) is \(color)")
            // The sign of the made-up remote is a dot. A real one can be hollow in the middle.
            guard key == .home, TestRemote.isMadeUp else { continue }
            let middle = try #require(NSBitmapImageRep(cgImage: picture).colorAt(
                x: Int(size.width / 2 + place.x * pixel), y: Int(size.height / 2 - place.y * pixel)
            )?.usingColorSpace(.sRGB))
            #expect(middle.blueComponent > 0.9, "The sign is \(middle)")
        }
    }

    /// The mouse pushes a key down at once. It stays down for a moment, even if the click was very short.
    @MainActor @Test func aClickPushesTheKeyDownAndLetsItGo() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        let view = RemoteModelSceneView(remote: TestRemote.rc003, pose: .resting, animatesEntrance: false)
        view.frame = window.contentLayoutRect
        window.contentView = view
        var clicked: [RemoteModelKey] = []
        func send(_ type: NSEvent.EventType, _ key: RemoteModelKey, dx: CGFloat = 0) throws {
            let point = view.projectPoint(view.model.node.convertPosition(view.model.surfacePoint(of: key), to: nil))
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: view.convert(CGPoint(x: point.x + dx, y: point.y), to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }
        func waitUntilUp() async throws {
            for _ in 0 ..< 100 where !view.model.pushed.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
            #expect(view.model.pushed.isEmpty)
        }
        // A remote that is only a picture does not pretend to do something.
        try send(.leftMouseDown, .home)
        #expect(view.model.pushed.isEmpty)
        try send(.leftMouseUp, .home)

        view.onSelect = { clicked.append($0) }
        try send(.leftMouseDown, .home)
        #expect(view.model.pushed == [.home] && clicked.isEmpty)
        try send(.leftMouseUp, .home)
        #expect(view.model.pushed == [.home] && clicked == [.home])
        try await waitUntilUp()

        // Turning the remote lets the key go without a click.
        try send(.leftMouseDown, .menu)
        try send(.leftMouseDragged, .menu, dx: 60)
        try await waitUntilUp()
        try send(.leftMouseUp, .menu, dx: 60)
        #expect(clicked == [.home])
    }

    /// The keys follow the real remote, also when a press is over almost at once.
    @MainActor @Test func theModelFollowsTheRealRemote() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let view = RemoteModelSceneView(remote: TestRemote.rc003, pose: .resting, animatesEntrance: false)
        view.frame = NSRect(x: 0, y: 0, width: 300, height: 600)
        view.show(remote: view.model.remote, pose: .resting, selected: .home, pressed: [.up, .volumeUp])
        #expect(view.model.pushed == [.up, .volumeUp])
        view.show(remote: view.model.remote, pose: .resting, selected: .home, pressed: [.volumeUp])
        #expect(view.model.pushed == [.up, .volumeUp])
        for _ in 0 ..< 100 where view.model.pushed != [.volumeUp] { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(view.model.pushed == [.volumeUp])
        view.show(remote: view.model.remote, pose: .resting, selected: .home, pressed: [])
        for _ in 0 ..< 100 where !view.model.pushed.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
        // A key whose settings are open is coloured, but not down.
        #expect(view.model.pushed.isEmpty)
    }

    /// The live view, not only the pictures, really draws the remote and leaves the space around it clear.
    @MainActor @Test func theLiveViewDrawsTheRemote() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let remote = TestRemote.rc003
        let view = RemoteModelSceneView(remote: remote, pose: .resting, animatesEntrance: false)
        view.frame = NSRect(x: 0, y: 0, width: 200, height: 400)
        view.show(remote: remote, pose: .resting, selected: .home, pressed: [.volumeUp])
        let data = try #require(view.snapshot().tiffRepresentation)
        let picture = try #require(NSBitmapImageRep(data: data))
        let middle = try #require(picture.colorAt(x: picture.pixelsWide / 2, y: picture.pixelsHigh * 3 / 4))
        let corner = try #require(picture.colorAt(x: 3, y: 3))
        #expect(middle.alphaComponent > 0.95 && middle.brightnessComponent > 0.4)
        #expect(corner.alphaComponent < 0.05)
    }

    @MainActor @Test func highlightsShowUpInPictures() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let size = CGSize(width: 90, height: 240)
        let plain = try #require(RemoteModelStill.image(TestRemote.rc003, pose: .front, size: size, scale: 1)?.tiffRepresentation)
        for key in RemoteModelKey.allCases {
            let selected = RemoteModelStill.image(TestRemote.rc003, pose: .front, selected: key, size: size, scale: 1)?.tiffRepresentation
            let pressed = RemoteModelStill.image(TestRemote.rc003, pose: .front, pressed: [key], size: size, scale: 1)?.tiffRepresentation
            #expect(selected != plain, "\(key)")
            #expect(pressed != plain && pressed != selected, "\(key)")
        }
    }
}

// MARK: - Files

/// The 3D remotes come from a folder of the user, so anything can be wrong with them.
@Suite("Files of the 3D remote")
struct RemoteModelFileTests {
    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }

    /// Writes an RC003, spoils it, and returns what the library makes of it.
    private func load(
        scale: CGFloat = 1, changing change: (inout [String: Any]) -> Void = { _ in }, spoiling spoil: (URL) throws -> Void = { _ in }
    ) throws -> (remote: RemoteModelAsset?, log: [String], folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClickMicRemoteFiles-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try TestRemote.write(id: "rc003", to: folder, scale: scale, changing: change)
        try spoil(folder.appendingPathComponent("rc003"))
        let lines = Lines()
        let library = RemoteModelLibrary(folder: folder, log: lines.add)
        let remote = library.remote(for: .rc003)
        // The answer does not change while the app runs, and is logged once.
        #expect(library.remote(for: .rc003) === remote)
        return (remote, lines.all, folder)
    }

    private func expectProblem(
        _ problem: RemoteModelProblem, scale: CGFloat = 1, changing change: (inout [String: Any]) -> Void = { _ in },
        spoiling spoil: (URL) throws -> Void = { _ in }, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let result = try load(scale: scale, changing: change, spoiling: spoil)
        #expect(result.remote == nil, sourceLocation: sourceLocation)
        #expect(result.log == ["REMOTE MODEL id=rc003 result=not_used reason=\(problem.rawValue)"], sourceLocation: sourceLocation)
    }

    @Test func aCompleteRemoteIsLoaded() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let result = try load()
        let remote = try #require(result.remote)
        #expect(result.log == ["REMOTE MODEL id=rc003 result=loaded"])
        #expect(remote.keys == RemoteModelKey.allCases)
        #expect(remote.center(of: .home) == TestRemote.center(of: .home))
        #expect(Set(remote.signs.keys) == [.home])
    }

    /// macOS 13 labels the linear colors of a model file as sRGB. Newer systems label them right.
    @Test func wronglyLabeledColorsAreCorrected() throws {
        let wrong = SCNMaterial(), right = SCNMaterial(), picture = SCNMaterial()
        wrong.diffuse.contents = NSColor(srgbRed: 0.5, green: 0.6, blue: 0.7, alpha: 1)
        let linear = try #require(CGColorSpace(name: CGColorSpace.linearDisplayP3))
        right.diffuse.contents = CGColor(colorSpace: linear, components: [0.5, 0.6, 0.7, 1])
        picture.diffuse.contents = NSImage(size: CGSize(width: 1, height: 1))
        let node = SCNNode(geometry: SCNSphere(radius: 1)), child = SCNNode(geometry: SCNSphere(radius: 1))
        node.geometry?.materials = [picture]
        child.geometry?.materials = [wrong, right]
        node.addChildNode(child)

        RemoteModelAsset.correctColors(of: node)

        for material in [wrong, right] {
            let color = try #require(material.diffuse.contents as? NSColor)
            var components = [CGFloat](repeating: 0, count: color.numberOfComponents)
            color.getComponents(&components)
            #expect(color.colorSpace.cgColorSpace?.name == CGColorSpace.linearDisplayP3)
            #expect(zip(components, [0.5, 0.6, 0.7, 1]).allSatisfy { abs($0 - $1) < 0.001 }, "\(components)")
        }
        #expect(picture.diffuse.contents is NSImage)
    }

    /// An app that was built from the source code has no remotes. It is not a mistake, so nothing is logged.
    @Test func withoutAFolderThereIsNoRemote() throws {
        let lines = Lines()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("ClickMicNoRemotes-\(UUID().uuidString)")
        for library in [RemoteModelLibrary(folder: nil, log: lines.add), RemoteModelLibrary(folder: missing, log: lines.add)] {
            for model in [XiaomiRemoteModel.rc001, .rc003, .unknown, nil] { #expect(library.remote(for: model) == nil) }
        }
        #expect(lines.all.isEmpty)
        // Tests never read the folder of the user.
        #expect(Bundle.main.bundleIdentifier != AppIdentity.bundleIdentifier)
    }

    @Test func theFolderOfTheUserComesBeforeTheRemotesInTheApp() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ClickMicTwoFolders-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let own = root.appendingPathComponent("own"), builtIn = root.appendingPathComponent("app")
        // A thicker remote tells the two apart.
        try TestRemote.write(id: "rc003", to: own, changing: { $0["size"] = [40, 150, 12] })
        for id in ["rc001", "rc003"] { try TestRemote.write(id: id, to: builtIn) }

        let library = RemoteModelLibrary(folder: own, builtIn: builtIn, log: { _ in })
        #expect(library.remote(for: .rc003)?.size.z == 12)
        #expect(library.remote(for: .rc001)?.size.z == 10)

        // A broken remote of the user is logged, and the one in the app is shown.
        try Data("{".utf8).write(to: own.appendingPathComponent("rc003/remote.json"))
        let lines = Lines()
        #expect(RemoteModelLibrary(folder: own, builtIn: builtIn, log: lines.add).remote(for: .rc003)?.size.z == 10)
        #expect(lines.all == ["REMOTE MODEL id=rc003 result=not_used reason=unreadable", "REMOTE MODEL id=rc003 result=loaded"])
        #expect(RemoteModelLibrary(folder: nil, builtIn: builtIn, log: { _ in }).remote(for: .rc001)?.id == "rc001")
    }

    @Test func oneRemoteDoesNotStandInForAnother() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClickMicOneRemote-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try TestRemote.write(id: "rc003", to: folder)
        let library = RemoteModelLibrary(folder: folder, log: { _ in })
        #expect(library.remote(for: .rc001) == nil)
        #expect(library.remote(for: .rc003)?.id == "rc003")
        // Without a known remote, the drawing only shows where the keys are.
        #expect(library.remote(for: .unknown)?.id == "rc003")
        #expect(library.remote(for: nil)?.id == "rc003")
        #expect(TestRemote.library.remote(for: .rc001)?.id == "rc001")
    }

    @Test func missingAndBrokenFilesAreFound() throws {
        try expectProblem(.missing, spoiling: { try FileManager.default.removeItem(at: $0.appendingPathComponent("remote.json")) })
        try expectProblem(.missing, spoiling: { try FileManager.default.removeItem(at: $0.appendingPathComponent("model.usdz")) })
        try expectProblem(.missing, spoiling: { try FileManager.default.removeItem(at: $0.appendingPathComponent("sign.png")) })
        try expectProblem(.unreadable, spoiling: { try Data("{".utf8).write(to: $0.appendingPathComponent("remote.json")) })
        try expectProblem(.unreadable, spoiling: { try Data("no model".utf8).write(to: $0.appendingPathComponent("model.usdz")) })
        try expectProblem(.unreadable, spoiling: { try Data("no picture".utf8).write(to: $0.appendingPathComponent("sign.png")) })
        try expectProblem(.tooLarge, spoiling: { try Data(count: 300 * 1024).write(to: $0.appendingPathComponent("remote.json")) })
    }

    @Test func aFileOutsideTheFolderIsNotOpened() throws {
        for name in ["../model.usdz", "/tmp/model.usdz", "a/model.usdz", "..", "", ".usdz", "model.scn"] {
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
        try expectProblem(.id, changing: { $0["id"] = "rc001" })
        try expectProblem(.numbers, changing: { $0["size"] = [40, 150] })
        try expectProblem(.numbers, changing: { $0["size"] = [40, 150, 0] })
        try expectProblem(.scale, scale: 0.1)
        func key(_ name: String, _ field: String, _ value: Any?) -> (inout [String: Any]) -> Void {
            { json in
                var keys = json["keys"] as! [String: [String: Any]]
                keys[name]![field] = value
                json["keys"] = keys
            }
        }
        try expectProblem(.numbers, changing: key("ok", "center", [500, 0]))
        try expectProblem(.numbers, changing: key("ok", "radius", 0))
        try expectProblem(.parts, changing: key("ok", "face", "nothing"))
        // Two arrows on one ring need a cover each.
        try expectProblem(.keys, changing: key("up", "glow", nil))
        func part(_ index: Int, _ field: String, _ value: Any?) -> (inout [String: Any]) -> Void {
            { json in
                var parts = json["parts"] as! [[String: Any]]
                parts[index][field] = value
                json["parts"] = parts
            }
        }
        try expectProblem(.parts, changing: part(0, "part", "nothing"))
        try expectProblem(.parts, changing: part(0, "part", "button_voice"))
        try expectProblem(.keys, changing: part(0, "keys", ["voice"]))
        try expectProblem(.keys, changing: part(0, "keys", ["eject"]))
        try expectProblem(.numbers, changing: part(0, "travel", -1))
        try expectProblem(.numbers, changing: part(0, "hole", [:] as [String: Any]))
        try expectProblem(.unreadable, changing: part(0, "motion", "spin"))
    }
}
