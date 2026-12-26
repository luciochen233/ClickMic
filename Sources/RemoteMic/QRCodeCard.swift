import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// The QR code on the share card. The image stays black on white; the neutral badge and
/// frame carry the purpose without depending on the user's accent color.
private enum QRCodeCardStyle {
    static let size: CGFloat = 144
    static let padding: CGFloat = 8
    static let cornerRadius: CGFloat = 12
}

struct QRCodeBadge: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "globe")
                .font(.system(size: 12, weight: .semibold))
            Text("share.qr_badge")
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.055), in: Capsule())
        .overlay {
            Capsule()
                .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
        }
        .fixedSize(horizontal: true, vertical: true)
        .accessibilityHidden(true)
    }
}

struct QRCodeImageFrame: View {
    let image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "qrcode")
                    .resizable()
                    .scaledToFit()
                    .padding(QRCodeCardStyle.size * 0.17)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: QRCodeCardStyle.size, height: QRCodeCardStyle.size)
        .padding(QRCodeCardStyle.padding)
        .background(
            Color.white,
            in: RoundedRectangle(cornerRadius: QRCodeCardStyle.cornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: QRCodeCardStyle.cornerRadius, style: .continuous)
                .stroke(Color.black.opacity(0.12), lineWidth: 0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("share.qr.accessibility_label"))
        .accessibilityHint(Text("share.qr.accessibility_hint"))
        .accessibilityAddTraits(.isImage)
    }
}
