import AppKit
import SwiftUI
import Testing
import VoiceTyping
@testable import VoiceTypingUI

@Suite struct BoxLayoutTests {
    static let screen = CGRect(x: 100, y: 70, width: 1400, height: 800)
    let metrics = PreviewMetrics()

    func layout(
        _ settled: String, _ open: String = "", _ language: SpeechLanguage? = .english,
        phase: VoiceTypingSnapshot.Phase = .listening, textSize: CGFloat = 15, screen: CGRect = screen
    ) -> BoxLayout {
        BoxLayout(
            snapshot: VoiceTypingSnapshot(
                phase: phase, text: LiveText(settled: settled, open: open), language: language
            ),
            failure: "Not ready", textSize: textSize, screen: screen
        )
    }

    @Test func startsAsATinyRemoteAtTheBottomCenter() {
        let layout = layout("")
        #expect(layout.form == .remote)
        #expect(layout.frame.size == CGSize(width: 132, height: 32))
        #expect(layout.frame.midX == Self.screen.midX)
        #expect(layout.frame.minY == Self.screen.minY + BoxLayout.gap)
        #expect(self.layout("", " \n").form == .remote)
        #expect(self.layout("Hello", phase: .idle).form == .nothing)
    }

    @Test func growsInWidthFirstAndThenInHeight() {
        let short = layout("Hello")
        let sentence = layout("Hello, could you send me the notes?")
        let long = layout(String(repeating: "Hello there. ", count: 12))
        let veryLong = layout(String(repeating: "Hello there. ", count: 60))
        #expect(short.frame.width < sentence.frame.width)
        #expect(short.frame.height == 40)
        #expect(sentence.frame.height == 40)
        #expect(sentence.frame.width < 640)
        #expect(long.frame.width == 640)
        #expect(long.lines.count > 1)
        #expect(long.frame.height == 40 + CGFloat(long.lines.count - 1) * 21)
        #expect(veryLong.lines.count > 4)
        #expect(veryLong.frame.size == CGSize(width: 640, height: 103))
        #expect([short, sentence, long, veryLong].allSatisfy { $0.frame.minY == Self.screen.minY + BoxLayout.gap })
    }

    @Test func staysOnASmallScreenAndGrowsWithTheText() {
        let text = String(repeating: "Hello there. ", count: 60)
        let small = CGRect(x: 0, y: 0, width: 500, height: 400)
        let onSmall = layout(text, screen: small)
        #expect(onSmall.frame.width == 452)
        #expect(onSmall.lines.allSatisfy { $0.width <= 452 - metrics.textStart - metrics.textEnd })
        #expect(layout("", textSize: 30).frame.size == CGSize(width: 264, height: 64))
        #expect(layout(text, textSize: 30).frame.height == 206)
    }

    @Test(arguments: [
        ("Hi Anna, thanks for the photos from Saturday. I went through them last night and picked twelve", SpeechLanguage.english),
        ("今天上午我和设计团队开了一个短会，大家一致认为新的预览窗口应该先显示一个很小的遥控器，然后随着说话慢慢变成文本框。", .simplifiedChinese),
        ("明日の会議は午後三時からに変更になりました。資料は今夜までに共有フォルダーに入れておいてください。", .japanese),
        ("내일 오후 세 시에 회의가 있습니다. 발표 자료는 오늘 저녁까지 공유 폴더에 올려 주시고, 궁금한 점이 있으면", .korean),
        ("Die Datenschutzgrundverordnungskonformitätsprüfung für die Kraftfahrzeughaftpflichtversicherung dauert", .german),
    ])
    @MainActor func linesHoldTheWholeTextAndFitTheBox(text: String, language: SpeechLanguage) {
        for known in [language, nil] {
            let layout = layout(String(text.prefix(30)), String(text.dropFirst(30)), known)
            #expect(layout.lines.count > 1)
            #expect(layout.lines.map(\.text).joined() == text)
            #expect(layout.lines.reduce(0) { $0 + $1.settled } == 30)
            #expect(layout.lines.map(\.id) == Array(layout.lines.indices))
            // Otherwise the end of a line would be cut off.
            for line in layout.lines {
                let view = NSHostingView(rootView: PreviewLineView(
                    line: line, metrics: metrics, language: layout.language, isStronger: false
                ))
                let spaces = CGFloat(line.text.reversed().prefix { $0 == " " }.count) * 5
                #expect(abs(view.fittingSize.width - line.width) <= 2 + spaces)
            }
        }
    }

    @Test func koreanIsBrokenBetweenWords() {
        let text = "내일 오후 세 시에 회의가 있습니다. 발표 자료는 오늘 저녁까지 공유 폴더에 올려 주시고, 궁금한 점이 있으면 언제든지"
        let lines = layout(text, "", .korean).lines
        #expect(lines.count == 2)
        #expect(lines[0].text.hasSuffix(" "))
    }

    @Test func newerWordsLeaveOlderLinesAlone() {
        let words = "The one by the lake is my favorite, but it is a little dark, so I will try to fix that first, and then "
        let before = layout(words, "we can").lines
        let after = layout(words, "weekend and more words that go on").lines
        #expect(before.count > 1)
        #expect(before.dropLast() == after.prefix(before.count - 1))
    }

    @Test func measuringOnlyWhatIsNewGivesTheSameLines() {
        let text = """
        Hi Anna, thanks for the photos. 今天上午我和设计团队开了一个短会，大家一致认为新的预览窗口应该先显示一个很小的遥控器。\
        내일 오후 세 시에 회의가 있습니다. 발표 자료는 오늘 저녁까지 공유 폴더에 올려 주시고, 궁금한 점이 있으면 연락해 주세요. \
        Die Datenschutzgrundverordnungskonformitätsprüfung dauert. 明日の会議は午後三時からに変更になりました。👩‍👩‍👧 And one more line.
        """
        var previous: BoxLayout?
        for end in stride(from: 3, through: text.count, by: 7) {
            // The last word is often heard wrong at first.
            for open in [" wrongly heard words", String(text.prefix(end).suffix(5))] {
                let snapshot = VoiceTypingSnapshot(
                    phase: .listening, text: LiveText(settled: String(text.prefix(end - 5 > 0 ? end - 5 : 0)), open: open)
                )
                let whole = BoxLayout(snapshot: snapshot, textSize: 15, screen: Self.screen)
                let quick = BoxLayout(snapshot: snapshot, textSize: 15, screen: Self.screen, previous: previous)
                #expect(whole == quick)
                previous = quick
            }
        }
        #expect((previous?.lines.count ?? 0) > 4)
    }

    @Test func aFailureShowsItsTextOnly() {
        let layout = layout("Hello, could you", phase: .failed(.engineStopped))
        #expect(layout.lines.map(\.text) == ["Not ready"])
        #expect(layout.lines[0].settled == 9)
    }

    @Test func aMessageHasASmallerLineBelowIt() {
        func message(_ detail: String) -> BoxLayout {
            BoxLayout(
                snapshot: VoiceTypingSnapshot(phase: .failed(.failed(""))), failure: "Saved in clipboard", detail: detail,
                textSize: 15, screen: Self.screen
            )
        }
        let layout = message("⌘V to paste"), oneLine = message("")
        #expect(layout.lines.map(\.text) == ["Saved in clipboard", "⌘V to paste"])
        #expect(layout.lines.map(\.isDetail) == [false, true])
        #expect(layout.lines[1].width < layout.lines[0].width)
        // As wide as one line needs, not as wide as a text that goes on in the next line.
        #expect(layout.frame.width == oneLine.frame.width)
        #expect(layout.frame.height > oneLine.frame.height)
        #expect(oneLine.lines.count == 1)
    }

    @Test func lineBreaksInTheTextDoNotBreakTheBox() {
        #expect(layout("One\ntwo").lines.map(\.text) == ["One two"])
    }
}
