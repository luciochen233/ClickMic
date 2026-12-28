import AppKit
import SwiftUI

/// Glass is only for what floats above a page: the sidebar, the settings next to the remote, and buttons.
/// What is on a page itself is flat.
enum LiquidGlass {
    static let layerRadius: CGFloat = 18
    /// The gap between a floating layer and the edge of the window.
    static let layerInset: CGFloat = 8
    /// The setup guide starts at the top of the window, next to the window's buttons, not below them.
    static let pageTop: CGFloat = 32
    /// As high as `useFloatingLayers` makes it. The sidebar keeps this space free for the window's buttons,
    /// and the pages have their titles in it. It is the same in full screen, where there is no title bar.
    static let titleBarHeight: CGFloat = 52
    /// The smallest window is 760 high, title bar included.
    static let minimumContentSize = CGSize(width: 980, height: 760 - titleBarHeight)

    /// Set while pictures of the pages are drawn. That happens without a visible window, which glass needs.
    static let isDrawingPictures = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"] != nil
}

extension NSWindow {
    /// Lets the page fill the whole window. The empty toolbar gives the window the rounder corners
    /// of current apps, and moves its three buttons far enough in to sit on the sidebar.
    func useFloatingLayers() {
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        let toolbar = NSToolbar(identifier: "RemoteMicSettings")
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconOnly
        self.toolbar = toolbar
        toolbarStyle = .unified
    }
}

enum CompatibilityButtonStyle {
    case standard
    case prominent
}

struct CompatibilityButtonStyleModifier: ViewModifier {
    let style: CompatibilityButtonStyle

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !LiquidGlass.isDrawingPictures {
            switch style {
            case .standard:
                content.buttonStyle(.glass)
            case .prominent:
                content.buttonStyle(.glassProminent)
            }
        } else {
            switch style {
            case .standard:
                content.buttonStyle(.bordered)
            case .prominent:
                content.buttonStyle(.borderedProminent)
            }
        }
    }
}

extension View {
    func compatibilityButtonStyle(_ style: CompatibilityButtonStyle) -> some View {
        modifier(CompatibilityButtonStyleModifier(style: style))
    }

    /// A layer that floats above the page. Its shadow is drawn around the whole shape,
    /// so this must stay outside of anything that scrolls or clips.
    @ViewBuilder
    func floatingGlass() -> some View {
        let shape = RoundedRectangle(cornerRadius: LiquidGlass.layerRadius, style: .continuous)
        if #available(macOS 26.0, *), !LiquidGlass.isDrawingPictures {
            clipShape(shape).glassEffect(.regular, in: shape)
        } else {
            clipShape(shape)
                .background {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                        .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
                }
                .overlay { shape.strokeBorder(Color(nsColor: .separatorColor).opacity(0.6)) }
        }
    }

    /// Keeps the title of a page in place. What scrolls away under it fades out, as in Apple's apps.
    ///
    /// macOS 26 has `scrollEdgeEffectStyle` for this. But SwiftPM marks an app as built with the SDK of the oldest
    /// macOS it runs on, and macOS then leaves the effect out without a warning. This one is the same everywhere.
    func pageBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            bar()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { SoftScrollEdge() }
                // Moves the window, and keeps clicks away from what is under the bar.
                .background { WindowDragArea().accessibilityHidden(true) }
        }
        .withoutSystemScrollEdge()
    }

    @ViewBuilder
    private func withoutSystemScrollEdge() -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .top)
        } else {
            self
        }
    }

    /// Lets scrolling content fade out at the edges instead of being cut off.
    /// The content needs at least as much space at its ends, so that nothing is faded at rest.
    func fadedScrollEdges(_ length: CGFloat) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: length)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: length)
            }
        }
    }
}

/// Hides what is behind the title. At the lower end it fades out, so that there is no line.
private struct SoftScrollEdge: View {
    private static let color = Color(nsColor: .controlBackgroundColor)
    /// Starts slowly and ends slowly.
    private static let fade: [(opacity: Double, location: CGFloat)] = [(1, 0), (0.86, 0.25), (0.5, 0.55), (0.16, 0.8), (0, 1)]

    var body: some View {
        VStack(spacing: 0) {
            Self.color
            LinearGradient(
                stops: Self.fade.map { .init(color: Self.color.opacity($0.opacity), location: $0.location) },
                startPoint: .top, endPoint: .bottom
            )
            // Starts below the letters of the title.
            .frame(height: 17)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension AnyTransition {
    /// The old content is gone before the new one can be read, so that texts never overlap.
    static func step(by offset: CGFloat) -> AnyTransition {
        .asymmetric(
            insertion: .offset(x: offset).combined(with: .opacity.animation(.easeOut(duration: 0.2).delay(0.09))),
            removal: .offset(x: offset).combined(with: .opacity.animation(.easeOut(duration: 0.09)))
        )
    }
}

/// A group of things that belong together on a page.
struct ContentCard<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content
            .padding(16)
            .background(Color.primary.opacity(0.04), in: shape)
            .overlay {
                if contrast == .increased { shape.strokeBorder(Color(nsColor: .separatorColor)) }
            }
    }
}

/// The small round buttons at the top of a floating layer.
struct LayerButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isHovered ? .primary : .secondary)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(isHovered ? 0.12 : 0.06), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}
