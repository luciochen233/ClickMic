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

enum SettingsPermissionKind: CaseIterable {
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

    /// 三行设备卡的固定尺寸，自然高度为 `72`。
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
    case basicKeys
    case customShortcuts
    case systemAndMedia
    case custom
    case applications
    case mouse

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

    /// 自定义按键紧接基础按键。
    static func visibleCases() -> [Self] {
        [
            .all, .basicKeys, .customShortcuts, .systemAndMedia, .custom,
            .applications, .mouse,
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
        }
    }

    func includes(_ category: ButtonActionCategory) -> Bool {
        switch self {
        case .all:
            return true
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let setDockIconVisible: (Bool) -> Void
    private let setStatusBarIconVisible: (Bool) -> Void
    private let syncEntryPointVisibility: () -> Void
    private let appIconCatalog: AppIconCatalog
    private let minimumContentSize: CGSize
    private let initialShortcutPickerShowsKeyboard: Bool
    private let initialMappingScrollsToGestureTiming: Bool
    private let opensShareCard: Bool
    private let opensMoreOptions: Bool
    /// Replaces the permissions of this Mac, so that a screenshot can show either state.
    private let screenshotGrantedPermissions: Set<SettingsPermissionKind>?

    @State private var selectedSection: SettingsSection
    @State private var isMappingVoiceKeySelected: Bool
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
    /// 用户选择「保持单次」后，同一按键/触发器的引导不再反复出现。
    @State private var dismissedMouseHoldGuidance: Set<String> = []
    @State private var gestureTimingDraft = RemoteButtonGestureTiming()
    @State private var gestureTimingDraftModel: XiaomiRemoteModel?
    @State private var gestureTimingSaveConfirmed = false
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
    @State private var showsFullRankings = false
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
        initialMappingVoiceKeySelected: Bool = false,
        initialConfigurationDropTargeted: Bool = false,
        initialMoreOptionsOpen: Bool = false,
        screenshotGrantedPermissions: Set<SettingsPermissionKind>? = nil,
        minimumContentSize: CGSize = LiquidGlass.minimumContentSize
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
        opensShareCard = initialShareSection == .statistics
        opensMoreOptions = initialMoreOptionsOpen
        if initialMoreOptionsOpen {
            _showsFullRankings = State(initialValue: true)
            _selectedStatisticsDate = State(initialValue: StatisticsCalendarDay.recentDays(
                settings: model.settings,
                calendar: StatisticsCalendarDay.calendar
            ).last?.date)
        }
        self.screenshotGrantedPermissions = screenshotGrantedPermissions
        _applicationDetailProfileID = State(
            initialValue: initialMoreOptionsOpen ? model.settings.customApplicationProfiles.first?.id : nil
        )
        _isMappingVoiceKeySelected = State(initialValue: initialMappingVoiceKeySelected)
        _mappingEditingTarget = State(
            initialValue: initialMappingHoldEditingButton == nil ? initialMappingEditingButton.map {
                ShortcutEditingTarget(button: $0, trigger: .singleClick)
            } : nil
        )
        _mappingPageStateDeviceID = State(initialValue: model.settings.selectedRemoteProfileID)
        _mappingHoldEditingButton = State(initialValue: initialMappingHoldEditingButton)
        _isConfigurationDropTargeted = State(initialValue: initialConfigurationDropTargeted)
    }

    private var actionFeedbackLevel: Binding<ActionFeedbackLevel> {
        Binding(
            get: { settings.actionFeedbackLevel },
            set: { level in
                settings.actionFeedbackLevel = level
                if level == .off {
                    Task { @MainActor in
                        ActionFeedbackCenter.shared.dismiss()
                    }
                }
            }
        )
    }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                sidebar
                    .padding(.top, LiquidGlass.titleBarHeight - LiquidGlass.layerInset)
                    .frame(width: sidebarWidth)
                    .background { Color.clear.floatingGlass() }
                    .padding([.top, .leading, .bottom], LiquidGlass.layerInset)
                    // Above the page, so that nothing on the page covers its shadow.
                    .zIndex(1)
                selectedPage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // The same with and without a title bar, so that nothing moves in full screen.
            .ignoresSafeArea(.container, edges: .top)
        }
        .background(Color(nsColor: .controlBackgroundColor).ignoresSafeArea())
        .textLanguage(localization.locale)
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
            stopShortcutCapture()
            model.setMappingPageVisible(section == .mapping)
            // The result of an export or import has been seen once the page is left.
            if SettingsPageBehavior.visibleSection(for: section) != .about { configurationStatus = nil }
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
            .padding(.top, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 67, alignment: .topLeading)
            .accessibilityElement(children: .combine)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(visibleSections.filter { $0 != .statistics }) { section in
                        sidebarButton(section)
                    }
                }
            }
            sidebarRemoteBox
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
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
            voiceInputPage
        case .mapping:
            if let keyboard = settings.keyboards.selected {
                KeyboardMappingPage(keyboard: keyboard, keyboards: model.keyboards) { selectSidebarSection(.about) }
            } else {
                mappingPage
            }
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

    /// The title stays, everything else scrolls away under it. A notice stays too, below the title.
    private func settingsPage<Trailing: View, Notice: View, Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() },
        @ViewBuilder notice: () -> Notice = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                content()
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding([.horizontal, .bottom], 22)
        }
        .pageBar {
            VStack(spacing: 0) {
                PageHeader(title: title, trailing: trailing)
                notice()
                    .padding(.horizontal, 22)
                    .padding(.bottom, 10)
            }
        }
    }

    private var connectionPage: some View {
        settingsPage(
            title: localization.text("connection.page.title"),
            subtitle: localization.text("connection.page.subtitle")
        ) {
            VStack(spacing: 14) {
                connectionDevicePanel
                if !settings.isUsedWithoutRemote { devicesPanel }
                KeyboardDevicesPanel(keyboards: model.keyboards, settings: settings) { selectSidebarSection(.mapping) }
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

    // MARK: The remote and its status

    /// The remote this page is about. Nil until one has been connected.
    private var connectionProfile: RemoteDeviceProfile? {
        settings.selectedRemoteProfile.flatMap { profile in
            profile.bluetoothIdentifier != nil || profile.hidFingerprint != nil ? profile : nil
        }
    }

    private var connectionDevicePanel: some View {
        let profile = connectionProfile
        let connected = profile.map { model.isRemoteConnected($0.id) } ?? false
        return ContentCard {
            HStack(alignment: .top, spacing: 26) {
                connectionStage(profile, connected: connected)
                    .frame(width: 212)
                VStack(alignment: .leading, spacing: 16) {
                    if let profile, connected {
                        SettledRemoteStatus(
                            observed: model.remoteCardStatus(for: profile),
                            displayOverride: model.remoteCardStatusDisplayOverride(for: profile.id),
                            settlesTransientStatus: !LiquidGlass.isDrawingPictures
                        ) { display in
                            connectionStatus(connectedSummary(profile, display: display))
                        }
                        .id(profile.id)
                    } else {
                        connectionStatus(disconnectedSummary(profile))
                    }
                    if showsConnectedRemoteSelector { remoteDeviceSelector }
                    Divider()
                    connectionVoiceSettings
                }
                .frame(maxWidth: 640, alignment: .topLeading)
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Several remotes can be connected at the same time; the page shows one of them.
    private var showsConnectedRemoteSelector: Bool {
        let connected = settings.remoteDeviceProfiles.filter { model.isRemoteConnected($0.id) }
        return connected.contains { $0.id != connectionProfile?.id }
    }

    private func connectionStage(_ profile: RemoteDeviceProfile?, connected: Bool) -> some View {
        VStack(spacing: 10) {
            connectionRemotePicture(profile, connected: connected)
            if let profile {
                VStack(spacing: 3) {
                    // The placeholder of an unrecognized remote already says what it is.
                    if !(connected && !VoiceRemoteCatalog.contains(profile.model)) {
                        Text(remoteModelName(profile))
                            .font(.system(size: 13, weight: .medium))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        if let name = model.systemDeviceName(for: profile) {
                            Text(name).lineLimit(1).truncationMode(.tail)
                        }
                        if connected, model.batteryLevel(for: profile.id) != nil || model.powerState(for: profile.id) != nil {
                            RemoteBatteryLabel(
                                level: model.batteryLevel(for: profile.id),
                                powerState: model.powerState(for: profile.id)
                            )
                            .fixedSize()
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Only a model from the catalog has a picture. Any picture would claim that the remote is supported.
    @ViewBuilder
    private func connectionRemotePicture(_ profile: RemoteDeviceProfile?, connected: Bool) -> some View {
        let isRecognized = profile.map { VoiceRemoteCatalog.contains($0.model) } ?? false
        if isRecognized, let remote = RemoteModelLibrary.shared.remote(for: profile?.model) {
            RemoteModelView(
                remote: remote,
                pressed: connected ? heldRemoteKeys : []
            )
            .frame(height: 360)
            .opacity(connected ? 1 : 0.4)
            .accessibilityHidden(true)
        } else if connected, !isRecognized {
            UnrecognizedRemotePhoto()
                .frame(width: 116, height: 300)
                .padding(.vertical, 12)
        } else {
            Image(systemName: settings.isUsedWithoutRemote ? "mic.fill" : "appletvremote.gen4.fill")
                .font(.system(size: 46, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 132, height: 132)
                .background(Color.primary.opacity(0.045), in: Circle())
                .padding(.vertical, 40)
                .accessibilityHidden(true)
        }
    }

    /// The keys that are held down on the real remote right now.
    private var heldRemoteKeys: Set<RemoteModelKey> {
        var keys = Set(model.activeRemoteButtons.map { RemoteModelKey($0) })
        if model.isStreaming { keys.insert(.voice) }
        return keys
    }

    private func connectedSummary(
        _ profile: RemoteDeviceProfile, display: RemoteDeviceCardStatusDisplay
    ) -> ConnectionSummary {
        .connected(
            display,
            isRecognized: VoiceRemoteCatalog.contains(profile.model),
            isStreaming: model.isStreaming,
            voiceButton: model.voiceShortcutStatus,
            voiceKeyWarning: model.voiceKeyCompatibilityWarning,
            hasPermissions: inputMonitoringGranted && accessibilityGranted,
            outputHasProblem: outputDeviceHasProblem,
            canRecoverVoice: model.remoteCardCanRecoverAudio(for: profile, status: display.status),
            needsLanguage: model.needsSpeechLanguage
        )
    }

    private func disconnectedSummary(_ profile: RemoteDeviceProfile?) -> ConnectionSummary {
        .disconnected(
            isUsedWithoutRemote: settings.isUsedWithoutRemote,
            bluetoothBlock: model.bluetoothConnectionBlock,
            connectionStatus: model.connectionStatus,
            recovery: profile.map { model.remoteCardStatus(for: $0, history: true) },
            isSearching: model.remoteDiscoveryIsActive
        )
    }

    private func connectionStatus(_ summary: ConnectionSummary) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                switch summary.tone {
                case .good: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .problem: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .neutral: Image(systemName: "circle.dashed").foregroundStyle(.secondary)
                case .busy: ProgressView().controlSize(.small)
                }
            }
            .font(.system(size: 17, weight: .medium))
            .frame(width: 24, height: 20)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(summary.title.text(using: localization))
                    .font(.system(size: 15, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let detail = summary.detail {
                    Text(detail.text(using: localization))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let fix = summary.fix {
                    connectionFixButton(fix).padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func connectionFixButton(_ fix: ConnectionSummary.Fix) -> some View {
        switch fix {
        case .addRemote:
            // A search alone would skip the permissions and tests that a remote needs.
            Button("connection.no_remote.add") {
                restartSetupForNewRemote(source: "no_remote_panel")
            }
            .compatibilityButtonStyle(.standard)
            .accessibilityIdentifier("connection-add-first-remote")
        case .openBluetoothSettings:
            Button("connection.history.open_bluetooth") { model.openBluetoothPrivacySettings() }
                .compatibilityButtonStyle(.prominent)
        case .connect:
            Button("connection.history.connect") { model.reconnect() }
                .compatibilityButtonStyle(.prominent)
                .disabled(connectionProfile.map { !model.canConnectRemoteProfile($0.id) } ?? false)
        case .cancelConnect:
            Button("connection.history.cancel") {
                if let profile = connectionProfile { model.cancelRemoteConnection(profile.id) }
            }
            .compatibilityButtonStyle(.standard)
        case .find:
            Button("connection.history.find") { model.findRemoteDevices() }
                .compatibilityButtonStyle(.prominent)
        case .cancelSearch:
            Button("connection.history.cancel") { model.cancelRemoteDiscovery() }
                .compatibilityButtonStyle(.standard)
        case .recoverVoice:
            Button("remote.card.recover_voice.help") { model.recoverRemoteVoiceAudio() }
                .compatibilityButtonStyle(.prominent)
                .disabled(model.isStreaming || model.isRemoteVoiceRecoveryInFlight)
        case .recheckVoiceKey:
            Button("connection.voice_key_compatibility.recheck") { model.recheckRemoteInput() }
                .compatibilityButtonStyle(.prominent)
        case .recheck:
            Button("connection.summary.check_again") { model.recheckRemoteInput() }
                .compatibilityButtonStyle(.prominent)
        case .allowAccessibility:
            Button("permission.action.open_settings") { model.requestAccessibilityPermission() }
                .compatibilityButtonStyle(.prominent)
        case .showPermissions:
            Button("connection.summary.show_permissions") { selectedSection = .permissions }
                .compatibilityButtonStyle(.prominent)
        case .openVoiceTyping:
            Button("button_mapping.voice_button.open", action: openVoiceInputSettings)
                .compatibilityButtonStyle(.prominent)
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

    /// Other remotes: one more to set up, and those that are not connected now.
    private var devicesPanel: some View {
        let others = previouslyConnectedProfiles.filter {
            !model.isRemoteConnected($0.id) && $0.id != connectionProfile?.id
        }
        return ContentCard {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    restartSetupForNewRemote(source: "connection_page")
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("connection.devices.new.title")
                                .font(.system(size: 13, weight: .medium))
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
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        isNewDeviceRowHovered ? Color.primary.opacity(0.045) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(-6)
                .onHover { isNewDeviceRowHovered = $0 }
                .accessibilityIdentifier("connection-connect-new-device")
                .accessibilityLabel(Text("connection.devices.new.title"))
                .accessibilityHint(Text("connection.devices.new.detail"))

                if !others.isEmpty {
                    let isDisconnected = model.connectedRemoteProfileIDs.isEmpty
                    Divider()
                    MoreOptions(
                        localization.text("connection.history.title"),
                        summary: "\(others.count)",
                        // Without a connection, another remote may be the one in the user's hand.
                        isOpen: isDisconnected || opensMoreOptions
                    ) {
                        LazyVGrid(
                            columns: [GridItem(
                                .adaptive(minimum: SettingsPageBehavior.mappingRemoteCardWidth), spacing: 10,
                                alignment: .leading
                            )],
                            alignment: .leading, spacing: 10
                        ) {
                            ForEach(others) { profile in
                                remoteDeviceCard(profile, history: true)
                            }
                        }
                    }
                    .id(isDisconnected)
                }
            }
        }
    }

    // MARK: Microphone and output

    /// The two choices that matter stay in sight, together with anything that is wrong. The rest opens on request.
    private var connectionVoiceSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            microphoneRow
            microphoneProblems
            if model.needsVirtualMicrophone {
                outputDeviceRow
                if !model.hasCompatibleVoiceOutputDevice {
                    connectionNotice(localization.text("audio.compatibility.missing_notice")) {
                        virtualMicrophoneSteps(offersRefresh: true)
                    }
                } else if outputDeviceHasProblem {
                    connectionNotice(model.audioStatus.text(using: localization)) {
                        Button("audio.action.refresh_devices") { model.refreshAudioDevices() }
                            .compatibilityButtonStyle(.standard)
                    }
                }
            }
            Divider()
            MoreOptions(
                localization.text("connection.more.title"), summary: moreVoiceSettingsSummary, isOpen: opensMoreOptions
            ) {
                moreVoiceSettings
            }
        }
    }

    private var moreVoiceSettingsSummary: String? {
        guard model.needsVirtualMicrophone else { return nil }
        let backupMode = localization.text(backupMicrophoneModeKey(model.backupMicrophoneMode))
        guard !settings.levelsMicrophones else {
            return String(format: localization.text("connection.more.summary.automatic_level"), backupMode)
        }
        return String(
            format: localization.text("connection.more.summary"),
            localization.percent(Int(settings.outputVolumePercent.rounded())), backupMode
        )
    }

    private var outputDeviceHasProblem: Bool {
        guard model.needsVirtualMicrophone else { return false }
        let status = model.audioStatus.key
        return status == "audio.output.none_selected" || status.contains("failed") || status.contains("unavailable")
    }

    private func connectionNotice<Fix: View>(_ text: String, @ViewBuilder fix: () -> Fix) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(text).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.orange)
            fix()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var backupMicrophoneIsHeard: Bool {
        model.macMicrophoneState == .recording || model.backupMicrophoneStatus == .live
    }

    @ViewBuilder
    private var microphoneRow: some View {
        if settings.isUsedWithoutRemote {
            SettingRow(
                localization.text("audio.mac_microphone.input"),
                detail: localization.text("audio.mac_microphone.input.detail"), symbol: "mic.fill"
            ) { macMicrophonePicker }
            microphoneSpeakRow.padding(.leading, 36)
        } else {
            let backup = model.macMicrophoneSelectedDevice?.name
            SettingRow(
                localization.text("audio.mac_microphone.input"), detail: backup.map(backupMicrophoneSummary),
                symbol: "mic.fill"
            ) {
                HStack(spacing: 10) {
                    Text(backupMicrophoneIsHeard
                        ? backup ?? localization.text("audio.mac_microphone.fallback")
                        : localization.text("audio.mac_microphone.current.remote"))
                        .font(.system(size: 13))
                        .foregroundStyle(
                            backupMicrophoneIsHeard || !model.connectedRemoteProfileIDs.isEmpty
                                ? Color.primary : Color.secondary
                        )
                        .lineLimit(1)
                    if model.backupMicrophoneMode == .manual, model.macMicrophoneEnabled {
                        macMicrophoneButton(title: localization.text("audio.mac_microphone.stop.short"))
                    }
                }
            }
        }
    }

    private func backupMicrophoneSummary(_ name: String) -> String {
        let backup = String(format: localization.text("audio.mac_microphone.backup"), name)
        guard let status = microphoneStatusKey else { return backup }
        // While the backup is heard, the row already shows its name.
        if backupMicrophoneIsHeard { return localization.text(status) }
        return "\(backup) · \(localization.text(status))"
    }

    /// Nil while the microphone of this Mac is simply not in use.
    private var microphoneStatusKey: String? {
        guard model.backupMicrophoneMode == .manual else { return model.backupMicrophoneStatus.statusKey }
        let state = model.macMicrophoneState
        return state == .armed || state.isActive ? state.statusKey : nil
    }

    private var macMicrophonePicker: some View {
        Picker("audio.mac_microphone.input", selection: Binding(
            get: { model.macMicrophoneSelectedDevice?.uid ?? model.macMicrophoneDevices.first?.uid ?? "" },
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
        .frame(width: 214)
        .disabled(model.macMicrophoneDevices.isEmpty || model.macMicrophoneEnabled)
        .help(model.macMicrophoneSelectedDevice?.name ?? "")
    }

    /// Starts and stops the microphone of this Mac by hand, and says what it is doing.
    @ViewBuilder
    private var microphoneSpeakRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if model.backupMicrophoneMode == .manual, model.macMicrophoneSelectedDeviceIsReady {
                    macMicrophoneButton(title: model.macMicrophoneButtonTitle(using: localization))
                }
                HStack(spacing: 5) {
                    Circle()
                        .fill(backupMicrophoneIsHeard ? Color.green : Color.secondary)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(LocalizedStringKey(microphoneStatusKey ?? "audio.mac_microphone.idle"))
                        .foregroundStyle(backupMicrophoneIsHeard ? Color.green : Color.secondary)
                }
                .fixedSize()
            }
            if model.backupMicrophoneMode == .manual {
                HStack(spacing: 8) {
                    Text("audio.mac_microphone.voice_key")
                    Text(LocalizedStringKey(settings.voiceKeyMode.localizationKey)).foregroundStyle(.primary)
                    Text(model.macMicrophoneVoiceGesture == .hold
                        ? "audio.mac_microphone.voice_hold" : "audio.mac_microphone.voice_toggle")
                }
                .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
    }

    private func macMicrophoneButton(title: String) -> some View {
        Button {
            model.toggleMacMicrophone(from: .connectionPage)
        } label: {
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(model.macMicrophoneEnabled ? Color.red : Color.primary)
        }
        .compatibilityButtonStyle(.standard)
        .help(settings.isUsedWithoutRemote ? "" : localization.text("audio.mac_microphone.help"))
        .accessibilityLabel(model.macMicrophoneButtonTitle(using: localization))
        .accessibilityHint(Text("audio.mac_microphone.help"))
        .disabled(model.macMicrophoneState == .stopping)
    }

    @ViewBuilder
    private var microphoneProblems: some View {
        if case let .failed(failure) = model.backupMicrophoneStatus { microphoneNotice(failure) }
        if case let .failed(failure) = model.macMicrophoneState { microphoneNotice(failure) }
    }

    private func microphoneNotice(_ failure: MacMicrophoneFailure) -> some View {
        let pane: String?
        switch failure {
        case .permission: pane = "Privacy_Microphone"
        case .inputMonitoring: pane = "Privacy_ListenEvent"
        case .accessibility: pane = "Privacy_Accessibility"
        default: pane = nil
        }
        return connectionNotice(localization.text("audio.mac_microphone.error.\(failure.rawValue)")) {
            if let pane {
                Button("permission.action.open_settings") {
                    openSettingsURL("x-apple.systempreferences:com.apple.preference.security?\(pane)")
                }
                .compatibilityButtonStyle(.standard)
            }
        }
    }

    private var outputDeviceRow: some View {
        SettingRow(
            localization.text("audio.output.title"), detail: localization.text("audio.output.detail"),
            symbol: "waveform"
        ) {
            Picker("audio.output.title", selection: Binding(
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
            .frame(width: 214)
            .disabled(model.macMicrophoneState.isActive)
        }
    }

    private func virtualMicrophoneSteps(offersRefresh: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("audio.virtual_mic.guide.install")
                Text("audio.virtual_mic.guide.refresh")
                Text("audio.virtual_mic.guide.select")
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if offersRefresh {
                    Button("audio.action.refresh_devices") { model.refreshAudioDevices() }
                        .compatibilityButtonStyle(.standard)
                }
                Link(destination: AppLinks.virtualMicrophoneGuide) {
                    Label("audio.virtual_mic.guide.download", systemImage: "arrow.up.right.square")
                }
            }
        }
        .font(.system(size: 12))
    }

    private var moreVoiceSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !settings.isUsedWithoutRemote {
                SettingRow(
                    localization.text("audio.mac_microphone.fallback"),
                    detail: localization.text("audio.mac_microphone.input.detail")
                ) { macMicrophonePicker }
                microphoneSpeakRow
            }
            if model.needsVirtualMicrophone {
                SettingRow(
                    localization.text("audio.backup_microphone.mode"),
                    detail: localization.text(backupMicrophoneHelpKey)
                ) {
                    Picker("audio.backup_microphone.mode", selection: Binding(
                        get: { settings.backupMicrophoneMode },
                        set: { model.setBackupMicrophoneMode($0) }
                    )) {
                        ForEach(BackupMicrophoneMode.allCases, id: \.self) { mode in
                            Text(LocalizedStringKey(backupMicrophoneModeKey(mode))).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 214)
                }
            }
            if model.needsVirtualMicrophone || !settings.isUsedWithoutRemote { Divider() }
            SettingRow(
                localization.text("audio.automatic_level.title"),
                detail: localization.text("audio.automatic_level.help")
            ) {
                Toggle("audio.automatic_level.title", isOn: Binding(
                    get: { settings.levelsMicrophones },
                    set: { model.setLevelsMicrophones($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("audio.automatic-level")
            }
            // Everything comes out equally loud, so there is nothing to turn up.
            if model.needsVirtualMicrophone, !settings.levelsMicrophones {
                VStack(alignment: .leading, spacing: 6) {
                    OutputVolumeSlider(settings: settings, model: model)
                    Text("audio.volume.help")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.needsVirtualMicrophone || !settings.isUsedWithoutRemote { Divider() }
            VStack(alignment: .leading, spacing: 0) {
                if !settings.isUsedWithoutRemote {
                    SettingRow(
                        localization.text("connection.voice_button.title"),
                        detail: model.voiceShortcutStatus.text(using: localization)
                    ) { EmptyView() }
                }
                if model.needsVirtualMicrophone {
                    SettingRow(
                        localization.text("audio.status.title"), detail: model.audioStatus.text(using: localization)
                    ) {
                        Button("audio.action.refresh_devices") { model.refreshAudioDevices() }
                            .compatibilityButtonStyle(.standard)
                    }
                }
            }
            if model.needsVirtualMicrophone, model.hasCompatibleVoiceOutputDevice {
                VStack(alignment: .leading, spacing: 8) {
                    Text("audio.virtual_mic.guide.title").font(.system(size: 13, weight: .medium))
                    virtualMicrophoneSteps(offersRefresh: false)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if model.needsVirtualMicrophone {
                VStack(alignment: .leading, spacing: 6) {
                    if !model.usesBuiltInVoiceTyping { Text("connection.voice_key_mode.input_method_hint") }
                    Text("audio.output.privacy_help")
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func backupMicrophoneModeKey(_ mode: BackupMicrophoneMode) -> String {
        "audio.backup_microphone.mode.\(mode.rawValue)"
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
        isMappingVoiceKeySelected = false
    }

    private var voiceInputPage: some View {
        settingsPage(
            title: localization.text("voice_input.title"),
            subtitle: localization.text("voice_input.subtitle")
        ) {
            VoiceInputSettingsView(model: model, settings: settings) {
                selectedSection = .connection
            }
        }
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

    /// Without a remote there are no actions to miss. Adding the first remote turns the switch on.
    private var isMappingOffNoticeNeeded: Bool {
        !settings.customMappingEnabled && !settings.isUsedWithoutRemote
    }

    /// The switch itself is on the Settings page.
    private var mappingOffNotice: some View {
        Button { selectSidebarSection(.about) } label: {
            Label(localization.text("button_mapping.remote.off"), systemImage: "exclamationmark.circle")
                .font(.system(size: 13))
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.link)
    }

    /// The key whose settings are shown. Nil while all buttons are shown.
    private var selectedMappingKey: RemoteModelKey? {
        guard mappingInteractionBelongsToSelectedRemote else { return nil }
        if let button = mappingEditingTarget?.button ?? mappingHoldEditingButton { return RemoteModelKey(button) }
        return isMappingVoiceKeySelected ? .voice : nil
    }

    private var selectedMappingSlot: MappingSlot? {
        mappingEditingTarget.map { .press($0.trigger) } ?? (mappingHoldEditingButton == nil ? nil : .hold)
    }

    /// A click on a key of the remote opens its settings. A second click goes back to all buttons.
    private func selectMappingKey(_ key: RemoteModelKey) {
        if key == selectedMappingKey {
            showAllMappingButtons()
        } else if let button = key.button {
            editMapping(button, trigger: .singleClick)
        } else {
            closeMappingEditor()
            isMappingVoiceKeySelected = true
        }
    }

    private func editMappingSlot(_ slot: MappingSlot, of button: RemoteButton) {
        switch slot {
        case let .press(trigger): editMapping(button, trigger: trigger)
        case .hold: editMappingHold(button)
        }
    }

    private func editMapping(_ button: RemoteButton, trigger: ButtonTrigger) {
        mappingPageStateDeviceID = settings.selectedRemoteProfileID
        isMappingVoiceKeySelected = false
        mappingActionFilter = mappingFilterForConfiguredAction(button: button, trigger: trigger)
        // 重复点同一颗键时 mappingEditingTarget 不变，光靠 onChange 不会再滚，
        // 所以每次都单独发一次滚动请求。
        mappingFilterScrollRequest &+= 1
        // 点按键只打开它的动作编辑器；按住是独立分类，不能连带展开。
        mappingHoldEditingButton = nil
        mappingEditingTarget = ShortcutEditingTarget(button: button, trigger: trigger)
        stopShortcutCapture()
    }

    /// A recorder keeps the keyboard to itself, so it must not outlive the place where it was started.
    private func stopShortcutCapture() {
        shortcutCaptureTarget = nil
        applicationShortcutCaptureProfileID = nil
    }

    private func editMappingHold(_ button: RemoteButton) {
        mappingPageStateDeviceID = settings.selectedRemoteProfileID
        isMappingVoiceKeySelected = false
        mappingEditingTarget = nil
        stopShortcutCapture()
        mappingHoldEditingButton = button
        requestMappingEditorScroll()
    }

    private func closeMappingEditor() {
        mappingPageStateDeviceID = settings.selectedRemoteProfileID
        isMappingVoiceKeySelected = false
        mappingEditingTarget = nil
        mappingHoldEditingButton = nil
        stopShortcutCapture()
    }

    private func showAllMappingButtons() {
        closeMappingEditor()
        settings.showsAllButtonSettings = true
    }

    /// Leaves the remote alone on the page.
    private func closeMappingLayer() {
        closeMappingEditor()
        settings.showsAllButtonSettings = false
    }

    private var mappingPage: some View {
        mappingRemoteAndSettings
            .id(settings.selectedRemoteProfileID)
        .onChange(of: settings.selectedRemoteProfile?.model) { _ in
            model.cancelButtonGestureLearning(reason: "remote_model_changed")
            loadGestureTimingDraft()
        }
        .onAppear { loadGestureTimingDraft() }
        .onChange(of: mappingEditingTarget?.id) { _ in mappingActionSave = .init() }
        .onChange(of: mappingHoldEditingButton?.rawValue) { _ in clearMappingHoldFeedbackForChangedButton() }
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

    // MARK: The remote, and what its buttons do

    @ViewBuilder
    private var mappingRemoteAndSettings: some View {
        if let remote = RemoteModelLibrary.shared.remote(for: settings.selectedRemoteProfile?.model) {
            mappingNextTo(remote)
        } else {
            mappingWithoutRemote
        }
    }

    /// Without a 3D remote the settings have the whole page. There is nothing behind them, so they cannot be closed.
    private var mappingWithoutRemote: some View {
        let selected = selectedMappingKey
        return VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: localization.text("button_mapping.page.title")) {
                if isMappingOffNoticeNeeded { mappingOffNotice }
            }
            mappingLayer(selected, canClose: false)
                .padding([.horizontal, .bottom], LiquidGlass.layerInset)
        }
        .onExitCommand {
            guard shortcutCaptureTarget == nil, applicationShortcutCaptureProfileID == nil, selected != nil else { return }
            showAllMappingButtons()
        }
    }

    /// The remote is always there. The settings of one button, or of all of them, are a layer above the page.
    private func mappingNextTo(_ remote: RemoteModelAsset) -> some View {
        let selected = selectedMappingKey
        let isLayerShown = selected != nil || settings.showsAllButtonSettings
        return GeometryReader { geometry in
            let remoteWidth = min(320, max(236, geometry.size.width * 0.26))
            let layerWidth = geometry.size.width - remoteWidth
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    PageHeader(title: localization.text("button_mapping.page.title")) {
                        if !isLayerShown {
                            Button(action: showAllMappingButtons) {
                                Label(localization.text("button_mapping.all.title"), systemImage: "list.bullet")
                            }
                            .compatibilityButtonStyle(.standard)
                            .controlSize(.large)
                            .accessibilityIdentifier("mapping-all-open")
                            .transition(.opacity)
                        }
                    }

                    VStack(spacing: 6) {
                        RemoteModelView(
                            remote: remote,
                            selected: selected,
                            pressed: pressedMappingKeys,
                            label: mappingKeyLabel,
                            onSelect: selectMappingKey
                        )
                        .accessibilityIdentifier("remote-model")
                        mappingRemoteCaption(isEditing: selected != nil)
                    }
                    .padding(.bottom, 14)
                    .frame(width: remoteWidth)
                    // Its size stays the same, so it only has to move.
                    .offset(x: isLayerShown ? 0 : (geometry.size.width - remoteWidth) / 2)
                }
                if isLayerShown {
                    mappingLayer(selected, canClose: true)
                        .padding([.trailing, .bottom], LiquidGlass.layerInset)
                        .frame(width: layerWidth)
                        .padding(.top, LiquidGlass.layerInset)
                        .offset(x: remoteWidth)
                        // Far enough to take its shadow along.
                        .transition(reduceMotion ? .opacity : .offset(x: layerWidth + 40))
                }
            }
            .animation(mappingMotion, value: isLayerShown)
        }
        .onExitCommand {
            guard shortcutCaptureTarget == nil, applicationShortcutCaptureProfileID == nil else { return }
            // One step back at a time.
            if selected != nil { showAllMappingButtons() } else { closeMappingLayer() }
        }
    }

    private var mappingMotion: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.38, dampingFraction: 0.9)
    }

    /// One layer for one button and for all of them: the same place, the same header, the same way to close it.
    private func mappingLayer(_ selected: RemoteModelKey?, canClose: Bool) -> some View {
        // All buttons are one step to the left of a single one.
        let step: CGFloat = reduceMotion ? 0 : 36
        return VStack(spacing: 0) {
            // Without a way to close it, the page title already says what the table is.
            if canClose || selected != nil { mappingLayerHeader(selected, canClose: canClose) }
            ZStack(alignment: .topLeading) {
                if let selected {
                    mappingKeyPanel(selected)
                        .id(selected)
                        .transition(.step(by: step))
                } else {
                    mappingOverview
                        .transition(.step(by: -step))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .floatingGlass()
        .animation(mappingMotion, value: selected)
    }

    private func mappingLayerHeader(_ selected: RemoteModelKey?, canClose: Bool) -> some View {
        let title = selected.map { mappingKeyLabel($0).title } ?? localization.text("button_mapping.all.title")
        return HStack(spacing: 10) {
            if selected != nil {
                LayerButton(
                    title: localization.text("button_mapping.all.back"), symbol: "chevron.left",
                    action: showAllMappingButtons
                )
                .accessibilityIdentifier("mapping-panel-back")
                .transition(.opacity)
            }
            HStack(spacing: 8) {
                Image(systemName: selected.map { $0.button?.systemImage ?? "mic.fill" } ?? "list.bullet")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            .id(title)
            .transition(.step(by: 0))
            Spacer(minLength: 8)
            if canClose {
                LayerButton(
                    title: localization.text("button_mapping.panel.close"), symbol: "xmark", action: closeMappingLayer
                )
                .accessibilityIdentifier("mapping-panel-close")
            }
        }
        .frame(height: 28)
        .padding(.horizontal, mappingLayerPadding)
        .padding(.top, 16)
        .padding(.bottom, 4)
    }

    private var mappingLayerPadding: CGFloat { 18 }

    /// 按下实体遥控器时只显示按下态（橙色），不移动选中项：
    /// 选中项决定编辑落点，跟着按键跳会把手里的编辑顶掉。
    private var pressedMappingKeys: Set<RemoteModelKey> {
        Set(model.activeRemoteButtons.map(RemoteModelKey.init)).union(model.isStreaming ? [.voice] : [])
    }

    private func mappingKeyLabel(_ key: RemoteModelKey) -> (title: String, detail: String?) {
        guard let button = key.button else {
            return (
                localization.text("button_mapping.voice_button.title"),
                localization.text("button_mapping.voice_button.summary")
            )
        }
        return (button.displayName(using: localization), mappingActionSummary(for: button, trigger: .singleClick))
    }

    private func mappingRemoteCaption(isEditing: Bool) -> some View {
        let pressed = RemoteModelKey.allCases.first(where: pressedMappingKeys.contains).map(mappingKeyLabel)
        return Group {
            if let pressed {
                Text([pressed.title, pressed.detail].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.orange)
            } else if isMappingOffNoticeNeeded {
                mappingOffNotice
            } else {
                Text(localization.text(isEditing ? "button_mapping.remote.hint.back" : "button_mapping.remote.hint"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        // Some languages need three lines.
        .lineLimit(3)
        // The room is always there, so that the remote keeps its size when the text goes away.
        .frame(maxWidth: .infinity, minHeight: 50, maxHeight: 50, alignment: .top)
        .padding(.horizontal, 14)
    }

    private func mappingKeyPanel(_ key: RemoteModelKey) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let button = key.button {
                MappingSlotTiles(
                    selected: selectedMappingSlot,
                    summary: { mappingSlotSummary(for: button, slot: $0) },
                    onSelect: { editMappingSlot($0, of: button) }
                )
                .padding(.horizontal, mappingLayerPadding)
                .padding(.top, 10)
                mappingScrollArea(anchor: selectedMappingSlot == .hold ? "mapping-hold-editor" : "mapping-action-filter") {
                    mappingSlotEditor(button)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text(model.usesBuiltInVoiceTyping
                        ? "button_mapping.voice_button.detail.built_in" : "button_mapping.voice_button.detail")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("button_mapping.voice_button.open", action: openVoiceInputSettings)
                        .compatibilityButtonStyle(.standard)
                }
                .padding(.horizontal, mappingLayerPadding)
                .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// All buttons in a table, and what applies to all of them.
    private var mappingOverview: some View {
        mappingScrollArea(anchor: "mapping-page-top") {
            VStack(alignment: .leading, spacing: 14) {
                configurationImportBanner
                MappingOverviewTable(
                    pressed: model.activeRemoteButtons,
                    voicePressed: model.isStreaming,
                    voiceSummary: localization.text("button_mapping.voice_button.summary"),
                    summary: mappingSlotSummary,
                    onSelect: { button, slot in editMappingSlot(slot, of: button) },
                    onVoiceSettings: openVoiceInputSettings
                )
                mappingGestureTimingPanel(isOpen: initialMappingScrollsToGestureTiming)
                HStack {
                    Spacer()
                    mappingRestoreDefaultsButton
                }
                Color.clear.frame(height: 1).id("mapping-page-bottom")
            }
            // 锚点直接落在内容本身：再放一个零高度占位会在它与首行之间多出一段会滚走的间距。
            .id("mapping-page-top")
        }
    }

    /// Scrolls to what was just opened, and to the tips that an action can bring up.
    private func mappingScrollArea<Content: View>(
        anchor: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                content()
                    .padding(.horizontal, mappingLayerPadding)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .fadedScrollEdges(12)
            .onAppear {
                if initialMappingScrollsToGestureTiming {
                    DispatchQueue.main.async { proxy.scrollTo("mapping-gesture-timing", anchor: .top) }
                } else if selectedMappingKey != nil {
                    DispatchQueue.main.async { proxy.scrollTo(anchor, anchor: .top) }
                }
            }
            .onChange(of: mappingFilterScrollRequest) { _ in scrollMapping(proxy, to: anchor) }
            .onChange(of: mappingEditorScrollRequest) { _ in scrollMapping(proxy, to: mappingEditorScrollTarget) }
        }
    }

    private func scrollMapping(_ proxy: ScrollViewProxy, to anchor: String) {
        // The new content has to be laid out before it can be scrolled to.
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                proxy.scrollTo(anchor, anchor: .top)
            }
        }
    }

    /// The settings of the chosen press, or of holding the button.
    @ViewBuilder
    private func mappingSlotEditor(_ button: RemoteButton) -> some View {
        if mappingInteractionBelongsToSelectedRemote {
            VStack(alignment: .leading, spacing: 14) {
                if let target = mappingEditingTarget, target.button == button {
                    mappingActionFilterControl
                        .id("mapping-action-filter")
                    mappingEditorPanel(target)
                        .id("mapping-action-editor")
                } else if mappingHoldEditingButton == button {
                    mappingHoldEditorPanel(button)
                        .id("mapping-hold-editor")
                }
                // How fast a double press is and how long a long press takes only matter for these.
                if selectedMappingSlot != .press(.singleClick) {
                    mappingGestureTimingPanel()
                }
            }
        }
    }

    private func mappingGestureTimingPanel(isOpen: Bool = false) -> some View {
        let timing = settings.selectedRemoteProfile.map { settings.buttonGestureTiming(for: $0.model) }
            ?? RemoteButtonGestureTiming()
        return ContentCard {
            MoreOptions(
                localization.text("button_mapping.gesture.title"),
                summary: String(
                    format: localization.text("button_mapping.gesture.summary"), locale: localization.locale,
                    timing.doubleClickMilliseconds, timing.longPressMilliseconds
                ),
                isOpen: isOpen
            ) {
                mappingGestureTimingSection
                    // While it learns, the remote's buttons do nothing else. That must end with the section.
                    .onDisappear { model.cancelButtonGestureLearning(reason: "section_closed") }
            }
        }
        .id("mapping-gesture-timing")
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
            ContentCard {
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

    private var mappingRestoreDefaultsButton: some View {
        Button("common.action.restore_defaults") {
            settings.resetBindings()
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                mappingSaveStatus(button: target.button, trigger: target.trigger)
                Spacer(minLength: 8)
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
                .font(.system(size: 13, weight: .medium))
                .toggleStyle(.switch)
                .tint(.red)
            }

            mouseCursorIndicatorSetting(for: target.button, trigger: target.trigger)
            mouseClickOnOKSetting(for: target.button, trigger: target.trigger)
            mappingTriggerEditor(target.button, trigger: target.trigger)
        }
    }


    /// Every remote that is connected right now, each one once.
    private var connectedRemoteProfiles: [RemoteDeviceProfile] {
        RemoteDeviceNamePolicy.cardsWithoutRepeatedSerial(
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
    }

    private var remoteDeviceSelector: some View {
        VStack(spacing: 8) {
            ForEach(connectedRemoteProfiles) { profile in
                remoteDeviceCard(profile)
            }
        }
    }

    /// The remotes at the foot of the sidebar, on every page.
    private var sidebarRemoteBox: some View {
        let profiles = connectedRemoteProfiles
        return SidebarRemoteBox(
            keyboards: model.keyboards,
            addedKeyboards: settings.keyboards,
            hidesEmptyState: settings.isUsedWithoutRemote,
            remotes: profiles.map { profile in
                let status = model.remoteCardStatus(for: profile, history: false)
                let level = model.batteryLevel(for: profile.id), power = model.powerState(for: profile.id)
                let name = remoteShortName(profile)
                return .init(
                    id: profile.id, name: name,
                    systemName: profiles.filter { remoteShortName($0) == name }.count > 1 ? remoteSystemName(profile) : nil,
                    help: "\(remoteModelName(profile)) · \(remoteSystemName(profile))",
                    status: status, statusDetail: localization.text("remote.card.detail.\(status.rawValue)"),
                    statusDisplayOverride: model.remoteCardStatusDisplayOverride(for: profile.id),
                    batteryLevel: level, powerState: power,
                    showsBattery: level != nil || power == .charging || power == .externalPower,
                    isSelected: settings.selectedRemoteProfileID == profile.id,
                    canRecoverVoice: model.remoteCardCanRecoverAudio(for: profile, status: status, history: false)
                )
            },
            settlesTransientStatus: !LiquidGlass.isDrawingPictures,
            emptyText: model.connectionStatusText(using: localization),
            emptyActionTitle: localization.text(
                settings.isUsedWithoutRemote ? "connection.no_remote.add" : "connection.action.reconnect"
            ),
            recoverVoiceTitle: localization.text("remote.card.recover_voice"),
            recoverVoiceHelp: localization.text("remote.card.recover_voice.help"),
            isRecoverVoiceDisabled: model.isStreaming || model.isRemoteVoiceRecoveryInFlight,
            onSelect: { id in
                model.noteManualRemoteProfileSelection()
                model.selectRemoteProfile(id)
                // A single remote leaves nothing to choose, so the click shows more about it.
                if SidebarRemoteBox.remoteClickShowsConnection(
                    remoteCount: profiles.count, added: settings.keyboards, connected: model.keyboards.connected
                ) { selectSidebarSection(.connection) }
                model.keyboards.select(nil)
            },
            onSelectKeyboard: { id in
                model.keyboards.select(id)
                selectSidebarSection(.mapping)
            },
            onRecoverVoice: { model.recoverRemoteVoiceAudio() },
            onEmptyAction: {
                if settings.isUsedWithoutRemote {
                    restartSetupForNewRemote(source: "sidebar")
                } else {
                    model.reconnect()
                }
            }
        )
    }

    private func remoteShortName(_ profile: RemoteDeviceProfile) -> String {
        switch profile.model {
        case .rc001: return localization.text("remote.device.short.rc001")
        case .rc003: return localization.text("remote.device.short.rc003")
        default: return localization.text("remote.device.short.unknown")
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
            settlesTransientStatus: !history && !LiquidGlass.isDrawingPictures,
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
                // The way back from a keyboard while no remote is connected and in the sidebar.
                model.keyboards.select(nil)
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
        editMappingHold(button)
    }

    private func mappingHoldMode(for button: RemoteButton) -> RemoteButtonHoldMode {
        return settings.interactionSettings.mode(for: button) ?? .once
    }

    private func mappingSlotSummary(for button: RemoteButton, slot: MappingSlot) -> MappingSlotSummary {
        switch slot {
        case let .press(trigger):
            return MappingSlotSummary(
                text: mappingActionSummary(for: button, trigger: trigger),
                isConfigured: mappingActionIsConfigured(for: button, trigger: trigger)
            )
        case .hold:
            let mode = mappingHoldMode(for: button)
            guard mode != .once else {
                return MappingSlotSummary(text: localization.text("button_mapping.action.not_set"), isConfigured: false)
            }
            let trigger: ButtonTrigger = mode == .repeatLong || mode == .longHold ? .longPress : .singleClick
            let key = mode.isHoldDown ? "button_mapping.hold.summary.hold" : "button_mapping.hold.summary.repeat"
            return MappingSlotSummary(
                text: String(
                    format: localization.text(key), locale: localization.locale,
                    mappingHoldActionSummary(for: button, trigger: trigger)
                ),
                isConfigured: true
            )
        }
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
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("button_mapping.hold.target")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                mappingSaveStatus(button: button, trigger: nil, holdOnly: true)
                Button("button_mapping.hold.clear") {
                    setMappingHoldMode(.once, for: button)
                }
                .compatibilityButtonStyle(.standard)
                .disabled(snapshot.mode == .once)
                .help(localization.text("button_mapping.hold.clear.help"))
            }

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

    /// 左右物理键显示四项；动作不可用时由卡片说明原因并禁用。
    private func availableHoldModes(
        snapshot: RemoteButtonInteractionSnapshot
    ) -> [RemoteButtonHoldMode] {
        let modes = RemoteButtonHoldMode.selectableCases
        return modes.filter { $0 != .once && (!$0.isHoldDown || snapshot.allowsKeyHold) }
    }

    private func mappingHoldOptionTitle(_ mode: RemoteButtonHoldMode, button: RemoteButton) -> String {
        let trigger: ButtonTrigger = mode == .repeatLong || mode == .longHold ? .longPress : .singleClick
        return LocalizedMessage("button_mapping.hold_mode.with_action", arguments: [
            localization.text(mode.localizationKey),
            mappingHoldActionSummary(for: button, trigger: trigger),
        ]).text(using: localization)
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
        return VStack(alignment: .leading, spacing: 12) {
            Text("button_mapping.gesture.subtitle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 12) {
                Text("button_mapping.timing_title")
                    .font(.system(size: 13, weight: .semibold))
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
                        .font(.system(size: 13, weight: .semibold))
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
                Text(verbatim: milliseconds(value.wrappedValue))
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

    private func milliseconds(_ value: Int) -> String {
        LocalizedMessage("button_mapping.learning.milliseconds", arguments: [String(value)]).text(using: localization)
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
            Text(value.map(milliseconds) ?? localization.text("button_mapping.learning.waiting"))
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
                    columns: [GridItem(.adaptive(minimum: Self.actionTileWidth), spacing: 8)],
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
            .frame(width: Self.actionTileWidth)
            .accessibilityIdentifier("focus-input-action")

            LinkedText(localization.text("button_mapping.focus_input.app_adaptation_hint")) {
                selectedSection = .applications
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("focus-input-app-adaptation-link")
        }
    }

    /// Wide enough for the longest action names, three in a row.
    private static let actionTileWidth: CGFloat = 196

    private func mappingActionLabel(
        title: String,
        isSelected: Bool,
        systemImage: String,
        shortcutHint: String? = nil
    ) -> some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            Text(title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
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
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 34, maxHeight: .infinity, alignment: .leading)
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
        ScrollViewReader { proxy in
            settingsPage(
                title: localization.text("settings.section.applications"),
                subtitle: localization.text("custom_application.page.subtitle")
            ) {
                if !settings.customApplicationProfiles.isEmpty {
                    addApplicationButton(.standard) { id in
                        withAnimation(applicationAnimation) { proxy.scrollTo(id, anchor: .top) }
                    }
                }
            } content: {
                if settings.customApplicationProfiles.isEmpty {
                    applicationEmptyPanel
                } else {
                    applicationListPanel
                }
            }
            .onAppear {
                // The Buttons page can open this page for one app.
                guard let id = applicationDetailProfileID else { return }
                // 首帧的布局还没完成，立刻 scrollTo 会被丢弃；等一次主队列再滚。
                DispatchQueue.main.async { proxy.scrollTo(id, anchor: .top) }
            }
        }
    }

    private var applicationAnimation: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeInOut(duration: 0.2)
    }

    private func addApplicationButton(
        _ style: CompatibilityButtonStyle, onAdd: @escaping (UUID) -> Void = { _ in }
    ) -> some View {
        Button {
            guard let id = pickCustomApplicationProfile() else { return }
            applicationDetailProfileID = id
            applicationShortcutCaptureProfileID = nil
            DispatchQueue.main.async { onAdd(id) }
        } label: {
            Label("custom_application.add", systemImage: "plus")
        }
        .compatibilityButtonStyle(style)
    }

    private var applicationEmptyPanel: some View {
        ContentCard {
            VStack(spacing: 12) {
                Image(systemName: "macwindow")
                    .font(.system(size: 34, weight: .regular))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                CardHeading(title: localization.text("custom_application.empty_title"))
                Text("custom_application.empty_hint")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420)
                addApplicationButton(.prominent)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
        }
    }

    private var applicationListPanel: some View {
        ContentCard {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(settings.customApplicationProfiles) { profile in
                    if profile.id != settings.customApplicationProfiles.first?.id { Divider() }
                    VStack(alignment: .leading, spacing: 12) {
                        applicationListRow(profile)
                        if applicationDetailProfileID == profile.id { applicationDetail(profile) }
                    }
                    .id(profile.id)
                }
            }
        }
    }

    /// One app and what is set for it. A click opens its details below the row.
    private func applicationListRow(_ profile: CustomApplicationProfile) -> some View {
        let isOpen = applicationDetailProfileID == profile.id
        return Button {
            withAnimation(applicationAnimation) {
                applicationDetailProfileID = isOpen ? nil : profile.id
            }
            applicationShortcutCaptureProfileID = nil
        } label: {
            HStack(spacing: 12) {
                Image(nsImage: applicationIcon(for: profile))
                    .resizable()
                    .frame(width: 30, height: 30)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(applicationCompactStatus(profile))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(profile.applicationPath)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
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

    private func applicationDetail(_ profile: CustomApplicationProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("custom_application.focus.scope_note")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            applicationSectionCard {
                HStack(spacing: 10) {
                    Text("custom_application.focus_strategy")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                    Button("custom_application.test") {
                        _ = KeyboardInjector.send(
                            .openCustomApplication,
                            applicationProfile: profile
                        )
                    }
                    .compatibilityButtonStyle(.standard)
                }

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
                }

                if profile.focusStrategy == .keyboardShortcut {
                    inlineApplicationShortcutEditor(profile)
                    Button("custom_application.focus.shortcut_back") {
                        var updated = profile
                        updated.focusStrategy = .recordedAccessibility
                        settings.updateCustomApplicationProfile(updated)
                        applicationShortcutCaptureProfileID = nil
                    }
                    .compatibilityButtonStyle(.standard)
                } else {
                    HStack(spacing: 10) {
                        Text("custom_application.focus.shortcut_hint")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("custom_application.focus.shortcut_use") {
                            var updated = profile
                            updated.focusStrategy = .keyboardShortcut
                            settings.updateCustomApplicationProfile(updated)
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                }
            }

            applicationSectionCard { scrollRegionEditor(profile) }

            applicationSectionCard { applicationBindingSection(profile) }
        }
    }

    /// One part of an app's details.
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
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func applicationStatusSummary(_ profile: CustomApplicationProfile) -> String {
        String(
            format: localization.text("custom_application.status.line"),
            profile.focusStrategy.displayName(using: localization),
            applicationScrollStatusText(profile)
        )
    }

    /// 列表一行的状态很短，用短标签；按键页仍用全名。
    private func applicationCompactStatus(_ profile: CustomApplicationProfile) -> String {
        String(
            format: localization.text("custom_application.status.compact"),
            localization.text(profile.focusSummaryKey),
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
                .font(.system(size: 13, weight: .semibold))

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
                        isMappingVoiceKeySelected = false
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
                .font(.system(size: 12))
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
                .compatibilityButtonStyle(profile.accessibilityTarget == nil ? .prominent : .standard)
                .disabled(customApplicationLearningStates[profile.id] == .recording)

                if profile.accessibilityTarget != nil {
                    Button(localization.text("custom_application.accessibility.test")) {
                        KeyboardInjector.testCustomApplicationInput(profile) { success in
                            DispatchQueue.main.async {
                                customApplicationLearningStates[profile.id] = success ? .succeeded : .failed
                            }
                        }
                    }
                    .compatibilityButtonStyle(.standard)
                }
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
                    .font(.system(size: 13, weight: .semibold))
                Text(scrollRegionStatusKey(profile))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(scrollRegionStatusTint(profile))
                Spacer(minLength: 8)
                if let remaining = scrollRegionCountdowns[profile.id] {
                    Text(String(format: localization.text("scroll_region.countdown"), remaining))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                if profile.scrollRegionTarget != nil {
                    // 没有内置预设的 APP 里，「恢复预置」等于直接清空，文案必须说清楚。
                    let hasPreset = ScrollRegionPreset.rule(for: profile.bundleIdentifier) != nil
                    Button(hasPreset ? "scroll_region.reset" : "scroll_region.clear") {
                        resetScrollRegion(profile)
                    }
                    .compatibilityButtonStyle(.standard)
                }
                Button("scroll_region.learn") {
                    learnScrollRegion(profile)
                }
                .compatibilityButtonStyle(canScroll(profile) ? .standard : .prominent)
                .disabled(scrollRegionCountdowns[profile.id] != nil)
            }

            Text("scroll_region.help")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("scroll_region.test_up") {
                    testScrollRegion(profile, direction: .up)
                }
                Button("scroll_region.test_down") {
                    testScrollRegion(profile, direction: .down)
                }
                Button("scroll_region.edge_top") {
                    testScrollEdge(profile, edge: .top)
                }
                Button("scroll_region.edge_bottom") {
                    testScrollEdge(profile, edge: .bottom)
                }
            }
            .compatibilityButtonStyle(.standard)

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
        canScroll(profile) ? .green : .orange
    }

    private func canScroll(_ profile: CustomApplicationProfile) -> Bool {
        profile.scrollRegionTarget != nil || ScrollRegionPreset.rule(for: profile.bundleIdentifier) != nil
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
        settingsPage(
            title: localization.text("statistics.page.title"),
            subtitle: localization.text("statistics.page.subtitle")
        ) {
            VStack(spacing: 14) {
                statisticsSummaryGrid
                statisticsCalendarPanel
                statisticsRankingPanel
                sharePanel
            }
        }
    }

    private var statisticsSummaryGrid: some View {
        ContentCard {
            HStack(alignment: .top, spacing: 16) {
                ForEach(statisticsMetrics) { metric in
                    ProfileMetricView(metric: metric)
                }
            }
        }
    }

    private var statisticsMetrics: [ProfileMetric] {
        [
            ProfileMetric(
                id: "total-buttons",
                title: localization.text("statistics.metric.total_button_count"),
                value: localizedNumber(settings.usageStatistics(for: .total).buttonPressCount),
                unit: countUnit
            ),
            ProfileMetric(
                id: "week-buttons",
                title: localization.text("statistics.metric.week_button_count"),
                value: localizedNumber(settings.usageStatistics(for: .thisWeek).buttonPressCount),
                unit: countUnit
            ),
            ProfileMetric(
                id: "total-voice",
                title: localization.text("statistics.metric.total_voice_duration"),
                value: voiceDurationText(for: .total),
                unit: nil
            ),
            ProfileMetric(
                id: "longest-voice",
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

    private var statisticsCalendarPanel: some View {
        ContentCard {
            VStack(alignment: .leading, spacing: 12) {
                CardHeading(
                    title: localization.text("statistics.calendar.title"),
                    detail: localization.text("statistics.calendar.hint")
                )

                TimelineView(.everyMinute) { context in
                    let days = statisticsCalendarDays(endingAt: context.date)
                    let heatmap = StatisticsHeatmap(
                        days: days,
                        selectedDate: $selectedStatisticsDate,
                        localization: localization
                    )
                    VStack(alignment: .leading, spacing: 12) {
                        heatmap
                        if let day = days.first(where: { $0.date == selectedStatisticsDate }) {
                            selectedDayRow(heatmap.summary(for: day))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onAppear {
            model.refreshTranscriptRecords()
            model.refreshRecordingAssets()
        }
    }

    private func selectedDayRow(_ summary: String) -> some View {
        HStack(spacing: 12) {
            Text(summary.replacingOccurrences(of: "\n", with: "   "))
                .font(.system(size: 13))
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("statistics.calendar.open_reflections") {
                selectedSection = .transcripts
            }
            .compatibilityButtonStyle(.standard)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    private var statisticsRankingPanel: some View {
        let actions = statisticsActionRanking
        let buttons = statisticsButtonRanking
        let longest = max(actions.count, buttons.count, settings.voiceSessionRanking.count)

        return ContentCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    CardHeading(title: localization.text("statistics.ranking.title"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if longest > StatisticsRankingLimit.short {
                        Button(showsFullRankings ? "statistics.ranking.show_less" : "statistics.ranking.show_all") {
                            showsFullRankings.toggle()
                        }
                        .compatibilityButtonStyle(.standard)
                        .fixedSize()
                    }
                }

                HStack(alignment: .top, spacing: 12) {
                    statisticsRankingSection(
                        title: localization.text("statistics.ranking.actions"),
                        emptyText: localization.text("statistics.ranking.empty"),
                        entries: actions
                    )
                    statisticsRankingSection(
                        title: localization.text("statistics.ranking.buttons"),
                        emptyText: localization.text("statistics.ranking.empty"),
                        entries: buttons
                    )
                    statisticsVoiceSessionRankingPanel
                        // Its rows also hold a date.
                        .frame(minWidth: 290)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var visibleRankingCount: Int {
        showsFullRankings ? StatisticsRankingLimit.full : StatisticsRankingLimit.short
    }

    private func statisticsRankingTile<Rows: View>(
        title: String,
        emptyText: String?,
        @ViewBuilder rows: () -> Rows
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let emptyText {
                Text(emptyText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                rows()
            }
        }
        .font(.system(size: 13))
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    private func rankingPosition(_ index: Int) -> some View {
        Text("\(index + 1)")
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(width: 18, alignment: .leading)
    }

    private func statisticsRankingSection(
        title: String,
        emptyText: String,
        entries: [StatisticsRankingEntry]
    ) -> some View {
        statisticsRankingTile(title: title, emptyText: entries.isEmpty ? emptyText : nil) {
            ForEach(Array(entries.prefix(visibleRankingCount).enumerated()), id: \.element.id) { index, entry in
                HStack(spacing: 6) {
                    rankingPosition(index)
                    Text(entry.title)
                        .lineLimit(1)
                        .help(entry.title)
                    Spacer(minLength: 4)
                    Text([localizedNumber(entry.count), countUnit].compactMap { $0 }.joined(separator: " "))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var statisticsVoiceSessionRankingPanel: some View {
        let sessions = settings.voiceSessionRanking.prefix(visibleRankingCount)

        return statisticsRankingTile(
            title: localization.text("statistics.ranking.voice_sessions"),
            emptyText: sessions.isEmpty ? localization.text("statistics.voice_ranking.empty") : nil
        ) {
            ForEach(Array(sessions.enumerated()), id: \.element.id) { index, record in
                Button {
                    selectedSection = .transcripts
                } label: {
                    HStack(spacing: 6) {
                        rankingPosition(index)
                        Text(record.applicationName ?? localization.text("statistics.ranking.unknown_app"))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(voiceSessionDateText(record.endedAt))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        Text(chartDurationText(
                            seconds: UsageStatisticsPresentation.wholeSeconds(record.duration)
                        ))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(voiceSessionDateText(record.endedAt, timeStyle: .short))
            }
            if showsFullRankings {
                Button("statistics.ranking.view_all") {
                    selectedSection = .transcripts
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
        }
    }

    private var sharePanel: some View {
        let shareURL = AppShareLink.url

        return ContentCard {
            MoreOptions(
                localization.text("share.title"),
                summary: localization.text("share.description"),
                isOpen: opensShareCard
            ) {
                ShareCard(url: shareURL)
                    .id(shareURL)
            }
        }
    }

    private var transcriptHistoryPage: some View {
        let isOn = settings.localTranscriptHistoryEnabled
        return settingsPage(
            title: localization.text("statistics.transcripts.title"),
            subtitle: localization.text(!isOn
                ? "statistics.transcripts.subtitle"
                : model.usesBuiltInVoiceTyping
                    ? "statistics.transcripts.own.privacy"
                    : "statistics.transcripts.privacy")
        ) {
            if isOn {
                Toggle(
                    "statistics.transcripts.enable",
                    isOn: $settings.localTranscriptHistoryEnabled
                )
                .toggleStyle(.switch)
                .font(.system(size: 13, weight: .medium))
                .fixedSize()
            }
        } content: {
            TranscriptHistorySection(model: model, settings: settings)
        }
    }

    private var aboutPage: some View {
        settingsPage(
            title: localization.text("settings.page.title"),
            subtitle: localization.text("settings.page.subtitle")
        ) {
            EmptyView()
        } notice: {
            // An import can start from a dropped file or from Finder, so its result does not scroll away.
            if let configurationStatus {
                NoticeInline(
                    tier: configurationStatus.tier,
                    title: configurationStatus.message.text(using: localization)
                )
            }
        } content: {
            VStack(spacing: 14) {
                inlinePermissionsSection
                generalSettingsPanel
                moreSettingsPanel
                appInformationPanel
            }
        }
    }

    private var permissionOverview: SettingsPermissionOverview {
        SettingsPermissionOverview(
            bluetooth: bluetoothPermissionState,
            inputMonitoring: inputMonitoringGranted ? .granted : .pending,
            accessibility: accessibilityGranted ? .granted : settings.needsAccessibility ? .pending : .notNeeded,
            automation: automationPermission == .granted ? .granted : settings.needsAutomation ? .pending : .notNeeded
        )
    }

    private var inlinePermissionsSection: some View {
        let overview = permissionOverview

        return ContentCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: overview.isReady ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(overview.isReady ? Color.green : Color.orange)
                        .accessibilityHidden(true)
                    CardHeading(title: localization.text(
                        overview.isReady ? "settings.permissions.ready" : "settings.permissions.missing"
                    ))
                }

                if !overview.isReady {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(overview.missing, id: \.self) { permission in
                            permissionRow(permission, state: .pending, isNextStep: permission == overview.missing.first)
                        }
                        if settings.isOnboardingComplete, overview.mayNeedToBeGrantedAgain {
                            Text("permissions.upgrade_identity_help")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 4)
                        }
                    }
                }

                if !overview.others.isEmpty {
                    MoreOptions(
                        localization.text(
                            overview.isReady ? "settings.permissions.all" : "settings.permissions.others"
                        ),
                        isOpen: opensMoreOptions
                    ) {
                        VStack(spacing: 0) {
                            ForEach(overview.others, id: \.self) { permission in
                                permissionRow(permission, state: overview.state(of: permission))
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func settingToggle(_ titleKey: String, detail: String? = nil, isOn: Binding<Bool>) -> some View {
        SettingRow(localization.text(titleKey), detail: detail) {
            Toggle(localization.text(titleKey), isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    private var generalSettingsPanel: some View {
        ContentCard {
            VStack(alignment: .leading, spacing: 0) {
                CardHeading(title: localization.text("settings.general.title"))
                    .padding(.bottom, 4)

                SettingRow(localization.text("about.preferences.language")) {
                    Picker("about.preferences.language", selection: Binding(
                        get: { localization.language },
                        set: { localization.select($0) }
                    )) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(languageTitle(language)).tag(language)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }

                settingToggle(
                    "button_mapping.toggle.enabled",
                    detail: localization.text("button_mapping.toggle.detail"),
                    isOn: Binding(get: { settings.customMappingEnabled }, set: setCustomMappingEnabled)
                )

                appIconPreferenceRow

                settingToggle("about.preferences.show_status_bar_icon", isOn: Binding(
                    get: { settings.showStatusBarIcon },
                    set: { setStatusBarIconVisible($0) }
                ))
                settingToggle(
                    "about.preferences.show_dock_icon",
                    detail: settings.showStatusBarIcon && settings.showDockIcon
                        ? nil
                        : localization.text("about.preferences.icons_hidden_help"),
                    isOn: Binding(
                        get: { settings.showDockIcon },
                        set: { setDockIconVisible($0) }
                    )
                )

                settingToggle("about.preferences.launch_at_login", isOn: Binding(
                    get: { loginItemService.isEnabled },
                    set: { loginItemService.setEnabled($0) }
                ))
                loginItemProblem

                settingToggle(
                    "about.preferences.open_main_window_at_launch",
                    isOn: $settings.openMainWindowAtLaunch
                )
            }
        }
    }

    @ViewBuilder
    private var loginItemProblem: some View {
        if loginItemService.requiresApproval {
            HStack(spacing: 12) {
                Label("about.preferences.launch_at_login_requires_approval", systemImage: "exclamationmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(
                    "about.preferences.launch_at_login_open_system_settings",
                    action: loginItemService.openLoginItemsSettings
                )
                .compatibilityButtonStyle(.standard)
                .fixedSize()
            }
            .padding(.bottom, 8)
        } else if loginItemService.didFailToUpdate {
            Label("about.preferences.launch_at_login_update_failed", systemImage: "exclamationmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 8)
        }
    }

    private var appIconPreferenceRow: some View {
        let selectedIdentifier = appIconCatalog.resolvedIdentifier(
            for: settings.appIconIdentifier
        )

        return SettingRow(localization.text("about.preferences.app_icon")) {
            HStack(spacing: 8) {
                ForEach(appIconCatalog.options) { option in
                    let isSelected = selectedIdentifier == option.id
                    Button {
                        settings.appIconIdentifier = option.id
                    } label: {
                        Image(nsImage: option.image)
                            .resizable()
                            .frame(width: 34, height: 34)
                            .padding(4)
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                            }
                    }
                    .buttonStyle(.plain)
                    .help(Text(LocalizedStringKey(option.titleKey)))
                    .accessibilityLabel(Text(LocalizedStringKey(option.titleKey)))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    /// Settings that are rarely changed after setup.
    private var moreSettingsPanel: some View {
        ContentCard {
            MoreOptions(
                localization.text("settings.more.title"),
                summary: localization.text("settings.more.summary"),
                isOpen: opensMoreOptions
            ) {
                VStack(spacing: 0) {
                    SettingRow(
                        localization.text("settings.general.action_feedback.title"),
                        detail: localization.text("settings.general.action_feedback.help")
                    ) {
                        Picker("settings.general.action_feedback.title", selection: actionFeedbackLevel) {
                            ForEach(ActionFeedbackLevel.allCases) { level in
                                Text(localization.text(level.titleKey)).tag(level)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }

                    SettingRow(
                        localization.text("about.configuration.title"),
                        detail: localization.text("about.configuration.description")
                    ) {
                        HStack(spacing: 8) {
                            Button("about.configuration.export", action: exportConfiguration)
                                .compatibilityButtonStyle(.standard)
                            Button("about.configuration.import", action: importConfiguration)
                                .compatibilityButtonStyle(.standard)
                        }
                        .fixedSize()
                    }

                    SettingRow(
                        localization.text("about.preferences.restart_onboarding"),
                        detail: localization.text("about.preferences.restart_onboarding_help")
                    ) {
                        Button("about.preferences.restart_onboarding_action") {
                            settings.restartOnboarding(returnDestination: .settings)
                        }
                        .compatibilityButtonStyle(.standard)
                        .fixedSize()
                    }

                    SettingRow(
                        localization.text("diagnostics.logs.title"),
                        detail: localization.text("diagnostics.logs.privacy")
                    ) {
                        HStack(spacing: 8) {
                            Button("diagnostics.logs.show_in_finder") { model.openLogFolder() }
                                .compatibilityButtonStyle(.standard)
                            Button("diagnostics.logs.copy_summary") { copySettingsDiagnosticSummary() }
                                .compatibilityButtonStyle(.standard)
                        }
                        .fixedSize()
                    }
                }
            }
        }
    }

    /// Version, licence, credit and source stay visible without opening anything.
    private var appInformationPanel: some View {
        ContentCard {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: appIconCatalog.image(for: settings.appIconIdentifier))
                    .resizable()
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("app.name")
                                .font(.system(size: 15, weight: .semibold))
                            Text(currentVersionWithBuild)
                                .font(.system(size: 13))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        Text("about.version.manual_updates")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("about.support.credit")
                            .font(.system(size: 13, weight: .medium))
                        Text("about.support.credit_description")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Link(destination: AppLinks.githubRepository) {
                    Label("about.support.github", systemImage: "link")
                }
                .compatibilityButtonStyle(.standard)
                .fixedSize()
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
        // The four numbers share one row, so hour-scale totals must use the compact wording.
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

    private func voiceSessionDateText(_ date: Date, timeStyle: DateFormatter.Style = .none) -> String {
        let formatter = DateFormatter()
        formatter.locale = localization.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = timeStyle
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
        var calendar = StatisticsCalendarDay.calendar
        calendar.locale = localization.locale
        // The same entries as in History.
        let isOn = settings.localTranscriptHistoryEnabled
        return StatisticsCalendarDay.recentDays(
            settings: settings, endingAt: date, calendar: calendar,
            records: isOn ? model.transcriptRecords : [], assets: isOn ? model.recordingAssets : []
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
        _ permission: SettingsPermissionKind,
        state: PermissionVisualState,
        isNextStep: Bool = false
    ) -> some View {
        let action = SettingsPageBehavior.permissionAction(for: permission, isGranted: state == .granted)
        let mainStyle: CompatibilityButtonStyle = isNextStep ? .prominent : .standard

        return SettingRow(
            localization.text(permission.titleKey),
            detail: localization.text(permission.detailKey),
            symbol: permission.symbol
        ) {
            HStack(spacing: 8) {
                if state != .pending {
                    Circle()
                        .fill(state.tint)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(state.title(using: localization))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 4)
                }
                if permission == .bluetooth {
                    Button("permission.bluetooth.open_connection") { performPermissionAction(action) {} }
                        .compatibilityButtonStyle(.standard)
                    Button("permission.bluetooth.open_privacy") {
                        performPermissionAction(SettingsPageBehavior.bluetoothPrivacyAction) {}
                    }
                    .compatibilityButtonStyle(mainStyle)
                } else {
                    Button(localization.text(action.titleKey)) {
                        performPermissionAction(action) { requestPermission(permission) }
                    }
                    .compatibilityButtonStyle(mainStyle)
                }
            }
            .fixedSize()
        }
    }

    private func requestPermission(_ permission: SettingsPermissionKind) {
        switch permission {
        case .bluetooth: break
        case .inputMonitoring: model.requestInputMonitoringPermission()
        case .accessibility: model.requestAccessibilityPermission()
        case .automation: requestAutomationPermission()
        }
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

    private var bluetoothPermissionState: PermissionVisualState {
        if bluetoothAuthorization == .allowedAlways { return .granted }
        return settings.isUsedWithoutRemote ? .notNeeded : .pending
    }

    private func refreshPermissionStates() {
        if let granted = screenshotGrantedPermissions {
            bluetoothAuthorization = granted.contains(.bluetooth) ? .allowedAlways : .notDetermined
            inputMonitoringGranted = granted.contains(.inputMonitoring)
            accessibilityGranted = granted.contains(.accessibility)
            automationPermission = granted.contains(.automation) ? .granted : .notDetermined
            return
        }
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

/// Does what a title bar does.
final class WindowDragNSView: NSView {
    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 2 else {
            window?.performDrag(with: event)
            return
        }
        // Chosen in System Settings under Desktop & Dock.
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "None": break
        case "Minimize": window?.performMiniaturize(nil)
        default: window?.performZoom(nil)
        }
    }
}

struct WindowDragArea: NSViewRepresentable {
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

private extension View {
    func compatibilityFocusEffectDisabled() -> some View {
        modifier(CompatibilityFocusEffectDisabledModifier())
    }
}

private struct ShareCard: View {
    let url: URL
    @State private var copySucceeded: Bool?

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            QRCodeImageFrame(image: AppShareQRCode.image(for: url))

            VStack(alignment: .leading, spacing: 10) {
                Text("share.card.title")
                    .font(.system(size: 13, weight: .medium))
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
                .compatibilityButtonStyle(.standard)
                .accessibilityHint(Text("share.copy.accessibility_hint"))

                if let copySucceeded {
                    Label(
                        copySucceeded ? "share.copy_succeeded" : "share.copy_failed",
                        systemImage: copySucceeded
                            ? "checkmark.circle.fill"
                            : "exclamationmark.triangle.fill"
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(copySucceeded ? Color.green : Color.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private enum StatisticsRankingLimit {
    static let short = 3
    static let full = 10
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

    static var calendar: Calendar {
        // Presses and voice inputs are saved under the day it is on this Mac, so they are shown that way too.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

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

private struct ProfileMetric: Identifiable {
    let id: String
    let title: String
    let value: String
    let unit: String?
}

/// One of the main numbers: what it counts, with the number below.
private struct ProfileMetricView: View {
    let metric: ProfileMetric

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(metric.title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(metric.value)
                    .font(.system(size: 24, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit = metric.unit {
                    Text(unit)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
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
        var calendar = StatisticsCalendarDay.calendar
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
                                                            if selectedDate == day.date {
                                                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                                                    .strokeBorder(Color.primary, lineWidth: 2)
                                                            } else if calendar.isDateInToday(day.date) {
                                                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                                                    .stroke(Color.accentColor, lineWidth: 1)
                                                            }
                                                        }
                                                        .frame(width: cellSize, height: cellSize)
                                                }
                                                .buttonStyle(.plain)
                                                .help(summary(for: day))
                                                .accessibilityLabel(summary(for: day))
                                                .accessibilityAddTraits(selectedDate == day.date ? .isSelected : [])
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

    func summary(for day: StatisticsCalendarDay) -> String {
        let seconds = UsageStatisticsPresentation.wholeSeconds(day.voiceDuration)
        let duration = String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
        return String(
            format: localization.text("statistics.calendar.summary"),
            dateText(day.date), String(day.reflectionCount), String(day.buttonPressCount), duration
        )
    }

    private func fillColor(for day: StatisticsCalendarDay) -> Color {
        if day.intensity == 0 { return Color.primary.opacity(0.06) }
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

/// 型号目录里没有这个型号时的占位。
///
/// 关键：这里**不显示任何遥控器图片**。App 内置每款遥控器的图片与按键页，给未识别设备套上
/// 别款的图，界面就等于声称一台从未验证过的设备「已连接、能用」。
private struct UnrecognizedRemotePhoto: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.primary.opacity(0.045))
            .overlay {
                VStack(spacing: 8) {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 24))
                    Text("remote.device.model.unrecognized")
                        .font(.system(size: 12))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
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
