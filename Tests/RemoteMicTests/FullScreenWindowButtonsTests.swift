import AppKit
import Testing
@testable import RemoteMic

/// The window really going into full screen takes over the screen, so these tests only send the messages macOS sends.
@MainActor @Suite(.serialized) struct FullScreenWindowButtonsTests {
    private func makeWindow() throws -> (NSWindow, FullScreenWindowButtonsView) {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1067, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.useFloatingLayers()
        let view = FullScreenWindowButtonsView()
        try #require(window.contentView).addSubview(view)
        return (window, view)
    }

    private func send(_ name: NSNotification.Name, _ window: NSWindow) {
        NotificationCenter.default.post(name: name, object: window)
    }

    private func realButtonsAreHidden(_ window: NSWindow) -> Bool {
        window.standardWindowButton(.closeButton)?.isHidden == true
    }

    @Test func buttonsTakeTheirPlaceOnlyInFullScreen() throws {
        let (window, view) = try makeWindow()
        #expect(view.isHidden)
        #expect(window.toolbar != nil)

        // An empty toolbar would cover the top of the page.
        send(NSWindow.willEnterFullScreenNotification, window)
        #expect(!view.isHidden)
        #expect(window.toolbar == nil)

        // The title bar that macOS slides in is hidden, but never the page itself.
        send(NSWindow.didEnterFullScreenNotification, window)
        #expect(window.contentView?.isHidden == false)
        #expect(!window.ignoresMouseEvents)

        // Never two sets of buttons next to each other.
        send(NSWindow.willExitFullScreenNotification, window)
        #expect(!view.isHidden)
        #expect(realButtonsAreHidden(window))

        send(NSWindow.didExitFullScreenNotification, window)
        #expect(view.isHidden)
        #expect(!realButtonsAreHidden(window))
        #expect(window.toolbar != nil)
    }

    @Test func buttonsDoWhatTheirColorsSay() throws {
        let (window, view) = try makeWindow()
        #expect(view.buttons.map(\.action) == [
            #selector(NSWindow.performClose(_:)), #selector(NSWindow.performMiniaturize(_:)),
            #selector(NSWindow.toggleFullScreen(_:)),
        ])
        #expect(view.buttons.allSatisfy { $0.target === window })
        #expect(view.buttons.map(\.isEnabled) == [true, false, true])
    }

    /// Otherwise they would jump when the window enters or leaves full screen.
    @Test func buttonsAreWhereTheWindowHasItsOwn() throws {
        let (window, view) = try makeWindow()
        window.layoutIfNeeded()
        // Older versions of macOS put them elsewhere.
        guard #available(macOS 26.0, *) else { return }
        for (type, button) in zip([NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton], view.buttons) {
            let real = try #require(window.standardWindowButton(type))
            let frame = real.convert(real.bounds, to: nil)
            #expect(frame.minX == FullScreenWindowButtonsView.origin.x + button.frame.minX)
            #expect(window.frame.height - frame.maxY == FullScreenWindowButtonsView.origin.y)
            #expect(frame.size == button.frame.size)
        }
    }

    @Test func aRemovedViewLeavesTheWindowAlone() throws {
        let (window, view) = try makeWindow()
        view.removeFromSuperview()
        send(NSWindow.willEnterFullScreenNotification, window)
        #expect(window.toolbar != nil)
        #expect(view.buttons.isEmpty)
    }

    @Test func theAppsWindowUsesThem() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicRootView.swift"), encoding: .utf8
        )
        #expect(source.contains(".windowButtonsInFullScreen()"))
    }
}
