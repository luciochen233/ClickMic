import SwiftUI

/// The title at the top of a settings page: a name, one short line about the page,
/// and at most a few controls that apply to the whole page.
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let trailing: Trailing

    init(title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    // 设置窗口页头标题的唯一字号。
                    .font(.system(size: 24, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// The heading of a card, with an optional short explanation.
struct CardHeading: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One setting: what it is on the left, its control on the right.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    var symbol: String?
    @ViewBuilder let control: Control

    init(_ title: String, detail: String? = nil, symbol: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.vertical, 8)
    }
}

/// A small title with everything there is to choose from below it.
struct ChoiceGroup<Options: View>: View {
    let titleKey: LocalizedStringKey
    var detail: LocalizedStringKey?
    @ViewBuilder let options: Options

    init(_ titleKey: LocalizedStringKey, detail: LocalizedStringKey? = nil, @ViewBuilder options: () -> Options) {
        self.titleKey = titleKey
        self.detail = detail
        self.options = options()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(titleKey)
                    .font(.system(size: 13, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            options
        }
    }
}

/// One thing to pick from a row, in the same look for tools, keys and modes.
struct ChoiceButton<Label: View>: View {
    let isSelected: Bool
    var isEnabled = true
    let action: () -> Void
    @ViewBuilder let label: Label

    init(isSelected: Bool, isEnabled: Bool = true, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.isSelected = isSelected
        self.isEnabled = isEnabled
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button(action: action) {
            label
                .background(
                    isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 10)
                )
                .contentShape(RoundedRectangle(cornerRadius: 10))
                .opacity(isEnabled ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// What a `ChoiceButton` holds if there is room for a symbol and a short explanation.
struct ChoiceLabel: View {
    let title: String
    let detail: String?
    let symbol: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if isSelected { ChoiceMark() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct ChoiceMark: View {
    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 15))
            .foregroundStyle(Color.accentColor)
            .accessibilityHidden(true)
    }
}

/// Hides settings that few people need until they are asked for.
struct MoreOptions<Content: View>: View {
    let title: String
    /// A short summary of what is set inside, shown while it is closed.
    var summary: String?
    @State private var isOpen: Bool
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, summary: String? = nil, isOpen: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.summary = summary
        // Lets the page pictures show what is inside.
        let opensForPicture = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_MORE"] == "1"
        _isOpen = State(initialValue: isOpen || opensForPicture)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { isOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    Text(title).font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 8)
                    if !isOpen, let summary {
                        Text(summary)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(isOpen ? "common.state.expanded" : "common.state.collapsed"))
            if isOpen { content }
        }
    }
}

/// A sentence with one link. The text marks the link with [ ], so every language can put it
/// where it belongs in the sentence.
struct LinkedText: View {
    private static let link = URL(string: "clickmic:link")
    let text: String
    let action: () -> Void

    init(_ text: String, action: @escaping () -> Void) {
        self.text = text
        self.action = action
    }

    static func parts(of text: String) -> (before: String, link: String, after: String)? {
        guard let start = text.firstIndex(of: "["), let end = text[start...].firstIndex(of: "]") else { return nil }
        return (String(text[..<start]), String(text[text.index(after: start)..<end]), String(text[text.index(after: end)...]))
    }

    var body: some View {
        Text(content).environment(\.openURL, OpenURLAction { _ in
            action()
            return .handled
        })
    }

    private var content: AttributedString {
        guard let parts = Self.parts(of: text) else { return AttributedString(text) }
        var link = AttributedString(parts.link)
        link.link = Self.link
        link.inlinePresentationIntent = .stronglyEmphasized
        return AttributedString(parts.before) + link + AttributedString(parts.after)
    }
}
