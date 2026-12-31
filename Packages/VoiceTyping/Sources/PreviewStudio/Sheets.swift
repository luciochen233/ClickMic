import SwiftUI
import VoiceTyping
import VoiceTypingUI

struct Sheet {
    let name: String
    let scenes: [Scene]
    /// The space for one scene.
    var cell = CGSize(width: 740, height: 170)
    var columns = 1

    static let all: [Sheet] = [
        Sheet(name: "1-start", scenes: start, cell: CGSize(width: 220, height: 96), columns: 3),
        Sheet(name: "2-stretch", scenes: stretch, cell: CGSize(width: 740, height: 84)),
        Sheet(name: "3-lines", scenes: lines),
        Sheet(name: "4-languages", scenes: languages),
        Sheet(name: "5-end", scenes: end, cell: CGSize(width: 740, height: 84)),
        Sheet(name: "9-saved", scenes: saved, cell: CGSize(width: 740, height: 120)),
        Sheet(name: "6-access", scenes: access, cell: CGSize(width: 740, height: 150)),
    ]

    static let start: [Scene] = {
        let quiet = Scene.Step.show(at: 0, Scene.talking(LiveText(), level: 0.05))
        let loud = Scene.Step.show(at: 0.4, Scene.talking(LiveText(), level: 1))
        let working = VoiceTypingSnapshot(phase: .listening, level: 0.2, isRecognizing: true)
        return [
            Scene(title: "appears, 0.07 s", steps: [quiet], moment: 0.07),
            Scene(title: "quiet", steps: [quiet], moment: 1),
            Scene(title: "half loud", steps: [quiet, .show(at: 0.4, Scene.talking(LiveText(), level: 0.5))], moment: 1),
            Scene(title: "loud", steps: [quiet, loud], moment: 1),
            Scene(title: "recognizing", steps: [quiet, .show(at: 0.4, working)], moment: 1.3),
            Scene(title: "let go", steps: [quiet, .show(at: 0.4, VoiceTypingSnapshot(phase: .finishing))], moment: 1.5),
        ]
    }()

    static let stretch: [Scene] = [0.0, 0.05, 0.1, 0.16, 0.25, 0.5].map { time in
        Scene(
            title: String(format: "+%.2f s", time),
            steps: [
                .show(at: 0, Scene.talking(LiveText(), level: 0.4)),
                .show(at: 1, Scene.talking(LiveText(open: Sample.words))),
            ],
            moment: 1 + time
        )
    }

    static let lines: [Scene] = [
        .still("one line", Sample.short),
        .still("three lines", LiveText(settled: String(Sample.long.settled.prefix(189)), open: " so I will")),
        .still("more than four lines", Sample.long),
        Scene(title: "a line leaves", steps: Scene.typed(Sample.long), moment: 3.13),
    ]

    static let languages: [Scene] = [
        .still("Simplified Chinese", Sample.chinese, .simplifiedChinese),
        .still("Simplified Chinese, long", Sample.chineseLong, .simplifiedChinese),
        .still("Japanese", Sample.japanese, .japanese),
        .still("Korean", Sample.korean, .korean),
        .still("German", Sample.german, .german),
        .still("mixed", Sample.mixed, .simplifiedChinese),
    ]

    static let end: [Scene] = {
        let talking = Scene.Step.show(at: 0, Scene.talking(Sample.short))
        let done = LiveText(settled: "Could you send me the notes from this morning?")
        let finishing = Scene.Step.show(at: 1, VoiceTypingSnapshot(phase: .finishing, text: Sample.short))
        let finished = Scene.Step.show(at: 2, VoiceTypingSnapshot(phase: .finished, text: done))
        let failed = Scene.Step.show(at: 1, VoiceTypingSnapshot(phase: .failed(.engineUnavailable), text: Sample.short))
        return [Scene(title: "last words on their way", steps: [talking, finishing], moment: 1.7)]
            + [(2.6, "finished"), (3.08, "shrinks, +0.08 s"), (3.16, "+0.16 s"), (3.26, "+0.26 s"), (3.45, "+0.45 s")]
            .map { Scene(title: $0.1, steps: [talking, finishing, finished], moment: $0.0) }
            + [Scene(title: "failed", steps: [talking, failed], moment: 2)]
    }()

    static let saved: [Scene] = {
        let done = LiveText(settled: "Could you send me the notes from this morning?")
        let steps: [Scene.Step] = [
            .show(at: 0, Scene.talking(Sample.short)),
            .show(at: 1, VoiceTypingSnapshot(phase: .finished, text: done)),
            .show(at: 1.7, VoiceTypingSnapshot(phase: .failed(.failed("")))),
        ]
        return [
            Scene(title: "+0.1 s", steps: steps, moment: 1.8, message: Sample.saved),
            Scene(title: "saved", steps: steps, moment: 3, message: Sample.saved),
            Scene(title: "German", steps: steps, moment: 3, message: Sample.savedGerman),
            Scene(title: "Simplified Chinese", steps: steps, moment: 3, message: Sample.savedChinese),
            Scene(title: "large text", steps: steps, moment: 3, message: Sample.saved, textSize: 21),
        ]
    }()

    static let access: [Scene] = [
        Scene(
            title: "Reduce Transparency", steps: Scene.typed(Sample.long), moment: 6,
            look: PreviewLook(material: .solid)
        ),
        Scene(
            title: "Increase Contrast", steps: Scene.typed(Sample.long), moment: 6,
            look: PreviewLook(material: .solid, hasClearEdge: true)
        ),
        Scene(
            title: "Reduce Motion, one line to two", steps: [
                .show(at: 0, Scene.talking(Sample.short)),
                .show(at: 1, Scene.talking(LiveText(settled: String(Sample.long.settled.prefix(90))))),
            ],
            moment: 1.12, look: PreviewLook(material: .tint, reducesMotion: true)
        ),
        Scene(
            title: "large text", steps: Scene.typed(Sample.short), moment: 6, textSize: 21
        ),
    ]
}

/// All scenes of a sheet, on the left over a light picture and on the right over a dark one.
struct SheetView: View {
    let sheet: Sheet

    var body: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { column(isOverDark: $0) }
        }
    }

    private func column(isOverDark: Bool) -> some View {
        let rows = stride(from: 0, to: sheet.scenes.count, by: sheet.columns).map {
            Array(sheet.scenes[$0..<min($0 + sheet.columns, sheet.scenes.count)])
        }
        return VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(rows[row].indices, id: \.self) { index in
                        SceneView(scene: rows[row][index], size: sheet.cell, isOverDark: isOverDark)
                    }
                }
            }
        }
    }
}

/// The picture for a settings page, on the colors of a page.
struct PageSheet: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 40) {
            VoiceRemoteView(isListening: false)
            VoiceRemoteView(level: 0.1)
            VoiceRemoteView(level: 0.9)
            VoiceRemoteView(level: 0.5, height: 64)
        }
        .padding(40)
        .background(scheme == .dark ? Color(white: 0.13) : .white)
    }
}

/// The picture in the README: the remote, the first words, and a longer text.
struct ReadmeSheet: View {
    let text: LiveText
    let firstWords: String
    let language: SpeechLanguage

    private var scenes: [(scene: Scene, height: CGFloat)] {
        let quiet = Scene.Step.show(at: 0, Scene.talking(LiveText(), level: 0.7, language: language))
        let words = Scene.Step.show(at: 1, Scene.talking(LiveText(open: firstWords), language: language))
        return [
            (Scene(title: "", steps: [quiet], moment: 1), 62),
            (Scene(title: "", steps: [quiet, words], moment: 3), 84),
            (.still("", text, language), 106),
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(scenes.indices, id: \.self) { index in
                let (scene, height) = scenes[index]
                let frame = scene.frame()
                PreviewPicture(frame: frame, metrics: PreviewMetrics(textSize: scene.textSize), look: scene.look)
                    .frame(width: 760, height: height, alignment: .bottom)
            }
        }
        .padding(.bottom, 30)
        .background(LinearGradient(
            colors: [Color(red: 0.62, green: 0.80, blue: 0.93), Color(red: 0.80, green: 0.76, blue: 0.93)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        ))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct SceneView: View {
    let scene: Scene
    let size: CGSize
    let isOverDark: Bool

    var body: some View {
        let frame = scene.frame()
        let metrics = PreviewMetrics(textSize: scene.textSize)
        let backdrop = Backdrop(isDark: isOverDark).frame(width: size.width, height: size.height)
        ZStack(alignment: .topLeading) {
            backdrop
            if scene.look.material == .tint {
                backdrop.blur(radius: 18).saturation(1.5).mask(alignment: .bottom) {
                    ZStack(alignment: .bottom) {
                        body(of: frame.shell)
                        if let old = frame.oldShell { body(of: old) }
                    }
                    .offset(y: frame.drop - 28)
                }
                .opacity(frame.opacity)
            }
            PreviewPicture(frame: frame, metrics: metrics, look: scene.look)
                .padding(.bottom, 28)
                .opacity(frame.opacity)
            Text(scene.title)
                .font(.system(size: 9))
                .foregroundStyle(isOverDark ? .white : .black)
                .opacity(0.6)
                .padding(5)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private func body(of shell: PreviewFrame.Shell) -> some View {
        RoundedRectangle(cornerRadius: min(shell.size.height, 40 * scene.textSize / 15) / 2, style: .circular)
            .frame(width: shell.size.width, height: shell.size.height)
    }
}

/// Something like a desktop with a window on it: colors, edges and text for the glass to work with.
struct Backdrop: View {
    let isDark: Bool

    var body: some View {
        Canvas { context, size in
            let colors: [Color] = isDark
                ? [Color(red: 0.05, green: 0.07, blue: 0.16), Color(red: 0.20, green: 0.09, blue: 0.28)]
                : [Color(red: 0.72, green: 0.86, blue: 0.97), Color(red: 0.98, green: 0.88, blue: 0.80)]
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)
            ))
            let blobs: [(Double, Double, Double, Color)] = isDark
                ? [(0.2, 0.9, 80, .indigo), (0.75, 0.3, 70, .teal), (0.95, 1, 60, .orange)]
                : [(0.2, 0.9, 80, .mint), (0.75, 0.3, 70, .yellow), (0.95, 1, 60, .pink)]
            for (x, y, radius, color) in blobs {
                let center = CGPoint(x: x * size.width, y: y * size.height)
                context.fill(
                    Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)),
                    with: .color(color.opacity(0.55))
                )
            }
            for line in 0..<Int(size.height / 14) {
                let width = size.width * (0.35 + 0.1 * Double(line * 7 % 5))
                context.fill(
                    Path(CGRect(x: size.width * 0.3, y: Double(line) * 14 + 8, width: width, height: 3)),
                    with: .color((isDark ? Color.white : .black).opacity(0.18))
                )
            }
        }
    }
}
