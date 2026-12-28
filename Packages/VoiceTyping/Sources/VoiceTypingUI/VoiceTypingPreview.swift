import AppKit
import SwiftUI
import VoiceTyping

/// A tiny remote at the bottom of the screen that becomes a text box while someone speaks.
/// It shows what a `VoiceTypingSnapshot` says and never takes the focus or a click.
@MainActor
public final class VoiceTypingPreview {
    /// All texts come from the app.
    public struct Texts {
        /// One short line for the box.
        public var failure: (SpeechEngineError) -> String
        /// What VoiceOver says when the text is complete.
        public var finished: (_ text: String) -> String
        /// What VoiceOver says when nobody spoke. Nil says nothing.
        public var nothingHeard: String?

        public init(
            failure: @escaping (SpeechEngineError) -> String,
            finished: @escaping (_ text: String) -> String,
            nothingHeard: String? = nil
        ) {
            self.failure = failure
            self.finished = finished
            self.nothingHeard = nothingHeard
        }
    }

    private let texts: Texts
    private let screen: () -> NSScreen?
    private let metrics: PreviewMetrics
    private let model: PreviewModel
    private var panel: PreviewPanel?
    private var ticker: PreviewTicker?
    /// The part of the screen in use, from the start of a dictation to its end.
    private var area = CGRect.zero
    private var layout: PreviewLayout?
    private var shown = VoiceTypingSnapshot()

    var motion: PreviewMotion
    var announce: (String, NSAccessibilityPriorityLevel) -> Void = { text, priority in
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: priority.rawValue,
        ])
    }

    /// `screen` answers where the person is typing. It is asked at the start of every dictation.
    public init(
        texts: Texts,
        textSize: CGFloat = NSFont.preferredFont(forTextStyle: .title3).pointSize,
        screen: @escaping () -> NSScreen? = { NSScreen.main }
    ) {
        self.texts = texts
        self.screen = screen
        metrics = PreviewMetrics(textSize: textSize)
        motion = PreviewMotion(metrics: metrics)
        model = PreviewModel(frame: motion.frame, look: .current())
    }

    /// Shows the newest state. Can be called for every change, also many times a second.
    public func update(_ snapshot: VoiceTypingSnapshot) {
        let previous = shown
        shown = snapshot
        let now = CACurrentMediaTime()
        if motion.stage == .hidden || (snapshot.phase == .listening && previous.phase != .listening) {
            prepareForDictation()
        }

        var failure = ""
        if case .failed(let error) = snapshot.phase { failure = texts.failure(error) }
        // Most updates only change the level.
        if layout == nil || previous.text != snapshot.text || previous.phase != snapshot.phase
            || previous.language != snapshot.language {
            layout = PreviewLayout(snapshot: snapshot, failure: failure, textSize: metrics.textSize, screen: area)
        }
        guard let layout else { return }
        if model.look.language != snapshot.language?.rawValue { model.look.language = snapshot.language?.rawValue }
        motion.show(snapshot, layout: layout, at: now)
        if previous.phase != snapshot.phase { announceEnd(of: snapshot, failure: failure) }
        run()
    }

    /// Takes the preview off the screen, for example because the person cancelled.
    public func dismiss() {
        motion.dismiss(at: CACurrentMediaTime())
        run()
    }

    private func prepareForDictation() {
        layout = nil
        area = screen()?.visibleFrame ?? area
        model.look = .current(language: model.look.language)
        motion.reducesMotion = model.look.reducesMotion
    }

    private func announceEnd(of snapshot: VoiceTypingSnapshot, failure: String) {
        switch snapshot.phase {
        case .idle, .listening, .finishing: break
        case .finished:
            let text = (snapshot.text.settled + snapshot.text.open).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                announce(texts.finished(text), .medium)
            } else if let nothingHeard = texts.nothingHeard {
                announce(nothingHeard, .medium)
            }
        case .failed: announce(failure, .high)
        }
    }

    // MARK: The window

    private func run() {
        guard motion.stage != .hidden else { return }
        let panel = self.panel ?? PreviewPanel(model: model, metrics: metrics)
        self.panel = panel
        apply()
        let frame = PreviewPanel.frame(for: metrics, on: area)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        if !panel.isVisible { panel.orderFrontRegardless() }
        if ticker == nil, let view = panel.contentView {
            ticker = PreviewTicker(view: view) { [weak self] in self?.tick() }
        }
    }

    private func tick() {
        motion.advance(to: CACurrentMediaTime())
        apply()
        guard motion.stage == .hidden else { return }
        ticker?.stop()
        ticker = nil
        panel?.orderOut(nil)
        layout = nil
    }

    private func apply() {
        var frame = motion.frame
        // The window fades as a whole, glass and shadow included.
        panel?.alphaValue = frame.opacity
        frame.opacity = 1
        if model.frame != frame { model.frame = frame }
    }
}

@MainActor
final class PreviewModel: ObservableObject {
    @Published var frame: PreviewFrame
    @Published var look: PreviewLook
    init(frame: PreviewFrame, look: PreviewLook) {
        self.frame = frame
        self.look = look
    }
}

extension PreviewLook {
    /// What the person has set for all apps.
    @MainActor static func current(language: String? = nil) -> PreviewLook {
        let settings = NSWorkspace.shared
        var material = PreviewMaterial.blur
        if #available(macOS 26.0, *) { material = .glass }
        if settings.accessibilityDisplayShouldReduceTransparency || settings.accessibilityDisplayShouldIncreaseContrast {
            material = .solid
        }
        return PreviewLook(
            material: material, hasClearEdge: settings.accessibilityDisplayShouldIncreaseContrast,
            reducesMotion: settings.accessibilityDisplayShouldReduceMotion, language: language
        )
    }
}
