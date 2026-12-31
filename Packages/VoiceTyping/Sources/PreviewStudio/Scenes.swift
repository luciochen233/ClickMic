import SwiftUI
import VoiceTyping
import VoiceTypingUI

/// A dictation that is played without a clock, to look at any moment of it.
struct Scene {
    enum Step {
        case show(at: Double, VoiceTypingSnapshot)
        case dismiss(at: Double)
    }

    let title: String
    let steps: [Step]
    let moment: Double
    /// A line of the app in place of the failure.
    var message: VoiceTypingPreview.Message?
    var look = PreviewLook(material: .tint)
    var textSize = PreviewMetrics.standardTextSize
    var screen = CGRect(x: 0, y: 0, width: 760, height: 600)

    /// The pictures between the steps count too, because the box waits before it becomes smaller.
    func frame() -> PreviewFrame {
        var motion = PreviewMotion(metrics: PreviewMetrics(textSize: textSize), reducesMotion: look.reducesMotion)
        var now = 0.0
        func play(to time: Double) {
            while now < time {
                now = min(now + 1.0 / 60, time)
                motion.advance(to: now)
            }
        }
        for step in steps {
            switch step {
            case .show(let time, let snapshot):
                guard time <= moment else { break }
                play(to: time)
                let layout = BoxLayout(
                    snapshot: snapshot, failure: message?.title ?? Sample.failure, detail: message?.detail ?? "",
                    textSize: textSize, screen: screen
                )
                motion.show(snapshot, layout: layout, warns: message?.isWarning ?? true, at: time)
            case .dismiss(let time):
                guard time <= moment else { break }
                play(to: time)
                motion.dismiss(at: time)
            }
        }
        play(to: moment)
        return motion.frame
    }
}

enum Sample {
    static let failure = "Download English first, in Voice Typing."
    static let saved = VoiceTypingPreview.Message("Saved in clipboard", detail: "⌘V to paste", isWarning: false)
    static let savedGerman = VoiceTypingPreview.Message(
        "In der Zwischenablage gesichert", detail: "⌘V zum Einsetzen", isWarning: false
    )
    static let savedChinese = VoiceTypingPreview.Message("已保存到剪贴板", detail: "按 ⌘V 粘贴", isWarning: false)
    static let words = "Could you send me the notes from this morning"
    static let short = LiveText(settled: "Could you send me the ", open: "notes from this")
    static let long = LiveText(
        settled: """
        Hi Anna, thanks for the photos from Saturday. I went through them last night and picked twelve for the \
        invitation. The one by the lake is my favorite, but it is a little dark, so I will try to fix that first. \
        Please ask your brother whether he still has the original files, because the ones in the chat are too \
        small to print. If we send everything to the printer by Wednesday, the cards will be here before
        """,
        open: " the weekend, and we can"
    )
    static let readme = LiveText(
        settled: """
        Could you send me the notes from this morning? I would like to read them before the meeting, because we \
        still have to decide who writes
        """,
        open: " the draft"
    )
    static let readmeChinese = LiveText(
        settled: "你能把今天早上的笔记发给我吗？我想在开会之前先看一遍，因为我们还要决定谁来写初稿，另外 Keynote 文件也",
        open: "需要更新一下"
    )
    static let chinese = LiveText(settled: "我们明天下午三点开会，讨论 Keynote 新版本的", open: "语音输入和")
    static let chineseLong = LiveText(
        settled: """
        今天上午我和设计团队开了一个短会，大家一致认为新的预览窗口应该先显示一个很小的遥控器，然后随着说话慢慢变成文本框。\
        另外，iPhone 上的 Keynote 文件我已经发到 iCloud 了，请你在星期三之前看一下，
        """,
        open: "有问题直接告诉"
    )
    static let japanese = LiveText(settled: "明日の会議は午後三時からに変更になりました。資料は今夜までに", open: "共有フォルダーに")
    static let korean = LiveText(
        settled: "내일 오후 세 시에 회의가 있습니다. 발표 자료는 오늘 저녁까지 공유 폴더에 올려 주시고, 궁금한 점이 있으면 언제든지",
        open: " 편하게 연락해"
    )
    static let german = LiveText(
        settled: "Die Datenschutzgrundverordnungskonformitätsprüfung für die Kraftfahrzeughaftpflichtversicherung",
        open: " dauert voraussichtlich"
    )
    static let mixed = LiveText(settled: "把 meeting notes 发给 Müller，", open: "然后 check 一下 budget")
}

extension Scene {
    static func talking(_ text: LiveText, level: Double = 0.6, language: SpeechLanguage = .english) -> VoiceTypingSnapshot {
        VoiceTypingSnapshot(phase: .listening, text: text, level: level, language: language)
    }

    /// Words arrive ten times a second.
    static func typed(_ text: LiveText, from start: Double = 0.6, language: SpeechLanguage = .english) -> [Step] {
        let whole = text.settled + text.open
        let count = whole.count
        let chunk = max(count / 30, 3)
        var steps: [Step] = [.show(at: 0, talking(LiveText(), level: 0.1))]
        var (end, time) = (chunk, start)
        while end < count {
            let settled = min(max(end - text.open.count, 0), text.settled.count)
            let shown = LiveText(
                settled: String(whole.prefix(settled)), open: String(whole.prefix(end).dropFirst(settled))
            )
            steps.append(.show(at: time, talking(shown, level: 0.35 + 0.3 * sin(time * 9), language: language)))
            end += chunk
            time += 0.1
        }
        return steps + [.show(at: time, talking(text, language: language))]
    }

    static func still(_ title: String, _ text: LiveText, _ language: SpeechLanguage = .english) -> Scene {
        let steps = typed(text, language: language)
        return Scene(title: title, steps: steps, moment: 6)
    }
}
