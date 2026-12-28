import Foundation
import Testing
import VoiceTyping
@testable import VoiceTypingUI

/// Plays a dictation at 60 pictures a second, without waiting for it.
private struct Player {
    static let screen = CGRect(x: 0, y: 0, width: 1400, height: 800)
    var motion: PreviewMotion
    var now = 10.0
    private(set) var frames: [PreviewFrame] = []

    init(reducesMotion: Bool = false) {
        motion = PreviewMotion(metrics: PreviewMetrics(), reducesMotion: reducesMotion)
    }

    var size: CGSize { motion.frame.shell.size }

    mutating func show(
        _ phase: VoiceTypingSnapshot.Phase, _ settled: String = "", _ open: String = "",
        level: Double = 0, isRecognizing: Bool = false
    ) {
        let snapshot = VoiceTypingSnapshot(
            phase: phase, text: LiveText(settled: settled, open: open), level: level, language: .english,
            isRecognizing: isRecognizing
        )
        let layout = BoxLayout(snapshot: snapshot, failure: "Not ready", textSize: 15, screen: Self.screen)
        motion.show(snapshot, layout: layout, at: now)
    }

    /// Springs end slowly. The last half point cannot be seen.
    func isSized(_ width: CGFloat, _ height: CGFloat) -> Bool {
        abs(size.width - width) < 0.5 && abs(size.height - height) < 0.5
    }

    mutating func run(_ seconds: Double) {
        for _ in 0..<Int((seconds * 60).rounded()) {
            now += 1.0 / 60
            motion.advance(to: now)
            frames.append(motion.frame)
        }
    }

    /// The largest change of speed from one picture to the next. A jump would stand out.
    func hardestJolt(_ value: (PreviewFrame) -> Double) -> Double {
        let values = frames.map(value)
        guard values.count > 2 else { return 0 }
        return (2..<values.count).map { abs(values[$0] - 2 * values[$0 - 1] + values[$0 - 2]) }.max() ?? 0
    }
}

private let sentence = "Could you send me the notes from this morning"
private let story = String(repeating: "Thanks for the photos from Saturday, I like them. ", count: 12)

@Suite struct PreviewMotionTests {
    @Test func aSpringArrivesHoweverTimeIsCut() {
        for damping in [0.78, 1] {
            var fine = Spring(0, response: 0.4, damping: damping)
            var coarse = fine
            fine.target = 100
            coarse.target = 100
            for _ in 0..<100 { fine.advance(by: 0.002) }
            coarse.advance(by: 0.2)
            #expect(abs(fine.value - coarse.value) < 0.001)
            #expect(abs(fine.velocity - coarse.velocity) < 0.01)
            coarse.advance(by: 30)
            #expect(coarse.value == 100)
            #expect(coarse.velocity == 0)
        }
    }

    @Test func beginsAsATinyRemoteAndBecomesATextBox() {
        var player = Player()
        #expect(player.motion.stage == .hidden)
        player.show(.listening, level: 0.5)
        #expect(player.motion.frame.opacity == 0)
        player.run(0.5)
        #expect(player.isSized(132, 32))
        #expect(player.motion.frame.opacity == 1)
        #expect(player.motion.frame.shell.textOpacity == 0)
        #expect(player.motion.frame.lit == 1)

        player.show(.listening, sentence)
        #expect(player.size.width == 132)
        player.run(0.1)
        #expect(player.size.width > 150)
        player.run(0.6)
        #expect(abs(player.size.height - 40) < 0.5)
        #expect(player.size.width > 400)
        #expect(player.motion.frame.shell.openness == 1)
        #expect(player.motion.frame.shell.textOpacity == 1)

        player.show(.listening, story)
        player.run(1)
        #expect(player.isSized(640, 103))
    }

    @Test func growsInWidthBeforeItGrowsInHeight() {
        var player = Player()
        player.show(.listening)
        player.run(0.3)
        player.show(.listening, story)
        for _ in 0..<60 {
            player.run(1.0 / 60)
            if player.size.height > 45 { #expect(player.size.width > 180) }
        }
        #expect(abs(player.size.height - 103) < 1)
    }

    @Test func movesSmoothlyWhileWordsArriveTenTimesASecond() {
        var player = Player()
        player.show(.listening)
        player.run(0.3)
        for end in stride(from: 6, to: story.count, by: 6) {
            player.show(.listening, String(story.prefix(end)), level: Double(end % 7) / 7)
            player.run(0.1)
        }
        #expect(player.isSized(640, 103))
        #expect(player.hardestJolt { $0.shell.size.width } < 12)
        #expect(player.hardestJolt { $0.shell.size.height } < 6)
        #expect(player.hardestJolt { $0.level } < 0.25)
    }

    @Test func newWordsCanBeReadAtOnce() {
        var player = Player()
        player.show(.listening, sentence)
        player.run(0.5)
        player.show(.listening, sentence + " and the photos")
        player.run(0.3)
        let shell = player.motion.frame.shell
        #expect(shell.reveal >= shell.lines.reduce(0) { $0 + $1.width } + PreviewMotion.revealEdge * 0.7)
        #expect(shell.lines.map(\.text).joined() == sentence + " and the photos")
    }

    @Test func anOpenWordThatChangesDoesNotMoveTheBox() {
        var player = Player()
        player.show(.listening, sentence, " internationally")
        player.run(1)
        let size = player.size
        for word in [" inter", " in", " international", " int"] {
            player.show(.listening, sentence, word)
            player.run(0.1)
            #expect(player.isSized(size.width, size.height))
        }
    }

    @Test func aLineThatIsGoneIsGivenBackAfterAWhile() {
        var player = Player()
        player.show(.listening, String(story.prefix(110)))
        player.run(1)
        #expect(abs(player.size.height - 61) < 0.5)
        player.show(.listening, sentence)
        player.run(0.9)
        #expect(abs(player.size.height - 61) < 0.5)
        player.run(0.8)
        #expect(player.isSized(640, 40))
    }

    @Test func theFinishedTextRestsAndThenBecomesTheRemoteAgain() {
        var player = Player()
        player.show(.listening, sentence)
        player.run(1)
        player.show(.finishing, sentence)
        player.run(0.3)
        #expect(player.motion.frame.work > 0.95)
        #expect(player.motion.frame.lit < 0.01)
        player.show(.finished, sentence + ".")
        player.run(PreviewMotion.textRest - 0.1)
        #expect(player.size.width > 400)
        #expect(player.motion.frame.opacity == 1)
        #expect(player.motion.frame.work < 0.01)
        // Later calls for the same text do not make it stay.
        player.show(.finished, sentence + ".")
        player.run(0.25)
        #expect(player.motion.stage == .closing)
        #expect(player.size.width < 400)
        #expect(player.motion.frame.opacity == 1)
        player.show(.idle)
        #expect(player.motion.stage == .closing)
        while player.motion.stage == .closing { player.run(1.0 / 60) }
        #expect(player.motion.stage == .fading)
        #expect(abs(player.size.width - 132) < 8)
        #expect(player.now - 10 < 1.3 + PreviewMotion.textRest + 0.6)
        player.run(0.5)
        #expect(player.motion.stage == .hidden)
        player.show(.finished, sentence + ".")
        #expect(player.motion.stage == .hidden)
    }

    @Test func fadesAsItIsWhenNobodySpoke() {
        var player = Player()
        player.show(.listening)
        player.run(0.5)
        player.show(.finishing)
        player.run(0.2)
        player.show(.finished)
        #expect(player.motion.stage == .fading)
        for _ in 0..<30 {
            player.run(1.0 / 60)
            #expect(player.isSized(132, 32))
        }
        #expect(player.motion.stage == .hidden)
    }

    @Test func aFailureCanBeReadAndThenLeaves() {
        var player = Player()
        // Also if it fails before anything was shown.
        player.show(.failed(.engineUnavailable))
        player.run(1)
        #expect(player.motion.frame.shell.lines.map(\.text) == ["Not ready"])
        #expect(player.motion.frame.warning == 1)
        #expect(player.motion.frame.opacity == 1)
        #expect(player.isSized(PreviewMetrics().smallestBoxWidth, 40))
        player.run(PreviewMotion.failureRest + 1.5)
        #expect(player.motion.stage == .hidden)
        // The next press can fail the same way.
        player.show(.failed(.engineUnavailable))
        #expect(player.motion.stage != .hidden)
    }

    @Test func aFailureReplacesALongText() {
        var player = Player()
        player.show(.listening, story)
        player.run(1)
        player.show(.failed(.engineStopped), story)
        player.run(0.8)
        #expect(player.isSized(PreviewMetrics().smallestBoxWidth, 40))
    }

    @Test(arguments: [0.05, 0.12, 0.2, 0.35, 0.6])
    func aNewPressCatchesTheRemoteWhileItLeaves(_ delay: Double) {
        var player = Player()
        player.show(.listening, story)
        player.run(1)
        player.show(.finished, story)
        player.run(PreviewMotion.textRest + delay)
        player.show(.listening)
        #expect(player.motion.stage == .shown)
        player.run(0.1)
        player.show(.listening, sentence)
        player.run(0.9)
        #expect(player.motion.frame.shell.lines.map(\.text) == [sentence])
        #expect(player.motion.frame.opacity == 1)
        #expect(abs(player.size.height - 40) < 0.5)
        #expect(player.hardestJolt { $0.shell.size.width } < 40)
        #expect(player.hardestJolt { $0.shell.size.height } < 10)
        #expect(player.hardestJolt { $0.opacity } < 0.3)
    }

    @Test func aNewPressDuringTheLastWordsStartsAnew() {
        var player = Player()
        player.show(.listening, story)
        player.run(1)
        player.show(.finishing, story)
        player.run(0.2)
        player.show(.listening)
        player.run(1)
        #expect(player.isSized(132, 32))
        #expect(player.motion.frame.opacity == 1)
    }

    @Test func dismissLeavesWithoutWaiting() {
        var player = Player()
        player.show(.listening, sentence)
        player.run(1)
        player.motion.dismiss(at: player.now)
        #expect(player.motion.stage == .closing)
        player.run(1.2)
        #expect(player.motion.stage == .hidden)
        player.motion.dismiss(at: player.now)
        #expect(player.motion.stage == .hidden)

        player.show(.listening)
        player.run(0.3)
        player.show(.idle)
        #expect(player.motion.stage == .fading)
    }

    @Test func theRingShowsWorkWhileAPartIsRecognized() {
        var player = Player()
        player.show(.listening, level: 0.5)
        player.run(0.5)
        #expect(player.motion.frame.work == 0)
        player.show(.listening, level: 0.5, isRecognizing: true)
        player.run(0.5)
        let turn = player.motion.frame.workTurn
        #expect(player.motion.frame.work > 0.95)
        player.run(0.1)
        #expect(player.motion.frame.workTurn != turn)
        #expect(player.motion.frame.lit == 1)
    }

    @Test func reduceMotionFadesBetweenSizes() {
        var player = Player(reducesMotion: true)
        player.show(.listening)
        player.run(0.5)
        player.show(.listening, sentence)
        player.run(0.1)
        #expect(player.motion.frame.oldShell?.size == CGSize(width: 132, height: 32))
        #expect((0.1..<0.9).contains(player.motion.frame.fade))
        player.run(0.6)
        #expect(player.motion.frame.oldShell == nil)
        player.show(.listening, story)
        // The old size keeps the old text while it fades.
        #expect(player.motion.frame.oldShell?.lines.map(\.text) == [sentence])
        player.run(0.6)
        player.show(.finished, story)
        player.run(3)
        #expect(player.motion.stage == .hidden)
        #expect(player.frames.allSatisfy { $0.drop == 0 })
        let sizes = [CGSize(width: 132, height: 32), CGSize(width: 640, height: 40), CGSize(width: 640, height: 103)]
        #expect(player.frames.allSatisfy { sizes.contains($0.shell.size) })
    }

    @Test func survivesAMacThatSleeps() {
        var player = Player()
        player.show(.listening, sentence)
        player.run(0.2)
        player.show(.finished, sentence)
        for _ in 0..<4 {
            player.now += 3600
            player.motion.advance(to: player.now)
        }
        #expect(player.motion.stage == .hidden)
    }
}
