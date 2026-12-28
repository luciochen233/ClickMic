import AppKit
import SwiftUI

/// How the preview is drawn, apart from what it shows.
package struct PreviewLook: Equatable, Sendable {
    package var material: PreviewMaterial
    package var hasClearEdge: Bool
    package var reducesMotion: Bool
    /// Chinese and Japanese write some characters differently.
    package var language: String?

    package init(
        material: PreviewMaterial, hasClearEdge: Bool = false, reducesMotion: Bool = false, language: String? = nil
    ) {
        self.material = material
        self.hasClearEdge = hasClearEdge
        self.reducesMotion = reducesMotion
        self.language = language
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
            if let old = frame.oldShell {
                // The larger one is on top and changes, so that the smaller one never shines through.
                let isGrowing = frame.shell.size.width * frame.shell.size.height > old.size.width * old.size.height
                shell(old).opacity(isGrowing ? 1 : 1 - frame.fade).zIndex(isGrowing ? 0 : 1)
                shell(frame.shell).opacity(isGrowing ? frame.fade : 1)
            } else {
                shell(frame.shell)
            }
        }
        .offset(y: frame.drop)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .environment(\.layoutDirection, .leftToRight)
        .environment(\.locale, look.language.map(Locale.init(identifier:)) ?? .current)
    }

    private func shell(_ shell: PreviewFrame.Shell) -> some View {
        ShellView(shell: shell, frame: frame, metrics: metrics, look: look)
    }
}

private struct ShellView: View {
    let shell: PreviewFrame.Shell
    let frame: PreviewFrame
    let metrics: PreviewMetrics
    let look: PreviewLook

    var body: some View {
        let radius = min(shell.size.height, metrics.boxHeight(rows: 1)) / 2
        ZStack(alignment: .leading) {
            if !shell.lines.isEmpty, shell.textOpacity > 0 {
                PreviewTextView(shell: shell, metrics: metrics, isStronger: look.hasClearEdge)
            }
            RemoteHeadView(
                head: RemoteHead(scale: metrics.scale, openness: shell.openness),
                height: shell.size.height, cornerRadius: radius,
                lit: frame.lit, level: frame.level, work: frame.work, workTurn: frame.workTurn,
                warning: frame.warning, showsWorkAsPulse: look.reducesMotion
            )
        }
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
        if look.material == .glass, #available(macOS 26.0, *) {
            Color.clear
                .glassEffect(.regular.tint(colors.body.opacity(colors.isDark ? 0.55 : 0.45)), in: shape)
                .overlay { if look.hasClearEdge { clearEdge(shape, colors) } }
        } else {
            ZStack {
                shadow(shape, isDark: colors.isDark)
                if look.material == .blur {
                    BlurredBackground(cornerRadius: cornerRadius)
                }
                shape.fill(LinearGradient(
                    colors: [colors.body, colors.bodyShade], startPoint: .top, endPoint: .bottom
                ))
                .opacity(look.material == .solid || look.material == .glass ? 1 : colors.isDark ? 0.66 : 0.70)
                if look.hasClearEdge {
                    clearEdge(shape, colors)
                } else {
                    edgeLight(shape, colors)
                }
            }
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
    let isStronger: Bool

    /// The space above the first and below the last line.
    private var margin: CGFloat { (metrics.rowBoxHeight - metrics.rowHeight) / 2 }
    private var width: CGFloat { max(shell.size.width - metrics.textStart, 0) }

    var body: some View {
        ZStack {
            ForEach(visibleLines) { line in
                let baseline = baseline(of: line)
                Color.clear.overlay(alignment: .topLeading) {
                    Text(styled(line))
                        .font(.system(size: metrics.textSize, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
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

    private func styled(_ line: PreviewLine) -> AttributedString {
        var settled = AttributedString(String(line.text.prefix(line.settled)))
        settled.foregroundColor = .primary
        var open = AttributedString(String(line.text.dropFirst(line.settled)))
        open.foregroundColor = .primary.opacity(isStronger ? 0.75 : 0.55)
        return settled + open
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
        let topEnd = margin * 0.9 + leaving * metrics.rowHeight * 0.55
        return LinearGradient(
            stops: [
                .init(color: .clear, location: leaving * 0.03),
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
