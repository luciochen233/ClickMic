import SwiftUI

/// A keyboard drawn flat, as wide as its place. It stands in for the 3D model and, small, chooses a new key.
struct KeyboardDrawing: View {
    let content: KeyboardPictureContent

    /// The case around the keys, in key widths.
    static let rim: CGFloat = 0.22

    static func aspectRatio(of layout: KeyboardLayout) -> CGFloat {
        (layout.size.width + rim * 2) / (layout.size.height + rim * 2)
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered: KeyboardKey.ID?

    var body: some View {
        GeometryReader { geometry in
            let layout = content.layout
            let unit = min(
                geometry.size.width / (layout.size.width + Self.rim * 2),
                geometry.size.height / (layout.size.height + Self.rim * 2)
            )
            let size = CGSize(
                width: (layout.size.width + Self.rim * 2) * unit, height: (layout.size.height + Self.rim * 2) * unit
            )
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: unit * 0.35, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.07))
                ForEach(layout.keys) { key in
                    keyView(key, unit: unit)
                }
                if let key = hovered.flatMap(layout.key(withID:)), content.onSelect != nil {
                    hoverLabel(key, unit: unit, width: size.width)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private func keyView(_ key: KeyboardKey, unit: CGFloat) -> some View {
        let gap = max(1, unit * 0.05)
        let frame = CGRect(
            x: (key.frame.minX + Self.rim) * unit, y: (key.frame.minY + Self.rim) * unit,
            width: key.frame.width * unit, height: key.frame.height * unit
        ).insetBy(dx: gap, dy: gap)
        let label = content.label(key)
        let isSelected = content.selected == key.id
        return Button { content.onSelect?(key) } label: {
            cap(key, unit: unit)
                .frame(width: frame.width, height: frame.height)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(content.onSelect != nil)
        .onHover { inside in
            if inside { hovered = key.id } else if hovered == key.id { hovered = nil }
        }
        .accessibilityLabel([label.title, label.detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .offset(x: frame.minX, y: frame.minY)
    }

    private func cap(_ key: KeyboardKey, unit: CGFloat) -> some View {
        let isPressed = content.pressed.contains(key.id)
        let isSelected = content.selected == key.id
        let isChanged = content.changed.contains(key.id)
        let isFilled = isPressed || isSelected
        let shape = RoundedRectangle(cornerRadius: max(2, unit * 0.15), style: .continuous)
        let fill: Color = isPressed ? .orange : isSelected ? .accentColor
            : colorScheme == .dark ? Color.white.opacity(0.11) : .white
        let edge: Color = isFilled ? .clear : isChanged ? Color.accentColor.opacity(0.65)
            : Color.primary.opacity(contrast == .increased ? 0.5 : colorScheme == .dark ? 0.08 : 0.14)
        let ink: Color = isFilled ? .white : isChanged ? .accentColor : key.usage == nil ? .secondary : .primary
        return shape.fill(fill)
            .overlay { if isChanged, !isFilled { shape.fill(Color.accentColor.opacity(0.17)) } }
            .overlay { if hovered == key.id, content.onSelect != nil { shape.fill(Color.primary.opacity(0.09)) } }
            .overlay { shape.strokeBorder(edge, lineWidth: isChanged && !isFilled ? 1.2 : 0.8) }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.3 : 0.12), radius: 0.5, y: 1)
            .overlay {
                Text(key.legend)
                    // Readable also when the whole keyboard is small.
                    .font(.system(
                        size: max(9, unit * (key.legend.count == 1 ? 0.34 : 0.26)),
                        weight: isFilled || isChanged ? .semibold : .medium
                    ))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(ink)
                    .padding(.horizontal, 1)
            }
            .contentShape(shape)
    }

    /// The name of the key under the pointer, above it, inside the picture.
    private func hoverLabel(_ key: KeyboardKey, unit: CGFloat, width: CGFloat) -> some View {
        let text = content.label(key)
        let middle = (key.frame.midX + Self.rim) * unit, top = (key.frame.minY + Self.rim) * unit
        let bottom = (key.frame.maxY + Self.rim) * unit
        return VStack(spacing: 1) {
            Text(text.title).font(.system(size: 12, weight: .semibold))
            if let detail = text.detail, !detail.isEmpty {
                Text(detail).font(.system(size: 12)).foregroundStyle(Color(nsColor: .secondaryLabelColor))
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.primary.opacity(0.12))
        }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .fixedSize()
        .alignmentGuide(.leading) { size in -min(max(0, middle - size.width / 2), max(0, width - size.width)) }
        // Below the key if there is no room above it.
        .alignmentGuide(.top) { size in top > size.height + 4 ? -(top - size.height - 4) : -(bottom + 4) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
