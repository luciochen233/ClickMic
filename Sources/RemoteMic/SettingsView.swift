import AppKit
import Combine
import CoreBluetooth
import CoreText
import SwiftUI
import UniformTypeIdentifiers

struct SettingsSection: RawRepresentable, Hashable, CaseIterable, Identifiable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    static let connection = SettingsSection(rawValue: "connection")
    static let mapping = SettingsSection(rawValue: "mapping")
    static let voiceInput = SettingsSection(rawValue: "voiceInput")
    /// 「聚焦与翻页」：输入框聚焦与翻页滚动按 App 单独配置，和按键页的按键绑定互不影响。
    static let applications = SettingsSection(rawValue: "applications")
    static let statistics = SettingsSection(rawValue: "statistics")
    static let transcripts = SettingsSection(rawValue: "transcripts")
    static let permissions = SettingsSection(rawValue: "permissions")
    static let about = SettingsSection(rawValue: "about")
    static let allCases: [SettingsSection] = [.connection, .mapping, .voiceInput, .applications, .statistics, .transcripts, .permissions, .about]
    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .connection: return "settings.section.connection"
        case .mapping: return "settings.section.buttons"
        case .voiceInput: return "settings.section.voice_input"
        case .applications: return "settings.section.applications"
        case .statistics: return "settings.section.statistics"
        case .transcripts: return "settings.section.transcripts"
        case .permissions: return "settings.section.permissions"
        case .about: return "settings.section.settings"
        default: return ""
        }
    }

    var title: LocalizedStringKey {
        LocalizedStringKey(titleKey)
    }

    var systemImage: String {
        switch self {
        case .connection: return "link"
        case .mapping: return "keyboard"
        case .voiceInput: return "waveform"
        case .applications: return "square.grid.2x2"
        case .statistics: return "chart.bar.fill"
        case .transcripts: return "text.bubble.fill"
        case .permissions: return "shield.lefthalf.filled"
        case .about: return "gearshape"
        default: return "square"
        }
    }
}

enum SettingsPermissionKind {
    case bluetooth
    case inputMonitoring
    case accessibility
    case automation
}

enum SettingsPermissionAction: Equatable {
    case request
    case openSystemSettings(String)

    var titleKey: String {
        switch self {
        case .request:
            "permission.action.request"
        case .openSystemSettings:
            "permission.action.open_settings"
        }
    }
}

enum SettingsAutomationAuthorizationResult: Equatable {
    case granted
    case denied
    case refresh
}

struct SettingsDiagnosticSnapshot: Equatable {
    let appVersion: String
    let bluetoothGranted: Bool
    let inputMonitoringGranted: Bool
    let accessibilityGranted: Bool
    let runtimeLogAvailable: Bool

    var summary: String {
        [
            "ClickMic settings diagnostics",
            "app_version=\(appVersion)",
            "permission_bluetooth=\(bluetoothGranted)",
            "permission_input_monitoring=\(inputMonitoringGranted)",
            "permission_accessibility=\(accessibilityGranted)",
            "runtime_log_available=\(runtimeLogAvailable)",
        ].joined(separator: "\n")
    }

    var auditLog: String {
        "SETTINGS DIAGNOSTICS copied permission_bluetooth=\(bluetoothGranted) " +
            "permission_input_monitoring=\(inputMonitoringGranted) " +
            "permission_accessibility=\(accessibilityGranted)"
    }
}

enum SettingsPageBehavior {
    static let sidebarTopDragHeight: CGFloat = 5

    /// 按键页设备区的固定卡片尺寸。三行设备卡的自然高度为 `72`，
    /// 未连接空状态必须使用同一宽高，切换连接状态时页头才不会被撑高或压矮。
    static let mappingRemoteCardWidth: CGFloat = 232
    static let mappingRemoteCardHeight: CGFloat = 72

    /// 侧边栏宽度按内容量出来：文字到左边界和到右边界都保持 `sidebarRowInset`，
    /// 不再用固定宽度把多余空白全部堆在文字右侧。
    static let sidebarRowInset: CGFloat = 15
    static let sidebarRowIconWidth: CGFloat = 18
    static let sidebarRowIconSpacing: CGFloat = 8
    static let sidebarRowFontSize: CGFloat = 13
    static let sidebarHeaderIconWidth: CGFloat = 44
    static let sidebarHeaderIconSpacing: CGFloat = 8
    static let sidebarHeaderTitleFontSize: CGFloat = 16
    static let sidebarHeaderVersionFontSize: CGFloat = 12
    static let sidebarWidthBounds: ClosedRange<CGFloat> = 104...148

    static func sidebarWidth(
        headerTitleWidth: CGFloat,
        headerVersionWidth: CGFloat,
        rowLabelWidths: [CGFloat]
    ) -> CGFloat {
        let headerTextWidth = max(headerTitleWidth, headerVersionWidth)
        let headerWidth = sidebarRowInset * 2
            + sidebarHeaderIconWidth
            + sidebarHeaderIconSpacing
            + headerTextWidth
        let rowWidth = (rowLabelWidths.max() ?? 0)
            + sidebarRowInset * 2
            + sidebarRowIconWidth
            + sidebarRowIconSpacing
        let natural = max(headerWidth, rowWidth).rounded(.up)
        return min(max(natural, sidebarWidthBounds.lowerBound), sidebarWidthBounds.upperBound)
    }

    /// 与 `SettingsSidebarRow`、侧边栏页头一致的字重，用于预估文字宽度。
    static func sidebarTextWidth(
        _ text: String,
        size: CGFloat,
        weight: NSFont.Weight = .semibold
    ) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { ($0 as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
    }

    /// 侧边栏页头使用品牌字体（Oxanium），宽度必须按同一字体测量，否则会低估。
    static func sidebarHeaderTextWidth(_ text: String) -> CGFloat {
        let font = NSFont(name: "Oxanium-SemiBold", size: sidebarHeaderTitleFontSize)
            ?? NSFont.systemFont(ofSize: sidebarHeaderTitleFontSize, weight: .semibold)
        return text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { ($0 as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
    }

    static let sidebarSectionOrder: [SettingsSection] = [
        .mapping,
        .voiceInput,
        .applications,
        .connection,
        .transcripts,
        .about,
        .statistics,
    ]

    /// ⌘1–⌘9 的固定页签映射。
    ///
    /// 用固定身份而不是「当前可见顺序」，避免同一个 ⌘N 悄悄指向别的页面。
    static let sidebarShortcutOrder: [SettingsSection] = [
        .mapping,
        .applications,
        .connection,
        .transcripts,
        .about,
        .statistics,
        .voiceInput,
    ]

    /// 返回页签对应的单字符快捷键。
    static func shortcutKey(for index: Int) -> String? {
        guard sidebarShortcutOrder.indices.contains(index) else { return nil }
        return String(index + 1)
    }

    /// 把用户按下的数字键映射成 `sidebarShortcutOrder` 的 1-based 下标。
    static func shortcutIndex(forDigit digit: String) -> Int? {
        guard let number = Int(digit), (1...9).contains(number),
              number <= sidebarShortcutOrder.count
        else { return nil }
        return number
    }

    static func sidebarSections() -> [SettingsSection] {
        sidebarSectionOrder
    }

    static func initialSection(
        requestedSection: SettingsSection?
    ) -> SettingsSection {
        requestedSection ?? sidebarSections().first ?? .about
    }

    static func visibleSection(for requestedSection: SettingsSection) -> SettingsSection {
        requestedSection == .permissions ? .about : requestedSection
    }

    static func permissionAction(
        for permission: SettingsPermissionKind,
        isGranted: Bool
    ) -> SettingsPermissionAction {
        switch permission {
        case .bluetooth:
            .openSystemSettings("x-apple.systempreferences:com.apple.BluetoothSettings")
        case .inputMonitoring:
            isGranted
                ? .openSystemSettings(
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
                )
                : .request
        case .accessibility:
            isGranted
                ? .openSystemSettings(
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                )
                : .request
        case .automation:
            isGranted
                ? .openSystemSettings(SystemAppearanceController.automationSettingsURL)
                : .request
        }
    }

    static func automationAuthorizationResult(
        for outcome: SystemAppearanceAuthorizationOutcome
    ) -> SettingsAutomationAuthorizationResult {
        switch outcome {
        case .authorized:
            .granted
        case .permissionDenied:
            .denied
        case .timedOut, .failed:
            .refresh
        }
    }

    static let bluetoothPrivacyAction = SettingsPermissionAction.openSystemSettings(
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
    )

    static func perform(
        _ action: SettingsPermissionAction,
        requestPermission: () -> Void,
        openSystemSettings: (String) -> Void
    ) {
        switch action {
        case .request:
            requestPermission()
        case let .openSystemSettings(url):
            openSystemSettings(url)
        }
    }

    static func copyDiagnosticSummary(
        _ snapshot: SettingsDiagnosticSnapshot,
        writeToPasteboard: (String) -> Void,
        writeAuditLog: (String) -> Void
    ) {
        writeToPasteboard(snapshot.summary)
        writeAuditLog(snapshot.auditLog)
    }
}

private enum BrandFont {
    static func sidebarTitleFont(size: CGFloat) -> Font {
        _ = font
        return NSFont(name: "Oxanium-SemiBold", size: size).map(Font.init)
            ?? .system(size: size, weight: .semibold)
    }

    static let font: Font = {
        if let url = RemoteMicResourceBundle.mainOrDevelopment.url(
            forResource: "oxanium-semibold",
            withExtension: "ttf",
            subdirectory: "Fonts"
        ) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return NSFont(name: "Oxanium-SemiBold", size: 18).map(Font.init)
            ?? .system(size: 18, weight: .semibold)
    }()
}

private enum PermissionVisualState {
    case granted
    case pending
    case notNeeded

    func title(using localization: LocalizationStore) -> String {
        switch self {
        case .granted: return localization.text("permission.status.enabled")
        case .pending: return localization.text("permission.status.pending")
        case .notNeeded: return localization.text("permission.status.not_needed")
        }
    }

    var tint: Color {
        switch self {
        case .granted: return .green
        case .pending: return .orange
        case .notNeeded: return .secondary
        }
    }
}

private final class ScrollRegionLearningSession {
    var point: CGPoint?
    var monitor: Any?

    static func finish(_ session: ScrollRegionLearningSession) {
        if let monitor = session.monitor { NSEvent.removeMonitor(monitor) }
        session.monitor = nil
    }
}

private struct ShortcutEditingTarget: Identifiable, Equatable {
    let button: RemoteButton
    let trigger: ButtonTrigger

    var id: String { "\(button.rawValue)-\(trigger.rawValue)" }
}

private struct ShortcutCaptureFeedback: Equatable {
    enum Result: Equatable {
        case succeeded
        case failed(ShortcutCaptureStartFailure)
    }

    let contextID: String
    let result: Result
}

private enum CustomApplicationLearningState: Equatable {
    case recording
    case succeeded
    case failed
    case applicationMissing
    case openFailed

    var messageKey: String {
        switch self {
        case .recording: return "custom_application.accessibility.learning"
        case .succeeded: return "custom_application.accessibility.learn_succeeded"
        case .failed: return "custom_application.accessibility.learn_failed"
        case .applicationMissing: return "custom_application.error.not_installed"
        case .openFailed: return "custom_application.error.open_failed"
        }
    }

    var tint: Color {
        switch self {
        case .recording: return .orange
        case .succeeded: return .green
        case .failed, .applicationMissing, .openFailed: return .red
        }
    }

    var systemImage: String {
        switch self {
        case .recording: return "timer"
        case .succeeded: return "checkmark.circle.fill"
        case .failed, .applicationMissing, .openFailed: return "exclamationmark.triangle.fill"
        }
    }
}

private struct ConfigurationStatus {
    let message: LocalizedMessage
    let tier: NoticeTier
}

enum MappingActionFilter: String, CaseIterable, Identifiable {
    case all
    /// 按住和按键速度不是动作分类：它们各自渲染一整块设置面板，
    /// 因此不参与 `includes(_:)` 的候选过滤。
    case basicKeys
    case customShortcuts
    case systemAndMedia
    case custom
    case applications
    case mouse
    case hold
    case buttonSpeed

    var id: String { rawValue }

    /// 把动作分类映射成对应的胶囊：点按键时直接落在它已配置的那一类。
    init(category: ButtonActionCategory) {
        switch category {
        case .basicKeys: self = .basicKeys
        case .customShortcuts: self = .customShortcuts
        case .systemAndMedia: self = .systemAndMedia
        case .mouse: self = .mouse
        case .custom: self = .custom
        case .applications: self = .applications
        }
    }

    /// 点按键时落在哪颗胶囊：已配置动作决定分类，未配置（禁用）回落到「全部」。
    static func configuredAction(
        _ category: ButtonActionCategory?
    ) -> Self {
        guard let category else { return .all }
        return MappingActionFilter(category: category)
    }

    /// 自定义按键紧接基础按键，按键速度排在最后。
    static func visibleCases() -> [Self] {
        [
            .all, .basicKeys, .customShortcuts, .systemAndMedia, .custom,
            .applications, .mouse, .hold, .buttonSpeed,
        ]
    }

    /// 胶囊按钮空间有限：标签只描述"去哪一类"，分组标题仍用全称。
    /// 两种语言分开维护，避免英文长名称在 800pt 宽窗口被截断。
    var localizationKey: String {
        switch self {
        case .all: return "button_mapping.action_filter.all"
        case .basicKeys: return "button_mapping.action_filter.basic_keys"
        case .customShortcuts: return "button_mapping.action_filter.custom_shortcuts"
        case .systemAndMedia: return "button_mapping.action_filter.system_and_media"
        case .mouse: return "button_mapping.action_filter.mouse"
        case .custom: return "button_mapping.action_filter.custom"
        case .applications: return "button_mapping.action_filter.applications"
        case .hold: return "button_mapping.action_filter.hold"
        case .buttonSpeed: return "button_mapping.action_filter.button_speed"
        }
    }

    func includes(_ category: ButtonActionCategory) -> Bool {
        switch self {
        case .all:
            return true
        case .hold, .buttonSpeed:
            // 这几块是整块设置面板，不是动作候选的过滤器。
            return false
        case .basicKeys:
            return category == .basicKeys
        case .customShortcuts:
            return category == .customShortcuts
        case .systemAndMedia:
            return category == .systemAndMedia
        case .mouse:
            return category == .mouse
        case .custom:
            return category == .custom
        case .applications:
            return category == .applications
        }
    }
}

private struct MouseMoveDistanceEditor: View {
    @EnvironmentObject private var localization: LocalizationStore
    let distance: Int
    let onSave: (Int) -> Void

    @State private var draft: String
    @State private var errorKey: String?
    @FocusState private var focused: Bool

    init(distance: Int, onSave: @escaping (Int) -> Void) {
        self.distance = distance
        self.onSave = onSave
        _draft = State(initialValue: String(distance))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(localization.text("button_mapping.mouse_distance.label"))
                    .font(.system(size: 12))
                TextField("", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .frame(width: 64)
                    .focused($focused)
                    .onSubmit(save)
                    .accessibilityLabel(localization.text("button_mapping.mouse_distance.label"))
                Text(localization.text("button_mapping.mouse_distance.unit"))
                    .font(.system(size: 12))
            }
            if let errorKey {
                Text(localization.text(errorKey))
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            } else {
                Text(localization.text("button_mapping.mouse_distance.hint"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(localization.text("button_mapping.mouse_distance.acceleration_hint"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: focused) { isFocused in
            if !isFocused { save() }
        }
        .onChange(of: distance) { value in
            guard !focused else { return }
            draft = String(value)
            errorKey = nil
        }
    }

    private func save() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed),
              ConfiguredButtonAction.mouseMoveDistanceRange.contains(value)
        else {
            errorKey = "button_mapping.mouse_distance.error"
            return
        }
        errorKey = nil
        if value != distance {
            onSave(value)
        } else {
            draft = String(distance)
        }
    }
}

private struct MouseHoldGuidance: View {
    @EnvironmentObject private var localization: LocalizationStore
    let onSet: () -> Void
    let onKeep: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "hand.tap")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 4) {
                Text(localization.text("button_mapping.mouse_hold_guidance.title"))
                    .font(.system(size: 12, weight: .semibold))
                Text(localization.text("button_mapping.mouse_hold_guidance.detail"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                Button(localization.text("button_mapping.mouse_hold_guidance.set")) {
                    onSet()
                }
                .compatibilityButtonStyle(.prominent)
                .controlSize(.small)
                .frame(minWidth: 96)
                Button(localization.text("button_mapping.mouse_hold_guidance.keep")) {
                    onKeep()
                }
                .compatibilityButtonStyle(.standard)
                .controlSize(.small)
                .frame(minWidth: 96)
            }
        }
        .padding(12)
        .background(
            Color.accentColor.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.accentColor.opacity(0.14), lineWidth: 1)
        }
    }
}

enum MappingPermissionPolicy {
    static func requiresPrompt(
        enabled: Bool,
        inputMonitoringGranted: Bool,
        accessibilityGranted: Bool
    ) -> Bool {
        enabled && (!inputMonitoringGranted || !accessibilityGranted)
    }
}

private struct StatisticsColumnsLayout: Layout {
    private let spacing: CGFloat = 14

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard subviews.count == 2 else { return .zero }

        let width = proposal.width ?? 0
        let availableWidth = max(0, width - spacing)
        let rankingWidth = max(360, availableWidth * 0.42)
        let rightWidth = max(0, availableWidth - rankingWidth)
        let leftSize = subviews[0].sizeThatFits(
            ProposedViewSize(width: rankingWidth, height: nil)
        )
        let rightSize = subviews[1].sizeThatFits(
            ProposedViewSize(width: rightWidth, height: nil)
        )
        return CGSize(width: width, height: max(leftSize.height, rightSize.height))
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard subviews.count == 2 else { return }

        let availableWidth = max(0, bounds.width - spacing)
        let rankingWidth = max(360, availableWidth * 0.42)
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: rankingWidth, height: bounds.height)
        )
        subviews[1].place(
            at: CGPoint(x: bounds.minX + rankingWidth + spacing, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(
                width: max(0, availableWidth - rankingWidth),
                height: bounds.height
            )
        )
    }
}

struct SettingsView: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    @State private var preservesMappingContextOnNavigation = false
    @State private var mappingActionSave = ButtonMappingSaveState()
    @State private var mappingHoldSave = ButtonMappingSaveState()

    @ObservedObject private var configurationImportRequests: ConfigurationImportRequestStore
    /// AppKit 菜单与 ⌘1–⌘9 的导航桥。带默认值，直接渲染 SettingsView 的测试夹具无需改动。
    @ObservedObject private var settingsNavigation: SettingsNavigationStore
    @ObservedObject private var loginItemService: LoginItemService
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme

    private let setDockIconVisible: (Bool) -> Void
    private let setStatusBarIconVisible: (Bool) -> Void
    private let syncEntryPointVisibility: () -> Void
    private let appIconCatalog: AppIconCatalog
    private let minimumContentSize: CGSize
    private let initialShortcutPickerShowsKeyboard: Bool
    private let initialMappingScrollsToGestureTiming: Bool

    @State private var selectedSection: SettingsSection
    @State private var selectedRemoteButton: RemoteButton = .ok
    @State private var selectedStatisticsDate: Date?
    @State private var mappingEditingTarget: ShortcutEditingTarget?
    /// 当前动作编辑状态属于哪台遥控器。跨型号切换会替换整个页面子树，
    /// 这个设备标识让旧编辑区在清理完成前也不会显示到新遥控器页面上。
    @State private var mappingPageStateDeviceID: UUID?
    @State private var mappingHoldEditingButton: RemoteButton?
    /// Clicking the same hold entry twice must still bring the editor into view, so the
    /// scroll is driven by a request token instead of the selection identity.
    @State private var mappingEditorScrollTarget = "mapping-action-editor"
    @State private var mappingEditorScrollRequest = 0
    @State private var mappingActionFilter: MappingActionFilter = .all
    @State private var shortcutEditorNavigationID = UUID()
    /// 点胶囊后请求把内容区滚到视口顶部。
    @State private var mappingFilterScrollRequest = 0
    /// 鼠标动作的按住引导请求把内容区滚到「按住」面板。
    @State private var mappingHoldScrollRequest = 0
    /// 用户选择「保持单次」后，同一按键/触发器的引导不再反复出现。
    @State private var dismissedMouseHoldGuidance: Set<String> = []
    @State private var gestureTimingDraft = RemoteButtonGestureTiming()
    @State private var gestureTimingDraftModel: XiaomiRemoteModel?
    @State private var gestureTimingSaveConfirmed = false
    @State private var isHoveringMacMicrophoneButton = false
    @State private var shortcutCaptureTarget: ShortcutEditingTarget?
    @State private var applicationShortcutCaptureProfileID: UUID?
    /// 「聚焦与翻页」页面当前展开的 App；与按键页的编辑对象完全分开，不写按键绑定。
    @State private var applicationDetailProfileID: UUID?
    /// 正在确认移除的 APP 档案；非空时弹确认框。
    @State private var applicationPendingRemoval: CustomApplicationProfile?
    @State private var shortcutCaptureFeedback: ShortcutCaptureFeedback?
    @State private var customApplicationLearningStates: [UUID: CustomApplicationLearningState] = [:]
    @State private var scrollRegionCountdowns: [UUID: Int] = [:]
    @State private var scrollRegionMessages: [UUID: String] = [:]
    @State private var bluetoothAuthorization = CBManager.authorization
    @State private var inputMonitoringGranted = HIDRemoteMonitor.isInputMonitoringGranted
    @State private var accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
    @State private var automationPermission: SystemAppearanceAutomationStatus = .unknown
    @State private var automationDeniedNoticeID: UUID?
    @State private var configurationExportSequence = 0
    @State private var configurationImportSequence = 0
    @State private var configurationStatus: ConfigurationStatus?
    @State private var isConfigurationDropTargeted = false
    @State private var isMappingPermissionAlertPresented = false
    @State private var isWaitingForMappingPermissions = false
    @State private var expandedShareSection: SettingsSection?
    @State private var showsPreviouslyConnectedDevices = true
    @State private var isNewDeviceRowHovered = false

    init(
        model: BridgeAppModel,
        configurationImportRequests: ConfigurationImportRequestStore = ConfigurationImportRequestStore(),
        settingsNavigation: SettingsNavigationStore = SettingsNavigationStore(),
        setDockIconVisible: @escaping (Bool) -> Void = { _ in },
        setStatusBarIconVisible: @escaping (Bool) -> Void = { _ in },
        syncEntryPointVisibility: @escaping () -> Void = {},
        initialSection: SettingsSection? = nil,
        initialShareSection: SettingsSection? = nil,
        initialMappingEditingButton: RemoteButton? = nil,
        initialMappingHoldEditingButton: RemoteButton? = nil,
        initialMappingSaveScenario: String? = nil,
        initialShortcutPickerShowsKeyboard: Bool = false,
        initialMappingActionFilter: String? = nil,
        initialMappingScrollsToGestureTiming: Bool = false,
        initialConfigurationDropTargeted: Bool = false,
        minimumContentSize: CGSize = CGSize(width: 980, height: 732)
    ) {
        self.model = model
        self.configurationImportRequests = configurationImportRequests
        self.settingsNavigation = settingsNavigation
        settings = model.settings
        if let initialMappingSaveScenario {
            var initialState = ButtonMappingSaveState()
            let outcome: ButtonMappingWriteRecovery.Outcome? = switch initialMappingSaveScenario {
            case "success", "hold_cleared", "hold_clear_failed": .saved
            case "failure": .failed
            case "unknown": .unknown
            default: nil
            }
            if let outcome {
                initialState.record(outcome, retry: .action(.init(action: .commandPaste, shortcut: nil)),
                    target: .init(deviceID: model.settings.selectedRemoteProfileID,
                        button: initialMappingEditingButton ?? .ok, trigger: .singleClick))
                initialState.holdClearedByActionChange = initialMappingSaveScenario == "hold_cleared"
                initialState.holdClearFailedByActionChange = initialMappingSaveScenario == "hold_clear_failed"
                _mappingActionSave = State(initialValue: initialState)
            }
        }
        loginItemService = model.loginItemService
        self.setDockIconVisible = setDockIconVisible
        self.setStatusBarIconVisible = setStatusBarIconVisible
        self.syncEntryPointVisibility = syncEntryPointVisibility
        appIconCatalog = .live()
        self.minimumContentSize = minimumContentSize
        _mappingActionFilter = State(
            initialValue: initialMappingActionFilter.flatMap(MappingActionFilter.init(rawValue:)) ?? .all
        )
        self.initialShortcutPickerShowsKeyboard = initialShortcutPickerShowsKeyboard
        self.initialMappingScrollsToGestureTiming = initialMappingScrollsToGestureTiming
        _selectedSection = State(initialValue: SettingsPageBehavior.initialSection(
            requestedSection: initialSection
        ))
        _expandedShareSection = State(initialValue: initialShareSection)
        _selectedRemoteButton = State(
            initialValue: initialMappingHoldEditingButton ?? initialMappingEditingButton ?? .ok
        )
        _mappingEditingTarget = State(
            initialValue: initialMappingHoldEditingButton == nil ? initialMappingEditingButton.map {
                ShortcutEditingTarget(button: $0, trigger: .singleClick)
            } : nil
        )
        _mappingPageStateDeviceID = State(initialValue: model.settings.selectedRemoteProfileID)
        _mappingHoldEditingButton = State(initialValue: initialMappingHoldEditingButton)
        _isConfigurationDropTargeted = State(initialValue: initialConfigurationDropTargeted)
    }

    private var hideAllActionFeedback: Binding<Bool> {
        Binding(
            get: { !settings.showActionFeedback },
            set: { isOff in
                settings.showActionFeedback = !isOff
                if isOff {
                    Task { @MainActor in
                        ActionFeedbackCenter.shared.dismiss()
                    }
                }
            }
        )
    }

    private var hideActionSuccessFeedback: Binding<Bool> {
        Binding(
            get: { !settings.showActionSuccessFeedback },
            set: { settings.showActionSuccessFeedback = !$0 }
        )
    }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: sidebarWidth)
                Color(nsColor: .separatorColor)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                    .ignoresSafeArea(.container, edges: .top)
                selectedPage
            }
        }
        .background(Color(nsColor: .controlBackgroundColor).ignoresSafeArea())
        .environment(\.locale, localization.locale)
        .frame(
            minWidth: minimumContentSize.width,
            minHeight: minimumContentSize.height
        )
        .overlay {
            if isConfigurationDropTargeted {
                ConfigurationFileDropOverlay(localization: localization)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: isConfigurationDropTargeted)
        .onDrop(of: [UTType.fileURL], isTargeted: $isConfigurationDropTargeted) { providers in
            handleConfigurationFileDrop(providers)
        }
        .onAppear {
            // onChange 不对初始值触发，首次出现时也要把可见页签上报给 AppKit 菜单。
            settingsNavigation.update(visible: visibleSections)
            model.setMappingPageVisible(selectedSection == .mapping)
            if selectedSection == .mapping {
                model.selectDefaultMappingRemoteIfAvailable()
            }
            model.refreshRemoteDeviceNames(reason: .page)
            refreshPermissionStates()
            loginItemService.refresh()
            routePendingConfigurationImportIfNeeded()
        }
        .onReceive(settingsNavigation.$requestedSection) { section in
            guard let section else { return }
            // 复用既有方法，不绕过 selectedSection 的写入路径。
            selectSidebarSection(section)
            settingsNavigation.consumeRequestedSection()
        }
        .onChange(of: visibleSections) { sections in
            settingsNavigation.update(visible: sections)
        }
        .onChange(of: selectedSection) { section in
            model.setMappingPageVisible(section == .mapping)
            // 只取消进行中的学习；已完成的结果要留着，否则离开页面就显示“未开始”。
            if section != .mapping, model.buttonGestureLearningStatus.isActive {
                model.cancelButtonGestureLearning(reason: "left_mapping_page")
            }
            if section == .mapping {
                if preservesMappingContextOnNavigation { preservesMappingContextOnNavigation = false }
                else { model.selectDefaultMappingRemoteIfAvailable() }
            }
            if section == .connection || section == .mapping {
                model.refreshRemoteDeviceNames(reason: .page)
            }
        }
        // 监听器必须挂在切换遥控器时仍然保留的父层，挂在页内的 onChange 会被移除。
        .onChange(of: settings.selectedRemoteProfileID) { _ in
            guard !mappingInteractionBelongsToSelectedRemote else { return }
            resetMappingPageForRemoteChange()
        }
        .onDisappear {
            model.setMappingPageVisible(false)
            model.cancelButtonGestureLearning(reason: "settings_closed")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissionStates()
            loginItemService.refresh()
            resumeCustomMappingIfPermissionsGranted()
        }
        // Finder requests are events. Receive them after @Published has stored
        // the value, even when SwiftUI coalesces the first page updates.
        .onReceive(configurationImportRequests.$pendingRequest.receive(on: RunLoop.main)) { _ in
            routePendingConfigurationImportIfNeeded()
        }
        .alert(
            localization.text("button_mapping.permission_prompt.title"),
            isPresented: $isMappingPermissionAlertPresented
        ) {
            Button("button_mapping.permission_prompt.open") {
                isWaitingForMappingPermissions = true
                selectedSection = .permissions
                model.applyHIDSettings()
            }
            Button("common.action.cancel", role: .cancel) {
                settings.customMappingEnabled = false
                model.applyHIDSettings()
            }
        } message: {
            Text(verbatim: localization.text("button_mapping.permission_prompt.message"))
        }
    }

    /// 侧边栏宽度只由最宽的一行（或页头）决定，文字左右留白保持相等。
    private var sidebarWidth: CGFloat {
        let rowLabelWidths = visibleSections.map { section in
            SettingsPageBehavior.sidebarTextWidth(
                sidebarTitleString(section),
                size: SettingsPageBehavior.sidebarRowFontSize
            )
        }
        return SettingsPageBehavior.sidebarWidth(
            headerTitleWidth: SettingsPageBehavior.sidebarHeaderTextWidth(localization.text("app.name")),
            headerVersionWidth: SettingsPageBehavior.sidebarTextWidth(
                currentVersion,
                size: SettingsPageBehavior.sidebarHeaderVersionFontSize,
                weight: .regular
            ),
            rowLabelWidths: rowLabelWidths
        )
    }

    private func sidebarTitleString(_ section: SettingsSection) -> String {
        if section == .applications {
            return localization.text("settings.section.applications.sidebar")
        }
        return localization.text(section.titleKey)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            WindowDragArea()
                .frame(height: SettingsPageBehavior.sidebarTopDragHeight)
                .accessibilityHidden(true)
            HStack(alignment: .top, spacing: SettingsPageBehavior.sidebarHeaderIconSpacing) {
                Image(nsImage: appIconCatalog.image(for: settings.appIconIdentifier))
                    .resizable()
                    .scaledToFit()
                    .frame(
                        width: SettingsPageBehavior.sidebarHeaderIconWidth,
                        height: SettingsPageBehavior.sidebarHeaderIconWidth
                    )
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: -2) {
                    Text("app.name")
                        .font(BrandFont.sidebarTitleFont(size: SettingsPageBehavior.sidebarHeaderTitleFontSize))
                    Text(currentVersion)
                        .font(.system(size: SettingsPageBehavior.sidebarHeaderVersionFontSize))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, SettingsPageBehavior.sidebarRowInset)
            .padding(.top, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 75, alignment: .topLeading)
            .accessibilityElement(children: .combine)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(visibleSections.filter { $0 != .statistics }) { section in
                        sidebarButton(section)
                    }
                }
            }
            if visibleSections.contains(.statistics) {
                sidebarButton(.statistics)
                    .padding(.vertical, 6)
                    .overlay(alignment: .top) {
                        Color(nsColor: .separatorColor)
                            .frame(height: 0.5)
                            .padding(.horizontal, 12)
                    }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var visibleSections: [SettingsSection] {
        SettingsPageBehavior.sidebarSections()
    }

    private func sidebarButton(_ section: SettingsSection) -> some View {
        let isSelected = selectedSection == section
        let selectedTint = Color.accentColor
        return Button {
            selectSidebarSection(section)
        } label: {
            SettingsSidebarRow(
                title: sidebarTitle(section),
                systemImage: section.systemImage
            )
            .background {
                RoundedRectangle(cornerRadius: 7)
                    .fill(isSelected ? selectedTint.opacity(0.10) : Color.clear)
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .compatibilityFocusEffectDisabled()
        .foregroundStyle(isSelected ? selectedTint : Color.secondary)
        .padding(.horizontal, 6)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func sidebarTitle(_ section: SettingsSection) -> Text {
        if section == .applications {
            return Text(localization.text("settings.section.applications.sidebar"))
        }
        return Text(section.title)
    }

    private func selectSidebarSection(_ section: SettingsSection) {
        selectedSection = section
    }

    @ViewBuilder
    private var selectedPage: some View {
        switch SettingsPageBehavior.visibleSection(for: selectedSection) {
        case .connection:
            connectionPage
        case .applications:
            applicationsPage
        case .voiceInput:
            VoiceInputSettingsView(model: model, settings: settings)
        case .mapping:
            mappingPage
        case .statistics:
            statisticsPage
        case .transcripts:
            transcriptHistoryPage
        case .about:
            aboutPage
                .task(id: configurationImportRequests.pendingRequest?.operationID) {
                    routePendingConfigurationImportIfNeeded()
                }
        default:
            aboutPage
        }
    }

    private func settingsPage<Header: View, Content: View>(
        contentPadding: CGFloat = 22,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            // 页头：上 8 / 下 8，标题 24、副标题 13。
            header()
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            ScrollView(.vertical, showsIndicators: false) {
                content()
                    .padding(contentPadding)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .compatibilityScrollEdgeEffect()
        }
    }

    private var connectionPage: some View {
        settingsPage {
            PageHeader(title: localization.text("connection.page.title"))
        } content: {
            if let warning = model.voiceKeyCompatibilityWarning {
                voiceKeyCompatibilityWarningPanel(warning)
            }
            CompatibilityGlassContainer(spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 14) {
                        connectionDevicePanel
                        devicesPanel
                    }
                        .frame(width: SettingsPageBehavior.mappingRemoteCardWidth + 32, alignment: .top)
                    VStack(spacing: 14) {
                        audioSettingsPanel
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .onAppear {
            model.refreshRemoteDiscovery()
            model.refreshVoiceKeyCompatibilityWarning()
            model.selectConnectedRemoteForConnectionPage()
        }
        .onChange(of: model.connectedRemoteProfileIDs) { _ in
            model.selectConnectedRemoteForConnectionPage()
        }
    }


    private func voiceKeyCompatibilityWarningPanel(
        _ warning: VoiceKeyCompatibilityWarning
    ) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text("connection.voice_key_compatibility.title")
                        .font(.system(size: 13, weight: .semibold))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }

                Text(LocalizedMessage(warning.messageKey).text(using: localization))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("connection.voice_key_compatibility.recheck") {
                    model.recheckRemoteInput()
                }
                .compatibilityButtonStyle(.standard)
            }
        }
    }

    private var connectionDevicePanel: some View {
        GlassPanel {
            VStack(spacing: 16) {
                if settings.remoteDeviceProfiles.contains(where: { model.isRemoteConnected($0.id) }) {
                remoteDeviceSelector(vertical: true)

                connectionRemotePhoto

                if let profile = settings.selectedRemoteProfile,
                   model.isRemoteConnected(profile.id) {
                    VStack(alignment: .leading, spacing: 9) {
                        connectionStatusLine(
                            symbol: "antenna.radiowaves.left.and.right",
                            text: model.connectionStatusText(using: localization),
                            tint: connectionTint
                        )
                        connectionStatusLine(
                            symbol: "waveform",
                            text: localization.text(
                                model.isStreaming
                                    ? "connection.status.voice_streaming"
                                    : "connection.status.voice_ready"
                            ),
                            tint: model.isStreaming ? .orange : .blue
                        )
                        connectionStatusLine(
                            symbol: "mic.fill",
                            text: model.voiceShortcutStatus.text(using: localization),
                            tint: .blue
                        )
                    }
                }

                } else {
                    Image(systemName: "appletvremote.gen4.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text("connection.history.empty")
                        .font(.system(size: 14, weight: .semibold))
                    Text(settings.isUsedWithoutRemote
                        ? "connection.no_remote.detail" : "connection.history.keep_configuration")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if settings.isUsedWithoutRemote {
                        // A search alone would skip the permissions and tests that a remote needs.
                        Button("connection.no_remote.add") {
                            restartSetupForNewRemote(source: "no_remote_panel")
                        }
                        .compatibilityButtonStyle(.standard)
                        .accessibilityIdentifier("connection-add-first-remote")
                    } else if previouslyConnectedProfiles.isEmpty {
                        Text(model.connectionStatusText(using: localization))
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                        Button(model.remoteDiscoveryIsActive ? "connection.history.cancel" : "connection.history.find") {
                            if model.remoteDiscoveryIsActive { model.cancelRemoteDiscovery() }
                            else { model.findRemoteDevices() }
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func restartSetupForNewRemote(source: String) {
        AppLogger.shared.write(
            "CONNECTION NEW DEVICE phase=requested action=restart_onboarding source=\(source)"
        )
        settings.restartOnboarding(returnDestination: .connection)
    }

    private var previouslyConnectedProfiles: [RemoteDeviceProfile] {
        RemoteDeviceNamePolicy.sortedForCards(
            settings.remoteDeviceProfiles.filter { profile in
                profile.bluetoothIdentifier != nil || profile.hidFingerprint != nil
            }, modelName: remoteModelName, systemName: { model.systemDeviceName(for: $0) }
        )
    }

    private var devicesPanel: some View {
        let profiles = previouslyConnectedProfiles.filter { !model.isRemoteConnected($0.id) }
        return GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                Text("connection.devices.title")
                    .font(.system(size: 13, weight: .semibold))

                Button {
                    restartSetupForNewRemote(source: "connection_page")
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28, height: 28)
                            .background(
                                Color.accentColor.opacity(0.12),
                                in: Circle()
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text("connection.devices.new.title")
                                .font(.system(size: 13, weight: .semibold))
                            Text("connection.devices.new.detail")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        isNewDeviceRowHovered ? Color.primary.opacity(0.045) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isNewDeviceRowHovered = $0 }
                .accessibilityIdentifier("connection-connect-new-device")
                .accessibilityLabel(Text("connection.devices.new.title"))
                .accessibilityHint(Text("connection.devices.new.detail"))

                Divider()

                if profiles.isEmpty {
                    Text("connection.history.title")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if previouslyConnectedProfiles.isEmpty {
                        Text("connection.devices.history.empty")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("connection.history.all_connected")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button { showsPreviouslyConnectedDevices.toggle() } label: {
                        HStack {
                            Text("connection.history.title")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            Image(systemName: showsPreviouslyConnectedDevices ? "chevron.down" : "chevron.right")
                                .font(.system(size: 12))
                        }
                        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(
                        localization.text(
                            showsPreviouslyConnectedDevices
                                ? "connection.history.expanded"
                                : "connection.history.collapsed"
                        )
                    )
                    if showsPreviouslyConnectedDevices {
                        ForEach(profiles) { profile in
                            remoteDeviceCard(profile, history: true)
                        }
                    }
                }

                if let block = model.bluetoothConnectionBlock {
                    Text(block.text(using: localization)).font(.system(size: 12)).foregroundStyle(.orange)
                    Button("connection.history.open_bluetooth") { model.openBluetoothPrivacySettings() }
                        .compatibilityButtonStyle(.standard)
                }
            }
        }
    }

    @ViewBuilder
    private var connectionRemotePhoto: some View {
        if let model = settings.selectedRemoteProfile?.model,
                  let resource = VoiceRemoteCatalog.photoResource(for: model) {
            // 型号在目录里 → 用目录指定的那张图片。
            RemoteCatalogPhoto(resourceName: resource)
                .frame(width: 82, height: 166)
        } else {
            // 型号目录里没有这个型号（.unknown、或还没选设备）：**不套用任何一款图片**。
            // App 里每张图都对应一个验证过的型号，给未识别设备画上 RC003 等于界面声称
            // 支持一台从未验证过的遥控器。
            UnrecognizedRemotePhoto()
                .frame(width: 82, height: 166)
        }
    }

    private func connectionStatusLine(symbol: String, text: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 18)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inputMethodHint: some View {
        Label(localization.text("connection.voice_key_mode.input_method_hint"), systemImage: "info.circle")
            .font(.system(size: 12, weight: .medium))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var virtualMicrophoneGuide: some View {
        DisclosureGroup(localization.text("audio.virtual_mic.guide.title")) {
            VStack(alignment: .leading, spacing: 8) {
                Text("audio.virtual_mic.guide.install")
                Link(destination: AppLinks.virtualMicrophoneGuide) {
                    Label("audio.virtual_mic.guide.download", systemImage: "arrow.up.right.square")
                }
                Text("audio.virtual_mic.guide.refresh")
                Text("audio.virtual_mic.guide.select")
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        }
        .font(.system(size: 12))
    }

    /// 音频输出面板：设备选择 + 唯一的用户音量（0–1000%）+ 状态与刷新。
    private var audioSettingsPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 13) {
                Text("audio.voice_output.section_title")
                    .font(.headline)

                macMicrophoneControls
                inputMethodHint
                Divider()

                HStack(spacing: 14) {
                    Text("audio.output.title")
                        .frame(width: 92, alignment: .leading)
                    Picker("", selection: Binding(
                        get: { settings.selectedAudioDeviceUID },
                        set: { value in
                            settings.selectedAudioDeviceUID = value
                            model.applyAudioSettings()
                        }
                    )) {
                        Text("audio.output.disabled").tag("")
                        ForEach(model.audioDevices, id: \.uid) { device in
                            Text(device.name).tag(device.uid)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 270)
                    .disabled(model.macMicrophoneState.isActive)
                }

                if !model.hasCompatibleVoiceOutputDevice {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Label {
                            Text("audio.compatibility.missing_notice")
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    }
                }

                virtualMicrophoneGuide

                VStack(alignment: .leading, spacing: 5) {
                    OutputVolumeSlider(settings: settings, model: model)

                    Text("audio.volume.help")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 106)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(alignment: .firstTextBaseline) {
                    Text("audio.status.title")
                        .frame(width: 92, alignment: .leading)
                    Spacer(minLength: 10)
                    Text(model.audioStatus.text(using: localization))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }

                HStack(spacing: 10) {
                    Button {
                        model.refreshAudioDevices()
                    } label: {
                        Text("audio.action.refresh_devices")
                    }
                        .compatibilityButtonStyle(.standard)
                }

                Text("audio.output.privacy_help")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var macMicrophoneControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            // 先说清楚当前用哪个麦克风，再谈备用麦克风，避免把「所选麦克风」误读成当前输入。
            if !settings.isUsedWithoutRemote {
                HStack(spacing: 6) {
                    Text("audio.mac_microphone.current")
                    Text(model.macMicrophoneState == .recording || model.backupMicrophoneStatus == .live
                        ? "audio.mac_microphone.fallback" : "audio.mac_microphone.current.remote")
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                Text("audio.mac_microphone.fallback").frame(width: 92, alignment: .leading)
                Group {
                    Picker("audio.mac_microphone.input", selection: Binding(
                        get: {
                            model.macMicrophoneDevices.contains { $0.uid == settings.macMicrophoneInputUID }
                                ? settings.macMicrophoneInputUID
                                : (model.macMicrophoneDevices.first?.uid ?? "")
                        },
                        set: { model.selectMacMicrophoneInput($0) }
                    )) {
                        if model.macMicrophoneDevices.isEmpty {
                            Text("audio.mac_microphone.none").tag("")
                        } else {
                            ForEach(model.macMicrophoneDevices, id: \.uid) { device in
                                Text(device.name).tag(device.uid)
                            }
                        }
                    }
                    .labelsHidden()
                    .disabled(model.macMicrophoneDevices.isEmpty || model.macMicrophoneEnabled)
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(minWidth: 50, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(-1)
                .help(model.macMicrophoneDevices.first(where: { $0.uid == settings.macMicrophoneInputUID })?.name ?? "")
                if settings.backupMicrophoneMode == .manual {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(model.macMicrophoneState == .recording ? Color.green : Color.secondary)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                        Text(LocalizedStringKey(model.macMicrophoneState == .armed || model.macMicrophoneState.isActive
                            ? model.macMicrophoneState.statusKey : "audio.mac_microphone.idle"))
                            .font(.system(size: 12))
                            .foregroundStyle(model.macMicrophoneState == .recording ? Color.green : Color.secondary)
                    }
                    .fixedSize()
                } else {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(model.backupMicrophoneStatus == .live ? Color.green : Color.secondary)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                        Text(LocalizedStringKey(backupMicrophoneStatusKey))
                            .font(.system(size: 12))
                            .foregroundStyle(model.backupMicrophoneStatus == .live ? Color.green : Color.secondary)
                    }
                    .fixedSize()
                }
                if settings.backupMicrophoneMode == .manual, model.macMicrophoneSelectedDeviceIsReady {
                    Button {
                        model.toggleMacMicrophone(from: .connectionPage)
                    } label: {
                        Text(model.macMicrophoneButtonTitle(using: localization))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .foregroundStyle(model.macMicrophoneEnabled ? Color.red : Color.primary)
                    }
                    .compatibilityButtonStyle(.standard)
                    .accessibilityHint(Text("audio.mac_microphone.help"))
                    .onHover { isHoveringMacMicrophoneButton = $0 }
                    .overlay(alignment: .bottom) {
                        if isHoveringMacMicrophoneButton {
                            Text("audio.mac_microphone.help")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.primary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
                                )
                                .fixedSize()
                                .offset(y: -34)
                                .allowsHitTesting(false)
                                .zIndex(1)
                        }
                    }
                    .disabled(model.macMicrophoneState == .stopping)
                }
            }
            HStack(spacing: 14) {
                Text("audio.backup_microphone.mode").frame(width: 92, alignment: .leading)
                Picker("audio.backup_microphone.mode", selection: Binding(
                    get: { settings.backupMicrophoneMode },
                    set: { model.setBackupMicrophoneMode($0) }
                )) {
                    Text("audio.backup_microphone.mode.manual").tag(BackupMicrophoneMode.manual)
                    Text("audio.backup_microphone.mode.on_demand").tag(BackupMicrophoneMode.onDemand)
                    Text("audio.backup_microphone.mode.always_on").tag(BackupMicrophoneMode.alwaysOn)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                Spacer(minLength: 0)
            }
            Text(LocalizedStringKey(backupMicrophoneHelpKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.backupMicrophoneStatus == .failed(.permission) {
                Button("permission.action.open_settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                        NSWorkspace.shared.open(url)
                    }
                }.compatibilityButtonStyle(.standard)
            }
            if case .failed = model.macMicrophoneState {
                Text(LocalizedStringKey(model.macMicrophoneState.statusKey))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.macMicrophoneState == .failed(.permission) || model.macMicrophoneState == .failed(.accessibility) || model.macMicrophoneState == .failed(.inputMonitoring) {
                Button("permission.action.open_settings") {
                    let pane = model.macMicrophoneState == .failed(.permission) ? "Privacy_Microphone" :
                        (model.macMicrophoneState == .failed(.inputMonitoring) ? "Privacy_ListenEvent" : "Privacy_Accessibility")
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                        NSWorkspace.shared.open(url)
                    }
                }.compatibilityButtonStyle(.standard)
            }
            if settings.backupMicrophoneMode == .manual {
                HStack(spacing: 14) {
                    Text("audio.mac_microphone.voice_key").font(.system(size: 12))
                        .frame(width: 92, alignment: .leading)
                    Text(LocalizedStringKey(settings.voiceKeyMode.localizationKey)).font(.system(size: 12))
                    Text(model.macMicrophoneVoiceGesture == .hold
                        ? "audio.mac_microphone.voice_hold" : "audio.mac_microphone.voice_toggle")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var backupMicrophoneStatusKey: String {
        model.backupMicrophoneStatus.statusKey
    }

    private var backupMicrophoneHelpKey: String {
        switch settings.backupMicrophoneMode {
        case .manual: return "audio.mac_microphone.fallback_help"
        case .onDemand: return "audio.backup_microphone.help.on_demand"
        case .alwaysOn: return "audio.backup_microphone.help.always_on"
        }
    }

    /// 点按键时落在哪颗胶囊：已配置的动作决定分类，未配置（禁用）回落到「全部」。
    private func mappingFilterForConfiguredAction(
        button: RemoteButton,
        trigger: ButtonTrigger
    ) -> MappingActionFilter {
        let action = mappingConfiguration(for: button, trigger: trigger).action
        return MappingActionFilter.configuredAction(
            action == .disabled ? nil : action.category
        )
    }

    /// Asks the mapping scroll view to bring the hold editor into view. The token makes a
    /// repeated click on the same button still scroll, instead of looking like a dead control.
    private func requestMappingEditorScroll() {
        mappingEditorScrollTarget = "mapping-hold-editor"
        mappingEditorScrollRequest &+= 1
    }

    private func requestMouseHoldGuidanceScroll() {
        mappingEditorScrollTarget = "mapping-mouse-hold-guidance"
        mappingEditorScrollRequest &+= 1
    }

    /// 旧遥控器的编辑状态在新页面出现前不得参与布局或滚动。
    private var mappingInteractionBelongsToSelectedRemote: Bool {
        mappingPageStateDeviceID == settings.selectedRemoteProfileID
    }

    /// 切换到另一台遥控器后，按键页必须从干净状态开始：旧编辑目标、胶囊筛选
    /// 和快捷键捕获都属于上一台设备，不能带到新页面。
    /// 设备切换后固定在页面顶部；每个遥控器独立滚动位置留待后续单独实现。
    private func resetMappingPageForRemoteChange() {
        model.cancelButtonGestureLearning(reason: "remote_changed")
        loadGestureTimingDraft()
        mappingPageStateDeviceID = settings.selectedRemoteProfileID
        mappingEditingTarget = nil
        mappingHoldEditingButton = nil
        shortcutCaptureTarget = nil
        applicationShortcutCaptureProfileID = nil
        mappingActionFilter = .all
        mappingActionSave = .init()
        mappingHoldSave = .init()
        shortcutCaptureFeedback = nil
        gestureTimingSaveConfirmed = false
        mappingEditorScrollTarget = "mapping-action-editor"
        selectedRemoteButton = .ok
    }

    private func openVoiceInputSettings() {
        selectedSection = .voiceInput
    }

    private func mappingConfiguration(for button: RemoteButton, trigger: ButtonTrigger) -> ConfiguredButtonAction {
        settings.configuredBaseAction(for: button, trigger: trigger)
    }

    private func saveMappingBinding(_ configured: ConfiguredButtonAction?, button: RemoteButton, trigger: ButtonTrigger) {
        let previousAction = mappingConfiguration(for: button, trigger: trigger)
        let previousHold = mappingHoldMode(for: button)
        mappingHoldSave = .init()
        let device = settings.selectedRemoteProfileID
        let operationID = UUID().uuidString
        AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) scope=base button=\(button.rawValue) trigger=\(trigger.rawValue) action=write phase=requested result=requested")
        let outcome = ButtonMappingWriteRecovery.perform {
            guard let configured else { return false }
            return settings.writeBaseBinding(configured, for: button, trigger: trigger, profileID: device)
        } reload: {
            settings.reloadBaseMapping()
        } matches: {
            return settings.configuredBaseAction(for: button, trigger: trigger) == configured
        }
        mappingActionSave.record(outcome, retry: .action(configured), target: .init(deviceID: device, button: button, trigger: trigger))
        if outcome == .saved {
            reconcileHoldAfterActionChange(
                button: button,
                trigger: trigger,
                previousAction: previousAction,
                previousHold: previousHold,
                operationID: operationID
            )
        }
        AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) action=write phase=completed result=\(String(describing: outcome)) reason=\(outcome == .saved ? "storage_confirmed" : outcome == .unknown ? "reload_failed" : "storage_failed")")
    }

    private func setMappingAction(_ action: ButtonAction, for button: RemoteButton, trigger: ButtonTrigger) {
        var configured = mappingConfiguration(for: button, trigger: trigger)
        configured.action = action
        saveMappingBinding(configured, button: button, trigger: trigger)
    }

    private func setMappingShortcut(_ shortcut: CustomKeyboardShortcut?, for button: RemoteButton, trigger: ButtonTrigger) {
        var configured = mappingConfiguration(for: button, trigger: trigger)
        configured.shortcut = shortcut
        if shortcut != nil {
            // A recorded shortcut is an executable action in its own right.
            // Keeping the previous preset action (for example arrowRight or
            // volumeDown) would make runtime dispatch ignore this shortcut.
            configured.action = .customShortcut
        } else if configured.action == .customShortcut {
            configured.action = .disabled
        }
        saveMappingBinding(configured, button: button, trigger: trigger)
    }

    private func setMappingApplicationProfileID(_ id: UUID?, for button: RemoteButton, trigger: ButtonTrigger) {
        var configured = mappingConfiguration(for: button, trigger: trigger)
        configured.applicationProfileID = id
        saveMappingBinding(configured, button: button, trigger: trigger)
    }

    private var mappingPageHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            PageHeader(title: localization.text("button_mapping.page.title"))
            Text(localization.text("button_mapping.page.subtitle"))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                mappingHeaderToggle
                mappingRestoreDefaultsButton
            }
        }
    }

    private var mappingPage: some View {
        hardwareMappingPage {
            RemoteMappingCanvas(
                selectedButton: $selectedRemoteButton,
                activeButtons: model.activeRemoteButtons,
                voiceActive: model.isStreaming,
                remoteModel: settings.selectedRemoteProfile?.model,
                actionSummary: { button, trigger in mappingActionSummary(for: button, trigger: trigger) },
                holdSummary: { button in mappingHoldSummary(for: button) },
                actionConfigured: { button, trigger in
                    mappingActionIsConfigured(for: button, trigger: trigger)
                },
                onEdit: { button, trigger in
                    selectedRemoteButton = button
                    mappingPageStateDeviceID = settings.selectedRemoteProfileID
                    mappingActionFilter = mappingFilterForConfiguredAction(
                        button: button,
                        trigger: trigger
                    )
                    // 重复点同一颗键时 mappingEditingTarget 不变，光靠 onChange 不会再滚，
                    // 所以每次都单独发一次滚动请求。
                    mappingFilterScrollRequest &+= 1
                    // 点按键只打开它的动作编辑器；按住是独立分类，不能连带展开。
                    mappingHoldEditingButton = nil
                    mappingEditingTarget = ShortcutEditingTarget(
                        button: button,
                        trigger: trigger
                    )
                },
                onEditHold: { button in
                    selectedRemoteButton = button
                    mappingPageStateDeviceID = settings.selectedRemoteProfileID
                    mappingEditingTarget = nil
                    shortcutCaptureTarget = nil
                    applicationShortcutCaptureProfileID = nil
                    mappingHoldEditingButton = button
                    requestMappingEditorScroll()
                },
                onVoiceSettings: openVoiceInputSettings
            )
            // 按下实体遥控器时只让对应卡片显示按下态（橙色），不移动选中项：
            // 选中项决定高亮和编辑落点，跟着按键跳会把手里的编辑顶掉。
        }
    }

    private func hardwareMappingPage<HardwareCanvas: View>(
        @ViewBuilder hardwareCanvas: @escaping () -> HardwareCanvas
    ) -> some View {
        VStack(spacing: 0) {
            // 控制器卡片按底边与页头对齐：卡片高度随控制器和连接状态变化，
            // 只有底边固定在分隔线上，卡片到下方工具行的间距才不会跟着控制器变。
            HStack(alignment: .bottom, spacing: 14) {
                mappingPageHeader
                    .fixedSize(horizontal: true, vertical: false)
                remoteDeviceSelector()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            ScrollViewReader { proxy in
                Group {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 16) {
                            configurationImportBanner

                            hardwareCanvas()

                            if mappingInteractionBelongsToSelectedRemote,
                               let target = mappingEditingTarget {
                                // 分类胶囊和语音键、按键速度两块全局面板都不属于某一颗按键，
                                // 因此放在编辑面板外面：胶囊在上，全局面板在面板之后。
                                VStack(alignment: .leading, spacing: 16) {
                                    mappingActionFilterControl
                                        .id("mapping-action-filter")
                                    // 选中「按住」或「按键速度」时整块不显示动作编辑面板：
                                    // 否则会同时出现两层边框和两个「主按键」标题。
                                    if mappingActionFilter != .hold, mappingActionFilter != .buttonSpeed {
                                        mappingEditorPanel(target)
                                            .id("mapping-action-editor")
                                    }
                                    if mappingActionFilter == .all || mappingActionFilter == .hold {
                                        mappingHoldEditorPanel(target.button)
                                            .id("mapping-hold-tab")
                                    }
                                    if mappingActionFilter == .all || mappingActionFilter == .buttonSpeed {
                                        mappingGestureTimingSection
                                            .id("mapping-button-speed-tab")
                                    }
                                }
                            } else if mappingInteractionBelongsToSelectedRemote,
                                      let button = mappingHoldEditingButton {
                                mappingHoldEditorPanel(button)
                                    .id("mapping-hold-editor")
                            }

                            // 「按键速度」已移进动作分类胶囊，只在「全部」或选中它时出现，
                            // 不再常驻页面底部。
                            Color.clear.frame(height: 1).id("mapping-page-bottom")
                        }
                        .padding(.horizontal, 22)
                        .padding(.bottom, 22)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        // 锚点直接落在内容本身：再放一个零高度占位会在它与首行之间多出一段会滚走的间距。
                        .id("mapping-page-top")
                    }
                    .id(settings.selectedRemoteProfileID)
                    .compatibilityScrollEdgeEffect()
                }
                .onChange(of: settings.selectedRemoteProfile?.model) { _ in
                    model.cancelButtonGestureLearning(reason: "remote_model_changed")
                    loadGestureTimingDraft()
                }
                .onAppear {
                    loadGestureTimingDraft()
                    if initialMappingScrollsToGestureTiming {
                        DispatchQueue.main.async {
                            proxy.scrollTo("mapping-gesture-timing", anchor: .top)
                        }
                    }
                    // 只恢复属于当前遥控器的编辑区。跨型号切换时旧状态可能还没被父层清理，
                    // 设备标识会先把它挡在布局和滚动之外，避免“先到顶部再滚下去”。
                    guard mappingInteractionBelongsToSelectedRemote else { return }
                    let wantsAction = mappingEditingTarget != nil
                    let wantsHold = mappingHoldEditingButton != nil
                    guard wantsAction || wantsHold else { return }
                    let anchor = wantsAction ? "mapping-action-filter" : "mapping-hold-editor"
                    DispatchQueue.main.async {
                        proxy.scrollTo(anchor, anchor: .top)
                    }
                }
                .onChange(of: mappingEditingTarget?.id) { targetID in
                    mappingActionSave = .init()
                    guard targetID != nil, mappingInteractionBelongsToSelectedRemote else { return }
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            // 滚到胶囊而不是面板：面板顶部对齐会让上面的胶囊被顶出视口。
                            proxy.scrollTo("mapping-action-filter", anchor: .top)
                        }
                    }
                }
                .onChange(of: mappingHoldEditingButton?.rawValue) { buttonID in
                    clearMappingHoldFeedbackForChangedButton()
                    guard buttonID != nil, mappingInteractionBelongsToSelectedRemote else { return }
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo("mapping-hold-editor", anchor: .top)
                        }
                    }
                }
                .onChange(of: mappingEditorScrollRequest) { _ in
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(mappingEditorScrollTarget, anchor: .top)
                        }
                    }
                }
                .onChange(of: mappingFilterScrollRequest) { _ in
                    // 胶囊切换只改候选列表，滚到内容区顶部让整组内容完整露出。
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo("mapping-action-filter", anchor: .top)
                        }
                    }
                }
                .onChange(of: mappingHoldScrollRequest) { _ in
                    // 鼠标按住引导先切到按住胶囊；面板要等下一轮布局才存在。
                    guard mappingInteractionBelongsToSelectedRemote else { return }
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo("mapping-hold-tab", anchor: .top)
                        }
                    }
                }
                .onChange(of: model.buttonGestureLearningResult) { result in
                    guard let result,
                          model.buttonGestureLearningStatus.model == gestureTimingDraftModel
                    else { return }
                    gestureTimingDraft = result.suggestedTiming
                    gestureTimingSaveConfirmed = false
                    if let learnedModel = gestureTimingDraftModel {
                        settings.setButtonGestureLearning(
                            StoredButtonGestureLearning(
                                singleClickMilliseconds: result.singleClickMilliseconds,
                                doubleClickMilliseconds: result.doubleClickMilliseconds,
                                longPressMilliseconds: result.longPressMilliseconds,
                                suggestedDoubleClickMilliseconds:
                                    result.suggestedTiming.doubleClickMilliseconds,
                                suggestedLongPressMilliseconds:
                                    result.suggestedTiming.longPressMilliseconds
                            ),
                            for: learnedModel
                        )
                    }
                }
            }
        }
    }

    /// Inline on purpose: an import that quietly dropped an entry must leave a trace the user
    /// can still read afterwards, so the notice stays flat inside the page rather than behind
    /// a sheet. Renders nothing when the last import
    /// adopted everything, so a clean import keeps the page's layout.
    @ViewBuilder
    private var configurationImportBanner: some View {
        if let notice = settings.configurationImportNotice {
            let rejected = ConfigurationImportNoticeText.rejectedSummary(
                for: notice.rejectedEntryStorageKeys,
                localize: localization.text
            )
            let missing = ConfigurationImportNoticeText.missingApplicationSummary(
                for: notice.applicationsMissingOnThisMac,
                localize: localization.text
            )
            GlassPanel {
                HStack(alignment: .top, spacing: 11) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(localization.text(ConfigurationImportNoticeText.titleKey))
                            .font(.system(size: 12, weight: .semibold))
                        if let rejected {
                            Text(rejected)
                                .font(.system(size: 12))
                        }
                        if let missing {
                            Text(missing)
                                .font(.system(size: 12))
                        }
                        Text(localization.text(ConfigurationImportNoticeText.nextStepKey))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var mappingHeaderToggle: some View {
        Toggle("button_mapping.toggle.enabled", isOn: Binding(
            get: { settings.customMappingEnabled },
            set: setCustomMappingEnabled
        ))
        .font(.system(size: 13, weight: .medium))
        .toggleStyle(.switch)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var mappingRestoreDefaultsButton: some View {
        Button("common.action.restore_defaults") {
            settings.resetBindings()
            selectedRemoteButton = .ok
        }
        .compatibilityButtonStyle(.standard)
        .controlSize(.small)
    }

    @ViewBuilder
    private func mappingSaveStatus(button: RemoteButton, trigger: ButtonTrigger?, holdOnly: Bool = false) -> some View {
        let holdTarget = ButtonMappingSaveTarget(
            deviceID: settings.selectedRemoteProfileID,
            button: button,
            trigger: nil
        )
        let actionTarget = ButtonMappingSaveTarget(
            deviceID: settings.selectedRemoteProfileID,
            button: button,
            trigger: trigger
        )
        let state = holdOnly
            ? (mappingHoldSave.target == holdTarget ? mappingHoldSave : ButtonMappingSaveState())
            : (mappingActionSave.target == actionTarget ? mappingActionSave : ButtonMappingSaveState())
        HStack(spacing: 6) {
            if state.outcome == .unknown {
                Text(localization.text("button_mapping.save.unknown")).foregroundStyle(.red)
                    .help(localization.text("button_mapping.save.unknown"))
            } else if state.holdClearFailedByActionChange {
                Text(localization.text("button_mapping.hold.clear_failed_by_action"))
                    .foregroundStyle(.red)
            } else if state.holdClearedByActionChange {
                Text(localization.text("button_mapping.hold.cleared_by_action"))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(Color(hex: NoticePalette.inlineAccent(.tip, dark: colorScheme == .dark)))
                    )
            } else {
                let key = state.outcome == .failed ? (holdOnly ? "button_mapping.save.hold_failed" : "button_mapping.save.failed")
                    : state.outcome == .saved ? "button_mapping.save.success" : "button_mapping.save.automatic"
                Text(localization.text(key))
                    .foregroundStyle(state.outcome == .saved ? Color.white : state.outcome == nil ? Color.secondary : Color.red)
                    .padding(.horizontal, state.outcome == .saved ? 8 : 0)
                    .padding(.vertical, state.outcome == .saved ? 4 : 0)
                    .background {
                        if state.outcome == .saved {
                            Capsule().fill(Color(hex: NoticePalette.inlineAccent(.tip, dark: colorScheme == .dark)))
                        }
                    }
                    .help(localization.text(key))
                if let retry = state.retry {
                    Button(localization.text("button_mapping.save.retry")) {
                        guard state.target == (holdOnly ? holdTarget : actionTarget) else { return }
                        invalidateChangedMappingHoldRetry()
                        if case .hold = retry, mappingHoldSave.retry == nil { return }
                        state.performRetry(target: holdOnly ? holdTarget : actionTarget) { value in
                            if let trigger { saveMappingBinding(value, button: button, trigger: trigger) }
                        } writeHold: { mode in
                            setMappingHoldMode(mode, for: button)
                        }
                    }.buttonStyle(.link)
                }
            }
            if state.holdClearFailedByActionChange {
                Button(localization.text("button_mapping.save.retry")) {
                    if setMappingHoldMode(.once, for: button) == .saved {
                        mappingActionSave.record(.saved, retry: .action(nil), target: actionTarget)
                        mappingActionSave.holdClearedByActionChange = true
                    }
                }
                .buttonStyle(.link)
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .accessibilityElement(children: .contain)
        .task(id: state.receipt) {
            guard state.outcome == .saved else { return }
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            if holdOnly { mappingHoldSave.clearSuccess(state.receipt) }
            else { mappingActionSave.clearSuccess(state.receipt) }
        }
    }

    /// 定位圈开关是鼠标分类的全局视觉设置，不属于当前按键的绑定。
    @ViewBuilder
    private func mouseCursorIndicatorSetting(
        for button: RemoteButton,
        trigger: ButtonTrigger
    ) -> some View {
        if mappingActionFilter == .mouse ||
            (mappingActionFilter == .all && mappingConfiguration(for: button, trigger: trigger).action.isMouseMove) {
            mouseToggleRow(
                labelKey: "button_mapping.mouse_cursor_indicator.label",
                hintKey: "button_mapping.mouse_cursor_indicator.hint",
                isOn: Binding(
                    get: { settings.mouseCursorIndicatorEnabled },
                    set: { model.setMouseCursorIndicatorEnabled($0) }
                )
            )
        }
    }

    /// 鼠标分类的全局辅助开关：它影响所有鼠标移动，不属于当前按键的绑定。
    @ViewBuilder
    private func mouseClickOnOKSetting(for button: RemoteButton, trigger: ButtonTrigger) -> some View {
        if mappingActionFilter == .mouse ||
            (mappingActionFilter == .all && mappingConfiguration(for: button, trigger: trigger).action.isMouseMove) {
            mouseToggleRow(
                labelKey: "button_mapping.mouse_click_on_ok.label",
                hintKey: "button_mapping.mouse_click_on_ok.hint",
                isOn: Binding(
                    get: { settings.mouseClickOnOKEnabled },
                    set: { settings.mouseClickOnOKEnabled = $0 }
                )
            )
        }
    }

    /// 开关紧跟标签，不让一行说明把控件推到面板最右侧。
    private func mouseToggleRow(
        labelKey: String,
        hintKey: String,
        isOn: Binding<Bool>
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(isOn: isOn) {
                Text(localization.text(labelKey))
                    .font(.system(size: 13))
            }
            .toggleStyle(.switch)
            .accessibilityHint(localization.text(hintKey))
            .help(localization.text(hintKey))
            Text(localization.text(hintKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func mappingEditorPanel(_ target: ShortcutEditingTarget) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    // 与按键页卡片同一套图标：同一颗键在画布和编辑面板上长得一样。
                    // 图标和按键名先按视觉居中成组：不同 SF Symbol 的字形高度不同，
                    // 直接用基线偏移对齐会让菜单键、上下键看起来忽高忽低。
                    HStack(spacing: 6) {
                        Image(systemName: target.button.systemImage)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(target.button.displayName(using: localization))
                            .font(.system(size: 18, weight: .semibold))
                    }
                    Text(target.trigger.displayName(using: localization))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    Spacer()
                    mappingSaveStatus(button: target.button, trigger: target.trigger)
                    Toggle(isOn: Binding(
                            get: {
                                mappingConfiguration(for: target.button, trigger: target.trigger).action == .disabled
                            },
                            set: { disabled in
                                var value = mappingConfiguration(for: target.button, trigger: target.trigger)
                                value.action = disabled ? .disabled : .escape
                                saveMappingBinding(value,
                                    button: target.button, trigger: target.trigger)
                                shortcutCaptureTarget = nil
                                applicationShortcutCaptureProfileID = nil
                            }
                        )
                    ) {
                        Text(localization.text("button_mapping.action.disable_switch"))
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .toggleStyle(.switch)
                    .controlSize(.large)
                    .tint(.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                }

                VStack(alignment: .leading, spacing: 10) {
                    mouseCursorIndicatorSetting(for: target.button, trigger: target.trigger)
                    mouseClickOnOKSetting(for: target.button, trigger: target.trigger)
                }
                mappingTriggerEditor(target.button, trigger: target.trigger)
            }
        }
    }


    @ViewBuilder
    private func remoteDeviceSelector(vertical: Bool = false) -> some View {
        let visibleProfiles = RemoteDeviceNamePolicy.cardsWithoutRepeatedSerial(
            RemoteDeviceNamePolicy.sortedForCards(
                settings.remoteDeviceProfiles.filter { profile in
                    model.isRemoteConnected(profile.id)
                },
                modelName: remoteModelName,
                systemName: { model.systemDeviceName(for: $0) }
            ),
            selectedProfileID: settings.selectedRemoteProfileID,
            isConnected: { model.isRemoteConnected($0.id) },
            systemName: { model.systemDeviceName(for: $0) }
        )
        if visibleProfiles.isEmpty {
            remoteDeviceEmptyState
        } else if vertical {
            VStack(spacing: 8) {
                ForEach(visibleProfiles) { profile in
                    remoteDeviceCard(profile)
                }
            }
        } else {
            let cards = HStack(spacing: 8) {
                ForEach(visibleProfiles) { profile in
                    remoteDeviceCard(profile)
                        .id(profile.id)
                }
            }
            ViewThatFits(in: .horizontal) {
                cards.fixedSize(horizontal: true, vertical: false)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        cards
                            .padding(.horizontal, 2)
                    }
                    // 多台遥控器同时在线时卡片行可能放不下，必须把当前选中的那张滚进视野。
                    .onAppear { revealSelectedRemoteCard(using: proxy) }
                    .onChange(of: settings.selectedRemoteProfileID) { _ in
                        revealSelectedRemoteCard(using: proxy, animated: true)
                    }
                    .onChange(of: visibleProfiles.map(\.id)) { _ in
                        revealSelectedRemoteCard(using: proxy)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// 把当前选中的遥控器卡片滚进设备选择器的可见范围。
    private func revealSelectedRemoteCard(
        using proxy: ScrollViewProxy,
        animated: Bool = false
    ) {
        guard let selectedProfileID = settings.selectedRemoteProfileID,
              settings.remoteDeviceProfiles.contains(where: { $0.id == selectedProfileID })
        else { return }
        // 首帧的布局还没完成，立刻 scrollTo 会被丢弃；等一次主队列再滚。
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeInOut(duration: 0.18)) {
                    proxy.scrollTo(selectedProfileID, anchor: .center)
                }
            } else {
                proxy.scrollTo(selectedProfileID, anchor: .center)
            }
        }
    }

    /// 按键页的空状态必须和已连接设备卡保持同一宽高。
    ///
    /// 页头 HStack 按最高子视图底边对齐：空状态比设备卡高的话，遥控器连上后它会塌成
    /// 卡片高度，把分隔线和整页内容一起往上顶。因此使用和三行设备卡相同的固定尺寸并靠右排列。
    private var remoteDeviceEmptyState: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "appletvremote.gen4.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text(model.connectionStatusText(using: localization))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
            }

            Spacer(minLength: 0)

            Group {
                if settings.isUsedWithoutRemote {
                    Button("connection.no_remote.add") {
                        restartSetupForNewRemote(source: "buttons_page")
                    }
                } else {
                    Button("connection.action.reconnect") {
                        model.reconnect()
                    }
                }
            }
            .compatibilityButtonStyle(.standard)
            .controlSize(.regular)
            .font(.system(size: 12))
            .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(
            width: SettingsPageBehavior.mappingRemoteCardWidth,
            height: SettingsPageBehavior.mappingRemoteCardHeight,
            alignment: .leading
        )
        .background(
            Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.secondary.opacity(0.18))
        }
    }

    private func remoteDeviceCard(
        _ profile: RemoteDeviceProfile,
        history: Bool = false
    ) -> some View {
        let connected = model.isRemoteConnected(profile.id)
        let status = model.remoteCardStatus(for: profile, history: history)
        let recovering = status == .connecting
        let canRecoverVoice = model.remoteCardCanRecoverAudio(
            for: profile,
            status: status,
            history: history
        )
        let level = connected ? model.batteryLevel(for: profile.id) : nil
        let power = connected ? model.powerState(for: profile.id) : nil
        return RemoteDeviceCard(
            modelName: remoteModelName(profile), systemName: remoteSystemName(profile),
            status: status,
            statusDetail: localization.text("remote.card.detail.\(status.rawValue)"),
            statusDisplayOverride: model.remoteCardStatusDisplayOverride(for: profile.id),
            settlesTransientStatus: !history && !SettingsVisualRenderingPolicy.isScreenshotHarness,
            selected: !history && settings.selectedRemoteProfileID == profile.id,
            batteryLevel: level, powerState: power,
            showsBattery: connected && (level != nil || power == .charging || power == .externalPower),
            voiceRecoveryTitle: canRecoverVoice ? localization.text("remote.card.recover_voice") : nil,
            voiceRecoveryHelp: canRecoverVoice ? localization.text("remote.card.recover_voice.help") : nil,
            connectionTitle: history ? localization.text(recovering ? "connection.history.cancel" : "connection.history.connect") : nil,
            voiceRecoveryDisabled: model.isStreaming
                || model.isRemoteVoiceRecoveryInFlight,
            connectionDisabled: !recovering && !model.canConnectRemoteProfile(profile.id),
            onSelect: {
                model.noteManualRemoteProfileSelection()
                model.selectRemoteProfile(profile.id)
            },
            onRecoverVoice: { model.recoverRemoteVoiceAudio() },
            onConnect: {
                if recovering { model.cancelRemoteConnection(profile.id) }
                else { model.connectRemoteProfile(profile.id) }
            }
        )
    }

    private func remoteModelName(_ profile: RemoteDeviceProfile) -> String {
        localization.text(profile.displayNameFallbackKey)
    }

    private func remoteSystemName(_ profile: RemoteDeviceProfile) -> String {
        model.systemDeviceName(for: profile)
            ?? localization.text("remote.device.system_name_unknown")
    }

    private func mappingTriggerEditor(
        _ button: RemoteButton,
        trigger: ButtonTrigger
    ) -> some View {
        let configured = mappingConfiguration(for: button, trigger: trigger)
        let installedBundleIdentifiers = PresetApplication.installedBundleIdentifiers
        let actions = ButtonAction.pickerActions(
            installedBundleIdentifiers: installedBundleIdentifiers,
            current: configured.action
        ).filter { $0 != .disabled }
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(ButtonActionCategory.allCases.filter(mappingActionFilter.includes)) { category in
                let groupedActions = actions.filter { $0.category == category }
                if !groupedActions.isEmpty {
                    mappingActionGroup(
                        category: category,
                        actions: groupedActions,
                        selectedAction: configured.action,
                        installedBundleIdentifiers: installedBundleIdentifiers,
                        onSelect: { action in
                            applicationShortcutCaptureProfileID = nil
                            guard action != .customShortcut else {
                                // Choosing the action starts recording; an unrecorded shortcut
                                // must never become a saved binding.
                                shortcutCaptureTarget = ShortcutEditingTarget(
                                    button: button,
                                    trigger: trigger
                                )
                                return
                            }
                            setMappingAction(action, for: button, trigger: trigger)
                            if action == .toggleDarkMode {
                                // 用户正在 Mac 前时提前触发「自动化」授权；
                                // 若此前已拒绝/关闭开关，直接打开系统设置并提示恢复。
                                requestAutomationPermission()
                            }
                            if action.isMouseMove {
                                requestMouseHoldGuidanceScroll()
                            }
                            shortcutCaptureTarget = nil
                        }
                    )
                }
                // 独立筛选直接展开编辑区；「全部」只展开当前已配置或正在录入的快捷键。
                if category == .customShortcuts,
                   (mappingActionFilter == .customShortcuts ||
                       configured.action == .customShortcut ||
                       shortcutCaptureTarget == ShortcutEditingTarget(
                           button: button, trigger: trigger)) {
                    inlineShortcutEditor(
                        button: button,
                        trigger: trigger,
                        configured: configured
                    )
                }
            }

            // 鼠标移动的每次距离属于当前绑定，放在动作网格下方就地编辑。
            if configured.action.isMouseMove,
               mappingActionFilter == .all || mappingActionFilter == .mouse {
                MouseMoveDistanceEditor(
                    distance: configured.resolvedMouseMoveDistance,
                    onSave: { distance in
                        var updated = configured
                        updated.mouseMoveDistance = distance
                        saveMappingBinding(updated, button: button, trigger: trigger)
                    }
                )
                if let suggestedHoldMode = mouseHoldGuidanceMode(
                    for: button, trigger: trigger, configured: configured
                ) {
                    MouseHoldGuidance(
                        onSet: {
                            applyMouseHoldGuidance(suggestedHoldMode, for: button)
                        },
                        onKeep: {
                            dismissedMouseHoldGuidance.insert(
                                mouseHoldGuidanceKey(button: button, trigger: trigger)
                            )
                        }
                    )
                    .id("mapping-mouse-hold-guidance")
                }
            }

            // 「目标 APP」属于「打开 App」分类：切到其他胶囊时必须一起隐藏，
            // 不能只凭当前动作是「打开自定义 APP」就常驻在页面上。
            if configured.action == .openCustomApplication,
               mappingActionFilter.includes(.applications) {
                customApplicationTargetPicker(
                    button: button,
                    trigger: trigger,
                    configured: configured
                )
            }

            if trigger == .doubleClick && configured.action != .disabled {
                Text("button_mapping.double_click.effect")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
            } else if trigger == .longPress && configured.action != .disabled {
                Text("button_mapping.long_press.effect")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
            } else if trigger == .singleClick,
                      configured.action == .disabled || configured.action.allowsRepeat {
                Text("button_mapping.single_click.help")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 胶囊筛选行：始终单行，放不下时左右滚动。
    private var mappingActionFilterControl: some View {
        let filters = MappingActionFilter.visibleCases()
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(filters) { filter in
                    mappingFilterButton(filter)
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 1)
        }
        .frame(height: 32)
    }

    private func mappingFilterButton(_ filter: MappingActionFilter) -> some View {
        let isSelected = mappingActionFilter == filter
        return Button {
            guard mappingActionFilter != filter else { return }
            mappingActionFilter = filter
            // 点完胶囊把内容区顶到视口顶部，让下面的分组完整露出来。
            mappingFilterScrollRequest &+= 1
        } label: {
            Text(localization.text(filter.localizationKey))
                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                .lineLimit(1)
                .padding(.horizontal, 11)
                .frame(minHeight: 28)
                .foregroundStyle(
                    isSelected
                        ? Color(nsColor: .alternateSelectedControlTextColor)
                        : Color.secondary
                )
                .background(
                    isSelected ? Color.accentColor : Color.clear,
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .stroke(
                            isSelected ? Color.clear : Color.secondary.opacity(0.22),
                            lineWidth: 1
                        )
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// 鼠标动作默认只执行一次；用户选择后，在同一张卡片里给出按住连续移动的
    /// 可操作提示。只在建议模式无冲突且用户没有选择“保持单次”时显示。
    private func mouseHoldGuidanceMode(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> RemoteButtonHoldMode? {
        guard configured.action.isMouseMove else { return nil }
        guard trigger == .singleClick || trigger == .longPress else { return nil }
        let suggested: RemoteButtonHoldMode = trigger == .longPress ? .repeatLong : .repeatSingle
        guard mappingHoldMode(for: button) != suggested else { return nil }
        guard !dismissedMouseHoldGuidance.contains(
            mouseHoldGuidanceKey(button: button, trigger: trigger)
        ) else { return nil }
        guard mappingHoldSnapshot(for: button).blockers(for: suggested).isEmpty else { return nil }
        return suggested
    }

    private func mouseHoldGuidanceKey(button: RemoteButton, trigger: ButtonTrigger) -> String {
        let device = settings.selectedRemoteProfileID?.uuidString ?? "none"
        return "base:\(device):\(button.rawValue):\(trigger.rawValue)"
    }

    private func applyMouseHoldGuidance(
        _ mode: RemoteButtonHoldMode,
        for button: RemoteButton
    ) {
        _ = setMappingHoldMode(mode, for: button)
        // 即使写入失败也把用户带到按住面板，让冲突原因和可恢复选项可见。
        mappingActionFilter = .hold
        mappingHoldScrollRequest &+= 1
    }

    private func mappingHoldMode(for button: RemoteButton) -> RemoteButtonHoldMode {
        return settings.interactionSettings.mode(for: button) ?? .once
    }

    /// 按住方式的摘要文案。
    private func mappingHoldSummary(for button: RemoteButton) -> String {
        guard let mode = settings.interactionSettings.mode(for: button), mode != .once else {
            return localization.text("button_mapping.hold.entry")
        }
        let trigger: ButtonTrigger = (mode == .repeatLong || mode == .longHold)
            ? .longPress
            : .singleClick
        let prefixKey: String = switch mode {
        case .singleHold: "button_mapping.hold.single_hold.prefix"
        case .longHold: "button_mapping.hold.long_hold.prefix"
        case .repeatLong: "button_mapping.hold.repeat_long.prefix"
        case .repeatSingle, .once: "button_mapping.hold.repeat_prefix"
        }
        return localization.text(prefixKey) +
            mappingHoldActionSummary(for: button, trigger: trigger)
    }

    /// 按住提示里的动作摘要：方向类动作统一用符号，不再随宽度在「方向左 / ←」之间摇摆。
    private func mappingHoldActionSummary(for button: RemoteButton, trigger: ButtonTrigger) -> String {
        holdActionSummary(mappingConfiguration(for: button, trigger: trigger).normalizedForExecution)
    }

    private func holdActionSummary(_ configured: ConfiguredButtonAction) -> String {
        switch configured.action {
        case .arrowUp: return "↑"
        case .arrowDown: return "↓"
        case .arrowLeft: return "←"
        case .arrowRight: return "→"
        default: return actionSummary(configured)
        }
    }

    @discardableResult
    private func setMappingHoldMode(_ mode: RemoteButtonHoldMode, for button: RemoteButton, parentOperationID: String? = nil) -> ButtonMappingWriteRecovery.Outcome {
        guard !mode.isHoldDown || button.allowsKeyHold else { return .failed }
        let device = settings.selectedRemoteProfileID
        mappingHoldSave = .init()
        let operationID = UUID().uuidString
        AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) parent_operation_id=\(parentOperationID ?? "none") scope=base button=\(button.rawValue) trigger=none action=hold mode=\(mode.rawValue) phase=requested result=requested")
        let outcome = ButtonMappingWriteRecovery.perform {
            return settings.writeHoldMode(mode, for: button, profileID: device)
        } reload: {
            settings.reloadBaseHoldModes()
        } matches: {
            return settings.interactionSettings.modes[button.rawValue] == mode.rawValue
        }
        mappingHoldSave.record(outcome, retry: .hold(mode), target: .init(deviceID: device, button: button, trigger: nil))
        mappingHoldSave.holdActions = ButtonTrigger.allCases.map { mappingConfiguration(for: button, trigger: $0) }
        mappingHoldSave.holdMode = mappingHoldMode(for: button)
        AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) scope=base button=\(button.rawValue) action=hold mode=\(mode.rawValue) phase=completed result=\(String(describing: outcome)) reason=\(outcome == .saved ? "storage_confirmed" : outcome == .unknown ? "reload_failed" : "storage_failed")")
        return outcome
    }

    private func clearMappingHoldFeedbackForChangedButton() {
        let button = mappingEditingTarget?.button ?? mappingHoldEditingButton
        if mappingHoldSave.target?.button != button { mappingHoldSave = .init() }
    }

    private func invalidateChangedMappingHoldRetry() {
        guard mappingHoldSave.retry != nil, let target = mappingHoldSave.target else { return }
        guard target.deviceID == settings.selectedRemoteProfileID,
              mappingHoldSave.holdActions == ButtonTrigger.allCases.map({ mappingConfiguration(for: target.button, trigger: $0) }),
              mappingHoldSave.holdMode == mappingHoldMode(for: target.button)
        else { mappingHoldSave = .init(); return }
    }

    /// When a single or long action changes, the hold behavior that used that action must not
    /// survive as an invisible stale setting. Clear the dependent hold even when the new action
    /// would still be technically compatible; an absent hold gets the existing first-edit
    /// default behavior.
    private func reconcileHoldAfterActionChange(
        button: RemoteButton,
        trigger: ButtonTrigger,
        previousAction: ConfiguredButtonAction,
        previousHold: RemoteButtonHoldMode,
        operationID: String
    ) {
        guard trigger == .singleClick || trigger == .longPress else { return }
        guard mappingConfiguration(for: button, trigger: trigger) != previousAction else { return }

        let snapshot = mappingHoldSnapshot(for: button)
        if snapshot.shouldClearHold(afterChanging: trigger, previousHold: previousHold) {
            let outcome = setMappingHoldMode(.once, for: button, parentOperationID: operationID)
            mappingActionSave.holdClearedByActionChange = outcome == .saved
            mappingActionSave.holdClearFailedByActionChange = outcome != .saved
            AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) action=hold_reconcile trigger=\(trigger.rawValue) previous=\(previousHold.rawValue) phase=completed result=\(String(describing: outcome))")
            return
        }

        // No explicit hold was set. Preserve the existing first-edit default behavior, but
        // never resurrect a hold that the user previously cleared.
        if previousHold == .once {
            reconcileMappingHoldMode(afterChanging: button, operationID: operationID)
        }
    }

    private func reconcileMappingHoldMode(afterChanging button: RemoteButton, operationID: String) {
        // A stored "once" is already a choice. Treating it as absent would let the
        // first-edit default resurrect a hold the user cleared.
        let storedMode = settings.interactionSettings.modes[button.rawValue]
            .flatMap(RemoteButtonHoldMode.init(rawValue:))
        let snapshot = mappingHoldSnapshot(for: button)
        // The action just changed. If the saved hold choice can no longer run, drop it back to
        // "unset" so the button always has a truthful state and the user can choose again.
        if let storedMode, !snapshot.blockers(for: storedMode).isEmpty {
            _ = setMappingHoldMode(.once, for: button, parentOperationID: operationID)
            return
        }
        guard let mode = RemoteButtonHoldModeDefault.storedMode(explicit: storedMode, snapshot: snapshot)
        else { return }
        _ = setMappingHoldMode(mode, for: button, parentOperationID: operationID)
    }

    private func mappingHoldSnapshot(for button: RemoteButton) -> RemoteButtonInteractionSnapshot {
        let currentInteractionSettings = settings.buttonInteractionSettings()
        var snapshot = RemoteButtonInteractionSnapshot(settings: currentInteractionSettings,
            mode: mappingHoldMode(for: button),
            single: mappingConfiguration(for: button, trigger: .singleClick),
            double: mappingConfiguration(for: button, trigger: .doubleClick),
            long: mappingConfiguration(for: button, trigger: .longPress))
        snapshot.allowsKeyHold = button.allowsKeyHold
        snapshot.holdableSingle = snapshot.single
        snapshot.holdableLong = snapshot.long
        return snapshot
    }

    private func holdBlockerText(_ blocker: RemoteButtonHoldBlocker) -> String {
        switch blocker {
        case .timingInvalid:
            return localization.text("button_mapping.hold.blocker.timing_invalid")
        case .buttonNotHoldable:
            return localization.text("button_mapping.hold_button_unavailable")
        case .actionUnset:
            return localization.text("button_mapping.hold.blocker.action_unset")
        case let .actionNotRepeatable(configured):
            return String(
                format: localization.text("button_mapping.hold.blocker.action_not_repeatable"),
                actionSummary(configured)
            )
        case let .actionNotHoldable(configured):
            return String(
                format: localization.text("button_mapping.hold.blocker.action_not_holdable"),
                actionSummary(configured)
            )
        case let .longPressConfigured(configured):
            return String(
                format: localization.text("button_mapping.hold.blocker.long_configured"),
                actionSummary(configured)
            )
        }
    }

    private func mappingHoldEditorPanel(_ button: RemoteButton) -> some View {
        let snapshot = mappingHoldSnapshot(for: button)
        return GlassPanel {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: button.systemImage)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(button.displayName(using: localization))
                            .font(.system(size: 18, weight: .semibold))
                    }
                    Text("button_mapping.hold.entry")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    Spacer()
                    mappingSaveStatus(button: button, trigger: nil, holdOnly: true)
                    Button("button_mapping.hold.clear") {
                        setMappingHoldMode(.once, for: button)
                    }
                    .compatibilityButtonStyle(.standard)
                    .disabled(snapshot.mode == .once)
                    .help(localization.text("button_mapping.hold.clear.help"))
                }

                Text("button_mapping.hold.target")
                    .font(.system(size: 13, weight: .semibold))

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(availableHoldModes(snapshot: snapshot)) { mode in
                        mappingHoldOptionColumn(mode, button: button, snapshot: snapshot)
                    }
                }

                if let mode = snapshot.mode {
                    let blockers = snapshot.blockers(for: mode)
                    if !blockers.isEmpty {
                        Text(blockers.map(holdBlockerText).joined(separator: " "))
                            .foregroundStyle(Color.accentColor)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let reason = snapshot.unavailableReason {
                        Text(localization.text(reason))
                            .foregroundStyle(Color.accentColor)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if snapshot.single.action != .disabled, !snapshot.single.action.allowsRepeat {
                    Divider().padding(.top, 2)
                    mappingRapidPressControl(button: button)
                } else if snapshot.single.action != .disabled {
                    Divider().padding(.top, 2)
                    Text("button_mapping.single_click.help")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// 左右物理键显示四项；动作不可用时由卡片说明原因并禁用。
    private func availableHoldModes(
        snapshot: RemoteButtonInteractionSnapshot
    ) -> [RemoteButtonHoldMode] {
        let modes = RemoteButtonHoldMode.selectableCases
        return modes.filter { $0 != .once && (!$0.isHoldDown || snapshot.allowsKeyHold) }
    }

    private func mappingHoldOptionTitle(_ mode: RemoteButtonHoldMode, button: RemoteButton) -> String {
        let trigger: ButtonTrigger = mode == .repeatLong || mode == .longHold ? .longPress : .singleClick
        return localization.text(mode.localizationKey) + " " +
            mappingHoldActionSummary(for: button, trigger: trigger)
    }

    private func mappingHoldOptionDescription(_ mode: RemoteButtonHoldMode, button: RemoteButton) -> String {
        switch mode {
        case .repeatSingle:
            if mappingConfiguration(for: button, trigger: .singleClick).isMouseMove {
                return localization.text("button_mapping.hold.repeat_single.mouse_move_description")
            }
            return localization.text("button_mapping.hold.repeat_single.description")
        case .repeatLong:
            if mappingConfiguration(for: button, trigger: .longPress).isMouseMove {
                return localization.text("button_mapping.hold.repeat_long.mouse_move_description")
            }
            return localization.text("button_mapping.hold.repeat_long.description")
        case .singleHold:
            return String(
                format: localization.text("button_mapping.hold.single_hold.description"),
                mappingHoldActionSummary(for: button, trigger: .singleClick)
            )
        case .longHold:
            let action = mappingHoldActionSummary(for: button, trigger: .longPress)
            return String(
                format: localization.text("button_mapping.hold.long_hold.description"),
                action, action
            )
        case .once:
            return ""
        }
    }

    private func mappingHoldOptionColumn(
        _ mode: RemoteButtonHoldMode,
        button: RemoteButton,
        snapshot: RemoteButtonInteractionSnapshot
    ) -> some View {
        let blockers = snapshot.blockers(for: mode)
        let selected = snapshot.mode == mode
        let canClearLongAction = mode == .repeatSingle && blockers == [.longPressConfigured(snapshot.long)]
        return ZStack(alignment: .bottomLeading) {
            Button {
                setMappingHoldMode(mode, for: button)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        Text(mappingHoldOptionTitle(mode, button: button))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 13))
                    Text(mappingHoldOptionDescription(mode, button: button))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if mode.isHoldDown {
                        Text(localization.text(mode == .singleHold
                             ? "button_mapping.hold.single_action"
                             : "button_mapping.hold.long_action"))
                            .foregroundStyle(.secondary)
                    }
                    if mode == .repeatLong || mode == .longHold {
                        Text("button_mapping.hold.timing_help")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if mode == .singleHold, snapshot.recognizesDouble {
                        Text("button_mapping.hold.wait_double")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(blockers.enumerated()), id: \.offset) { _, blocker in
                        Text(holdBlockerText(blocker))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.system(size: 12))
                .padding(10)
                .padding(.bottom, canClearLongAction ? 22 : 0)
                .frame(maxWidth: .infinity, minHeight: 108, maxHeight: .infinity, alignment: .topLeading)
                .background(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(selected ? Color.accentColor.opacity(0.55) : Color.clear)
                }
            }
            .buttonStyle(.plain)
            .disabled(!blockers.isEmpty)
            .accessibilityAddTraits(selected ? .isSelected : [])

            if canClearLongAction {
                Button("button_mapping.hold.clear_long_to_enable") {
                    setMappingAction(.disabled, for: button, trigger: .longPress)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var mappingGestureTimingSection: some View {
        let selectedModel = settings.selectedRemoteProfile?.model
        let selectedProfileID = settings.selectedRemoteProfileID
        let learningStatus = model.buttonGestureLearningStatus
        let learningMatchesModel = learningStatus.model == selectedModel
        let availability = RemoteButtonGestureLearningAvailability(
            model: selectedModel,
            isConnected: selectedProfileID.map(model.isRemoteConnected) ?? false
        )
        let persistedTiming = selectedModel.map { settings.buttonGestureTiming(for: $0) }
            ?? RemoteButtonGestureTiming()
        return GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("button_mapping.gesture.title")
                        .font(.system(size: 20, weight: .bold))
                    Text("button_mapping.gesture.subtitle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("button_mapping.timing_title")
                        .font(.system(size: 16, weight: .semibold))
                    HStack(alignment: .top, spacing: 18) {
                        gestureTimingSlider(
                            titleKey: "button_mapping.timing_double",
                            value: Binding(
                                get: { gestureTimingDraft.doubleClickMilliseconds },
                                set: {
                                    gestureTimingDraft.doubleClickMilliseconds = $0
                                    gestureTimingSaveConfirmed = false
                                }
                            ),
                            range: 50...500
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        gestureTimingSlider(
                            titleKey: "button_mapping.timing_long",
                            value: Binding(
                                get: { gestureTimingDraft.longPressMilliseconds },
                                set: {
                                    gestureTimingDraft.longPressMilliseconds = $0
                                    gestureTimingSaveConfirmed = false
                                }
                            ),
                            range: 300...1000
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 12) {
                        Text(gestureTimingSaveConfirmed
                            ? localization.text("button_mapping.timing_saved")
                            : localization.text("button_mapping.timing_save_hint"))
                            .font(.system(size: 12))
                            .foregroundStyle(gestureTimingSaveConfirmed ? Color.green : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("common.action.save") {
                            guard let selectedModel, selectedModel != .unknown else { return }
                            settings.setButtonGestureTiming(gestureTimingDraft, for: selectedModel)
                            gestureTimingSaveConfirmed = true
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!availability.canSaveTiming || !gestureTimingDraft.isValid ||
                            (gestureTimingDraft == persistedTiming &&
                                (model.buttonGestureLearningResult == nil || gestureTimingSaveConfirmed)))
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                }

                // 不用 Divider 分隔：下面那块自带描边和底色的卡片已经说明了边界，
                // 中间再横一条线就是「灰条 / 线 / 灰卡片」三道边挤在 12pt 里。
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("button_mapping.learning.title")
                            .font(.system(size: 16, weight: .semibold))
                        Spacer()
                        Text(learningStatusText(
                            status: learningStatus,
                            matchesModel: learningMatchesModel
                        ))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    }
                    Text("button_mapping.learning.subtitle")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(alignment: .top, spacing: 8) {
                        learningMeasurementCard(
                            number: 1,
                            total: 3,
                            titleKey: "button_mapping.learning.single",
                            detailKey: "button_mapping.learning.single_hint",
                            value: learningMatchesModel ? learningStatus.singleClickMilliseconds : nil,
                            isCurrent: learningMatchesModel && learningStatus.step == .singleClick
                        )
                        learningMeasurementCard(
                            number: 2,
                            total: 3,
                            titleKey: "button_mapping.learning.double",
                            detailKey: "button_mapping.learning.double_hint",
                            value: learningMatchesModel ? learningStatus.doubleClickMilliseconds : nil,
                            isCurrent: learningMatchesModel && learningStatus.step == .doubleClick
                        )
                        learningMeasurementCard(
                            number: 3,
                            total: 3,
                            titleKey: "button_mapping.learning.long",
                            detailKey: "button_mapping.learning.long_hint",
                            value: learningMatchesModel ? learningStatus.longPressMilliseconds : nil,
                            isCurrent: learningMatchesModel && learningStatus.step == .longPress
                        )
                    }

                    if !availability.canLearn {
                        Text(localization.text(availability.canSaveTiming
                            ? "button_mapping.learning.disconnected"
                            : "button_mapping.learning.unavailable"))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.accentColor)
                    }

                    HStack(spacing: 8) {
                        Spacer()
                        Button("button_mapping.learning.restart") {
                            gestureTimingSaveConfirmed = false
                            _ = model.startButtonGestureLearning()
                        }
                        .buttonStyle(.bordered)
                        .disabled(!availability.canLearn ||
                            (!learningMatchesModel || learningStatus.step == .idle))
                        Button("button_mapping.learning.start") {
                            gestureTimingSaveConfirmed = false
                            _ = model.startButtonGestureLearning()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!availability.canLearn ||
                            (learningMatchesModel && learningStatus.isActive))
                    }
                }
                .padding(12)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
                }
            }
        }
        .id("mapping-gesture-timing")
    }

    private func gestureTimingSlider(
        titleKey: String,
        value: Binding<Int>,
        range: ClosedRange<Int>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(localization.text(titleKey))
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("\(value.wrappedValue) ms")
                    .font(.system(size: 14, design: .monospaced))
            }
            HStack(spacing: 10) {
                Text("\(range.lowerBound)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { Double(value.wrappedValue) },
                        set: { value.wrappedValue = Int($0.rounded()) }
                    ),
                    in: Double(range.lowerBound)...Double(range.upperBound),
                    step: 50
                )
                Text("\(range.upperBound)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func learningMeasurementCard(
        number: Int,
        total: Int,
        titleKey: String,
        detailKey: String,
        value: Int?,
        isCurrent: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: String(
                format: localization.text("button_mapping.learning.step_of"),
                number,
                total
            ) + " · " + localization.text(titleKey))
                .font(.system(size: 13, weight: .semibold))
            Text(localization.text(detailKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 2)
            Text(value.map { "\($0) ms" } ?? localization.text("button_mapping.learning.waiting"))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(value == nil ? Color.secondary : Color.primary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(isCurrent ? Color.accentColor : Color.secondary.opacity(0.18), lineWidth: isCurrent ? 2 : 1)
        }
    }

    private func learningStatusText(
        status: RemoteButtonGestureLearningStatus,
        matchesModel: Bool
    ) -> String {
        guard matchesModel else { return localization.text("button_mapping.learning.not_started") }
        switch status.step {
        case .idle: return localization.text("button_mapping.learning.not_started")
        case .complete: return localization.text("button_mapping.learning.complete")
        case .singleClick, .doubleClick, .longPress:
            let step: Int = switch status.step {
            case .doubleClick: 2
            case .longPress: 3
            default: 1
            }
            return String(
                format: localization.text("button_mapping.learning.progress"),
                step,
                3
            )
        }
    }

    private func loadGestureTimingDraft() {
        guard let selectedModel = settings.selectedRemoteProfile?.model else {
            gestureTimingDraftModel = nil
            gestureTimingDraft = RemoteButtonGestureTiming()
            gestureTimingSaveConfirmed = false
            return
        }
        gestureTimingDraftModel = selectedModel
        gestureTimingDraft = settings.buttonGestureTiming(for: selectedModel)
        gestureTimingSaveConfirmed = false
        // 重开 App 或换机型回到这里时，用上次学习结果把「学习完成」补回来。
        if let stored = settings.buttonGestureLearning(for: selectedModel) {
            model.restoreButtonGestureLearning(stored, model: selectedModel)
        }
    }

    private func mappingRapidPressControl(button: RemoteButton) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Text("button_mapping.rapid_press")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { settings.allowsRapidPress(for: button) },
                    set: { settings.setAllowsRapidPress($0, for: button) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
            Text("button_mapping.hold.rapid_press_description")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .help(localization.text("button_mapping.rapid_press_help"))
    }

    @ViewBuilder
    private func mappingActionGroup(
        category: ButtonActionCategory,
        actions: [ButtonAction],
        selectedAction: ButtonAction,
        installedBundleIdentifiers: Set<String>,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(localization.text(category.localizationKey))
                    .font(.system(size: 14, weight: .semibold))
                if category == .basicKeys {
                    Spacer(minLength: 8)
                    Button("button_mapping.action_filter.custom_shortcuts") {
                        applicationShortcutCaptureProfileID = nil
                        shortcutCaptureTarget = nil
                        shortcutEditorNavigationID = UUID()
                        mappingActionFilter = .customShortcuts
                        mappingFilterScrollRequest &+= 1
                        AppLogger.shared.write(
                            "BUTTON MAPPING operation_id=\(shortcutEditorNavigationID.uuidString) " +
                                "phase=requested action=open_custom_shortcuts source=basic_keys_header"
                        )
                    }
                    .compatibilityButtonStyle(.standard)
                    .font(.system(size: 12))
                }
            }

            mappingActionGrid(
                actions: actions,
                selectedAction: selectedAction,
                installedBundleIdentifiers: installedBundleIdentifiers,
                onSelect: onSelect
            )
        }
    }

    /// 动作选项：标题用语义名（切换 App），悬停补完整按键文字（切换 App · Command + Tab）。
    /// 语义动作没有固定按键时，悬停只给名称，避免出现「增大音量 · 增大音量」。
    private func actionChoiceHelp(_ action: ButtonAction) -> String {
        let name = action.displayName(using: localization)
        switch action {
        case .escape:
            // Esc 的详细名是「Escape（退出）」，和名字重复，只保留名称。
            return name
        case .arrowUp:
            return name + " · " + localization.text("action.arrow_up_detail")
        case .arrowDown:
            return name + " · " + localization.text("action.arrow_down_detail")
        case .arrowLeft:
            return name + " · " + localization.text("action.arrow_left_detail")
        case .arrowRight:
            return name + " · " + localization.text("action.arrow_right_detail")
        default:
            break
        }
        let keys = action.detailedDisplayName(using: localization)
        return keys == name ? name : name + " · " + keys
    }

    private func mappingActionGrid(
        actions: [ButtonAction],
        selectedAction: ButtonAction,
        installedBundleIdentifiers: Set<String>,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        let gridActions = actions.filter { $0 != .focusInput }
        return VStack(alignment: .leading, spacing: 8) {
            if !gridActions.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 148), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(gridActions) { action in
                        let unavailableApplication = action.presetApplication.map {
                            !installedBundleIdentifiers.contains($0.bundleIdentifier)
                        } ?? false
                        Button {
                            onSelect(action)
                        } label: {
                            mappingActionLabel(
                                title: action.displayName(using: localization) +
                                    (unavailableApplication
                                        ? localization.text("common.suffix.not_installed")
                                        : ""),
                                isSelected: selectedAction == action,
                                systemImage: selectedAction == action ? "checkmark.circle.fill" : "circle",
                                shortcutHint: action.mappingShortcutHint(using: localization)
                            )
                        }
                        .buttonStyle(.plain)
                        .help(actionChoiceHelp(action))
                        .accessibilityLabel(Text(actionChoiceHelp(action)))
                        .disabled(unavailableApplication)
                    }
                }
            }
            if actions.contains(.focusInput) {
                inputFocusActionControls(
                    selectedAction: selectedAction,
                    onSelect: onSelect
                )
            }
        }
    }

    /// 「输入框」分类只有一个动作：提示语放在它右侧，指向真正配置学习入口的「聚焦与翻页」页面。
    private func inputFocusActionControls(
        selectedAction: ButtonAction,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                onSelect(.focusInput)
            } label: {
                mappingActionLabel(
                    title: localization.text("action.focus_input"),
                    isSelected: selectedAction == .focusInput,
                    systemImage: selectedAction == .focusInput
                        ? "checkmark.circle.fill"
                        : "circle"
                )
            }
            .buttonStyle(.plain)
            .frame(width: 148)
            .accessibilityIdentifier("focus-input-action")

            HStack(spacing: 4) {
                Text(localization.text("button_mapping.focus_input.app_adaptation_hint.prefix"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button(localization.text("button_mapping.focus_input.app_adaptation_hint.action")) {
                    selectedSection = .applications
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityIdentifier("focus-input-app-adaptation-link")
            }
        }
    }

    private func mappingActionLabel(
        title: String,
        isSelected: Bool,
        systemImage: String,
        shortcutHint: String? = nil
    ) -> some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            Text(title).lineLimit(1).truncationMode(.tail)
            if let shortcutHint {
                Spacer(minLength: 6)
                Text(shortcutHint)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityHidden(true)
            } else {
                Spacer(minLength: 0)
            }
        }
        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .background(
            isSelected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.16))
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private func inlineShortcutEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        let target = ShortcutEditingTarget(button: button, trigger: trigger)
        let contextID = target.id
        VStack(alignment: .leading, spacing: 10) {
            Text("shortcut.editor.click_first_help")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            if shortcutCaptureTarget == target {
                HStack(spacing: 10) {
                    Label("shortcut.editor.recording_prompt", systemImage: "keyboard.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 10)

                    Button("common.action.cancel") {
                        shortcutCaptureTarget = nil
                    }
                    .compatibilityButtonStyle(.standard)
                }
                .padding(12)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))

                ShortcutCaptureView(
                    onCapture: { shortcut in
                        setMappingShortcut(shortcut, for: button, trigger: trigger)
                        AppLogger.shared.write("SHORTCUT CAPTURE completed target=button")
                        shortcutCaptureFeedback = ShortcutCaptureFeedback(
                            contextID: contextID,
                            result: .succeeded
                        )
                        shortcutCaptureTarget = nil
                    },
                    onFailure: { failure in
                        AppLogger.shared.write("SHORTCUT CAPTURE failed reason=\(failure)")
                        shortcutCaptureFeedback = ShortcutCaptureFeedback(
                            contextID: contextID,
                            result: .failed(failure)
                        )
                        shortcutCaptureTarget = nil
                        if failure == .accessibilityPermissionRequired {
                            _ = KeyboardInjector.requestAccessibilityAccess()
                        }
                    }
                )
                .frame(height: 1)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Label {
                                Text(
                                configured.shortcut?.visualDisplayName(using: localization) ??
                                    localization.text("shortcut.editor.not_recorded")
                                )
                        } icon: {
                            Image(systemName: configured.shortcut == nil ? "keyboard" : "keyboard.badge.checkmark")
                                .foregroundStyle(configured.shortcut == nil ? Color.secondary : Color.green)
                        }
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(configured.shortcut == nil ? Color.secondary : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                        .padding(.horizontal, 12)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                        .help(configured.shortcut?.detailedDisplayName(using: localization) ?? "")

                        Button(configured.shortcut == nil ? "shortcut.action.record" : "shortcut.action.record_again") {
                            applicationShortcutCaptureProfileID = nil
                            shortcutCaptureFeedback = nil
                            shortcutCaptureTarget = target
                        }
                        .compatibilityButtonStyle(.standard)

                        Button("common.action.clear") {
                            setMappingShortcut(nil, for: button, trigger: trigger)
                            shortcutCaptureFeedback = nil
                        }
                        .compatibilityButtonStyle(.standard)
                        .disabled(configured.shortcut == nil)
                    }

                    shortcutCaptureFeedbackView(contextID: contextID)

                    KeyboardShortcutPicker(
                        shortcut: configured.shortcut,
                        showsStandardKeyboardInitially: initialShortcutPickerShowsKeyboard,
                        onSelect: { shortcut in
                            setMappingShortcut(shortcut, for: button, trigger: trigger)
                            shortcutCaptureFeedback = nil
                        }
                    )
                    .id("mapping-shortcut-editor-\(contextID)")
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .task(id: shortcutEditorNavigationID) {
            AppLogger.shared.write(
                "BUTTON MAPPING operation_id=\(shortcutEditorNavigationID.uuidString) " +
                    "phase=completed action=open_custom_shortcuts result=editor_presented"
            )
        }
    }

    /// 「打开 App」动作组里只负责挑目标 App；输入框聚焦与滚动区域不是打开 App 的一部分，
    /// 它们按 App 生效、App 在前台就能用，统一放在平级的「聚焦与翻页」里配置。
    @ViewBuilder
    private func customApplicationTargetPicker(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("custom_application.target")
                .font(.system(size: 14, weight: .semibold))

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), spacing: 8)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(settings.customApplicationProfiles) { profile in
                    profileSelectionButton(
                        profile,
                        selected: configured.applicationProfileID == profile.id
                    ) {
                        setMappingApplicationProfileID(profile.id, for: button, trigger: trigger)
                    }
                }

                Button {
                    guard let id = pickCustomApplicationProfile() else { return }
                    setMappingApplicationProfileID(id, for: button, trigger: trigger)
                } label: {
                    Label("custom_application.add", systemImage: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .compatibilityButtonStyle(.standard)
            }

            if let profile = settings.customApplicationProfile(id: configured.applicationProfileID) {
                // 聚焦与翻页属于 APP 档案，这里只报状态并给出跳转，不复制可写控件。
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(applicationStatusSummary(profile))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("custom_application.go_configure") {
                        applicationDetailProfileID = profile.id
                        selectedSection = .applications
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                }
            } else {
                Text("custom_application.not_configured")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private var applicationsPage: some View {
        settingsPage {
            VStack(alignment: .leading, spacing: 6) {
                PageHeader(title: localization.text("settings.section.applications"))
                Text("custom_application.page.subtitle")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } content: {
            if settings.customApplicationProfiles.isEmpty {
                applicationEmptyPanel
            } else {
                HStack(alignment: .top, spacing: 14) {
                    applicationListPanel
                        .frame(width: 246)
                    applicationDetailPanel
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    private var resolvedApplicationProfileID: UUID? {
        applicationDetailProfileID ?? settings.customApplicationProfiles.first?.id
    }

    private var applicationListPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                Text("custom_application.list.title")
                    .font(.system(size: 20, weight: .bold))

                VStack(spacing: 6) {
                    ForEach(settings.customApplicationProfiles) { profile in
                        applicationListRow(profile)
                    }
                }

                Button {
                    guard let id = pickCustomApplicationProfile() else { return }
                    applicationDetailProfileID = id
                    applicationShortcutCaptureProfileID = nil
                } label: {
                    Label("custom_application.add", systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                }
                .compatibilityButtonStyle(.standard)
            }
        }
    }

    /// 左侧列表的一行：图标、名称、聚焦与翻页状态，选中项用强调底色。
    private func applicationListRow(_ profile: CustomApplicationProfile) -> some View {
        let isSelected = resolvedApplicationProfileID == profile.id
        return Button {
            applicationDetailProfileID = profile.id
            applicationShortcutCaptureProfileID = nil
        } label: {
            HStack(spacing: 9) {
                Image(nsImage: applicationIcon(for: profile))
                    .resizable()
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(applicationCompactStatus(profile))
                        .font(.system(size: 10))
                        .foregroundStyle(isSelected ? Color.accentColor.opacity(0.75) : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Color.accentColor.opacity(0.5) : Color.clear)
            }
        }
        .buttonStyle(.plain)
    }

    /// 导入的档案可能没有 applicationPath，旧路径也可能在当前 Mac 上不存在。
    /// 此时按 bundle identifier 找本机安装的 App，再取它的图标。
    private func applicationIcon(for profile: CustomApplicationProfile) -> NSImage {
        let path = ApplicationIconResolver.iconPath(
            for: profile,
            fileExists: { FileManager.default.fileExists(atPath: $0) },
            resolveBundle: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        )
        return NSWorkspace.shared.icon(forFile: path)
    }

    private var applicationEmptyPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                Text("custom_application.empty_title")
                    .font(.system(size: 20, weight: .bold))
                Text("custom_application.empty_hint")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    guard let id = pickCustomApplicationProfile() else { return }
                    applicationDetailProfileID = id
                    applicationShortcutCaptureProfileID = nil
                } label: {
                    Label("custom_application.add", systemImage: "plus")
                        .font(.system(size: 13, weight: .semibold))
                }
                .compatibilityButtonStyle(.prominent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var applicationDetailPanel: some View {
        if let profile = settings.customApplicationProfile(id: resolvedApplicationProfileID) {
            GlassPanel {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(profile.displayName)
                            .font(.system(size: 18, weight: .semibold))
                        Text(profile.applicationPath)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }

                    Text("custom_application.focus.scope_note")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    applicationSectionCard {
                        Text("custom_application.focus_strategy")
                            .font(.system(size: 14, weight: .semibold))

                        // 顺序固定：① 只打开 APP ② 打开后自动聚焦；快捷键是兜底，不再并列。
                        HStack(spacing: 8) {
                            applicationFocusOption(profile, .none, key: "custom_application.focus.none")
                            applicationFocusOption(
                                profile,
                                .recordedAccessibility,
                                key: "custom_application.focus.recorded"
                            )
                        }

                        if profile.focusStrategy == .recordedAccessibility {
                            accessibilityLearningEditor(profile)
                            if profile.accessibilityTarget == nil {
                                Text("custom_application.focus.learn_hint")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        if profile.focusStrategy == .keyboardShortcut {
                            inlineApplicationShortcutEditor(profile)
                            HStack(spacing: 8) {
                                Spacer()
                                Button("custom_application.focus.shortcut_back") {
                                    var updated = profile
                                    updated.focusStrategy = .recordedAccessibility
                                    settings.updateCustomApplicationProfile(updated)
                                    applicationShortcutCaptureProfileID = nil
                                }
                                .compatibilityButtonStyle(.standard)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("custom_application.focus.shortcut_hint")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button("custom_application.focus.shortcut_use") {
                                    var updated = profile
                                    updated.focusStrategy = .keyboardShortcut
                                    settings.updateCustomApplicationProfile(updated)
                                }
                                .compatibilityButtonStyle(.standard)
                            }
                            .padding(.top, 2)
                        }

                        HStack {
                            Spacer()
                            Button("custom_application.test") {
                                _ = KeyboardInjector.send(
                                    .openCustomApplication,
                                    applicationProfile: profile
                                )
                            }
                            .compatibilityButtonStyle(.prominent)
                        }
                    }

                    applicationSectionCard { scrollRegionEditor(profile) }

                    applicationSectionCard { applicationBindingSection(profile) }
                }
            }
        } else {
            GlassPanel {
                Text("custom_application.not_configured")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
            }
        }
    }

    /// 详情里的三个分区用同一张内嵌卡片，避免只有一条细分隔线导致下面被发现不了。
    private func applicationSectionCard<Content: View>(
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        // 必须先收进一个 VStack：直接把修饰符挂在多子视图的 @ViewBuilder 上会被摊到每个子视图，
        // 结果是每个控件各自一张卡片，而不是整块一张。
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.secondary.opacity(0.14))
        }
    }

    private func applicationFocusOption(
        _ profile: CustomApplicationProfile,
        _ strategy: CustomApplicationFocusStrategy,
        key: String
    ) -> some View {
        let isSelected = profile.focusStrategy == strategy
        return Button {
            var updated = profile
            updated.focusStrategy = strategy
            settings.updateCustomApplicationProfile(updated)
            applicationShortcutCaptureProfileID = nil
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                Text(LocalizedStringKey(key))
                    .lineLimit(1)
            }
            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
            .frame(maxWidth: .infinity, minHeight: 36)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
        .background(
            isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.16))
        }
    }

    private func applicationStatusSummary(_ profile: CustomApplicationProfile) -> String {
        String(
            format: localization.text("custom_application.status.line"),
            profile.focusStrategy.displayName(using: localization),
            applicationScrollStatusText(profile)
        )
    }

    /// 列表一行的状态很短，用短标签；详情与按键页仍用全名。
    private func applicationCompactStatus(_ profile: CustomApplicationProfile) -> String {
        let focusKey: String
        switch profile.focusStrategy {
        case .none: focusKey = "custom_application.focus.short.none"
        case .keyboardShortcut: focusKey = "custom_application.focus.short.shortcut"
        case .recordedAccessibility: focusKey = "custom_application.focus.short.recorded"
        }
        return String(
            format: localization.text("custom_application.status.compact"),
            localization.text(focusKey),
            applicationScrollStatusText(profile)
        )
    }

    private func applicationScrollStatusText(_ profile: CustomApplicationProfile) -> String {
        if profile.scrollRegionTarget != nil {
            return localization.text("scroll_region.status_learned")
        }
        if ScrollRegionPreset.rule(for: profile.bundleIdentifier) != nil {
            return localization.text("scroll_region.status_preset")
        }
        return localization.text("scroll_region.status_needs_calibration")
    }

    private struct ApplicationBindingRef: Identifiable {
        let button: RemoteButton
        let trigger: ButtonTrigger
        var id: String {
            "\(button.rawValue)-\(trigger.rawValue)"
        }
    }

    /// 反查范围限定当前遥控器的绑定，不混入其它遥控器。
    private func applicationBindings(for profile: CustomApplicationProfile) -> [ApplicationBindingRef] {
        var result: [ApplicationBindingRef] = []
        for button in RemoteButton.allCases {
            for trigger in ButtonTrigger.allCases {
                let configured = mappingConfiguration(for: button, trigger: trigger)
                guard configured.action == .openCustomApplication,
                      configured.applicationProfileID == profile.id
                else { continue }
                result.append(ApplicationBindingRef(button: button, trigger: trigger))
            }
        }
        return result
    }

    @ViewBuilder
    private func applicationBindingSection(_ profile: CustomApplicationProfile) -> some View {
        let bindings = applicationBindings(for: profile)
        VStack(alignment: .leading, spacing: 8) {
            Text("custom_application.bindings.title")
                .font(.system(size: 14, weight: .semibold))

            if bindings.isEmpty {
                Text("custom_application.bindings.empty")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(bindings) { binding in
                    Button {
                        preservesMappingContextOnNavigation = true
                        mappingHoldEditingButton = nil
                        mappingActionFilter = .all
                        mappingEditingTarget = ShortcutEditingTarget(
                            button: binding.button,
                            trigger: binding.trigger
                        )
                        selectedSection = .mapping
                    } label: {
                        HStack(spacing: 8) {
                            Text("\(binding.button.displayName(using: localization)) · " +
                                 binding.trigger.displayName(using: localization))
                                .font(.system(size: 12, weight: .semibold))
                            Text("action.open_custom_application")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Text("custom_application.bindings.go_mapping")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                        .padding(.horizontal, 10)
                        .background(
                            Color.primary.opacity(0.045),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()
                .padding(.top, 2)

            if bindings.isEmpty {
                Button(role: .destructive) {
                    applicationPendingRemoval = profile
                } label: {
                    Text("custom_application.remove")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.red)
            } else {
                Text(String(
                    format: localization.text("custom_application.remove_blocked"),
                    bindings.count
                ))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .confirmationDialog(
            String(
                format: localization.text("custom_application.remove_confirm_title"),
                profile.displayName
            ),
            isPresented: Binding(
                get: { applicationPendingRemoval?.id == profile.id },
                set: { if !$0 { applicationPendingRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(localization.text("custom_application.remove_confirm_action"), role: .destructive) {
                removeApplicationProfile(profile)
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {
                applicationPendingRemoval = nil
            }
        } message: {
            Text("custom_application.remove_confirm_message")
        }
    }

    private func removeApplicationProfile(_ profile: CustomApplicationProfile) {
        settings.removeCustomApplicationProfile(id: profile.id)
        if applicationDetailProfileID == profile.id {
            applicationDetailProfileID = nil
        }
        applicationPendingRemoval = nil
        applicationShortcutCaptureProfileID = nil
    }

    private func profileSelectionButton(
        _ profile: CustomApplicationProfile,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: selected ? "checkmark.circle.fill" : "app")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(profile.displayName)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .background(
                selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.16))
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func inlineApplicationShortcutEditor(_ profile: CustomApplicationProfile) -> some View {
        let contextID = "application-\(profile.id.uuidString)"
        VStack(alignment: .leading, spacing: 10) {
            Text("custom_application.shortcut.editor_instructions")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            if applicationShortcutCaptureProfileID == profile.id {
                HStack(spacing: 10) {
                    Label("shortcut.editor.recording_prompt", systemImage: "keyboard.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 10)

                    Button("common.action.cancel") {
                        applicationShortcutCaptureProfileID = nil
                    }
                    .compatibilityButtonStyle(.standard)
                }
                .padding(12)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))

                ShortcutCaptureView(
                    onCapture: { shortcut in
                        guard var updated = settings.customApplicationProfile(id: profile.id) else { return }
                        updated.focusShortcut = shortcut
                        settings.updateCustomApplicationProfile(updated)
                        AppLogger.shared.write("SHORTCUT CAPTURE completed target=application_focus")
                        shortcutCaptureFeedback = ShortcutCaptureFeedback(
                            contextID: contextID,
                            result: .succeeded
                        )
                        applicationShortcutCaptureProfileID = nil
                    },
                    onFailure: { failure in
                        AppLogger.shared.write("SHORTCUT CAPTURE failed reason=\(failure)")
                        shortcutCaptureFeedback = ShortcutCaptureFeedback(
                            contextID: contextID,
                            result: .failed(failure)
                        )
                        applicationShortcutCaptureProfileID = nil
                        if failure == .accessibilityPermissionRequired {
                            _ = KeyboardInjector.requestAccessibilityAccess()
                        }
                    }
                )
                .frame(height: 1)
            } else {
                HStack(spacing: 10) {
                    Label {
                        Text(
                            profile.focusShortcut?.displayName(using: localization) ??
                                localization.text("shortcut.editor.not_recorded")
                        )
                    } icon: {
                        Image(systemName: profile.focusShortcut == nil ? "keyboard" : "keyboard.badge.checkmark")
                            .foregroundStyle(profile.focusShortcut == nil ? Color.secondary : Color.green)
                    }
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(profile.focusShortcut == nil ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                    .padding(.horizontal, 12)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))

                    Button(profile.focusShortcut == nil ? "shortcut.action.record" : "shortcut.action.record_again") {
                        shortcutCaptureTarget = nil
                        shortcutCaptureFeedback = nil
                        applicationShortcutCaptureProfileID = profile.id
                    }
                    .compatibilityButtonStyle(.prominent)

                    Button("common.action.clear") {
                        var updated = profile
                        updated.focusShortcut = nil
                        settings.updateCustomApplicationProfile(updated)
                        shortcutCaptureFeedback = nil
                    }
                    .compatibilityButtonStyle(.standard)
                    .disabled(profile.focusShortcut == nil)
                }

                shortcutCaptureFeedbackView(contextID: contextID)
            }
        }
    }

    @ViewBuilder
    private func shortcutCaptureFeedbackView(contextID: String) -> some View {
        if shortcutCaptureFeedback?.contextID == contextID,
           let result = shortcutCaptureFeedback?.result {
            switch result {
            case .succeeded:
                Label("shortcut.editor.success", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.green)
            case .failed(.accessibilityPermissionRequired):
                Label(
                    localization.text("shortcut.editor.permission_required"),
                    systemImage: "lock.trianglebadge.exclamationmark"
                )
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            case .failed(.eventTapUnavailable):
                Label(
                    localization.text("shortcut.editor.capture_unavailable"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func accessibilityLearningEditor(_ profile: CustomApplicationProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("custom_application.accessibility.learn_help")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button("custom_application.accessibility.learn") {
                    recordCustomApplicationInput(profileID: profile.id)
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(customApplicationLearningStates[profile.id] == .recording)

                Button(localization.text("custom_application.accessibility.test")) {
                    KeyboardInjector.testCustomApplicationInput(profile) { success in
                        DispatchQueue.main.async {
                            customApplicationLearningStates[profile.id] = success ? .succeeded : .failed
                        }
                    }
                }
                .compatibilityButtonStyle(.standard)
                .disabled(profile.accessibilityTarget == nil)
                Text(
                    profile.accessibilityTarget == nil
                        ? localization.text("custom_application.accessibility.not_recorded")
                        : localization.text("custom_application.accessibility.recorded")
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(profile.accessibilityTarget == nil ? Color.orange : Color.green)
            }

            if let learningState = customApplicationLearningStates[profile.id] {
                Label(
                    localization.text(learningState.messageKey),
                    systemImage: learningState.systemImage
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(learningState.tint)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func scrollRegionEditor(_ profile: CustomApplicationProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("scroll_region.title")
                    .font(.system(size: 14, weight: .semibold))
                Text(scrollRegionStatusKey(profile))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(scrollRegionStatusTint(profile))
                Spacer()
            }

            Text("scroll_region.help")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button("scroll_region.learn") {
                    learnScrollRegion(profile)
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(scrollRegionCountdowns[profile.id] != nil)

                if let remaining = scrollRegionCountdowns[profile.id] {
                    Text(String(format: localization.text("scroll_region.countdown"), remaining))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("scroll_region.test_up") {
                    testScrollRegion(profile, direction: .up)
                }
                .compatibilityButtonStyle(.standard)

                Button("scroll_region.test_down") {
                    testScrollRegion(profile, direction: .down)
                }
                .compatibilityButtonStyle(.standard)

                if profile.scrollRegionTarget != nil {
                    // 没有内置预设的 APP 里，「恢复预置」等于直接清空，文案必须说清楚。
                    let hasPreset = ScrollRegionPreset.rule(for: profile.bundleIdentifier) != nil
                    Button(hasPreset ? "scroll_region.reset" : "scroll_region.clear") {
                        resetScrollRegion(profile)
                    }
                    .compatibilityButtonStyle(.standard)
                }
            }

            // 到边缘是绝对位置语义，和翻页不是一回事，单独一行避免挤压上面的测试按钮。
            HStack(spacing: 10) {
                Text("scroll_region.edge_title")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button("scroll_region.edge_top") {
                    testScrollEdge(profile, edge: .top)
                }
                .compatibilityButtonStyle(.standard)
                Button("scroll_region.edge_bottom") {
                    testScrollEdge(profile, edge: .bottom)
                }
                .compatibilityButtonStyle(.standard)
                Spacer()
            }

            if let messageKey = scrollRegionMessages[profile.id] {
                Text(LocalizedStringKey(messageKey))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(
                        messageKey.hasSuffix("failed") ||
                            messageKey.hasSuffix("unconfirmed") ||
                            messageKey.hasSuffix("needs_calibration")
                            ? Color.orange : Color.green
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func scrollRegionStatusKey(_ profile: CustomApplicationProfile) -> LocalizedStringKey {
        if profile.scrollRegionTarget != nil { return "scroll_region.status_learned" }
        if ScrollRegionPreset.rule(for: profile.bundleIdentifier) != nil {
            return "scroll_region.status_preset"
        }
        return "scroll_region.status_needs_calibration"
    }

    private func scrollRegionStatusTint(_ profile: CustomApplicationProfile) -> Color {
        profile.scrollRegionTarget != nil ||
            ScrollRegionPreset.rule(for: profile.bundleIdentifier) != nil ? .green : .orange
    }

    private func learnScrollRegion(_ profile: CustomApplicationProfile) {
        guard KeyboardInjector.isAccessibilityTrusted else {
            model.requestAccessibilityPermission()
            return
        }
        let savedURL = URL(fileURLWithPath: profile.applicationPath)
        let applicationURL = Bundle(url: savedURL)?.bundleIdentifier == profile.bundleIdentifier
            ? savedURL
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: profile.bundleIdentifier)
        guard let applicationURL else {
            scrollRegionMessages[profile.id] = "scroll_region.learn_failed"
            return
        }

        scrollRegionMessages[profile.id] = nil
        let session = ScrollRegionLearningSession()
        session.monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { _ in
            if session.point == nil { session.point = CGEvent(source: nil)?.location }
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, error in
            DispatchQueue.main.async {
                guard error == nil else {
                    ScrollRegionLearningSession.finish(session)
                    scrollRegionCountdowns[profile.id] = nil
                    scrollRegionMessages[profile.id] = "scroll_region.learn_failed"
                    return
                }
                startScrollRegionCountdown(profile: profile, session: session)
            }
        }
    }

    private func startScrollRegionCountdown(
        profile: CustomApplicationProfile,
        session: ScrollRegionLearningSession
    ) {
        Task { @MainActor in
            for remaining in stride(from: 3, through: 1, by: -1) {
                scrollRegionCountdowns[profile.id] = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if session.point != nil { break }
            }
            ScrollRegionLearningSession.finish(session)
            scrollRegionCountdowns[profile.id] = nil

            let point = session.point ?? CGEvent(source: nil)?.location
            guard let point,
                  let target = ScrollRegionInjector.captureTarget(
                      bundleIdentifier: profile.bundleIdentifier,
                      point: point
                  ),
                  var updated = settings.customApplicationProfile(id: profile.id)
            else {
                scrollRegionMessages[profile.id] = "scroll_region.learn_failed"
                NSApp.activate(ignoringOtherApps: true)
                return
            }
            updated.scrollRegionTarget = target
            settings.updateCustomApplicationProfile(updated)
            scrollRegionMessages[profile.id] = "scroll_region.learn_succeeded"
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func testScrollRegion(_ profile: CustomApplicationProfile, direction: ScrollPageDirection) {
        guard let applicationURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: profile.bundleIdentifier
        ) else {
            scrollRegionMessages[profile.id] = "scroll_region.test_failed"
            return
        }
        let learned = profile.scrollRegionTarget
        scrollRegionMessages[profile.id] = nil

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, error in
            guard error == nil else {
                DispatchQueue.main.async {
                    scrollRegionMessages[profile.id] = "scroll_region.test_failed"
                }
                return
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.6) {
                let result = ScrollRegionInjector.scrollPage(
                    direction: direction,
                    learnedTarget: learned,
                    verifyMovement: true
                )
                DispatchQueue.main.async {
                    scrollRegionMessages[profile.id] = scrollRegionTestMessage(for: result)
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
    }

    private func testScrollEdge(_ profile: CustomApplicationProfile, edge: ScrollEdge) {
        guard let applicationURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: profile.bundleIdentifier
        ) else {
            scrollRegionMessages[profile.id] = "scroll_region.edge_failed"
            return
        }
        let learned = profile.scrollRegionTarget
        scrollRegionMessages[profile.id] = nil

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, error in
            guard error == nil else {
                DispatchQueue.main.async {
                    scrollRegionMessages[profile.id] = "scroll_region.edge_failed"
                }
                return
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.6) {
                let result = ScrollRegionInjector.scrollToEdge(edge, learnedTarget: learned)
                DispatchQueue.main.async {
                    if result.outcome == .scrolledToEdge {
                        scrollRegionMessages[profile.id] =
                            edge == .top ? "scroll_region.edge_top_done" : "scroll_region.edge_bottom_done"
                    } else {
                        scrollRegionMessages[profile.id] = "scroll_region.edge_failed"
                    }
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
    }

    private func scrollRegionTestMessage(for result: ScrollPageResult) -> String {
        switch result.outcome {
        case .scrolledByPageAction, .scrolledByPixelWheel:
            switch result.verifiedMovement {
            case true: return "scroll_region.test_moved"
            case false: return "scroll_region.test_unconfirmed"
            case nil: return "scroll_region.test_sent"
            }
        case .queued:
            return "scroll_region.test_sent"
        case .needsCalibration:
            return "scroll_region.test_needs_calibration"
        default:
            return "scroll_region.test_failed"
        }
    }

    private func resetScrollRegion(_ profile: CustomApplicationProfile) {
        guard var updated = settings.customApplicationProfile(id: profile.id) else { return }
        updated.scrollRegionTarget = nil
        settings.updateCustomApplicationProfile(updated)
        scrollRegionMessages[profile.id] = nil
    }

    /// 让用户挑一个 `.app`，返回（或复用）它的配置 ID；是否把它写进按键绑定由调用方决定——
    /// 「打开 App」组里写绑定，「聚焦与翻页」里只切换正在配置的 App。
    private func pickCustomApplicationProfile() -> UUID? {
        let panel = NSOpenPanel()
        panel.title = localization.text("custom_application.picker.title")
        panel.prompt = localization.text("common.action.choose")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url),
              let bundleIdentifier = bundle.bundleIdentifier,
              !bundleIdentifier.isEmpty
        else { return nil }

        let existing = settings.customApplicationProfiles.first {
            $0.bundleIdentifier == bundleIdentifier
        }
        let profileID: UUID
        if let existing {
            var updated = existing
            updated.applicationPath = url.path
            settings.updateCustomApplicationProfile(updated)
            profileID = existing.id
        } else {
            let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            profileID = settings.addCustomApplicationProfile(
                CustomApplicationProfile(
                    displayName: displayName,
                    bundleIdentifier: bundleIdentifier,
                    applicationPath: url.path
                )
            )
        }
        return profileID
    }

    private func recordCustomApplicationInput(profileID: UUID) {
        guard KeyboardInjector.isAccessibilityTrusted else {
            model.requestAccessibilityPermission()
            return
        }
        guard let profile = settings.customApplicationProfile(id: profileID) else { return }
        customApplicationLearningStates[profileID] = .recording
        let savedURL = URL(fileURLWithPath: profile.applicationPath)
        let applicationURL = Bundle(url: savedURL)?.bundleIdentifier == profile.bundleIdentifier
            ? savedURL
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: profile.bundleIdentifier)
        guard let applicationURL else {
            customApplicationLearningStates[profileID] = .applicationMissing
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, error in
            guard error == nil else {
                DispatchQueue.main.async {
                    customApplicationLearningStates[profileID] = .openFailed
                }
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                let target = KeyboardInjector.captureFocusedAccessibilityTarget(
                    bundleIdentifier: profile.bundleIdentifier
                )
                if let target, var updated = settings.customApplicationProfile(id: profileID) {
                    updated.accessibilityTarget = target
                    updated.focusStrategy = .recordedAccessibility
                    settings.updateCustomApplicationProfile(updated)
                }
                customApplicationLearningStates[profileID] = target == nil ? .failed : .succeeded
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    private func mappingActionSummary(for button: RemoteButton, trigger: ButtonTrigger,
                                      configuredAction: ConfiguredButtonAction? = nil) -> String {
        let configured = configuredAction ?? mappingConfiguration(for: button, trigger: trigger)
        if configured.action == .disabled {
            let explicit = settings.hasExplicitBaseBinding(for: button, trigger: trigger,
                profileID: settings.selectedRemoteProfileID)
            return localization.text(explicit ? "button_mapping.action.no_action" : "button_mapping.action.not_set")
        }
        return actionSummary(configured)
    }

    /// 已配置动作的文字使用系统主题色，未配置的保持次要文字色。
    private func mappingActionIsConfigured(for button: RemoteButton, trigger: ButtonTrigger) -> Bool {
        mappingConfiguration(for: button, trigger: trigger).action != .disabled
    }

    /// The user-visible name of one configured action. An unrecorded custom shortcut must not
    /// read as if it already performed something.
    private func actionSummary(_ configured: ConfiguredButtonAction) -> String {
        guard configured.action != .disabled else {
            return localization.text("button_mapping.action.no_action")
        }
        if configured.action == .customShortcut {
            guard let shortcut = configured.shortcut else {
                return localization.text("button_mapping.action.not_set")
            }
            return shortcut.visualDisplayName(using: localization)
        }
        if configured.action == .openCustomApplication {
            return settings.customApplicationProfile(id: configured.applicationProfileID)?.displayName
                ?? localization.text("custom_application.not_configured")
        }
        // 按键页使用统一的动作名称：
        // 方向键不再单独显示符号，音量不再用 Vol+ 短标签。
        return configured.action.displayName(using: localization)
    }

    private var statisticsPage: some View {
        settingsPage {
            PageHeader(title: localization.text("statistics.page.title"))
        } content: {
            VStack(spacing: 14) {
                sharePanel(for: .statistics)
                statisticsSummaryGrid
                StatisticsColumnsLayout {
                    statisticsRankingPanel
                    VStack(spacing: 14) {
                        statisticsCalendarPanel
                        statisticsVoiceSessionRankingPanel
                    }
                }
            }
        }
    }

    private var statisticsSummaryGrid: some View {
        // Keep the approved layout as one row at the default width; only the narrowest windows wrap.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                ForEach(statisticsMetrics) { metric in
                    ProfileMetricCard(metric: metric)
                        .frame(minWidth: 170, maxWidth: .infinity)
                }
            }
            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible())],
                spacing: 12
            ) {
                ForEach(statisticsMetrics) { metric in
                    ProfileMetricCard(metric: metric)
                }
            }
        }
    }

    private var statisticsMetrics: [ProfileMetric] {
        [
            ProfileMetric(
                id: "total-buttons",
                systemImage: "keyboard",
                title: localization.text("statistics.metric.total_button_count"),
                value: localizedNumber(settings.usageStatistics(for: .total).buttonPressCount),
                unit: countUnit
            ),
            ProfileMetric(
                id: "total-voice",
                systemImage: "waveform",
                title: localization.text("statistics.metric.total_voice_duration"),
                value: voiceDurationText(for: .total),
                unit: nil
            ),
            ProfileMetric(
                id: "week-buttons",
                systemImage: "chart.line.uptrend.xyaxis",
                title: localization.text("statistics.metric.week_button_count"),
                value: localizedNumber(settings.usageStatistics(for: .thisWeek).buttonPressCount),
                unit: countUnit
            ),
            ProfileMetric(
                id: "longest-voice",
                systemImage: "clock",
                title: localization.text("statistics.metric.longest_voice"),
                value: chartDurationText(
                    seconds: UsageStatisticsPresentation.wholeSeconds(
                        settings.usageMetadata(for: .total).longestVoiceSessionDuration
                    )
                ),
                unit: nil
            ),
        ]
    }

    /// Counter word such as “次”. English reads counts without one, so the key may be empty
    /// and the surrounding rows skip the label entirely.
    private var countUnit: String? {
        let unit = localization.text("statistics.metric.count_unit")
        return unit.isEmpty ? nil : unit
    }

    private var statisticsRankingPanel: some View {
        ProfilePanel {
            VStack(alignment: .leading, spacing: 12) {
                Text("statistics.ranking.title")
                    .font(.title3.weight(.semibold))

                statisticsRankingSection(
                    title: localization.text("statistics.ranking.actions"),
                    systemImage: "keyboard",
                    entries: statisticsActionRanking
                ) { entry in
                    HStack(spacing: 8) {
                        Text(entry.title).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(localizedNumber(entry.count))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        if let countUnit {
                            Text(countUnit)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                statisticsRankingSection(
                    title: localization.text("statistics.ranking.buttons"),
                    systemImage: "rectangle.grid.1x2",
                    entries: statisticsButtonRanking
                ) { entry in
                    HStack(spacing: 8) {
                        Text(entry.title)
                        Spacer(minLength: 4)
                        Text(localizedNumber(entry.count))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        if let countUnit {
                            Text(countUnit)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

            }
        }
    }

    private func statisticsRankingSection<Row: View>(
        title: String,
        systemImage: String,
        entries: [StatisticsRankingEntry],
        @ViewBuilder row: @escaping (StatisticsRankingEntry) -> Row
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
            if entries.isEmpty {
                Text("statistics.ranking.empty")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(entries.prefix(10).enumerated()), id: \.element.id) { index, entry in
                    HStack(spacing: 7) {
                        Text("\(index + 1)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(index < 3 ? Color.accentColor : Color.secondary)
                            .frame(width: 18, alignment: .leading)
                        row(entry)
                    }
                    .padding(.vertical, 3)
                    if index < min(entries.count, 10) - 1 { Divider() }
                }
            }
        }
    }

    private var statisticsCalendarPanel: some View {
        ProfilePanel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("statistics.calendar.title")
                        .font(.title3.weight(.semibold))
                    Spacer(minLength: 8)
                    Text("statistics.calendar.hint")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                        .frame(maxWidth: 160, alignment: .trailing)
                }

                TimelineView(.everyMinute) { context in
                    StatisticsHeatmap(
                        days: statisticsCalendarDays(endingAt: context.date),
                        selectedDate: $selectedStatisticsDate,
                        localization: localization
                    )
                }

                if let selectedStatisticsDate {
                    HStack {
                        Spacer()
                        VStack(alignment: .trailing, spacing: 7) {
                            Text(calendarDateText(selectedStatisticsDate))
                                .font(.subheadline.weight(.semibold))
                            Button {
                                selectedSection = .transcripts
                            } label: {
                                Label(
                                    "statistics.calendar.open_reflections",
                                    systemImage: "arrow.up.right"
                                )
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                        .padding(10)
                        .background(
                            Color(nsColor: .controlBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .onAppear {
            model.refreshTranscriptRecords()
            model.refreshRecordingAssets()
        }
    }

    private var statisticsVoiceSessionRankingPanel: some View {
        ProfilePanel {
            VStack(alignment: .leading, spacing: 7) {
                Label(
                    localization.text("statistics.ranking.voice_sessions"),
                    systemImage: "waveform"
                )
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.accentColor)

                if settings.voiceSessionRanking.isEmpty {
                    Text("statistics.voice_ranking.empty")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(settings.voiceSessionRanking.prefix(10).enumerated()), id: \.element.id) {
                        index, record in
                        Button {
                            selectedSection = .transcripts
                        } label: {
                            HStack(spacing: 7) {
                                Text("\(index + 1)")
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 18, alignment: .leading)
                                Text(chartDurationText(
                                    seconds: UsageStatisticsPresentation.wholeSeconds(record.duration)
                                ))
                                .monospacedDigit()
                                Text("·").foregroundStyle(.secondary)
                                Text(record.applicationName ?? localization.text(
                                    "statistics.ranking.unknown_app"
                                )).lineLimit(1)
                                Spacer(minLength: 3)
                                Text(voiceSessionDateText(record.endedAt))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 5)
                        if index < min(settings.voiceSessionRanking.count, 10) - 1 {
                            Divider()
                        }
                    }
                }

                Button {
                    selectedSection = .transcripts
                } label: {
                    HStack(spacing: 4) {
                        Spacer()
                        Text("statistics.ranking.view_all")
                        Image(systemName: "chevron.right")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
    }

    private var transcriptHistoryPage: some View {
        settingsPage {
            HStack(alignment: .center, spacing: 14) {
                PageHeader(title: localization.text("statistics.transcripts.title"))
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(2)
                Text(localization.text("statistics.transcripts.privacy"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: 16)
                Toggle(
                    "statistics.transcripts.enable",
                    isOn: $settings.localTranscriptHistoryEnabled
                )
                .toggleStyle(.switch)
                .font(.system(size: 13, weight: .medium))
                .fixedSize()
                Toggle(
                    "statistics.transcripts.recording_enable",
                    isOn: $settings.localOriginalAudioRecordingEnabled
                )
                .toggleStyle(.switch)
                .font(.system(size: 13, weight: .medium))
                .fixedSize()
                .disabled(!settings.localTranscriptHistoryEnabled)
                .opacity(settings.localTranscriptHistoryEnabled ? 1 : 0.55)
            }
        } content: {
            CompatibilityGlassContainer(spacing: 14) {
                TranscriptHistorySection(model: model, settings: settings)
            }
        }
    }

    private var inlinePermissionsSection: some View {
        let bluetoothAction = SettingsPageBehavior.permissionAction(
            for: .bluetooth,
            isGranted: bluetoothPermissionState == .granted
        )
        let inputMonitoringAction = SettingsPageBehavior.permissionAction(
            for: .inputMonitoring,
            isGranted: inputMonitoringGranted
        )
        let accessibilityAction = SettingsPageBehavior.permissionAction(
            for: .accessibility,
            isGranted: accessibilityGranted
        )
        let automationAction = SettingsPageBehavior.permissionAction(
            for: .automation,
            isGranted: automationPermission == .granted
        )

        return VStack(alignment: .leading, spacing: 0) {
            Text("settings.permissions.title")
                .font(.title3.weight(.semibold))

            permissionRow(
                symbol: "antenna.radiowaves.left.and.right",
                title: localization.text("permission.bluetooth.title"),
                detail: localization.text("permission.bluetooth.description"),
                state: bluetoothPermissionState,
                actionTitle: localization.text("permission.bluetooth.open_connection"),
                secondaryActionTitle: localization.text("permission.bluetooth.open_privacy"),
                secondaryAction: {
                    performPermissionAction(SettingsPageBehavior.bluetoothPrivacyAction) {}
                }
            ) {
                performPermissionAction(bluetoothAction) {}
            }

            Divider().padding(.leading, 48)

            permissionRow(
                symbol: "keyboard",
                title: localization.text("permission.input_monitoring.title"),
                detail: localization.text("permission.input_monitoring.description"),
                state: inputMonitoringGranted ? .granted : .pending,
                actionTitle: localization.text(inputMonitoringAction.titleKey)
            ) {
                performPermissionAction(inputMonitoringAction) {
                    model.requestInputMonitoringPermission()
                }
            }

            Divider().padding(.leading, 48)

            permissionRow(
                symbol: "accessibility",
                title: localization.text("permission.accessibility.title"),
                detail: localization.text("permission.accessibility.description"),
                state: accessibilityGranted ? .granted : settings.needsAccessibility ? .pending : .notNeeded,
                actionTitle: localization.text(accessibilityAction.titleKey)
            ) {
                performPermissionAction(accessibilityAction) {
                    model.requestAccessibilityPermission()
                }
            }

            Divider().padding(.leading, 48)

            permissionRow(
                symbol: "gearshape.2",
                title: localization.text("permission.automation.title"),
                detail: localization.text("permission.automation.description"),
                state: automationPermission == .granted ? .granted : .pending,
                actionTitle: localization.text(automationAction.titleKey)
            ) {
                performPermissionAction(automationAction) {
                    requestAutomationPermission()
                }
            }

            if settings.isOnboardingComplete,
               !inputMonitoringGranted ||
                (!accessibilityGranted && settings.needsAccessibility) {
                Divider().padding(.leading, 48)
                Text("permissions.upgrade_identity_help")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 9)
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var inlineDiagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("settings.diagnostics.title")
                .font(.title3.weight(.semibold))
            Text("diagnostics.logs.privacy")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                SettingsRowHeader(systemName: "doc.text", spacing: 12, title: {
                    Text("diagnostics.logs.title")
                        .font(.subheadline.weight(.semibold))
                }, detail: {
                    Text("diagnostics.logs.last_entry")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                })
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    Button("diagnostics.logs.show_in_finder") { model.openLogFolder() }
                        .compatibilityButtonStyle(.standard)
                    Button("diagnostics.logs.copy_summary") { copySettingsDiagnosticSummary() }
                        .compatibilityButtonStyle(.standard)
                }
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var appIconPreferenceRow: some View {
        let selectedIdentifier = appIconCatalog.resolvedIdentifier(
            for: settings.appIconIdentifier
        )

        return HStack(alignment: .center, spacing: 14) {
            SettingsRowHeader(systemName: "app.badge", title: {
                Text("about.preferences.app_icon")
                    .font(.subheadline.weight(.semibold))
            }, detail: {
                Text("about.preferences.app_icon_help")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            })
            Spacer(minLength: 16)
            HStack(spacing: 8) {
                ForEach(appIconCatalog.options) { option in
                    Button {
                        settings.appIconIdentifier = option.id
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            Image(nsImage: option.image)
                                .resizable()
                                .frame(width: 38, height: 38)
                            if selectedIdentifier == option.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, Color.accentColor)
                                    .background(Circle().fill(.background))
                            }
                        }
                        .padding(7)
                        .background(
                            selectedIdentifier == option.id
                                ? Color.accentColor.opacity(0.10)
                                : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(
                                    selectedIdentifier == option.id
                                        ? Color.accentColor.opacity(0.55)
                                        : Color.secondary.opacity(0.18),
                                    lineWidth: 1
                                )
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(LocalizedStringKey(option.titleKey)))
                    .accessibilityAddTraits(
                        selectedIdentifier == option.id ? .isSelected : []
                    )
                }
            }
        }
        .padding(.vertical, 8)
    }

    private var aboutPage: some View {
        settingsPage(contentPadding: 28) {
            PageHeader(title: localization.text("settings.page.title"))
        } content: {
            CompatibilityGlassContainer(spacing: 0) {
                VStack(spacing: 0) {
                    Group {
                        HStack(alignment: .top, spacing: 28) {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(nsImage: appIconCatalog.image(
                                    for: settings.appIconIdentifier
                                ))
                                    .resizable()
                                    .frame(width: 72, height: 72)
                                    .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                                Text("app.name")
                                    .font(BrandFont.font)
                                Text("settings.application.tagline")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .frame(minWidth: 190, maxWidth: 230, alignment: .leading)

                            Divider()

                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 8) {
                                    Text("about.version.current")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                    Text(currentVersionWithBuild)
                                            .font(.system(size: 13, weight: .medium))
                                            .monospacedDigit()
                                    Spacer(minLength: 8)
                                }

                                Text("about.version.manual_updates")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.top, 4)
                        .padding(.bottom, 16)
                        .overlay(alignment: .bottom) { Divider() }
                    }

                    inlinePermissionsSection

                    VStack(alignment: .leading, spacing: 8) {
                        Text("settings.general.title")
                            .font(.title3.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Group {
                            VStack(spacing: 0) {
                            HStack(spacing: 14) {
                                SettingsRowHeader(systemName: "arrow.up.arrow.down", title: {
                                    Text("about.configuration.title")
                                        .font(.subheadline.weight(.semibold))
                                }, detail: {
                                    Text(LocalizedStringKey("about.configuration.export_description"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                })
                                Spacer(minLength: 16)
                                Button("about.configuration.export", action: exportConfiguration)
                                    .compatibilityButtonStyle(.standard)
                                    .frame(width: 92)
                                Button("about.configuration.import", action: importConfiguration)
                                    .compatibilityButtonStyle(.standard)
                                    .frame(width: 92)
                            }
                            .padding(.vertical, 8)

                            if let configurationStatus {
                                Divider()
                                NoticeInline(
                                    tier: configurationStatus.tier,
                                    title: configurationStatus.message.text(using: localization)
                                )
                                .padding(.vertical, 8)
                            }

                            Divider()

                            appIconPreferenceRow

                            Divider()

                            HStack(spacing: 24) {
                                HStack(spacing: 10) {
                                    SettingsRowHeader(systemName: "menubar.rectangle", spacing: 10, title: {
                                        Text("about.preferences.show_status_bar_icon")
                                            .font(.subheadline.weight(.semibold))
                                    }, detail: {
                                        Text("about.preferences.show_status_bar_icon_help")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    })
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    Toggle("", isOn: Binding(
                                        get: { settings.showStatusBarIcon },
                                        set: { setStatusBarIconVisible($0) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                }
                                .frame(maxWidth: .infinity)
                                HStack(spacing: 10) {
                                    SettingsRowHeader(systemName: "dock.rectangle", spacing: 10, title: {
                                        Text("about.preferences.show_dock_icon")
                                            .font(.subheadline.weight(.semibold))
                                    }, detail: {
                                        Text("about.preferences.show_dock_icon_help")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    })
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    Toggle("about.preferences.show_dock_icon", isOn: Binding(
                                        get: { settings.showDockIcon },
                                        set: { setDockIconVisible($0) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .padding(.vertical, 8)

                            Divider()

                            HStack(spacing: 14) {
                                SettingsRowHeader(systemName: "power", detailSpacing: 3, title: {
                                    Text("settings.general.launch_behavior")
                                        .font(.subheadline.weight(.semibold))
                                }, detail: {
                                    Text("settings.general.launch_behavior_help")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                })
                                Spacer(minLength: 12)
                                HStack(spacing: 10) {
                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text("about.preferences.launch_at_login")
                                            .font(.system(size: 12, weight: .medium))
                                        Toggle("", isOn: Binding(
                                            get: { loginItemService.isEnabled },
                                            set: { loginItemService.setEnabled($0) }
                                        ))
                                        .labelsHidden()
                                        .toggleStyle(.switch)
                                    }

                                    Divider()
                                        .frame(height: 34)

                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text("about.preferences.open_main_window_at_launch")
                                            .font(.system(size: 12, weight: .medium))
                                        Toggle("", isOn: $settings.openMainWindowAtLaunch)
                                            .labelsHidden()
                                            .toggleStyle(.switch)
                                    }
                                }
                            }
                            .padding(.vertical, 8)

                            if loginItemService.requiresApproval {
                                Text("about.preferences.launch_at_login_requires_approval")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                    .padding(.bottom, 8)
                                Button(
                                    "about.preferences.launch_at_login_open_system_settings",
                                    action: loginItemService.openLoginItemsSettings
                                )
                                .compatibilityButtonStyle(.standard)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            } else if loginItemService.didFailToUpdate {
                                Text("about.preferences.launch_at_login_update_failed")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.red)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                    .padding(.bottom, 8)
                            }

                                            Divider()

                            HStack(spacing: 14) {
                                SettingsRowHeader(systemName: "bell", title: {
                                    Text(localization.text(
                                        "settings.general.action_feedback.title"
                                    ))
                                    .font(.subheadline.weight(.semibold))
                                }, detail: {
                                    Text(localization.text(
                                        "settings.general.action_feedback.help"
                                    ))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                })
                                Spacer(minLength: 12)
                                Toggle(isOn: hideAllActionFeedback) {
                                    Text(localization.text(
                                        "settings.general.hide_all_action_feedback"
                                    ))
                                    .font(.system(size: 12))
                                }
                                .toggleStyle(.switch)
                                Toggle(isOn: hideActionSuccessFeedback) {
                                    Text(localization.text(
                                        "settings.general.hide_action_success_feedback"
                                    ))
                                    .font(.system(size: 12))
                                }
                                .toggleStyle(.switch)
                                .disabled(!settings.showActionFeedback)
                            }
                            .padding(.vertical, 8)

                            Divider()

                            HStack(spacing: 14) {
                                SettingsRowHeader(systemName: "globe", title: {
                                    Text("about.preferences.language")
                                        .font(.subheadline.weight(.semibold))
                                }, detail: {
                                    Text("about.preferences.language_description")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                })
                                Spacer(minLength: 20)
                                Picker("about.preferences.language", selection: Binding(
                                    get: { localization.language },
                                    set: { localization.select($0) }
                                )) {
                                    ForEach(AppLanguage.allCases) { language in
                                        Text(languageTitle(language)).tag(language)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.segmented)
                                .frame(width: 300)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)

                            Divider()

                            HStack(spacing: 14) {
                                SettingsRowHeader(systemName: "arrow.counterclockwise.circle", title: {
                                    Text("about.preferences.restart_onboarding")
                                        .font(.subheadline.weight(.semibold))
                                }, detail: {
                                    Text("about.preferences.restart_onboarding_help")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                })
                                Spacer(minLength: 20)
                                Button("about.preferences.restart_onboarding_action") {
                                    settings.restartOnboarding(returnDestination: .settings)
                                }
                                .compatibilityButtonStyle(.standard)
                            }
                            .padding(.vertical, 8)
                            }
                        }
                    }
                    .padding(.vertical, 12)
                    .overlay(alignment: .bottom) { Divider() }

                    inlineDiagnosticsSection

                    settingsSupportSection
                }
            }
        }
    }

    private var settingsSupportSection: some View {
        VStack(spacing: 0) {
            creditRow
        }
        .overlay(alignment: .bottom) { Divider() }
    }

    private var creditRow: some View {
        HStack(spacing: 12) {
            SettingsRowHeader(systemName: "info.circle", spacing: 12, title: {
                Text("about.support.credit")
                    .font(.subheadline.weight(.semibold))
            }, detail: {
                Text("about.support.credit_description")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            })
            Spacer(minLength: 16)
            Link(destination: AppLinks.githubRepository) {
                Label("about.support.github", systemImage: "link")
            }
            .compatibilityButtonStyle(.standard)
        }
        .padding(.vertical, 12)
    }

    private func sharePanel(for section: SettingsSection) -> some View {
        let isExpanded = expandedShareSection == section
        let shareURL = AppShareLink.url

        return ProfilePanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    SettingsRowHeader(systemName: "square.and.arrow.up", detailSpacing: 3, title: {
                        Text("share.title")
                            .font(.subheadline.weight(.semibold))
                    }, detail: {
                        Text("share.description")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    })
                    Spacer(minLength: 20)
                    Button {
                        expandedShareSection = isExpanded ? nil : section
                    } label: {
                        Label(
                            isExpanded ? "share.hide_action" : "share.show_action",
                            systemImage: isExpanded ? "chevron.up" : "qrcode"
                        )
                    }
                    .buttonStyle(.bordered)
                }

                if isExpanded {
                    Divider()
                    ShareCard(url: shareURL)
                        .id(shareURL)
                }
            }
        }
    }

    private var currentVersion: String {
        Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? localization.text("common.value.unknown")
    }

    private var currentVersionWithBuild: String {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !build.isEmpty else {
            return currentVersion
        }
        return String(
            format: localization.text("about.version.current_with_build"),
            locale: localization.locale,
            arguments: [currentVersion, build]
        )
    }

    private func languageTitle(_ language: AppLanguage) -> String {
        language == .system ? localization.text("language.system") : language.nativeDisplayName
    }

    private func voiceDurationText(for period: UsageStatisticsPeriod) -> String {
        let statistics = settings.usageStatistics(for: period)
        let totalSeconds = max(
            0,
            Int(min(statistics.voiceDuration.rounded(), Double(Int.max)))
        )
        let hours = totalSeconds / 3_600
        let minutes = totalSeconds % 3_600 / 60
        let seconds = totalSeconds % 60
        // The four KPI cards share one row, so hour-scale totals must use the compact
        // wording to stay complete inside the narrowest card.
        if hours > 0 {
            return String(
                format: localization.text("usage.duration.compact_hours_minutes"),
                locale: localization.locale,
                arguments: [localizedNumber(UInt64(hours)), localizedNumber(UInt64(minutes))]
            )
        }
        if minutes > 0 {
            return String(
                format: localization.text("usage.duration.compact_minutes_seconds"),
                locale: localization.locale,
                arguments: [localizedNumber(UInt64(minutes)), localizedNumber(UInt64(seconds))]
            )
        }
        return String(
            format: localization.text("usage.duration.seconds"),
            locale: localization.locale,
            arguments: [localizedNumber(UInt64(seconds))]
        )
    }

    private func chartDurationText(seconds totalSeconds: Int) -> String {
        let hours = totalSeconds / 3_600
        let minutes = totalSeconds % 3_600 / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(
                format: "%d:%02d:%02d",
                locale: localization.locale,
                hours,
                minutes,
                seconds
            )
        }
        return String(
            format: "%d:%02d",
            locale: localization.locale,
            minutes,
            seconds
        )
    }

    private func voiceSessionDateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = localization.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func calendarDateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = localization.locale
        formatter.setLocalizedDateFormatFromTemplate("yMMMd")
        return formatter.string(from: date)
    }

    private var statisticsActionRanking: [StatisticsRankingEntry] {
        let metadata = settings.usageMetadata(for: .total)
        var counts: [String: UInt64] = [:]
        for button in RemoteButton.allCases {
            let count = metadata.buttonPressCountByControl["button.\(button.rawValue)"] ?? 0
            guard count > 0 else { continue }
            let action = settings.configuredAction(for: button, trigger: .singleClick)
            guard action.action != .disabled else { continue }
            let title = mappingActionSummary(for: button, trigger: .singleClick, configuredAction: action)
            counts[title, default: 0] += count
        }
        return counts.map { StatisticsRankingEntry(title: $0.key, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.title < $1.title : $0.count > $1.count }
    }

    private var statisticsButtonRanking: [StatisticsRankingEntry] {
        let metadata = settings.usageMetadata(for: .total)
        return RemoteButton.allCases.compactMap { button in
            let count = metadata.buttonPressCountByControl["button.\(button.rawValue)"] ?? 0
            guard count > 0 else { return nil }
            return StatisticsRankingEntry(
                title: button.displayName(using: localization),
                count: count
            )
        }
        .sorted { $0.count == $1.count ? $0.title < $1.title : $0.count > $1.count }
    }

    private func statisticsCalendarDays(endingAt date: Date) -> [StatisticsCalendarDay] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.locale = localization.locale
        let policy = settings.transcriptAccessPolicy
        let records = policy.isEnabled
            ? model.transcriptRecords.filter {
                policy.isAllowed(bundleIdentifier: $0.bundleIdentifier)
            }
            : []
        let assets = policy.isEnabled
            ? model.recordingAssets.filter { asset in
                guard let bundleIdentifier = asset.bundleIdentifier else { return false }
                return policy.isAllowed(bundleIdentifier: bundleIdentifier)
            }
            : []
        return StatisticsCalendarDay.recentDays(
            settings: settings, endingAt: date, calendar: calendar,
            records: records, assets: assets
        )
    }

    private func localizedNumber(_ value: UInt64) -> String {
        let formatter = NumberFormatter()
        formatter.locale = localization.locale
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private func exportConfiguration() {
        configurationStatus = nil
        configurationExportSequence += 1
        let operationID = configurationExportSequence
        var phase = "prepare"
        AppLogger.shared.write("CONFIGURATION EXPORT operation_id=\(operationID) phase=requested")
        do {
            let data = try MacConfigurationBackup(configuration: settings.completeConfigurationSnapshot()).encoded(
                version: currentVersion,
                build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "development"
            )
            phase = "file_panel"
            guard let url = ConfigurationFilePanel.exportURL(
                title: localization.text("configuration.export.panel_title"),
                prompt: localization.text("configuration.export.prompt")
            ) else {
                AppLogger.shared.write("CONFIGURATION EXPORT operation_id=\(operationID) phase=cancelled result=no_write")
                return
            }
            phase = "write"
            try data.write(to: url, options: .atomic)
            AppLogger.shared.write("CONFIGURATION EXPORT operation_id=\(operationID) phase=completed result=file_saved")
            configurationStatus = ConfigurationStatus(
                message: LocalizedMessage("configuration.export.success"),
                tier: .tip
            )
        } catch {
            AppLogger.shared.write("CONFIGURATION EXPORT operation_id=\(operationID) phase=failed stage=\(phase) result=no_file_saved")
            configurationStatus = ConfigurationStatus(
                message: LocalizedMessage("configuration.export.write_failed"),
                tier: .error
            )
        }
    }

    private func handleConfigurationFileDrop(_ providers: [NSItemProvider]) -> Bool {
        isConfigurationDropTargeted = false
        guard !providers.isEmpty else {
            showConfigurationDropFailure(
                message: LocalizedMessage("configuration.import.drop_unsupported"),
                reason: "no_file"
            )
            return true
        }
        guard providers.count == 1, let provider = providers.first else {
            showConfigurationDropFailure(
                message: LocalizedMessage("configuration.import.drop_multiple"),
                reason: "multiple_files"
            )
            return true
        }
        Task { @MainActor in
            guard let url = await ConfigurationFileDropLoader.fileURL(from: provider) else {
                showConfigurationDropFailure(
                    message: LocalizedMessage("configuration.import.drop_unsupported"),
                    reason: "file_url_unavailable"
                )
                return
            }
            routeDroppedConfigurationFile(url)
        }
        return true
    }

    private func routeDroppedConfigurationFile(_ url: URL) {
        guard ConfigurationFileDropPolicy.accepts(url) else {
            showConfigurationDropFailure(
                message: LocalizedMessage("configuration.import.drop_unsupported"),
                reason: "unsupported_type"
            )
            return
        }
        let request = configurationImportRequests.enqueue(url: url, source: "settings_drop")
        AppLogger.shared.write(
            "CONFIGURATION DROP phase=requested source=settings_drop result=queued " +
                "extension=\(url.pathExtension.lowercased()) " +
                "operation_id=configuration_import_\(request.operationID)"
        )
    }

    private func showConfigurationDropFailure(message: LocalizedMessage, reason: String) {
        selectedSection = .about
        configurationStatus = ConfigurationStatus(message: message, tier: .error)
        AppLogger.shared.write(
            "CONFIGURATION DROP phase=failed source=settings_drop result=no_write reason=\(reason)"
        )
    }

    private func importConfiguration() {
        configurationStatus = nil
        guard let url = ConfigurationFilePanel.importURL(
            title: localization.text("configuration.import.panel_title"),
            prompt: localization.text("configuration.import.prompt")
        ) else { return }
        importConfiguration(from: url, source: "settings_panel")
    }

    private func importConfiguration(from url: URL, source: String) {
        configurationImportSequence += 1
        let operationID = configurationImportSequence
        AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=requested source=\(source)")
        do {
            let data = try MacConfigurationBackup.read(url)
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if object?["format"] as? String == MacConfigurationBackup.format {
                let backup = try MacConfigurationBackup.decode(data)
                _ = try settings.validatedCompleteConfigurationSnapshot(backup.configuration)
                let alert = NSAlert()
                alert.messageText = localization.text("configuration.import.restore_title")
                alert.informativeText = localization.text("configuration.import.restore_detail")
                alert.addButton(withTitle: localization.text("configuration.import.prompt"))
                alert.addButton(withTitle: localization.text("configuration.import.cancel"))
                guard alert.runModal() == .alertFirstButtonReturn else {
                    AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=cancelled result=no_write")
                    return
                }
                try model.restoreCompleteConfiguration(backup)
            } else {
                try model.importConfiguration(from: data)
            }
            AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=completed result=stored")
            localization.select(settings.applicationLanguage)
            syncEntryPointVisibility()
            if settings.configurationImportNotice != nil {
                configurationStatus = ConfigurationStatus(
                    message: LocalizedMessage("configuration.import.partial"),
                    tier: .warning
                )
            } else {
                configurationStatus = ConfigurationStatus(
                    message: LocalizedMessage("configuration.import.success"),
                    tier: .tip
                )
            }
        } catch AppConfigurationError.unsupportedVersion {
            AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=failed result=no_write reason=unsupported_format_or_platform")
            configurationStatus = ConfigurationStatus(
                message: LocalizedMessage("configuration.import.unsupported_version"),
                tier: .error
            )
        } catch AppConfigurationError.unsafeVoiceKeyChange {
            AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=failed result=no_write reason=voice_busy")
            configurationStatus = ConfigurationStatus(
                message: LocalizedMessage("configuration.import.voice_key_busy"),
                tier: .error
            )
        } catch {
            AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=failed result=not_completed reason=invalid_or_storage_failure")
            configurationStatus = ConfigurationStatus(
                message: LocalizedMessage("configuration.import.invalid_file"),
                tier: .error
            )
        }
    }

    private func routePendingConfigurationImportIfNeeded() {
        guard let request = configurationImportRequests.pendingRequest else { return }
        do {
            try ConfigurationFileInspector.validate(MacConfigurationBackup.read(request.url))
            selectedSection = .about
            configurationImportRequests.clear()
            importConfiguration(from: request.url, source: request.source)
        } catch {
            selectedSection = .about
            configurationImportRequests.clear()
            configurationStatus = ConfigurationStatus(message: LocalizedMessage("configuration.import.invalid_file"),
                tier: .error)
            AppLogger.shared.write(
                "CONFIGURATION IMPORT phase=failed source=\(request.source) " +
                    "result=no_write reason=unreadable_or_unknown_type"
            )
        }
    }

    private func permissionRow(
        symbol: String,
        title: String,
        detail: String,
        state: PermissionVisualState,
        actionTitle: String,
        secondaryActionTitle: String? = nil,
        secondaryAction: (() -> Void)? = nil,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            SettingsRowHeader(systemName: symbol, spacing: 12, detailSpacing: 3, title: {
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }, detail: {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            })

            Spacer(minLength: 16)
            HStack(spacing: 7) {
                Circle()
                    .fill(state.tint)
                    .frame(width: 8, height: 8)
                Text(state.title(using: localization))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .frame(minWidth: 78, alignment: .leading)
            HStack(spacing: 7) {
                Button(actionTitle, action: action)
                    .compatibilityButtonStyle(.standard)
                    .frame(minWidth: 126)
                if let secondaryActionTitle, let secondaryAction {
                    Button(secondaryActionTitle, action: secondaryAction)
                        .compatibilityButtonStyle(.standard)
                        .frame(minWidth: 126)
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func openSettingsURL(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }

    private func performPermissionAction(
        _ action: SettingsPermissionAction,
        requestPermission: () -> Void
    ) {
        SettingsPageBehavior.perform(
            action,
            requestPermission: requestPermission,
            openSystemSettings: openSettingsURL
        )
    }

    private func copySettingsDiagnosticSummary() {
        let snapshot = SettingsDiagnosticSnapshot(
            appVersion: currentVersion,
            bluetoothGranted: bluetoothPermissionState == .granted,
            inputMonitoringGranted: inputMonitoringGranted,
            accessibilityGranted: accessibilityGranted,
            runtimeLogAvailable: FileManager.default.fileExists(atPath: AppLogger.shared.logURL.path)
        )
        SettingsPageBehavior.copyDiagnosticSummary(
            snapshot,
            writeToPasteboard: { summary in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(summary, forType: .string)
            },
            writeAuditLog: AppLogger.shared.write
        )
    }

    private var connectionTint: Color {
        model.isConnected ? .green : .orange
    }

    private var bluetoothPermissionState: PermissionVisualState {
        if bluetoothAuthorization == .allowedAlways { return .granted }
        return settings.isUsedWithoutRemote ? .notNeeded : .pending
    }

    private func refreshPermissionStates() {
        bluetoothAuthorization = CBManager.authorization
        inputMonitoringGranted = HIDRemoteMonitor.isInputMonitoringGranted
        accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        refreshAutomationPermission()
    }

    private func refreshAutomationPermission() {
        SystemAppearanceController.fetchAutomationStatus { status in
            automationPermission = status
            if status == .granted {
                clearAutomationDeniedNotice()
            }
        }
    }

    private func requestAutomationPermission() {
        model.requestSystemAppearanceAuthorization { outcome in
            switch SettingsPageBehavior.automationAuthorizationResult(for: outcome) {
            case .granted:
                automationPermission = .granted
                clearAutomationDeniedNotice()
            case .denied:
                automationPermission = .denied
                presentAutomationPermissionDenied()
            case .refresh:
                refreshAutomationPermission()
            }
        }
    }

    private func presentAutomationPermissionDenied() {
        openSettingsURL(SystemAppearanceController.automationSettingsURL)
        let notice = Notice(
            tier: .error,
            title: localization.text("action_feedback.failure.automation_permission_denied.context"),
            text: localization.text("permission.automation.denied_notice"),
            dismissal: .manual,
            position: .bottom
        )
        automationDeniedNoticeID = notice.id
        NoticeCenter.shared.show(notice)
    }

    private func clearAutomationDeniedNotice() {
        guard let noticeID = automationDeniedNoticeID else { return }
        NoticeCenter.shared.dismiss(noticeID)
        automationDeniedNoticeID = nil
    }

    private func setCustomMappingEnabled(_ enabled: Bool) {
        refreshPermissionStates()
        settings.customMappingEnabled = enabled
        guard MappingPermissionPolicy.requiresPrompt(
            enabled: enabled,
            inputMonitoringGranted: inputMonitoringGranted,
            accessibilityGranted: accessibilityGranted
        ) else {
            isWaitingForMappingPermissions = false
            model.applyHIDSettings()
            return
        }
        isMappingPermissionAlertPresented = true
    }

    private func resumeCustomMappingIfPermissionsGranted() {
        guard
            isWaitingForMappingPermissions,
            inputMonitoringGranted,
            accessibilityGranted
        else { return }
        isWaitingForMappingPermissions = false
        model.applyHIDSettings()
    }
}

enum UsageStatisticsPresentation {
    static func wholeSeconds(_ duration: TimeInterval) -> Int {
        guard !duration.isNaN, duration > 0 else { return 0 }
        guard duration.isFinite else { return .max }
        let roundedDuration = duration.rounded()
        guard roundedDuration < Double(Int.max) else { return .max }
        return Int(roundedDuration)
    }
}

private final class WindowDragNSView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragNSView {
        WindowDragNSView()
    }

    func updateNSView(_ nsView: WindowDragNSView, context: Context) {}
}

struct ShortcutCaptureView: NSViewRepresentable {
    let onCapture: (CustomKeyboardShortcut) -> Void
    let onFailure: (ShortcutCaptureStartFailure) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onFailure: onFailure)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.startMonitoring()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onCapture = onCapture
        context.coordinator.onFailure = onFailure
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stopMonitoring()
    }

    final class Coordinator {
        var onCapture: (CustomKeyboardShortcut) -> Void
        var onFailure: (ShortcutCaptureStartFailure) -> Void
        private var monitor: ShortcutCaptureMonitor?

        init(
            onCapture: @escaping (CustomKeyboardShortcut) -> Void,
            onFailure: @escaping (ShortcutCaptureStartFailure) -> Void
        ) {
            self.onCapture = onCapture
            self.onFailure = onFailure
        }

        func startMonitoring() {
            guard monitor == nil else { return }
            let capture = onCapture
            let monitor = ShortcutCaptureMonitor(onCapture: capture)
            self.monitor = monitor
            if case let .failure(failure) = monitor.start() {
                self.monitor = nil
                DispatchQueue.main.async { [weak self] in
                    self?.onFailure(failure)
                }
            }
        }

        func stopMonitoring() {
            monitor?.stop()
            monitor = nil
        }

        deinit {
            stopMonitoring()
        }
    }
}

enum CompatibilityButtonStyle {
    case standard
    case prominent
}

private enum SettingsVisualRenderingPolicy {
    static let isScreenshotHarness = ProcessInfo.processInfo.environment[
        "REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"
    ] != nil

    static var usesNativeGlass: Bool { !isScreenshotHarness }
}

private struct CompatibilityGlassContainer<Content: View>: View {
    let spacing: CGFloat
    private let content: Content

    init(spacing: CGFloat, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    @ViewBuilder
    var body: some View {
        if #available(macOS 26.0, *), SettingsVisualRenderingPolicy.usesNativeGlass {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

struct CompatibilityButtonStyleModifier: ViewModifier {
    let style: CompatibilityButtonStyle

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), SettingsVisualRenderingPolicy.usesNativeGlass {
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

private struct CompatibilityScrollEdgeEffectModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), SettingsVisualRenderingPolicy.usesNativeGlass {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

struct CompatibilityFocusEffectDisabledModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.focusEffectDisabled()
        } else {
            content
        }
    }
}

extension View {
    func compatibilityButtonStyle(_ style: CompatibilityButtonStyle) -> some View {
        modifier(CompatibilityButtonStyleModifier(style: style))
    }
}

private extension View {
    func compatibilityScrollEdgeEffect() -> some View {
        modifier(CompatibilityScrollEdgeEffectModifier())
    }

    func compatibilityFocusEffectDisabled() -> some View {
        modifier(CompatibilityFocusEffectDisabledModifier())
    }
}

private struct PageHeader: View {
    let title: String

    var body: some View {
        Text(title)
            // 设置窗口页头标题的唯一字号。
            .font(.system(size: 24, weight: .semibold))
    }
}

struct GlassPanel<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        if #available(macOS 26.0, *), SettingsVisualRenderingPolicy.usesNativeGlass {
            content
                .padding(16)
                .glassEffect(.regular, in: shape)
        } else if SettingsVisualRenderingPolicy.isScreenshotHarness {
            content
                .padding(16)
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(
                    shape.stroke(
                        Color(nsColor: .separatorColor).opacity(0.45),
                        lineWidth: 1
                    )
                )
        } else {
            content
                .padding(16)
                .background(.regularMaterial, in: shape)
                .overlay(
                    shape.stroke(
                        Color(nsColor: .separatorColor).opacity(0.45),
                        lineWidth: 1
                    )
                )
        }
    }
}

private struct ProfilePanel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.secondary.opacity(0.18))
            }
    }
}

private struct ShareCard: View {
    let url: URL
    @State private var copySucceeded: Bool?

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            QRCodeImageFrame(image: AppShareQRCode.image(for: url))

            VStack(alignment: .leading, spacing: 10) {
                QRCodeBadge()
                Text("share.card.title")
                    .font(.system(size: 15, weight: .semibold))
                Text("share.card.description")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(url.absoluteString)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
                Button {
                    copySucceeded = AppShareClipboard.copyToGeneralPasteboard(url)
                } label: {
                    Label("share.copy_action", systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityHint(Text("share.copy.accessibility_hint"))

                if let copySucceeded {
                    Label(
                        copySucceeded ? "share.copy_succeeded" : "share.copy_failed",
                        systemImage: copySucceeded
                            ? "checkmark.circle.fill"
                            : "exclamationmark.triangle.fill"
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(copySucceeded ? Color.green : Color.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct StatisticsRankingEntry: Identifiable {
    let title: String
    let count: UInt64

    var id: String { "\(title)-\(count)" }
}

struct StatisticsCalendarDay: Identifiable {
    let date: Date
    let buttonPressCount: UInt64
    let voiceDuration: TimeInterval
    let reflectionCount: Int

    static func recentDays(
        settings: AppSettings,
        endingAt date: Date = Date(),
        calendar: Calendar,
        records: [TranscriptRecord] = [],
        assets: [RecordingAssetManifest] = []
    ) -> [StatisticsCalendarDay] {
        // Use the same saved date keys and session deduplication as Reflections.
        let transcriptSessions = Set(records.map(\.sessionID))
        let entries = records.map(TranscriptHistoryEntry.transcript)
            + assets.filter { !transcriptSessions.contains($0.sessionID) }
                .map(TranscriptHistoryEntry.recording)
        let counts = Dictionary(grouping: entries, by: \.localDateKey).mapValues(\.count)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        // Keep the heatmap to the latest 26 weeks so each day remains readable.
        let buckets = settings.dailyUsageStatistics(endingAt: date, days: 26 * 7, calendar: calendar)
        return buckets.map {
            StatisticsCalendarDay(
                date: $0.startDate,
                buttonPressCount: $0.statistics.buttonPressCount,
                voiceDuration: $0.statistics.voiceDuration,
                reflectionCount: counts[formatter.string(from: $0.startDate), default: 0]
            )
        }
    }

    static func weekdaySymbols(firstDate: Date?, calendar: Calendar, locale: Locale) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let symbols = formatter.shortWeekdaySymbols ?? []
        guard let firstDate, symbols.count == 7 else { return symbols }
        let firstWeekday = calendar.component(.weekday, from: firstDate) - 1
        return (0..<7).map { symbols[(firstWeekday + $0) % 7] }
    }

    var id: String {
        String(date.timeIntervalSinceReferenceDate)
    }

    var intensity: Double {
        let buttonIntensity = min(Double(buttonPressCount) / 40, 1)
        let voiceIntensity = min(max(voiceDuration, 0) / 300, 1)
        return min(1, max(buttonIntensity, voiceIntensity))
    }
}

private struct ProfileMetricCard: View {
    let systemImage: String
    let title: String
    let value: String
    let unit: String?
    let tint: Color

    init(metric: ProfileMetric) {
        systemImage = metric.systemImage
        title = metric.title
        value = metric.value
        unit = metric.unit
        tint = .accentColor
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 42, height: 42)
                .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value)
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .allowsTightening(true)
                    if let unit, !unit.isEmpty {
                        Text(unit)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(tint)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.secondary.opacity(0.18))
        }
    }
}

private struct ProfileMetric: Identifiable {
    let id: String
    let systemImage: String
    let title: String
    let value: String
    let unit: String?
}

struct StatisticsHeatmapMetrics {
    static let spacing: CGFloat = 3
    static let weekdayLabelWidth: CGFloat = 30
    let cellSize: CGFloat
    let gridWidth: CGFloat
    let height: CGFloat

    init(width: CGFloat, columns: Int) {
        let columnCount = max(1, columns)
        let gaps = CGFloat(columnCount - 1) * Self.spacing
        let availableWidth = max(0, width - Self.weekdayLabelWidth - 8 - 6)
        cellSize = max(14, min(28, (availableWidth - gaps) / CGFloat(columnCount)))
        gridWidth = CGFloat(columnCount) * cellSize + gaps
        height = 18 + 8 + 7 * cellSize + 6 * Self.spacing
    }
}

private struct StatisticsHeatmapLayout: Layout {
    let columns: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 500
        return CGSize(width: width, height: StatisticsHeatmapMetrics(width: width, columns: columns).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                             proposal: ProposedViewSize(bounds.size))
    }
}

private struct StatisticsHeatmap: View {
    let days: [StatisticsCalendarDay]
    @Binding var selectedDate: Date?
    let localization: LocalizationStore

    private let cellSpacing = StatisticsHeatmapMetrics.spacing
    private let weekdayLabelWidth = StatisticsHeatmapMetrics.weekdayLabelWidth

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.locale = localization.locale
        return calendar
    }

    private var monthMarkers: [(column: Int, label: String)] {
        let formatter = DateFormatter()
        formatter.locale = localization.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMM")
        var markers: [(column: Int, label: String)] = []
        var seen = Set<String>()
        var nextAvailableColumn = 0
        for column in 0..<max(1, days.count / 7) {
            let columnDays = days.dropFirst(column * 7).prefix(7)
            guard let date = columnDays.first?.date else { continue }
            let key = formatter.string(from: date)
            guard seen.insert(key).inserted else { continue }
            let displayColumn = max(column, nextAvailableColumn)
            markers.append((displayColumn, key))
            nextAvailableColumn = displayColumn + 2
        }
        return markers
    }

    private var weekdayLabels: [String] {
        return StatisticsCalendarDay.weekdaySymbols(
            firstDate: days.first?.date, calendar: calendar, locale: localization.locale
        )
    }

    var body: some View {
        StatisticsHeatmapLayout(columns: max(1, days.count / 7)) {
            GeometryReader { proxy in
                let columnCount = max(1, days.count / 7)
                let metrics = StatisticsHeatmapMetrics(width: proxy.size.width, columns: columnCount)
                let cellSize = metrics.cellSize

                HStack(alignment: .top, spacing: 8) {
                    // Keep weekday labels visible when earlier columns scroll offscreen.
                    VStack(alignment: .leading, spacing: cellSpacing) {
                        ForEach(Array(weekdayLabels.enumerated()), id: \.offset) { _, label in
                            Text(label)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(width: weekdayLabelWidth, height: cellSize, alignment: .leading)
                        }
                    }
                    .padding(.top, 26)

                    ScrollViewReader { scrollProxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 8) {
                                ZStack(alignment: .topLeading) {
                                    ForEach(Array(monthMarkers.enumerated()), id: \.offset) { _, marker in
                                        Text(marker.label)
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                            .frame(width: 36, alignment: .leading)
                                            .offset(x: min(
                                                CGFloat(marker.column) * (cellSize + cellSpacing),
                                                metrics.gridWidth - 36
                                            ))
                                    }
                                }
                                .frame(width: metrics.gridWidth, height: 18, alignment: .leading)

                                VStack(alignment: .leading, spacing: cellSpacing) {
                                    ForEach(0..<7, id: \.self) { row in
                                        HStack(spacing: cellSpacing) {
                                            ForEach(0..<columnCount, id: \.self) { column in
                                                let index = column * 7 + row
                                                let day = days[index]
                                                Button {
                                                    selectedDate = day.date
                                                } label: {
                                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                                        .fill(fillColor(for: day))
                                                        .overlay {
                                                            if calendar.isDateInToday(day.date) {
                                                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                                                    .stroke(Color.accentColor, lineWidth: 1)
                                                            }
                                                        }
                                                        .frame(width: cellSize, height: cellSize)
                                                }
                                                .buttonStyle(.plain)
                                                .help(summary(for: day))
                                                .accessibilityLabel(summary(for: day))
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.trailing, 6)
                            .id("calendar-trailing")
                        }
                        .onAppear {
                            scrollProxy.scrollTo("calendar-trailing", anchor: .trailing)
                        }
                        .onChange(of: proxy.size.width) { _ in
                            scrollProxy.scrollTo("calendar-trailing", anchor: .trailing)
                        }
                        .onChange(of: days.last?.id) { _ in
                            scrollProxy.scrollTo("calendar-trailing", anchor: .trailing)
                        }
                    }
                }
            }
        }
    }

    private func summary(for day: StatisticsCalendarDay) -> String {
        let seconds = UsageStatisticsPresentation.wholeSeconds(day.voiceDuration)
        let duration = String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
        return String(
            format: localization.text("statistics.calendar.summary"),
            dateText(day.date), String(day.reflectionCount), String(day.buttonPressCount), duration
        )
    }

    private func fillColor(for day: StatisticsCalendarDay) -> Color {
        if day.intensity == 0 { return Color(nsColor: .separatorColor).opacity(0.28) }
        return Color.accentColor.opacity(0.22 + day.intensity * 0.78)
    }

    private func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = localization.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        return formatter.string(from: date)
    }
}

@MainActor
private enum ConfigurationFilePanel {
    static func exportURL(title: String, prompt: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.prompt = prompt
        panel.allowedFileTypes = [MacConfigurationBackup.fileExtension]
        panel.nameFieldStringValue = "clickmic-settings.\(MacConfigurationBackup.fileExtension)"
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func importURL(title: String, prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt
        panel.allowedFileTypes = [MacConfigurationBackup.fileExtension, "json"]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// 按型号目录给出的资源名加载图片。资源名来自 `VoiceRemoteCatalog`，不在这里硬编码。
private struct RemoteCatalogPhoto: View {
    let resourceName: String

    var body: some View {
        Group {
            if let url = Bundle.main.url(forResource: resourceName, withExtension: "png"),
               let photo = NSImage(contentsOf: url) {
                Image(nsImage: photo)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.quaternary)
                    .overlay {
                        Text("remote.photo.missing")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
            }
        }
    }
}

/// 型号目录里没有这个型号时的占位。
///
/// 关键：这里**不显示任何遥控器图片**。App 内置每款遥控器的图片与按键页，给未识别设备套上
/// 别款的图，界面就等于声称一台从未验证过的设备「已连接、能用」。
private struct UnrecognizedRemotePhoto: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(.quaternary)
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: "questionmark.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text("remote.device.model.unrecognized")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(8)
            }
    }
}

/// Turns the storage keys and application names in a `ConfigurationImportReport` into the
/// warning the button mapping page shows. Storage keys are an implementation detail, so they
/// are collapsed onto the settings a user recognizes; an unrecognized key still surfaces under
/// a generic item so a future importable key cannot be dropped silently — silence about dropped
/// entries is the exact defect this notice exists to close.
enum ConfigurationImportNoticeText {
    static let titleKey = "settings.import_notice.title"
    static let rejectedKey = "settings.import_notice.rejected"
    static let missingApplicationKey = "settings.import_notice.missing_app"
    static let nextStepKey = "settings.import_notice.next_step"
    static let separatorKey = "settings.import_notice.separator"
    static let buttonMappingItemKey = "settings.import_notice.item.button_mapping"
    static let customApplicationItemKey = "settings.import_notice.item.custom_application"
    static let audioDeviceItemKey = "settings.import_notice.item.audio_device"
    static let otherItemKey = "settings.import_notice.item.other"

    /// Fixed display order, so the sentence reads the same no matter which order the import
    /// happened to reject entries in.
    private static let itemKeyOrder = [
        buttonMappingItemKey,
        customApplicationItemKey,
        audioDeviceItemKey,
        otherItemKey,
    ]

    private static let itemKeysByStorageKey: [String: String] = [
        "buttonBindings": buttonMappingItemKey,
        "buttonShortcuts": buttonMappingItemKey,
        "buttonApplicationProfileIDs": buttonMappingItemKey,
        "secondaryButtonBindings": buttonMappingItemKey,
        "buttonRapidPressEnabled": buttonMappingItemKey,
        "customApplicationProfiles": customApplicationItemKey,
        "selectedAudioDeviceUID": audioDeviceItemKey,
    ]

    /// Deduplicated, order-stable localization keys naming what was skipped.
    static func affectedItemKeys(for storageKeys: [String]) -> [String] {
        let matched = Set(storageKeys.map { itemKeysByStorageKey[$0] ?? otherItemKey })
        return itemKeyOrder.filter(matched.contains)
    }

    static func rejectedSummary(
        for storageKeys: [String],
        localize: (String) -> String
    ) -> String? {
        let itemKeys = affectedItemKeys(for: storageKeys)
        guard !itemKeys.isEmpty else { return nil }
        let list = itemKeys.map(localize).joined(separator: localize(separatorKey))
        return String(format: localize(rejectedKey), list)
    }

    /// Names come from the imported file, so they are only ever displayed, never resolved.
    static func missingApplicationSummary(
        for applicationNames: [String],
        localize: (String) -> String
    ) -> String? {
        guard !applicationNames.isEmpty else { return nil }
        return String(
            format: localize(missingApplicationKey),
            applicationNames.joined(separator: localize(separatorKey))
        )
    }
}
