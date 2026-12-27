import SwiftUI

/// What a button can do: its three presses, and what happens while it is held.
enum MappingSlot: Hashable, Identifiable {
    case press(ButtonTrigger)
    case hold

    static let all: [MappingSlot] = ButtonTrigger.allCases.map(MappingSlot.press) + [.hold]

    var id: String {
        switch self {
        case let .press(trigger): return trigger.rawValue
        case .hold: return "hold"
        }
    }

    func title(using localization: LocalizationStore) -> String {
        switch self {
        case let .press(trigger): return trigger.displayName(using: localization)
        case .hold: return localization.text("button_mapping.hold.entry")
        }
    }
}

/// The current action of one slot.
struct MappingSlotSummary {
    let text: String
    let isConfigured: Bool
}

/// The slots of one button next to each other. They show what is set, and choose what to change.
struct MappingSlotTiles: View {
    @EnvironmentObject private var localization: LocalizationStore

    let selected: MappingSlot?
    let summary: (MappingSlot) -> MappingSlotSummary
    let onSelect: (MappingSlot) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(MappingSlot.all) { slot in
                let isSelected = slot == selected
                let summary = summary(slot)
                Button { onSelect(slot) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(slot.title(using: localization))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text(summary.text)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(summary.isConfigured ? Color.accentColor : Color.secondary)
                    }
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(isSelected ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1.5)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("\(slot.title(using: localization)) · \(summary.text)")
                .accessibilityLabel("\(slot.title(using: localization)), \(summary.text)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// One row of the table: the name of a button, then what its presses do. All rows get the same columns.
struct MappingRowLayout: Layout {
    static let spacing: CGFloat = 2
    /// What the usual actions need in English and Chinese. This fits into the smallest window.
    private static let usual: [CGFloat] = [112, 98, 84, 84, 146]

    /// What each column needs in the language of the app.
    private let smallest: [CGFloat]

    /// In some languages the titles of the presses are longer than the usual actions.
    /// The last column makes room for them, because it is the widest.
    init(titles: [String]) {
        var widths = Self.usual
        for (column, title) in zip(1 ..< widths.count - 1, titles) {
            let width = SettingsPageBehavior.sidebarTextWidth(title, size: 12, weight: .regular)
            widths[column] = max(widths[column], width.rounded(.up) + 8)
        }
        widths[widths.count - 1] -= widths.reduce(0, +) - Self.usual.reduce(0, +)
        smallest = widths
    }

    /// The columns share what is left over. The name does not need any more.
    func widths(in total: CGFloat) -> [CGFloat] {
        let room = total - Self.spacing * CGFloat(smallest.count - 1), needed = smallest.reduce(0, +)
        guard room > needed else { return smallest.map { max(0, $0 * room / needed) } }
        let share = (room - needed) / CGFloat(smallest.count - 1)
        return smallest.enumerated().map { $0.offset == 0 ? $0.element : $0.element + share }
    }

    /// Where each cell is, counted from the left. A cell can take up several columns.
    private func cells(in total: CGFloat, _ subviews: Subviews) -> [(x: CGFloat, width: CGFloat)] {
        let widths = widths(in: total)
        var column = 0, x: CGFloat = 0
        return subviews.map { subview in
            let end = min(widths.count, column + subview[MappingColumnSpan.self])
            let taken = widths[column ..< end]
            let width = taken.reduce(0, +) + Self.spacing * CGFloat(max(0, taken.count - 1))
            defer { x += width + Self.spacing; column = end }
            return (x, width)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let smallest = Self.usual.reduce(0, +) + Self.spacing * CGFloat(Self.usual.count - 1)
        let total = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? smallest
        let heights = zip(cells(in: total, subviews), subviews).map { cell, subview in
            subview.sizeThatFits(.init(width: cell.width, height: nil)).height
        }
        return CGSize(width: total, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (cell, subview) in zip(cells(in: bounds.width, subviews), subviews) {
            subview.place(
                at: CGPoint(x: bounds.minX + cell.x, y: bounds.midY), anchor: .leading,
                proposal: .init(width: cell.width, height: bounds.height)
            )
        }
    }
}

private struct MappingColumnSpan: LayoutValueKey {
    static let defaultValue = 1
}

/// What every button does, in one table. A click on an action opens the settings of its button.
struct MappingOverviewTable: View {
    @EnvironmentObject private var localization: LocalizationStore

    /// Buttons that are held down on the real remote.
    let pressed: Set<RemoteButton>
    let voicePressed: Bool
    let voiceSummary: String
    let summary: (RemoteButton, MappingSlot) -> MappingSlotSummary
    let onSelect: (RemoteButton, MappingSlot) -> Void
    let onVoiceSettings: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            columns {
                Text("button_mapping.list.button")
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(MappingSlot.all) { slot in
                    column { Text(slot.title(using: localization)) }
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(minHeight: 28)
            .accessibilityHidden(true)

            voiceRow
            ForEach(RemoteButton.xiaomiCases) { button in
                Divider()
                row(button)
            }
        }
    }

    private var columns: MappingRowLayout {
        MappingRowLayout(titles: MappingSlot.all.map { $0.title(using: localization) })
    }

    /// Every text starts at the same place in its column.
    private func column<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
    }

    private func name(_ title: String, symbol: String, isPressed: Bool) -> some View {
        Label {
            Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
        } icon: {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(isPressed ? Color.orange : .secondary)
        }
        .foregroundStyle(isPressed ? Color.orange : .primary)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    }

    private var voiceRow: some View {
        columns {
            name(localization.text("button_mapping.voice_button.title"), symbol: "mic.fill", isPressed: voicePressed)
            column {
                Text(voiceSummary)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .layoutValue(key: MappingColumnSpan.self, value: MappingSlot.all.count - 1)
            Button(action: onVoiceSettings) {
                column {
                    Text(localization.text("button_mapping.voice_button.open"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func row(_ button: RemoteButton) -> some View {
        columns {
            name(
                button.displayName(using: localization), symbol: button.systemImage,
                isPressed: pressed.contains(button)
            )
            ForEach(MappingSlot.all) { slot in
                cell(button, slot)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(button.displayName(using: localization))
    }

    private func cell(_ button: RemoteButton, _ slot: MappingSlot) -> some View {
        let summary = summary(button, slot)
        return Button { onSelect(button, slot) } label: {
            column {
                Text(summary.text)
                    .font(.system(size: 13, weight: summary.isConfigured ? .medium : .regular))
                    .foregroundStyle(summary.isConfigured ? Color.accentColor : Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(button.displayName(using: localization)) · \(slot.title(using: localization)) · \(summary.text)")
        .accessibilityLabel("\(slot.title(using: localization)), \(summary.text)")
    }
}
