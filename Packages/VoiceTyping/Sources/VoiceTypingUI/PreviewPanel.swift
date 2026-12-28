import AppKit
import SwiftUI

/// Floats above everything, also above full-screen apps, and is as large as the preview can become.
/// Only its content moves, which is cheaper than resizing a window for every picture.
final class PreviewPanel: NSPanel {
    /// Free space around the largest box for its shadow and for swinging.
    static let margin: CGFloat = 48

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(model: PreviewModel, metrics: PreviewMetrics) {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        isMovable = false

        // As the content view itself, the hosting view would change the size of the window.
        let container = NSView()
        let host = NSHostingView(rootView: PreviewPanelContent(model: model, metrics: metrics))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        contentView = container
        // The app announces the finished text. Its way there would only disturb VoiceOver.
        setAccessibilityElement(false)
        setAccessibilityHidden(true)
        container.setAccessibilityHidden(true)
        host.setAccessibilityHidden(true)
    }

    /// Parts of the free space may lie under the Dock or outside of the screen.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    static func frame(for metrics: PreviewMetrics, on area: CGRect) -> CGRect {
        let width = BoxLayout.widestBox(metrics, on: area)
        let height = metrics.boxHeight(rows: Double(PreviewMetrics.mostRows))
        return CGRect(
            x: (area.midX - width / 2 - margin).rounded(), y: area.minY + BoxLayout.gap - margin,
            width: width + 2 * margin, height: height + 2 * margin
        )
    }
}

private struct PreviewPanelContent: View {
    @ObservedObject var model: PreviewModel
    let metrics: PreviewMetrics

    var body: some View {
        PreviewPicture(frame: model.frame, metrics: metrics, look: model.look)
            .padding(.bottom, PreviewPanel.margin)
            .accessibilityHidden(true)
    }
}

/// Calls 60 times a second, in step with the screen, until the answer is false.
@MainActor
final class PreviewTicker: NSObject {
    private let action: () -> Bool
    private var timer: Timer?
    private var link: AnyObject?

    init(view: NSView, action: @escaping () -> Bool) {
        self.action = action
        super.init()
        if #available(macOS 14.0, *) {
            let link = view.displayLink(target: self, selector: #selector(tick))
            // Faster screens would only take power that the recognition needs.
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            let timer = Timer(timeInterval: 1 / 60, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    @objc private func tick() {
        guard !action() else { return }
        timer?.invalidate()
        if #available(macOS 14.0, *) { (link as? CADisplayLink)?.invalidate() }
    }
}
