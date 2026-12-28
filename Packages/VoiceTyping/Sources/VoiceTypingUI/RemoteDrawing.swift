import SwiftUI

/// What the body of the remote is made of.
package enum PreviewMaterial: Equatable, Sendable {
    /// Liquid Glass, from macOS 26.
    case glass
    /// The blurred background of older systems.
    case blur
    /// For Reduce Transparency, and where the remote is part of a page.
    case solid
    /// Only the color of the glass, for pictures: glass needs a window on a screen.
    case tint
}

/// Graphite buttons on a silver body, or on a dark one.
struct RemoteColors {
    let isDark: Bool

    var body: Color { isDark ? Color(white: 0.12) : Color(white: 0.965) }
    var bodyShade: Color { isDark ? Color(white: 0.07) : Color(white: 0.90) }
    var edge: Color { isDark ? .white : .black }
    var keyTop: Color { isDark ? Color(white: 0.60) : Color(white: 0.36) }
    var keyBottom: Color { isDark ? Color(white: 0.43) : Color(white: 0.21) }
    var dishTop: Color { isDark ? Color(white: 0.30) : Color(white: 0.19) }
    var dishBottom: Color { isDark ? Color(white: 0.47) : Color(white: 0.31) }
    var light: Color {
        isDark ? Color(red: 0.24, green: 0.86, blue: 0.70) : Color(red: 0.05, green: 0.68, blue: 0.55)
    }
    var warning: Color {
        isDark ? Color(red: 1.0, green: 0.62, blue: 0.22) : Color(red: 0.93, green: 0.47, blue: 0.05)
    }
}

/// Where the parts of the remote are. From the left: the ring, the microphone button, and two rows of small
/// buttons with the volume rocker, like a remote that lies on its side.
struct RemoteHead {
    let scale: CGFloat
    let openness: CGFloat

    private func between(_ remote: CGFloat, _ box: CGFloat) -> CGFloat {
        (remote + (box - remote) * openness) * scale
    }

    var ringCenter: CGFloat { between(16, 20) }
    var ringRadius: CGFloat { between(12, 14) }
    var microphoneCenter: CGFloat { between(39.5, 46) }
    var microphoneRadius: CGFloat { between(7, 7.5) }
    var keyRadius: CGFloat { between(3.1, 3.1) }
    var firstKey: CGFloat { between(55, 62) }
    var keyStep: CGFloat { between(8.6, 8.2) }
    var keyRow: CGFloat { between(4.7, 4.7) }
    /// Room for the light around the microphone button.
    var width: CGFloat { between(100, 110) }
}

/// Everything on the body: ring, buttons and the light in the microphone button.
struct RemoteHeadView: View {
    let head: RemoteHead
    let height: CGFloat
    let cornerRadius: CGFloat
    var lit: Double
    var level: Double
    var work: Double
    var workTurn: Double
    var warning: Double
    var showsWorkAsPulse = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Canvas { context, size in
            let colors = RemoteColors(isDark: colorScheme == .dark)
            // The light stays inside of the body.
            context.clip(to: Path(
                roundedRect: CGRect(x: 0, y: 0, width: size.width + cornerRadius, height: size.height),
                cornerRadius: cornerRadius
            ))
            drawLight(&context, colors)
            drawRing(&context, colors)
            drawMicrophone(&context, colors)
            drawKeys(&context, colors)
        }
        .frame(width: head.width, height: height)
        .accessibilityHidden(true)
    }

    private func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> CGRect {
        CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
    }

    private func vertical(_ top: Color, _ bottom: Color, in rect: CGRect) -> GraphicsContext.Shading {
        .linearGradient(
            Gradient(colors: [top, bottom]),
            startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)
        )
    }

    private func drawKey(_ context: GraphicsContext, _ colors: RemoteColors, _ rect: CGRect) {
        let path = Path(roundedRect: rect, cornerRadius: rect.height / 2)
        context.fill(path, with: vertical(colors.keyTop, colors.keyBottom, in: rect))
        // The upper edge catches the light.
        context.stroke(
            Path(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), cornerRadius: rect.height / 2),
            with: vertical(.white.opacity(0.45), .white.opacity(0.04), in: rect), lineWidth: 0.5
        )
    }

    private func drawLight(_ context: inout GraphicsContext, _ colors: RemoteColors) {
        guard lit > 0 else { return }
        let center = CGPoint(x: head.microphoneCenter, y: height / 2)
        let radius = head.microphoneRadius + (6 + 22 * level) * head.scale
        let strength = lit * (0.42 + 0.46 * level)
        // Falls off like light: steep next to the button and without a visible end.
        let start = head.microphoneRadius / radius * 0.85
        let stops = [Gradient.Stop(color: colors.light.opacity(strength), location: start)]
            + stride(from: 0.1, through: 1, by: 0.1).map { part in
                .init(color: colors.light.opacity(strength * pow(1 - part, 2.4)), location: start + (1 - start) * part)
            }
        context.fill(
            Path(ellipseIn: circle(center.x, center.y, radius)),
            with: .radialGradient(Gradient(stops: stops), center: center, startRadius: 0, endRadius: radius)
        )
    }

    private func drawRing(_ context: inout GraphicsContext, _ colors: RemoteColors) {
        let center = CGPoint(x: head.ringCenter, y: height / 2)
        let outer = circle(center.x, center.y, head.ringRadius)
        drawKey(context, colors, outer)

        // Four dots for up, down, left and right.
        for (x, y) in [(0.0, -1.0), (1, 0), (0, 1), (-1, 0)] {
            let distance = head.ringRadius * 0.79
            context.fill(
                Path(ellipseIn: circle(center.x + x * distance, center.y + y * distance, 0.6 * head.scale)),
                with: .color(.white.opacity(0.6 * (1 - max(work, warning))))
            )
        }

        // The center button lies in a dish.
        let inner = circle(center.x, center.y, head.ringRadius * 0.54)
        context.fill(Path(ellipseIn: inner), with: vertical(colors.dishTop, colors.dishBottom, in: inner))
        context.stroke(
            Path(ellipseIn: inner), with: vertical(.black.opacity(0.5), .white.opacity(0.22), in: inner), lineWidth: 0.5
        )

        let track = circle(center.x, center.y, head.ringRadius * 0.77)
        let line = 1.7 * head.scale
        // Both lights shine in a dark groove.
        context.stroke(
            Path(ellipseIn: track), with: .color(.black.opacity(0.5 * max(work, warning))), lineWidth: line + 1
        )
        if work > 0 {
            if showsWorkAsPulse {
                let pulse = 0.55 + 0.45 * cos(workTurn * 2 * .pi)
                context.stroke(Path(ellipseIn: track), with: .color(colors.light.opacity(work * pulse)), lineWidth: line)
            } else {
                var turned = context
                turned.translateBy(x: center.x, y: center.y)
                turned.rotate(by: .degrees(workTurn * 360))
                turned.stroke(
                    Path { $0.addArc(
                        center: .zero, radius: track.width / 2,
                        startAngle: .degrees(0), endAngle: .degrees(250), clockwise: false
                    ) },
                    with: .conicGradient(
                        Gradient(stops: [
                            .init(color: colors.light.opacity(0), location: 0),
                            .init(color: colors.light.opacity(work), location: 250.0 / 360),
                            .init(color: colors.light.opacity(0), location: 0.72),
                        ]),
                        center: .zero, angle: .zero
                    ),
                    style: StrokeStyle(lineWidth: line, lineCap: .round)
                )
            }
        }
        if warning > 0 {
            context.stroke(Path(ellipseIn: track), with: .color(colors.warning.opacity(warning)), lineWidth: line)
            var mark = context.resolve(
                Text(Image(systemName: "exclamationmark"))
                    .font(.system(size: head.ringRadius * 0.62, weight: .heavy))
                    .foregroundColor(colors.warning)
            )
            mark.shading = .color(colors.warning)
            var faded = context
            faded.opacity = warning
            faded.draw(mark, at: center)
        }
    }

    private func drawMicrophone(_ context: inout GraphicsContext, _ colors: RemoteColors) {
        let center = CGPoint(x: head.microphoneCenter, y: height / 2)
        let rect = circle(center.x, center.y, head.microphoneRadius)
        drawKey(context, colors, rect)
        if lit > 0 {
            context.fill(Path(ellipseIn: rect), with: .color(colors.light.opacity(lit)))
            context.stroke(
                Path(ellipseIn: rect.insetBy(dx: 0.4, dy: 0.4)),
                with: .color(.white.opacity(lit * (0.25 + 0.45 * level))), lineWidth: 0.8 * head.scale
            )
        }
        var glyph = context.resolve(Image(systemName: "mic.fill"))
        glyph.shading = .color(.white)
        let glyphHeight = head.microphoneRadius * 1.22
        let glyphWidth = glyphHeight * glyph.size.width / max(glyph.size.height, 1)
        context.draw(glyph, in: CGRect(
            x: center.x - glyphWidth / 2, y: center.y - glyphHeight / 2, width: glyphWidth, height: glyphHeight
        ))
    }

    private func drawKeys(_ context: inout GraphicsContext, _ colors: RemoteColors) {
        let (radius, step) = (head.keyRadius, head.keyStep)
        let (upper, lower) = (height / 2 - head.keyRow, height / 2 + head.keyRow)
        drawKey(context, colors, CGRect(
            x: head.firstKey - radius, y: upper - radius, width: step + 2 * radius, height: 2 * radius
        ))
        drawKey(context, colors, circle(head.firstKey + 2 * step, upper, radius))
        for column in 0..<3 {
            drawKey(context, colors, circle(head.firstKey + CGFloat(column) * step, lower, radius))
        }
    }
}
