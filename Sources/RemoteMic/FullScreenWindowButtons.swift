import AppKit
import SwiftUI

extension View {
    /// For the root of a window that uses `useFloatingLayers`.
    func windowButtonsInFullScreen() -> some View {
        overlay(alignment: .topLeading) {
            FullScreenWindowButtons()
                .fixedSize()
                .offset(x: FullScreenWindowButtonsView.origin.x, y: FullScreenWindowButtonsView.origin.y)
                .ignoresSafeArea(.container, edges: .top)
        }
    }
}

/// In full screen, macOS hides the window's red, yellow and green buttons together with the title bar.
/// These take their place, at the same spot, so that the window can always be closed or made small again.
private struct FullScreenWindowButtons: NSViewRepresentable {
    func makeNSView(context _: Context) -> FullScreenWindowButtonsView { FullScreenWindowButtonsView() }
    func updateNSView(_: FullScreenWindowButtonsView, context _: Context) {}

    func sizeThatFits(_: ProposedViewSize, nsView: FullScreenWindowButtonsView, context _: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }
}

final class FullScreenWindowButtonsView: NSView {
    /// Where macOS puts its own buttons in a window with a toolbar.
    static let origin = CGPoint(x: 19, y: 19)
    private static let step: CGFloat = 23
    private static let size: CGFloat = 14

    private(set) var buttons: [NSButton] = []
    private var isPointerInside = false

    override var intrinsicContentSize: NSSize { NSSize(width: Self.step * 2 + Self.size, height: Self.size) }
    override var isFlipped: Bool { true }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        NotificationCenter.default.removeObserver(self)
        buttons.forEach { $0.removeFromSuperview() }
        buttons = []
        guard let newWindow else { return }
        for (type, action) in [
            (NSWindow.ButtonType.closeButton, #selector(NSWindow.performClose(_:))),
            (.miniaturizeButton, #selector(NSWindow.performMiniaturize(_:))),
            (.zoomButton, #selector(NSWindow.toggleFullScreen(_:))),
        ] {
            guard let button = NSWindow.standardWindowButton(type, for: newWindow.styleMask) else { continue }
            button.target = newWindow
            button.action = action
            // A window cannot go to the Dock while it fills the screen.
            button.isEnabled = type != .miniaturizeButton
            button.setFrameOrigin(NSPoint(x: Self.step * CGFloat(buttons.count), y: 0))
            addSubview(button)
            buttons.append(button)
        }
        isHidden = !newWindow.styleMask.contains(.fullScreen)
        for (name, selector) in [
            (NSWindow.willEnterFullScreenNotification, #selector(replaceWindowButtons)),
            (NSWindow.didEnterFullScreenNotification, #selector(hideSlidingTitleBar)),
            (NSWindow.willExitFullScreenNotification, #selector(hideWindowButtonsWhileLeaving)),
            (NSWindow.didExitFullScreenNotification, #selector(restoreWindowButtons)),
        ] {
            NotificationCenter.default.addObserver(self, selector: selector, name: name, object: newWindow)
        }
    }

    /// The toolbar is empty, but in full screen macOS would put it on a bar of its own, over the page.
    @objc private func replaceWindowButtons() {
        isHidden = false
        window?.toolbar = nil
    }

    /// With the pointer at the top of the screen, macOS slides a title bar with its own buttons over the page.
    /// Everything on it is on the page already.
    @objc private func hideSlidingTitleBar() { setSlidingTitleBarHidden(true) }

    private func setSlidingTitleBarHidden(_ isHidden: Bool) {
        // In full screen the title bar, and so the real close button, is in a window of its own.
        guard let titleBar = window?.standardWindowButton(.closeButton)?.window, titleBar !== window else { return }
        titleBar.contentView?.isHidden = isHidden
        titleBar.ignoresMouseEvents = isHidden
    }

    /// macOS only takes the toolbar back once the window has its old size. Until then its buttons
    /// would be next to these, in the place for windows without a toolbar.
    @objc private func hideWindowButtonsWhileLeaving() {
        setSlidingTitleBarHidden(false)
        setWindowButtonsHidden(true)
    }

    @objc private func restoreWindowButtons() {
        window?.useFloatingLayers()
        setWindowButtonsHidden(false)
        isHidden = true
    }

    private func setWindowButtonsHidden(_ isHidden: Bool) {
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window?.standardWindowButton(type)?.isHidden = isHidden
        }
    }

    // The buttons show their symbols while the pointer is on any of them. They ask the view they are in.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        ))
    }

    override func mouseEntered(with _: NSEvent) { setPointerInside(true) }
    override func mouseExited(with _: NSEvent) { setPointerInside(false) }

    private func setPointerInside(_ isInside: Bool) {
        isPointerInside = isInside
        buttons.forEach { $0.needsDisplay = true }
    }

    @objc(_mouseInGroup:) private func isPointerInGroup(of _: NSButton) -> Bool { isPointerInside }
}
