import Foundation
import VoiceTyping

/// A value that is pulled to its target. The movement goes on smoothly when the target changes on the way,
/// and is exact for any time step, so that a slow frame does no harm.
package struct Spring: Equatable, Sendable {
    package var value: Double
    package var velocity = 0.0
    package var target: Double
    /// About how long it takes, in seconds.
    package var response: Double
    /// 1 arrives without swinging over.
    package var damping: Double

    package init(_ value: Double, response: Double, damping: Double = 1) {
        self.value = value
        target = value
        self.response = response
        self.damping = damping
    }

    package mutating func jump(to value: Double) {
        self.value = value
        target = value
        velocity = 0
    }

    package mutating func advance(by time: Double) {
        guard value != target || velocity != 0, time > 0 else { return }
        let frequency = 2 * Double.pi / response
        let offset = value - target
        let decay = exp(-damping * frequency * time)
        let newOffset: Double
        if damping < 1 {
            let swing = frequency * (1 - damping * damping).squareRoot()
            let other = (velocity + damping * frequency * offset) / swing
            let (sine, cosine) = (sin(swing * time), cos(swing * time))
            newOffset = decay * (offset * cosine + other * sine)
            velocity = decay * (other * swing * cosine - offset * swing * sine) - damping * frequency * newOffset
        } else {
            let other = velocity + frequency * offset
            newOffset = decay * (offset + other * time)
            velocity = decay * other - frequency * newOffset
        }
        value = target + newOffset
        if abs(newOffset) < 0.002, abs(velocity) < 0.02 { jump(to: target) }
    }
}

/// One picture of the preview: everything the drawing needs to know.
package struct PreviewFrame: Equatable, Sendable {
    package struct Shell: Equatable, Sendable {
        package var size: CGSize
        /// From 0, the tiny remote, to 1, a box with text.
        package var openness: Double
        /// How many lines have moved in, also those that have left at the top.
        package var rows: Double
        package var lines: [PreviewLine]
        /// The text is visible up to here, measured along all lines.
        package var reveal: Double
        package var textOpacity: Double
    }

    package var shell: Shell
    package var language: String
    /// With Reduce Motion, one shell fades into the next.
    package var oldShell: Shell?
    package var fade: Double = 1

    package var opacity: Double
    /// Points below its place, while it appears and leaves.
    package var drop: Double
    /// The light in the microphone button.
    package var lit: Double
    package var level: Double
    /// The sign of work on the ring.
    package var work: Double
    package var workTurn: Double
    package var warning: Double
}

/// Moves the preview from what it shows to what it should show. It knows no clock: the caller passes the time.
package struct PreviewMotion: Sendable {
    package enum Stage: Equatable, Sendable {
        case hidden
        case shown
        /// The text is complete and can be read until then.
        case resting(until: TimeInterval)
        /// Becomes the tiny remote again.
        case closing
        case fading
    }

    /// How far the edge of new text is blurred.
    static let revealEdge = 36.0
    /// A shorter text makes the box smaller only if it stays shorter for this long.
    static let patience = 1.0
    static let textRest = 1.0
    static let failureRest = 3.2

    package let metrics: PreviewMetrics
    package var reducesMotion: Bool
    package private(set) var stage = Stage.hidden

    private var time: TimeInterval = 0
    private var phase = VoiceTypingSnapshot.Phase.idle
    private var layout: BoxLayout?
    private var lines: [PreviewLine] = []
    private var smallerSince: TimeInterval?

    private var width: Spring
    /// The height of the box, in lines.
    private var height = Spring(1, response: 0.38)
    /// Moves the lines up. The same as the height, until there are more lines than the box can show.
    private var rows = Spring(1, response: 0.38)
    private var reveal = Spring(0, response: 0.3)
    private var textOpacity = Spring(0, response: 0.2)
    private var opacity = Spring(0, response: 0.22)
    private var drop = Spring(0, response: 0.36, damping: 0.8)
    private var lit = Spring(0, response: 0.25)
    private var level = Spring(0, response: 0.12)
    private var work = Spring(0, response: 0.3)
    private var workTurn = 0.0
    private var warning = Spring(0, response: 0.25)
    private var oldShell: PreviewFrame.Shell?
    private var fade = Spring(1, response: 0.3)

    package init(metrics: PreviewMetrics, reducesMotion: Bool = false) {
        self.metrics = metrics
        self.reducesMotion = reducesMotion
        width = Spring(metrics.remote.width, response: 0.46)
    }

    // MARK: What to show

    /// `warns` is for a failure: false shows it as good news.
    package mutating func show(
        _ snapshot: VoiceTypingSnapshot, layout: BoxLayout, warns: Bool = true, at now: TimeInterval
    ) {
        advance(to: now)
        let previous = phase
        phase = snapshot.phase
        let isNewPhase = previous != phase

        switch snapshot.phase {
        case .idle:
            // Also comes after a finished text, which goes away by itself.
            if stage == .shown { fadeOut() }
            return
        case .listening, .finishing:
            if stage != .shown || (previous == .finishing && phase == .listening) { begin() }
        case .finished:
            guard isOpen else { return }
            // Nobody spoke.
            guard layout.form == .box else { return fadeOut() }
        case .failed:
            guard isOpen || isNewPhase else { return }
            if !isOpen { begin() }
        }

        self.layout = layout
        lit.target = phase == .listening ? 1 : 0
        setLevel(phase == .listening ? snapshot.level : 0)
        work.target = phase == .finishing || (phase == .listening && snapshot.isRecognizing) ? 1 : 0
        var isFailure = false
        if case .failed = phase { isFailure = true }
        warning.target = isFailure && warns ? 1 : 0
        // In this order, because the old shell fades with the old text.
        fit(atOnce: isFailure && isNewPhase)
        setText(layout.lines, startsAnew: isFailure && isNewPhase)

        if isNewPhase, phase == .finished || isFailure {
            stage = .resting(until: now + (isFailure ? Self.failureRest : Self.textRest))
        }
    }

    private var isOpen: Bool {
        switch stage {
        case .shown, .resting: true
        case .hidden, .closing, .fading: false
        }
    }

    /// Leaves without waiting.
    package mutating func dismiss(at now: TimeInterval) {
        advance(to: now)
        guard isOpen else { return }
        if lines.isEmpty || textOpacity.target == 0 { fadeOut() } else { close() }
    }

    private mutating func begin() {
        if stage == .hidden {
            width.jump(to: metrics.remote.width)
            height.jump(to: 1)
            textOpacity.jump(to: 0)
            opacity.jump(to: 0)
            for light in [\PreviewMotion.lit, \.level, \.work, \.warning] { self[keyPath: light].jump(to: 0) }
            oldShell = nil
            lines = []
            drop.jump(to: reducesMotion ? 0 : 10 * metrics.scale)
        }
        stage = .shown
        opacity.target = 1
        drop.target = 0
        // An older text fades while the box becomes small again.
        textOpacity.target = 0
        warning.target = 0
        smallerSince = nil
        moveShell(width: metrics.remote.width, height: 1)
    }

    private mutating func setLevel(_ value: Double) {
        level.target = min(max(value, 0), 1)
        level.response = level.target > level.value ? 0.12 : 0.34
    }

    private mutating func setText(_ new: [PreviewLine], startsAnew: Bool) {
        guard !new.isEmpty else { return }
        let end = new.reduce(0) { $0 + $1.width } + Self.revealEdge
        if startsAnew || lines.isEmpty || textOpacity.target == 0 {
            reveal.jump(to: 0)
            rows.jump(to: 1)
            textOpacity.jump(to: 1)
        }
        lines = new
        reveal.target = end
        if reducesMotion || reveal.value > end { reveal.jump(to: end) }
        placeRows()
    }

    /// A line that is gone leaves its place free until the box becomes smaller.
    private mutating func placeRows() {
        rows.target = max(Double(lines.count), height.target)
        if reducesMotion { rows.jump(to: rows.target) }
    }

    /// Makes the box as large as the text needs. It grows at once and becomes smaller only after a while,
    /// because a word that is still open can become shorter and longer again.
    private mutating func fit(atOnce: Bool = false) {
        guard let layout else { return }
        let isBox = layout.form == .box
        let wantedWidth = reducesMotion && isBox ? layout.widest : layout.frame.width
        let wantedHeight = Double(min(max(layout.lines.count, 1), PreviewMetrics.mostRows))
        if atOnce { return moveShell(width: wantedWidth, height: wantedHeight) }

        if wantedHeight < height.target || (!isBox && width.target > wantedWidth) {
            let since = smallerSince ?? time
            smallerSince = since
            if time - since >= Self.patience {
                smallerSince = nil
                if !isBox { textOpacity.target = 0 }
                return moveShell(width: isBox ? width.target : wantedWidth, height: wantedHeight)
            }
        } else {
            smallerSince = nil
        }
        moveShell(width: max(wantedWidth, width.target), height: max(wantedHeight, height.target))
    }

    private mutating func close() {
        stage = .closing
        lit.target = 0
        work.target = 0
        warning.target = 0
        setLevel(0)
        textOpacity.target = 0
        moveShell(width: metrics.remote.width, height: 1)
    }

    private mutating func fadeOut() {
        stage = .fading
        lit.target = 0
        work.target = 0
        setLevel(0)
        opacity.target = 0
        if !reducesMotion { drop.target = 6 * metrics.scale }
    }

    private mutating func moveShell(width newWidth: Double, height newHeight: Double) {
        guard newWidth != width.target || newHeight != height.target else { return }
        if reducesMotion {
            oldShell = shell
            fade.jump(to: 0)
            fade.target = 1
            width.jump(to: newWidth)
            height.jump(to: newHeight)
            return
        }
        // The first stretch swings a little. After that the box only follows the words.
        let isOpening = openness < 1 && newWidth > width.value
        width.damping = isOpening ? 0.78 : newWidth < width.value ? 0.86 : 1
        width.target = newWidth
        height.target = newHeight
    }

    // MARK: Time

    package mutating func advance(to now: TimeInterval) {
        let step = max(now - time, 0)
        time = max(now, time)
        guard stage != .hidden else { return }

        width.advance(by: step)
        // First wider, then higher.
        if openness > 0.7 || height.target < height.value {
            height.advance(by: step)
            rows.advance(by: step)
        }
        reveal.advance(by: step)
        textOpacity.advance(by: step)
        opacity.advance(by: step)
        drop.advance(by: step)
        lit.advance(by: step)
        level.advance(by: step)
        work.advance(by: step)
        warning.advance(by: step)
        fade.advance(by: step)
        if fade.value == 1 { oldShell = nil }
        workTurn = work.value > 0 ? (workTurn + step / 1.4).truncatingRemainder(dividingBy: 1) : 0

        switch stage {
        case .shown:
            if smallerSince != nil {
                fit()
                placeRows()
            }
        case .resting(let end):
            if now >= end { close() }
        case .closing:
            if abs(width.value - metrics.remote.width) < 3, height.value < 1.1, oldShell == nil { fadeOut() }
        case .fading:
            if opacity.value < 0.01 {
                stage = .hidden
                lines = []
                // The same failure is shown again after the next press.
                if case .failed = phase { phase = .idle }
            }
        case .hidden: break
        }
    }

    // MARK: The picture

    private var openness: Double {
        min(max((width.value - metrics.remote.width) / (metrics.smallestBoxWidth - metrics.remote.width), 0), 1)
    }

    private var shell: PreviewFrame.Shell {
        let open = openness
        let remoteHeight = metrics.remote.height
        return PreviewFrame.Shell(
            size: CGSize(
                width: width.value,
                height: remoteHeight + (metrics.boxHeight(rows: height.value) - remoteHeight) * open
            ),
            openness: open, rows: rows.value, lines: lines, reveal: reveal.value,
            textOpacity: textOpacity.value * open
        )
    }

    package var frame: PreviewFrame {
        PreviewFrame(
            shell: shell, language: layout?.language ?? BoxLayout.unknownLanguage,
            oldShell: oldShell, fade: fade.value,
            opacity: min(max(opacity.value, 0), 1), drop: drop.value,
            lit: lit.value, level: min(max(level.value, 0), 1),
            work: work.value, workTurn: workTurn, warning: warning.value
        )
    }
}
