import AppKit
import SwiftUI

/// How the preview is drawn, apart from what it shows.
package struct PreviewLook: Equatable, Sendable {
    package var material: PreviewMaterial
    package var hasClearEdge: Bool
    package var reducesMotion: Bool

    package init(material: PreviewMaterial, hasClearEdge: Bool = false, reducesMotion: Bool = false) {
        self.material = material
        self.hasClearEdge = hasClearEdge
        self.reducesMotion = reducesMotion
    }
}

/// One moment of the preview, at the bottom center of the space it gets.
package struct PreviewPicture: View {
    let frame: PreviewFrame
    let metrics: PreviewMetrics
    let look: PreviewLook

    package init(frame: PreviewFrame, metrics: PreviewMetrics, look: PreviewLook) {
        self.frame = frame
        self.metrics = metrics
        self.look = look
    }

    package var body: some View {
        ZStack(alignment: .bottom) {
            // One after the other, so that two texts never lie on top of each other.
            if let old = frame.oldShell {
                shell(old, contentOpacity: 1 - 2 * frame.fade).opacity(1 - frame.fade)
            }
            shell(frame.shell, contentOpacity: frame.oldShell == nil ? 1 : 2 * frame.fade - 1)
                .opacity(frame.oldShell == nil ? 1 : frame.fade)
        }
        .offset(y: frame.drop)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func shell(_ shell: PreviewFrame.Shell, contentOpacity: Double) -> some View {
        ShellView(shell: shell, contentOpacity: min(max(contentOpacity, 0), 1), frame: frame, metrics: metrics, look: look)
    }
}

private struct ShellView: View {
    let shell: PreviewFrame.Shell
    let contentOpacity: Double
    let frame: PreviewFrame
    let metrics: PreviewMetrics
    let look: PreviewLook

    var body: some View {
        let radius = min(shell.size.height, metrics.boxHeight(rows: 1)) / 2
        ZStack(alignment: .leading) {
            if !shell.lines.isEmpty, shell.textOpacity > 0 {
                PreviewTextView(
                    shell: shell, metrics: metrics, language: frame.language, isStronger: look.hasClearEdge
                )
            }
            RemoteHeadView(
                head: RemoteHead(scale: metrics.scale, openness: shell.openness),
                height: shell.size.height, cornerRadius: radius,
                lit: frame.lit, level: frame.level, work: frame.work, workTurn: frame.workTurn,
                warning: frame.warning, showsWorkAsPulse: look.reducesMotion
            )
        }
        .opacity(contentOpacity)
        .frame(width: shell.size.width, height: shell.size.height, alignment: .leading)
        .background { RemoteBody(cornerRadius: radius, look: look) }
    }
}

/// The body of the remote: one piece with round ends, light on its edge and a shadow.
struct RemoteBody: View {
    let cornerRadius: CGFloat
    let look: PreviewLook
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Real half circles, so that the ring has the same distance everywhere.
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .circular)
        let colors = RemoteColors(isDark: colorScheme == .dark)
        ZStack {
            shadow(shape, isDark: colors.isDark)
            switch look.material {
            case .glass:
                if #available(macOS 26.0, *) { Color.clear.glassEffect(.regular, in: shape) }
            case .blur: BlurredBackground(cornerRadius: cornerRadius)
            case .solid, .tint: EmptyView()
            }
            // Glass takes on the color of what is behind it. This keeps the text readable everywhere.
            shape.fill(LinearGradient(
                colors: [colors.body, colors.bodyShade], startPoint: .top, endPoint: .bottom
            ))
            .opacity(fillOpacity(isDark: colors.isDark))
            if look.hasClearEdge {
                clearEdge(shape, colors)
            } else {
                edgeLight(shape, colors)
            }
        }
    }

    private func fillOpacity(isDark: Bool) -> Double {
        switch look.material {
        case .glass, .tint: isDark ? 0.74 : 0.66
        // Brings a color of its own.
        case .blur: 0.5
        case .solid: 1
        }
    }

    private func clearEdge(_ shape: RoundedRectangle, _ colors: RemoteColors) -> some View {
        shape.strokeBorder(colors.edge.opacity(colors.isDark ? 0.8 : 0.65), lineWidth: 1)
    }

    private func edgeLight(_ shape: RoundedRectangle, _ colors: RemoteColors) -> some View {
        ZStack {
            shape.strokeBorder(
                LinearGradient(
                    stops: colors.isDark
                        ? [.init(color: .white.opacity(0.42), location: 0), .init(color: .white.opacity(0.10), location: 0.5),
                           .init(color: .white.opacity(0.18), location: 1)]
                        : [.init(color: .white, location: 0), .init(color: .white.opacity(0.35), location: 0.5),
                           .init(color: .white.opacity(0.75), location: 1)],
                    startPoint: .top, endPoint: .bottom
                ),
                lineWidth: 1
            )
            shape.inset(by: -0.25).stroke(.black.opacity(colors.isDark ? 0.55 : 0.13), lineWidth: 0.5)
        }
    }

    /// Only around the body: a shadow under it would shine through.
    private func shadow(_ shape: RoundedRectangle, isDark: Bool) -> some View {
        shape.fill(.black)
            .shadow(color: .black.opacity(isDark ? 0.34 : 0.16), radius: 12, y: 5)
            .shadow(color: .black.opacity(isDark ? 0.30 : 0.10), radius: 2, y: 1)
            .overlay { shape.fill(.black).blendMode(.destinationOut) }
            .compositingGroup()
    }
}

/// The text on the body. New words come in from the left, older lines leave at the top.
private struct PreviewTextView: View {
    let shell: PreviewFrame.Shell
    let metrics: PreviewMetrics
    let language: String
    let isStronger: Bool

    /// The space above the first and below the last line.
    private var margin: CGFloat { (metrics.rowBoxHeight - metrics.rowHeight) / 2 }
    private var width: CGFloat { max(shell.size.width - metrics.textStart, 0) }

    var body: some View {
        ZStack {
            ForEach(visibleLines) { line in
                let baseline = baseline(of: line)
                Color.clear.overlay(alignment: .topLeading) {
                    PreviewLineView(line: line, metrics: metrics, language: language, isStronger: isStronger)
                        // All lines have the same distance, also with characters from other fonts.
                        .alignmentGuide(.top) { $0[.firstTextBaseline] - baseline }
                }
            }
        }
        .frame(width: width, height: shell.size.height)
        .mask { revealMask }
        .mask { edgeMask }
        .opacity(shell.textOpacity)
        .padding(.leading, metrics.textStart)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var visibleLines: ArraySlice<PreviewLine> {
        shell.lines.suffix(PreviewMetrics.mostRows + 3)
    }

    private func top(of line: PreviewLine) -> CGFloat {
        shell.size.height - margin - (shell.rows - Double(line.id)) * metrics.rowHeight
    }

    private func baseline(of line: PreviewLine) -> CGFloat {
        let font = metrics.font
        return top(of: line) + (metrics.rowHeight - font.ascender + font.descender) / 2 + font.ascender
    }

    /// The text up to the point it has been revealed to, with a soft end.
    private var revealMask: some View {
        Canvas { context, size in
            var start = shell.lines.dropLast(visibleLines.count).reduce(0) { $0 + $1.width }
            for line in visibleLines {
                let end = shell.reveal - start
                start += line.width
                guard end > 0 else { break }
                let rect = CGRect(x: 0, y: top(of: line), width: size.width, height: metrics.rowHeight)
                    .insetBy(dx: 0, dy: -1)
                context.fill(Path(rect), with: .linearGradient(
                    Gradient(colors: [.black, .clear]),
                    startPoint: CGPoint(x: end - PreviewMotion.revealEdge, y: 0), endPoint: CGPoint(x: end, y: 0)
                ))
            }
        }
    }

    /// Text fades at the edges of the body instead of being cut off.
    private var edgeMask: some View {
        let height = max(shell.size.height, 1)
        // With more than four lines, the oldest one is on its way out.
        let leaving = min(max(shell.rows - Double(PreviewMetrics.mostRows), 0), 1)
        let topEnd = margin * 0.9 + leaving * metrics.rowHeight * 0.5
        return LinearGradient(
            stops: [
                .init(color: .clear, location: leaving * margin * 0.7 / height),
                .init(color: .black, location: topEnd / height),
                .init(color: .black, location: 1 - margin * 0.5 / height),
                .init(color: .clear, location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .mask {
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: min(metrics.textEnd, width))
            }
        }
    }
}

/// As wide as `BoxLayout` has measured the line.
struct PreviewLineView: View {
    let line: PreviewLine
    let metrics: PreviewMetrics
    let language: String
    let isStronger: Bool

    var body: some View {
        Text(styled)
            .font(.system(size: line.isDetail ? metrics.detailSize : metrics.textSize, weight: .medium))
            .lineLimit(1)
            .fixedSize()
    }

    private var styled: AttributedString {
        var settled = AttributedString(String(line.text.prefix(line.settled)))
        settled.foregroundColor = .primary.opacity(line.isDetail ? (isStronger ? 0.85 : 0.65) : 1)
        var open = AttributedString(String(line.text.dropFirst(line.settled)))
        open.foregroundColor = .primary.opacity(isStronger ? 0.75 : 0.55)
        var whole = settled + open
        whole.languageIdentifier = language
        return whole
    }
}

/// The blurred background of systems before macOS 26.
private struct BlurredBackground: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        let radius = (cornerRadius * 2).rounded() / 2
        guard view.maskImage?.capInsets.left != radius else { return }
        let side = 2 * radius + 1
        let mask = NSImage(size: CGSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        view.maskImage = mask
    }
}
