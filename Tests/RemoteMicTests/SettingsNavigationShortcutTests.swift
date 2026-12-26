import Foundation
import Testing
@testable import RemoteMic

@Suite("Settings navigation shortcut")
@MainActor
struct SettingsNavigationShortcutTests {

    // MARK: - 固定身份映射

    @Test func everySidebarPageHasAShortcut() {
        #expect(SettingsPageBehavior.sidebarShortcutOrder.count == SettingsPageBehavior.sidebarSectionOrder.count)
    }

    @Test func shortcutOrderUsesFixedIdentities() {
        // 固定身份而非侧边栏顺序：调整侧边栏不能让同一个 ⌘N 静默指向别的页面。
        #expect(SettingsPageBehavior.sidebarShortcutOrder == [
            .mapping,
            .applications,
            .connection,
            .transcripts,
            .about,
            .statistics,
            .voiceInput,
        ])
    }

    @Test func digitsMapToPagesAndUnusedDigitsAreIgnored() {
        #expect(SettingsPageBehavior.shortcutKey(for: 0) == "1")
        #expect(SettingsPageBehavior.shortcutKey(for: 7) == nil)
        #expect(SettingsPageBehavior.shortcutIndex(forDigit: "7") == 7)
        #expect(SettingsPageBehavior.shortcutIndex(forDigit: "8") == nil)
        #expect(SettingsPageBehavior.shortcutIndex(forDigit: "0") == nil)
        #expect(SettingsPageBehavior.shortcutIndex(forDigit: "a") == nil)
    }

    @Test func shortcutTargetsAreRealSidebarEntries() {
        let order = SettingsPageBehavior.sidebarSectionOrder
        for section in SettingsPageBehavior.sidebarShortcutOrder {
            #expect(order.contains(section))
        }
    }

    @Test func shortcutOrderHasNoDuplicates() {
        let order = SettingsPageBehavior.sidebarShortcutOrder
        #expect(Set(order).count == order.count)
    }

    // MARK: - 导航 store

    @Test func requestAndConsumeAreSymmetric() {
        let store = SettingsNavigationStore()
        #expect(store.requestedSection == nil)

        store.request(section: .transcripts)
        #expect(store.requestedSection == .transcripts)

        store.consumeRequestedSection()
        #expect(store.requestedSection == nil)
    }

    @Test func repeatedRequestIsIdempotent() {
        let store = SettingsNavigationStore()
        // 菜单项与 NSEvent monitor 都响应同一个按键，重复请求不得叠加或抛错。
        store.request(section: .about)
        store.request(section: .about)
        #expect(store.requestedSection == .about)
        store.consumeRequestedSection()
        #expect(store.requestedSection == nil)
    }

    @Test func updateReportsVisibleSections() {
        let store = SettingsNavigationStore()
        let visible: [SettingsSection] = [.mapping, .connection, .about]
        store.update(visible: visible)
        #expect(store.visibleSections == visible)
    }

    /// 不可见的页签不应被快捷键或菜单项切过去。
    /// 这里锁定 AppDelegate 侧过滤所依赖的数据契约：visibleSections 必须准确反映可见页签。
    @Test func visibilityFilteringContract() {
        let store = SettingsNavigationStore()
        store.update(visible: SettingsPageBehavior.sidebarSections())
        #expect(store.visibleSections == SettingsPageBehavior.sidebarSectionOrder)
        #expect(store.visibleSections.contains(.mapping))

        store.update(visible: [.mapping, .about])
        #expect(!store.visibleSections.contains(.connection))
    }

    // MARK: - 源码守卫

    @Test func keyboardHandlingStaysInAppDelegate() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let rootViewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicRootView.swift"),
            encoding: .utf8
        )

        #expect(appSource.contains("case \"1\", \"2\", \"3\", \"4\", \"5\", \"6\", \"7\", \"8\", \"9\":"))
        #expect(appSource.contains("func menuNeedsUpdate(_ menu: NSMenu)"))
        #expect(appSource.contains("settingsNavigation.visibleSections"))
        #expect(appSource.contains("settingsNavigation: settingsNavigation"))

        // 键盘事件必须集中在 AppDelegate。
        #expect(!settingsSource.contains("NSEvent.addLocalMonitorForEvents(matching: .keyDown)"))
        #expect(settingsSource.contains(".onReceive(settingsNavigation.$requestedSection)"))
        #expect(rootViewSource.contains("settingsNavigation: settingsNavigation"))
    }

    @Test func goMenuIsLocalizedInBothLanguages() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for language in ["zh-Hans", "en"] {
            let source = try String(
                contentsOf: root.appendingPathComponent(
                    "Resources/\(language).lproj/Localizable.strings"),
                encoding: .utf8
            )
            #expect(source.contains("\"menu.go\" = "))
        }
    }
}
