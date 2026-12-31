import AppKit
import VoiceTyping

/// All sizes, for a text size of 15 points. They grow with the text.
package struct PreviewMetrics: Equatable, Sendable {
    package static let standardTextSize: CGFloat = 15
    package static let mostRows = 4

    package let textSize: CGFloat
    /// For the line below a message.
    package let detailSize: CGFloat
    package let scale: CGFloat
    /// The tiny remote.
    package let remote: CGSize
    package let rowHeight: CGFloat
    /// The box with one line. Its ends are half circles, and higher boxes keep their radius.
    package let rowBoxHeight: CGFloat
    package let smallestBoxWidth: CGFloat
    package let widestBoxWidth: CGFloat
    /// Where the text starts, seen from the left end.
    package let textStart: CGFloat
    package let textEnd: CGFloat
    /// Free space between the newest word and the end of the box while it grows.
    package let lead: CGFloat

    package init(textSize: CGFloat = standardTextSize) {
        self.textSize = textSize
        scale = textSize / Self.standardTextSize
        func scaled(_ value: CGFloat) -> CGFloat { (value * textSize / Self.standardTextSize).rounded() }
        detailSize = scaled(12)
        remote = CGSize(width: scaled(132), height: scaled(32))
        rowHeight = scaled(21)
        rowBoxHeight = scaled(40)
        smallestBoxWidth = scaled(210)
        widestBoxWidth = scaled(640)
        textStart = scaled(96)
        textEnd = scaled(20)
        lead = scaled(22)
    }

    func boxHeight(rows: Double) -> CGFloat {
        rowBoxHeight + (min(max(rows, 1), Double(Self.mostRows)) - 1) * rowHeight
    }

    var font: NSFont { .systemFont(ofSize: textSize, weight: .medium) }
    var detailFont: NSFont { .systemFont(ofSize: detailSize, weight: .medium) }
}

/// One line of the text in the box.
package struct PreviewLine: Equatable, Identifiable, Sendable {
    /// Its place from the top.
    package let id: Int
    package let text: String
    /// How many of its characters no longer change.
    package let settled: Int
    package let width: CGFloat
    /// The smaller line below a message.
    package var isDetail = false
}

/// What to show and how large. Always the same for the same input: how it gets there is up to `PreviewMotion`.
package struct BoxLayout: Equatable, Sendable {
    package enum Form: Equatable, Sendable {
        case nothing
        /// The tiny remote.
        case remote
        /// The remote with text in its long body.
        case box
    }

    package let form: Form
    package let lines: [PreviewLine]
    /// Decides how some Chinese and Japanese characters are drawn, and how wide they are.
    package let language: String
    /// In the coordinates of the screen.
    package let frame: CGRect
    /// As wide as it can become here.
    package let widest: CGFloat
    let textSize: CGFloat

    /// Between the box and the Dock or the edge of the screen.
    static let gap: CGFloat = 20
    static let sideMargin: CGFloat = 24
    package static let unknownLanguage = "en"

    /// `screen` is the part of the screen without the Dock and the menu bar. `failure` is the text for a failure,
    /// and `detail` a smaller line below it. `previous` only saves time: lines that are still the same are
    /// not measured again.
    package init(
        snapshot: VoiceTypingSnapshot, failure: String = "", detail: String = "", textSize: CGFloat, screen: CGRect,
        previous: BoxLayout? = nil
    ) {
        let metrics = PreviewMetrics(textSize: textSize)
        let widest = Self.widestBox(metrics, on: screen)
        self.widest = widest
        self.textSize = textSize

        let settled: String, open: String
        switch snapshot.phase {
        case .idle: (settled, open) = ("", "")
        case .failed: (settled, open) = (failure, "")
        case .listening, .finishing, .finished: (settled, open) = (snapshot.text.settled, snapshot.text.open)
        }
        let language = snapshot.language?.rawValue ?? Self.unknownLanguage
        self.language = language
        let isSameKind = previous.map { ($0.language, $0.widest, $0.textSize) == (language, widest, textSize) } ?? false
        let room = widest - metrics.textStart - metrics.textEnd
        var lines = Self.lines(
            settled: settled, open: open, language: language, width: room, font: metrics.font,
            previous: isSameKind ? previous?.lines ?? [] : []
        )
        var hasDetail = false
        if case .failed = snapshot.phase, !lines.isEmpty,
           let line = Self.lines(settled: detail, open: "", language: language, width: room, font: metrics.detailFont).first {
            hasDetail = true
            lines.append(PreviewLine(
                id: lines.count, text: line.text, settled: line.settled, width: line.width, isDetail: true
            ))
        }
        self.lines = lines

        let size: CGSize
        if snapshot.phase == .idle {
            form = .nothing
            size = metrics.remote
        } else if lines.isEmpty {
            form = .remote
            size = metrics.remote
        } else {
            form = .box
            let isGrowing = snapshot.phase == .listening
            // A text that goes on in the next line needs all the room. A line with another one below it does not.
            let isWide = lines.count > (hasDetail ? 2 : 1)
            let text = isWide ? widest : (lines.map(\.width).max() ?? 0).rounded(.up)
            let width = metrics.textStart + text + metrics.textEnd + (isGrowing ? metrics.lead : 0)
            size = CGSize(
                width: min(max(width, metrics.smallestBoxWidth), widest),
                height: metrics.boxHeight(rows: Double(lines.count))
            )
        }
        frame = CGRect(
            x: (screen.midX - size.width / 2).rounded(), y: screen.minY + Self.gap,
            width: size.width, height: size.height
        )
    }

    static func widestBox(_ metrics: PreviewMetrics, on screen: CGRect) -> CGFloat {
        min(metrics.widestBoxWidth, max(screen.width - 2 * sideMargin, metrics.smallestBoxWidth))
    }

    /// Breaks the text into lines the way each language does it. The width is always the same while a box grows,
    /// so words stay in their line.
    static func lines(
        settled: String, open: String, language: String, width: CGFloat, font: NSFont, previous: [PreviewLine] = []
    ) -> [PreviewLine] {
        func onOneLine(_ text: String) -> String {
            String(text.map { $0.isNewline ? " " : $0 })
        }
        let whole = onOneLine(settled) + onOneLine(open)
        let start = whole.prefix { $0.isWhitespace }.count
        let text = String(whole.dropFirst(start))
        guard text.contains(where: { !$0.isWhitespace }) else { return [] }
        let settledCount = max(settled.count - start, 0)

        var lines: [PreviewLine] = []
        var characters = 0
        func add(_ line: String, width: CGFloat) {
            let count = line.count
            lines.append(PreviewLine(
                id: lines.count, text: line, settled: min(max(settledCount - characters, 0), count), width: width
            ))
            characters += count
        }

        // Where a line ends depends on the word after it, so a line stays if the next one is the same too.
        var rest = text[...]
        for (line, next) in zip(previous, previous.dropFirst()) {
            let after = rest.dropFirst(line.text.count)
            guard rest.hasPrefix(line.text), after.hasPrefix(next.text) else { break }
            add(line.text, width: line.width)
            rest = after
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        // Korean is broken between words, as in books.
        paragraph.lineBreakStrategy = .hangulWordPriority
        let storage = NSTextStorage(string: String(rest), attributes: [
            .font: font, .paragraphStyle: paragraph, NSAttributedString.Key(kCTLanguageAttributeName as String): language,
        ])
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let manager = NSLayoutManager()
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)

        let source = storage.string as NSString
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { _, used, _, glyphs, _ in
            let range = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            add(source.substring(with: range), width: min(used.width, width))
        }
        return lines
    }
}
