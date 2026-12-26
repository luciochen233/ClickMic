import SwiftUI

extension View {
    /// 在窗口根挂一次，负责把气泡放到窗口里。
    func noticeHost() -> some View {
        overlay {
            GeometryReader { proxy in
                NoticeHostLayer(proxy: proxy, center: .shared)
            }
        }
    }
}

/// 气泡左上角的位置。抽成纯函数，方便单测，不必起 UI。
enum NoticePlacement {
    /// 贴边留 12pt。
    static let margin: CGFloat = 12

    /// 落点：顶部 / 正中 / 底部，左右始终居中。
    static func centeredOrigin(
        position: NoticePosition,
        container: CGRect,
        bubbleSize: CGSize
    ) -> CGPoint {
        let x = max(
            container.minX + margin,
            (container.width - bubbleSize.width) / 2
        )
        let y: CGFloat
        switch position {
        case .top:
            y = container.minY + margin
        case .center:
            y = (container.height - bubbleSize.height) / 2
        case .bottom:
            y = container.maxY - bubbleSize.height - margin
        }
        return CGPoint(x: x, y: max(container.minY + margin, y))
    }
}

/// 气泡的宿主层：读 `NoticeCenter` 的当前提示，按 `position` 摆放。
struct NoticeHostLayer: View {
    let proxy: GeometryProxy
    @ObservedObject var center: NoticeCenter

    @State private var measured: CGSize = .zero

    /// 第一帧尺寸未知时先按设计稿上限估算，避免先跳到左上角再回位。
    private var bubbleSize: CGSize {
        measured == .zero ? CGSize(width: 320, height: 84) : measured
    }

    var body: some View {
        if let notice = center.current {
            bubble(for: notice)
        }
    }

    private func bubble(for notice: Notice) -> some View {
        let container = CGRect(origin: .zero, size: proxy.size)
        let origin = NoticePlacement.centeredOrigin(
            position: notice.position,
            container: container,
            bubbleSize: bubbleSize
        )
        return NoticeBubble(
            tier: notice.tier,
            title: notice.title,
            text: notice.text,
            action: notice.action,
            onClose: notice.dismissible ? { center.dismiss(notice.id) } : nil
        )
        .background(NoticeSizeReader { measured = $0 })
        .offset(x: origin.x, y: origin.y)
        // 尺寸测到之前不显示，避免第一帧错位被看到。
        .opacity(measured == .zero ? 0 : 1)
    }
}

/// 上报气泡实际尺寸，供第二帧精确定位。
private struct NoticeSizeReader: View {
    let onChange: (CGSize) -> Void

    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(key: NoticeSizePreferenceKey.self, value: proxy.size)
        }
        .onPreferenceChange(NoticeSizePreferenceKey.self) { size in
            guard size.width > 0, size.height > 0 else { return }
            onChange(size)
        }
    }
}

private struct NoticeSizePreferenceKey: PreferenceKey {
    static let defaultValue: CGSize = .zero

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}
