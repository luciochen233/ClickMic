import AppKit
import SwiftUI
import Testing
import VoiceTyping
@testable import VoiceTypingUI

@MainActor @Suite struct VoiceTypingPreviewTests {
    private func preview() -> (VoiceTypingPreview, () -> [String]) {
        // Without a screen, no window opens.
        let preview = VoiceTypingPreview(
            texts: .init(
                failure: { $0 == .timedOut ? "Too slow" : "Not ready" }, finished: { "Typed: \($0)" },
                nothingHeard: { "Nothing" }
            ),
            screen: { nil }
        )
        final class Log { var texts: [String] = [] }
        let log = Log()
        preview.announce = { text, _ in log.texts.append(text) }
        return (preview, { log.texts })
    }

    @Test func voiceOverHearsOneTextForEachDictation() {
        let (preview, announced) = preview()
        func update(_ phase: VoiceTypingSnapshot.Phase, _ text: String = "") {
            preview.update(VoiceTypingSnapshot(phase: phase, text: LiveText(settled: text)))
        }
        update(.listening)
        update(.listening, "Hello")
        update(.finishing, "Hello ")
        #expect(announced().isEmpty)
        update(.finished, "Hello there ")
        update(.finished, "Hello there ")
        update(.idle)
        #expect(announced() == ["Typed: Hello there"])
        update(.listening)
        update(.finished)
        update(.listening)
        update(.failed(.timedOut))
        #expect(announced() == ["Typed: Hello there", "Nothing", "Too slow"])
    }

    @Test func aLineOfTheAppIsAnnouncedOnceAndNotWhileSomeoneSpeaks() {
        let (preview, announced) = preview()
        preview.show(.init("Add a language first."))
        preview.show(.init("Add a language first."))
        #expect(announced() == ["Add a language first.", "Add a language first."])
        preview.update(VoiceTypingSnapshot(phase: .listening))
        preview.show(.init("Not now"))
        #expect(announced().count == 2)
        // The next failure of a session has its own text again.
        preview.update(VoiceTypingSnapshot(phase: .failed(.engineStopped)))
        #expect(announced().last != "Add a language first.")
    }

    @Test func voiceOverSaysAShortcutInWords() {
        let (preview, announced) = preview()
        preview.show(.init("Saved", detail: "⌘V to paste", spoken: "Saved. Press Command-V.", isWarning: false))
        #expect(announced() == ["Saved. Press Command-V."])
    }

    @Test func withoutThePictureTheTextIsStillAnnounced() {
        let (preview, announced) = preview()
        preview.announceEnd(of: VoiceTypingSnapshot(phase: .listening))
        preview.announceEnd(of: VoiceTypingSnapshot(phase: .finished, text: LiveText(settled: "Hello.")))
        // The app shows the reason of a failure, and that is announced already.
        preview.announceEnd(of: VoiceTypingSnapshot(phase: .failed(.engineStopped)))
        #expect(announced().count == 1)
        #expect(announced().first?.contains("Hello.") == true)
    }

    @Test func theWindowStaysOutOfTheWay() {
        let metrics = PreviewMetrics()
        let look = PreviewLook(material: .solid)
        let model = PreviewModel(frame: PreviewMotion(metrics: metrics).frame, look: look)
        let panel = PreviewPanel(model: model, metrics: metrics)
        #expect(!panel.canBecomeKey && !panel.canBecomeMain)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.ignoresMouseEvents)
        #expect(panel.isExcludedFromWindowsMenu)
        #expect(panel.isAccessibilityHidden())
        #expect(panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]))
        #expect(!panel.hidesOnDeactivate)
        #expect(panel.level > .floating)
    }

    @Test(arguments: [CGRect(x: 0, y: 80, width: 1512, height: 860), CGRect(x: -800, y: 200, width: 600, height: 500)])
    func theWindowHasRoomForEveryBoxAndItsShadow(area: CGRect) {
        let story = String(repeating: "Thanks for the photos. ", count: 60)
        for textSize in [15.0, 24] {
            let window = PreviewPanel.frame(for: PreviewMetrics(textSize: textSize), on: area)
            for text in ["", "Hello", story] {
                let box = BoxLayout(
                    snapshot: VoiceTypingSnapshot(phase: .listening, text: LiveText(settled: text)),
                    textSize: textSize, screen: area
                ).frame
                #expect(window.contains(box.insetBy(dx: -40, dy: -40)))
                #expect(abs(window.midX - box.midX) <= 1)
                #expect(box.minY - window.minY == PreviewPanel.margin)
            }
        }
    }
}
