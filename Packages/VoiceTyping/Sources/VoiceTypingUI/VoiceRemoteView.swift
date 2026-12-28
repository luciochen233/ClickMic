import SwiftUI

/// The tiny remote of the preview as a picture for a page.
public struct VoiceRemoteView: View {
    private let level: Double
    private let isListening: Bool
    private let height: CGFloat

    /// `level` is how loud the voice is, from 0 to 1.
    public init(level: Double = 0, isListening: Bool = true, height: CGFloat = 32) {
        self.level = min(max(level, 0), 1)
        self.isListening = isListening
        self.height = height
    }

    public var body: some View {
        let metrics = PreviewMetrics(textSize: PreviewMetrics.standardTextSize * height / PreviewMetrics().remote.height)
        RemoteHeadAnimation(
            level: level, lit: isListening ? 1 : 0, scale: metrics.scale, height: metrics.remote.height
        )
        .frame(width: metrics.remote.width, height: metrics.remote.height, alignment: .leading)
        .background { PageRemoteBody(cornerRadius: metrics.remote.height / 2) }
        .animation(.easeOut(duration: 0.12), value: level)
        .animation(.easeOut(duration: 0.25), value: isListening)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}

private struct PageRemoteBody: View {
    let cornerRadius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        RemoteBody(
            cornerRadius: cornerRadius, look: PreviewLook(material: .solid, hasClearEdge: contrast == .increased)
        )
    }
}

private struct RemoteHeadAnimation: View, Animatable {
    var level: Double
    var lit: Double
    let scale: CGFloat
    let height: CGFloat

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(level, lit) }
        set { (level, lit) = (newValue.first, newValue.second) }
    }

    var body: some View {
        RemoteHeadView(
            head: RemoteHead(scale: scale, openness: 0), height: height, cornerRadius: height / 2,
            lit: lit, level: level, work: 0, workTurn: 0, warning: 0
        )
    }
}
