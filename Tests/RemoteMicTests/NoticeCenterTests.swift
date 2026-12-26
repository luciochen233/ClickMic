import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import RemoteMic

@Suite("Notice placement")
struct NoticePlacementTests {
    private let container = CGRect(x: 0, y: 0, width: 800, height: 600)
    private let bubble = CGSize(width: 320, height: 100)

    @Test func centeredOriginPlacesTopMiddleAndBottom() {
        let top = NoticePlacement.centeredOrigin(
            position: .top, container: container, bubbleSize: bubble
        )
        #expect(top.y == NoticePlacement.margin)
        #expect(top.x == (container.width - bubble.width) / 2)

        let middle = NoticePlacement.centeredOrigin(
            position: .center, container: container, bubbleSize: bubble
        )
        #expect(middle.y == (container.height - bubble.height) / 2)

        let bottom = NoticePlacement.centeredOrigin(
            position: .bottom, container: container, bubbleSize: bubble
        )
        #expect(bottom.y == container.maxY - bubble.height - NoticePlacement.margin)
    }

    @Test func centeredOriginClampsWhenBubbleIsTallerThanContainer() {
        let short = CGRect(x: 0, y: 0, width: 400, height: 120)
        let tallBubble = CGSize(width: 320, height: 200)
        let origin = NoticePlacement.centeredOrigin(
            position: .center, container: short, bubbleSize: tallBubble
        )
        #expect(origin.y == NoticePlacement.margin)
    }
}

@Suite("Notice center", .serialized)
@MainActor
struct NoticeCenterTests {
    private func makeCenter() -> (NoticeCenter, UserDefaults, String) {
        let name = "NoticeCenterTests.\(UUID().uuidString)"
        let defaults = TestUserDefaults(suiteName: name)!
        return (NoticeCenter(defaults: defaults), defaults, name)
    }

    @Test func errorReplacesTipButNotTheOtherWayRound() {
        let (center, defaults, name) = makeCenter()
        defer { defaults.removePersistentDomain(forName: name) }

        center.show(Notice(tier: .tip, title: "引导", dismissal: .manual))
        #expect(center.current?.tier == .tip)

        center.show(Notice(tier: .error, title: "失败", dismissal: .manual))
        #expect(center.current?.tier == .error)

        center.show(Notice(tier: .tip, title: "另一条引导", dismissal: .manual))
        #expect(center.current?.tier == .error)
        #expect(center.current?.title == "失败")
    }

    @Test func seenKeyShowsOnlyOnce() {
        let (center, defaults, name) = makeCenter()
        defer { defaults.removePersistentDomain(forName: name) }

        let key = "tip.test.v1"
        center.show(Notice(tier: .tip, title: "第一次", dismissal: .manual, seenKey: key))
        #expect(center.current?.title == "第一次")

        center.dismiss()
        center.show(Notice(tier: .tip, title: "第二次", dismissal: .manual, seenKey: key))
        #expect(center.current == nil)
        #expect(defaults.bool(forKey: key))
    }

    @Test func automaticDismissalClearsNotice() async throws {
        let (center, defaults, name) = makeCenter()
        defer { defaults.removePersistentDomain(forName: name) }

        center.show(Notice(tier: .tip, title: "自动消失", dismissal: .automatic(0.02)))
        #expect(center.current != nil)

        // CI 的 Task 调度可能比本地慢，轮询到上限而不是固定等一次。
        for _ in 0..<100 where center.current != nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(center.current == nil)
    }

    @Test func manualDismissalSurvivesTimeout() async throws {
        let (center, defaults, name) = makeCenter()
        defer { defaults.removePersistentDomain(forName: name) }

        center.show(Notice(tier: .error, title: "必须手动关", dismissal: .manual))
        try await Task.sleep(nanoseconds: 150_000_000)
        #expect(center.current != nil)

        center.dismiss()
        #expect(center.current == nil)
    }

    @Test func staleDismissDoesNotKillNewerNotice() {
        let (center, defaults, name) = makeCenter()
        defer { defaults.removePersistentDomain(forName: name) }

        let first = Notice(tier: .tip, title: "第一条", dismissal: .manual)
        center.show(first)
        center.show(Notice(tier: .tip, title: "第二条", dismissal: .manual))
        center.dismiss(first.id)
        #expect(center.current?.title == "第二条")
    }
}

@Suite("Notice defaults")
struct NoticeActionTests {
    @Test func noticeKeepsRequestedPosition() {
        #expect(Notice(tier: .tip, title: "居中").position == .center)
        #expect(Notice(tier: .tip, title: "顶部", position: .top).position == .top)
        #expect(Notice(tier: .error, title: "底部", position: .bottom).position == .bottom)
    }

    @Test func defaultDismissalFollowsTier() {
        #expect(Notice.defaultDismissal(for: .tip) == .automatic(2.4))
        #expect(Notice.defaultDismissal(for: .warning) == .automatic(4.0))
        #expect(Notice.defaultDismissal(for: .error) == .automatic(6.0))
    }
}

@Suite("Notice bubble layout")
@MainActor
struct NoticeBubbleLayoutTests {
    private func fittingSize(title: String, text: String? = nil) -> CGSize {
        NSHostingView(
            rootView: NoticeBubble(tier: .tip, title: title, text: text)
        ).fittingSize
    }

    @Test func shortNoticeHugsItsContent() {
        let size = fittingSize(title: "已保存")
        #expect(size.width < 300)
        #expect(size.width >= 80)
    }

    @Test func longNoticeWrapsAtTheDesignLimit() {
        let size = fittingSize(
            title: String(repeating: "很长的提示标题", count: 20),
            text: String(repeating: "这里是说明文字。", count: 20)
        )
        #expect(size.width <= 401)
        #expect(size.height > 100)
    }

    /// 输入失败时的提示窗宽 380pt。错误档位还有感叹号占位，
    /// 360pt 上限会把最后 1 个字单独挤到第二行；这里连同宿主的 HStack 一起锁定单行。
    @Test func longErrorTitleFitsOnOneLineInFeedbackPanel() {
        let root = HStack(spacing: 0) {
            Spacer(minLength: 0)
            NoticeBubble(
                tier: .error,
                title: "光标不在输入框中，请将光标放入输入框后再试",
                onClose: {}
            )
            Spacer(minLength: 0)
        }
        .frame(width: 380)
        let size = NSHostingView(rootView: root).fittingSize
        #expect(size.height < 52)
    }
}

