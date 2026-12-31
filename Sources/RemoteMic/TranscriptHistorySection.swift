import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct TranscriptApplicationSummary: Identifiable {
    let id: String
    let name: String
    let bundleIdentifier: String
    let count: Int
    let latestEndedAt: Date
}

struct TranscriptDayGroup: Identifiable {
    let id: String
    let entries: [TranscriptHistoryEntry]
}

enum TranscriptTimelineItem: Identifiable {
    case dayHeader(TranscriptDayGroup)
    case entry(TranscriptHistoryEntry, isLast: Bool)

    var id: String {
        switch self {
        case let .dayHeader(group):
            return "day-\(group.id)"
        case let .entry(entry, _):
            return "entry-\(entry.id.uuidString)"
        }
    }
}

enum TranscriptHistoryEntry: Identifiable {
    case transcript(TranscriptRecord)
    case recording(RecordingAssetManifest)

    var id: UUID {
        switch self {
        case let .transcript(record): return record.sessionID
        case let .recording(asset): return asset.sessionID
        }
    }

    var endedAt: Date {
        switch self {
        case let .transcript(record): return record.endedAt
        case let .recording(asset): return asset.endedAt
        }
    }

    var localDateKey: String {
        switch self {
        case let .transcript(record): return record.localDateKey
        case let .recording(asset): return asset.localDateKey
        }
    }

    var timeZoneIdentifier: String {
        switch self {
        case let .transcript(record): return record.timeZoneIdentifier
        case let .recording(asset): return asset.timeZoneIdentifier
        }
    }
}

enum TranscriptHistoryPresentationPolicy {
    static let recentWindow: TimeInterval = 7 * 24 * 60 * 60

    static func dayGroups(
        records: [TranscriptRecord],
        assets: [RecordingAssetManifest],
        applicationKey: String?,
        now: Date
    ) -> [TranscriptDayGroup] {
        let transcriptSessionIDs = Set(records.map(\.sessionID))
        let entries = visibleRecords(records, applicationKey: applicationKey, now: now)
            .map(TranscriptHistoryEntry.transcript)
            + visibleAssets(assets, applicationKey: applicationKey, now: now)
                .filter { !transcriptSessionIDs.contains($0.sessionID) }
                .map(TranscriptHistoryEntry.recording)
        return Dictionary(grouping: entries, by: \.localDateKey)
            .map { key, entries in
                TranscriptDayGroup(id: key, entries: entries.sorted {
                    if $0.endedAt == $1.endedAt { return $0.id.uuidString < $1.id.uuidString }
                    return $0.endedAt > $1.endedAt
                })
            }
            .sorted { $0.id > $1.id }
    }

    static func visibleRecords(
        _ records: [TranscriptRecord],
        applicationKey: String?,
        now: Date
    ) -> [TranscriptRecord] {
        let scoped = applicationKey.map { key in
            records.filter { $0.applicationKey == key }
        } ?? records.filter { $0.endedAt >= now.addingTimeInterval(-recentWindow) }
        return scoped.sorted { $0.endedAt > $1.endedAt }
    }

    static func visibleAssets(
        _ assets: [RecordingAssetManifest],
        applicationKey: String?,
        now: Date
    ) -> [RecordingAssetManifest] {
        let scoped = applicationKey.map { key in
            assets.filter { ($0.applicationKey ?? "__unknown__") == key }
        } ?? assets.filter { $0.endedAt >= now.addingTimeInterval(-recentWindow) }
        return scoped.sorted { $0.endedAt > $1.endedAt }
    }

    /// 日期头和记录行必须同为 LazyVStack 的直接子项，否则展开日会一次性创建所有记录行。
    static func timelineItems(
        for groups: [TranscriptDayGroup],
        expandedDayKeys: Set<String>
    ) -> [TranscriptTimelineItem] {
        groups.flatMap { group in
            var items: [TranscriptTimelineItem] = [.dayHeader(group)]
            guard expandedDayKeys.contains(group.id) else { return items }
            items.append(contentsOf: group.entries.enumerated().map { index, entry in
                .entry(entry, isLast: index == group.entries.count - 1)
            })
            return items
        }
    }
}

private enum TranscriptHistoryConfirmation: Identifiable {
    case record(TranscriptRecord)
    case entry(TranscriptRecord, recording: RecordingAssetManifest)
    case recording(RecordingAssetManifest)
    case removeAllowedApplication(
        applicationKey: String,
        bundleIdentifier: String,
        name: String
    )
    case addAllowedApplication
    case all

    var id: String {
        switch self {
        case let .record(record): return "record-\(record.id.uuidString)"
        case let .entry(record, _): return "entry-\(record.id.uuidString)"
        case let .recording(asset): return "recording-\(asset.id.uuidString)"
        case let .removeAllowedApplication(applicationKey, bundleIdentifier, _):
            return "remove-allowed-\(applicationKey)-\(bundleIdentifier)"
        case .addAllowedApplication: return "add-allowed-application"
        case .all: return "all"
        }
    }
}

struct TranscriptHistorySection: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedApplicationKey: String?
    @State private var accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
    @State private var expandedDayKeys: Set<String> = []
    @State private var copiedRecordID: UUID?
    @State private var confirmationRequest: TranscriptHistoryConfirmation?
    @State private var lastDisplayDiagnosticSignature: String?
    @State private var allowedAppsPickerDelegate = TranscriptAllowedAppsPickerDelegate()

    /// ClickMic has the text and the sound itself and saves both, whichever app is in front. Only for another voice
    /// typing app does the person choose where ClickMic may read.
    private var savesEverything: Bool { model.usesBuiltInVoiceTyping }

    private var allowedBundleIdentifiers: [String] {
        savesEverything ? [] : settings.localTranscriptAllowedBundleIdentifiers
    }

    /// Everything that is saved can be seen, also from an app or a voice typing app that is no longer used.
    private var records: [TranscriptRecord] {
        settings.localTranscriptHistoryEnabled ? model.transcriptRecords : []
    }

    private var assets: [RecordingAssetManifest] {
        settings.localTranscriptHistoryEnabled ? model.recordingAssets : []
    }

    private var recordingAssetsBySessionID: [UUID: RecordingAssetManifest] {
        Dictionary(
            assets.map { ($0.sessionID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private var presentationNow: Date { Date() }

    /// The apps the person chose, and the ones with entries.
    private var applications: [TranscriptApplicationSummary] {
        let withEntries = records.map(\.bundleIdentifier) + assets.map { $0.bundleIdentifier ?? "" }
        return Set(allowedBundleIdentifiers + withEntries).map { bundleIdentifier in
            let records = records.filter {
                $0.bundleIdentifier == bundleIdentifier
            }
            let assets = assets.filter {
                ($0.bundleIdentifier ?? "") == bundleIdentifier
            }
            let applicationKey = records.first?.applicationKey
                ?? assets.first?.applicationKey
                ?? TranscriptArchiveStore.applicationKey(
                    bundleIdentifier: bundleIdentifier,
                    applicationName: ""
                )
            return TranscriptApplicationSummary(
                id: applicationKey,
                name: applicationDisplayName(bundleIdentifier),
                bundleIdentifier: bundleIdentifier,
                count: Set(records.map(\.sessionID) + assets.map(\.sessionID)).count,
                latestEndedAt: max(
                    records.map(\.endedAt).max() ?? .distantPast,
                    assets.map(\.endedAt).max() ?? .distantPast
                )
            )
        }
        .sorted {
            if $0.latestEndedAt == $1.latestEndedAt {
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            return $0.latestEndedAt > $1.latestEndedAt
        }
    }

    private var allowedApplicationSummaries: [TranscriptApplicationSummary] {
        applications.filter { allowedBundleIdentifiers.contains($0.bundleIdentifier) }
    }

    private var activeApplicationKey: String? {
        guard let selectedApplicationKey,
              applications.contains(where: { $0.id == selectedApplicationKey })
        else { return nil }
        return selectedApplicationKey
    }

    private var selectedApplication: TranscriptApplicationSummary? {
        guard let activeApplicationKey else { return nil }
        return applications.first { $0.id == activeApplicationKey }
    }

    private var dayGroups: [TranscriptDayGroup] {
        TranscriptHistoryPresentationPolicy.dayGroups(
            records: records,
            assets: assets,
            applicationKey: activeApplicationKey,
            now: presentationNow
        )
    }

    private var visibleTotalEntryCount: Int {
        Set(
            TranscriptHistoryPresentationPolicy.visibleRecords(
                records,
                applicationKey: nil,
                now: presentationNow
            ).map(\.sessionID)
                + TranscriptHistoryPresentationPolicy.visibleAssets(
                    assets,
                    applicationKey: nil,
                    now: presentationNow
                ).map(\.sessionID)
        ).count
    }

    var body: some View {
        VStack(spacing: 14) {
            if !settings.localTranscriptHistoryEnabled {
                ContentCard {
                    offState
                }
            } else {
                // ClickMic's own voice typing knows the text without reading it back.
                if !accessibilityGranted, !savesEverything {
                    accessibilityNotice
                }
                let isEmpty = records.isEmpty && assets.isEmpty
                if !savesEverything, allowedBundleIdentifiers.isEmpty {
                    ContentCard {
                        emptyAllowedApplicationsState
                    }
                } else if isEmpty {
                    ContentCard {
                        emptyState
                    }
                }
                if !isEmpty { historyContent }
                if !savesEverything { savingOptionsPanel }
                deleteAllRow
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification
        )) { _ in
            accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        }
        .onAppear {
            model.refreshTranscriptRecords()
            model.refreshRecordingAssets()
            normalizeSelection()
            normalizeExpandedDays()
            logDisplayDiagnostics()
        }
        .onChange(of: applications.map(\.id)) { _ in
            normalizeSelection()
            logDisplayDiagnostics()
        }
        .onChange(of: activeApplicationKey) { _ in
            resetExpandedDays()
            logDisplayDiagnostics()
        }
        .onChange(of: settings.localTranscriptAllowedBundleIdentifiers) { _ in
            normalizeSelection()
            resetExpandedDays()
            logDisplayDiagnostics()
        }
        .onChange(of: settings.localTranscriptHistoryEnabled) { _ in
            normalizeSelection()
            resetExpandedDays()
            logDisplayDiagnostics()
        }
        .onChange(of: model.transcriptRecords.count) { _ in
            normalizeExpandedDays()
            logDisplayDiagnostics()
        }
        .onChange(of: dayGroups.map(\.id)) { _ in
            normalizeExpandedDays()
            logDisplayDiagnostics()
        }
        .onChange(of: expandedDayKeys) { _ in
            logDisplayDiagnostics()
        }
        .alert(item: $confirmationRequest, content: confirmationAlert)
    }

    /// The large picture and title in the middle of a card that has nothing else to show.
    private func placeholder(symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var offState: some View {
        VStack(spacing: 22) {
            placeholder(
                symbol: "text.bubble",
                title: localization.text("statistics.transcripts.disabled_title"),
                detail: localization.text(savesEverything
                    ? "statistics.transcripts.own.disabled_detail" : "statistics.transcripts.disabled_detail")
            )
            VStack(alignment: .leading, spacing: 10) {
                if savesEverything {
                    privacyFact("waveform", "statistics.transcripts.own.fact")
                } else {
                    privacyFact("checklist", "statistics.transcripts.fact.apps")
                }
                privacyFact("lock", "statistics.transcripts.fact.local")
                privacyFact("trash", "statistics.transcripts.fact.trash")
            }
            .fixedSize(horizontal: false, vertical: true)
            if !model.transcriptRecords.isEmpty || !model.recordingAssets.isEmpty {
                Text("statistics.transcripts.disabled_kept")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("statistics.transcripts.turn_on") {
                settings.localTranscriptHistoryEnabled = true
            }
            .compatibilityButtonStyle(.prominent)
            .controlSize(.large)
        }
        .padding(.vertical, 32)
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity)
    }

    private func privacyFact(_ symbol: String, _ textKey: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(localization.text(textKey))
                .font(.system(size: 13))
        }
    }

    private var emptyAllowedApplicationsState: some View {
        VStack(spacing: 14) {
            placeholder(
                symbol: "plus.rectangle.on.rectangle",
                title: localization.text("statistics.transcripts.allowed_apps.empty_title"),
                detail: localization.text("statistics.transcripts.allowed_apps.empty_detail")
            )
            addApplicationButton
                .compatibilityButtonStyle(.prominent)
                .controlSize(.large)
        }
        .padding(.vertical, 28)
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity)
    }

    private var emptyState: some View {
        placeholder(
            symbol: "text.bubble",
            title: localization.text("statistics.transcripts.empty_title"),
            detail: localization.text(savesEverything
                ? "statistics.transcripts.own.empty" : "statistics.transcripts.empty")
        )
        .padding(.vertical, 28)
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity)
    }

    /// Without this permission ClickMic cannot read text, so nothing is saved.
    private var accessibilityNotice: some View {
        noticePanel(
            title: localization.text("voice_input.permission.title"),
            detail: localization.text("statistics.transcripts.permission_detail")
        ) {
            Button("voice_input.permission.action") {
                model.requestAccessibilityPermission(source: .settings)
                accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
            }
            .compatibilityButtonStyle(.standard)
            .fixedSize()
        }
    }

    private func noticePanel<Action: View>(
        title: String,
        detail: String? = nil,
        @ViewBuilder action: () -> Action
    ) -> some View {
        ContentCard {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    if let detail {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                action()
            }
        }
    }

    private var addApplicationButton: some View {
        Button {
            confirmationRequest = .addAllowedApplication
        } label: {
            Label("statistics.transcripts.allowed_apps.add", systemImage: "plus")
        }
        .fixedSize()
    }

    // MARK: - What is saved

    private var savingOptionsSummary: String {
        let applications = allowedApplicationSummaries
        guard !applications.isEmpty else {
            return localization.text("statistics.transcripts.options.no_apps")
        }
        let content = localization.text(settings.localOriginalAudioRecordingEnabled
            ? "statistics.transcripts.options.text_and_audio"
            : "statistics.transcripts.options.text_only")
        let names = applications.map(\.name)
            .joined(separator: localization.text("statistics.transcripts.options.app_separator"))
        return "\(content) · \(names)"
    }

    private var savingOptionsPanel: some View {
        ContentCard {
            MoreOptions(
                localization.text("statistics.transcripts.options.title"),
                summary: savingOptionsSummary
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    SettingRow(
                        localization.text("statistics.transcripts.recording_enable"),
                        detail: localization.text("statistics.transcripts.recording_enable.detail")
                    ) {
                        Toggle(
                            "statistics.transcripts.recording_enable",
                            isOn: $settings.localOriginalAudioRecordingEnabled
                        )
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }
                    Divider()
                    allowedApplications
                }
                .padding(.leading, 19)
            }
        }
    }

    private var allowedApplications: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingRow(
                localization.text("statistics.transcripts.allowed_apps.title"),
                detail: localization.text("statistics.transcripts.allowed_apps.note")
            ) {
                addApplicationButton
                    .compatibilityButtonStyle(.standard)
            }
            if !allowedApplicationSummaries.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 200), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(allowedApplicationSummaries) { application in
                        allowedApplicationTile(application)
                    }
                }
            }
        }
    }

    private func allowedApplicationTile(_ application: TranscriptApplicationSummary) -> some View {
        HStack(spacing: 10) {
            applicationIcon(application, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(application.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(localizedEntryCount(application.count))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button {
                confirmationRequest = .removeAllowedApplication(
                    applicationKey: application.id,
                    bundleIdentifier: application.bundleIdentifier,
                    name: application.name
                )
            } label: {
                Image(systemName: "trash")
                    .frame(width: 20, height: 24)
            }
            .buttonStyle(.borderless)
            .help(localization.text("statistics.transcripts.allowed_apps.remove"))
            .accessibilityLabel(Text(verbatim: LocalizedMessage(
                "statistics.transcripts.allowed_apps.remove_app", arguments: [application.name]
            ).text(using: localization)))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }

    private func applicationDisplayName(_ bundleIdentifier: String) -> String {
        guard !bundleIdentifier.isEmpty else { return localization.text("statistics.transcripts.unknown_application") }
        let recordedName = model.transcriptRecords.first {
            $0.bundleIdentifier == bundleIdentifier
        }?.applicationName.nilIfBlank
            ?? model.recordingAssets.first {
                $0.bundleIdentifier == bundleIdentifier
            }?.applicationName?.nilIfBlank
        if let recordedName {
            return recordedName
        }
        if let applicationURL = TranscriptApplicationIconCache.applicationURL(
            for: bundleIdentifier
        ), let bundle = Bundle(url: applicationURL) {
            return (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)?
                .nilIfBlank
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)?
                .nilIfBlank
                ?? bundleIdentifier
        }
        return bundleIdentifier
    }

    private func presentAllowedApplicationsPicker() {
        let panel = NSOpenPanel()
        panel.title = localization.text("statistics.transcripts.allowed_apps.picker_title")
        panel.prompt = localization.text("statistics.transcripts.allowed_apps.picker_prompt")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.delegate = allowedAppsPickerDelegate
        panel.begin { response in
            guard response == .OK else { return }
            let identifiers = panel.urls.compactMap {
                Bundle(url: $0)?.bundleIdentifier
            }
            settings.addAllowedTranscriptApplications(identifiers)
        }
    }

    // MARK: - History

    private var historyContent: some View {
        let groups = dayGroups
        let items = TranscriptHistoryPresentationPolicy.timelineItems(
            for: groups,
            expandedDayKeys: expandedDayKeys
        )
        return VStack(alignment: .leading, spacing: 14) {
            if let playbackFailure = model.recordingPlaybackError {
                noticePanel(title: localization.text(playbackFailure.messageKey)) {
                    iconButton(symbol: "xmark", labelKey: "common.action.close") {
                        model.clearRecordingPlaybackError()
                    }
                }
            }

            HStack(alignment: .center, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(selectedApplication?.name
                        ?? localization.text("statistics.transcripts.all_records"))
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Text(localizedEntryCount(
                        selectedApplication?.count ?? visibleTotalEntryCount
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                applicationFilter
            }

            if groups.isEmpty {
                Text("statistics.transcripts.no_recent_records")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 12)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        switch item {
                        case let .dayHeader(group):
                            dayHeaderView(group)
                                .padding(.top, index == 0 ? 0 : 6)
                        case let .entry(entry, isLast):
                            timelineEntryView(entry, isLast: isLast)
                                .transition(.opacity)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// All apps together show the last seven days; one app shows everything it has.
    private var applicationFilter: some View {
        Picker(
            "statistics.transcripts.application_filter",
            selection: Binding(
                get: { activeApplicationKey },
                set: { selectedApplicationKey = $0 }
            )
        ) {
            Text("statistics.transcripts.all_applications").tag(String?.none)
            Divider()
            ForEach(applications) { application in
                Text(verbatim: "\(application.name) (\(localizedCount(application.count)))")
                    .tag(String?.some(application.id))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(maxWidth: 240, alignment: .trailing)
        .fixedSize()
    }

    private func iconButton(
        symbol: String,
        labelKey: String,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Image(systemName: symbol)
                .frame(width: 20, height: 24)
        }
        .buttonStyle(.borderless)
        .help(localization.text(labelKey))
        .accessibilityLabel(localization.text(labelKey))
    }

    private func dayHeaderView(_ group: TranscriptDayGroup) -> some View {
        let isExpanded = expandedDayKeys.contains(group.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    toggleDay(group.id)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 14)
                    Text(dayTitle(for: group.id, timeZoneIdentifier: group.entries.first?.timeZoneIdentifier))
                        .font(.system(size: 13, weight: .medium))
                    Text(localizedEntryCount(group.entries.count))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                }
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(localizedEntryCount(group.entries.count))
            .accessibilityAddTraits(isExpanded ? .isSelected : [])

            Divider()
        }
    }

    @ViewBuilder
    private func timelineEntryView(
        _ entry: TranscriptHistoryEntry,
        isLast: Bool
    ) -> some View {
        switch entry {
        case let .transcript(record):
            transcriptRow(record, isLast: isLast)
        case let .recording(asset):
            recordingRow(asset, isLast: isLast)
        }
    }

    /// Time, app, content and buttons of one entry. The app is left out while only one app is shown.
    private func entryRow<Content: View, Actions: View>(
        time: String,
        applicationName: String?,
        bundleIdentifier: String?,
        isLast: Bool,
        @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text(time)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 64, alignment: .leading)
                    .padding(.top, 5)
                if activeApplicationKey == nil {
                    HStack(spacing: 7) {
                        applicationIcon(bundleIdentifier: bundleIdentifier ?? "", size: 20)
                        Text(applicationDisplayName(name: applicationName, bundleIdentifier: bundleIdentifier))
                            .font(.system(size: 12))
                            .lineLimit(1)
                    }
                    .frame(width: 116, alignment: .leading)
                    .padding(.top, 2)
                }
                content()
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                HStack(spacing: 8) { actions() }
                    .fixedSize()
            }
            .padding(.vertical, 6)
            if !isLast { Divider() }
        }
        .padding(.leading, 22)
    }

    private func recordingRow(_ asset: RecordingAssetManifest, isLast: Bool) -> some View {
        entryRow(
            time: timeText(asset.endedAt, timeZoneIdentifier: asset.timeZoneIdentifier),
            applicationName: asset.applicationName,
            bundleIdentifier: asset.bundleIdentifier,
            isLast: isLast
        ) {
            Label(
                String(format: localization.text("statistics.transcripts.recording_duration"),
                       Int(asset.duration.rounded())),
                systemImage: "waveform"
            )
            .foregroundStyle(.secondary)
        } actions: {
            recordingActions(asset)
            iconButton(symbol: "trash", labelKey: "statistics.transcripts.recording_delete", role: .destructive) {
                confirmationRequest = .recording(asset)
            }
        }
    }

    private func applicationDisplayName(name: String?, bundleIdentifier: String?) -> String {
        if let name = name?.nilIfBlank {
            return name
        }
        if let bundleIdentifier = bundleIdentifier?.nilIfBlank,
           let applicationURL = TranscriptApplicationIconCache.applicationURL(
               for: bundleIdentifier
           ),
           let bundle = Bundle(url: applicationURL),
           let displayName = (
               bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
           )?.nilIfBlank
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)?.nilIfBlank {
            return displayName
        }
        return localization.text("statistics.transcripts.unknown_application")
    }

    private func applicationIcon(
        _ application: TranscriptApplicationSummary,
        size: CGFloat
    ) -> some View {
        applicationIcon(bundleIdentifier: application.bundleIdentifier, size: size)
    }

    private func applicationIcon(
        bundleIdentifier: String,
        size: CGFloat
    ) -> some View {
        Group {
            if let image = TranscriptApplicationIconCache.icon(for: bundleIdentifier) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "app.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
                    .padding(size * 0.18)
                    .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var deleteAllRow: some View {
        HStack(alignment: .center, spacing: 16) {
            Text("statistics.transcripts.description")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 18)

            Button("statistics.transcripts.delete_all", role: .destructive) {
                confirmationRequest = .all
            }
            .font(.system(size: 12, weight: .medium))
            .buttonStyle(.borderless)
            .foregroundStyle(.red)
        }
        .padding(.vertical, 4)
    }

    private func transcriptRow(_ record: TranscriptRecord, isLast: Bool) -> some View {
        let linkedAsset = recordingAssetsBySessionID[record.sessionID]
        return entryRow(
            time: timeText(record),
            applicationName: record.applicationName,
            bundleIdentifier: record.bundleIdentifier,
            isLast: isLast
        ) {
            Text(record.originalTranscript)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            if let asset = linkedAsset {
                recordingActions(asset)
            }
            iconButton(
                symbol: copiedRecordID == record.id ? "checkmark" : "doc.on.doc",
                labelKey: "statistics.transcripts.copy"
            ) {
                guard model.copyTranscript(record) else { return }
                copiedRecordID = record.id
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if copiedRecordID == record.id {
                        copiedRecordID = nil
                    }
                }
            }
            iconButton(
                symbol: "trash",
                labelKey: linkedAsset == nil
                    ? "statistics.transcripts.delete_record"
                    : "statistics.transcripts.delete_entry",
                role: .destructive
            ) {
                if let linkedAsset {
                    confirmationRequest = .entry(record, recording: linkedAsset)
                } else {
                    confirmationRequest = .record(record)
                }
            }
        }
    }

    @ViewBuilder
    private func recordingActions(_ asset: RecordingAssetManifest) -> some View {
        recordingStopButton(asset)
        recordingPlaybackButton(asset)
        iconButton(symbol: "square.and.arrow.up", labelKey: "statistics.transcripts.recording_export") {
            model.exportRecording(asset)
        }
    }

    private func recordingPlaybackButton(_ asset: RecordingAssetManifest) -> some View {
        let isCurrent = model.recordingPlaybackAssetID == asset.id
        let isPlaying = isCurrent && model.isRecordingPlaybackPlaying
        return iconButton(
            symbol: isPlaying ? "pause.fill" : "play.fill",
            labelKey: isPlaying ? "statistics.transcripts.recording_pause"
                : isCurrent ? "statistics.transcripts.recording_resume"
                : "statistics.transcripts.recording_play"
        ) {
            model.playRecording(asset)
        }
    }

    /// Only appears for the recording that is open. Its place stays free, so the text does not move.
    private func recordingStopButton(_ asset: RecordingAssetManifest) -> some View {
        let isCurrent = model.recordingPlaybackAssetID == asset.id
        return iconButton(symbol: "stop.fill", labelKey: "statistics.transcripts.recording_stop") {
            model.stopRecordingPlayback()
        }
        .disabled(!isCurrent)
        .opacity(isCurrent ? 1 : 0)
        .accessibilityHidden(!isCurrent)
    }

    private func normalizeSelection() {
        guard let current = selectedApplicationKey else { return }
        guard applications.contains(where: { $0.id == current }) else {
            selectedApplicationKey = nil
            return
        }
    }

    private func logDisplayDiagnostics() {
        let loadedCount = model.transcriptRecords.count
        guard loadedCount > 0 else {
            lastDisplayDiagnosticSignature = nil
            return
        }

        let eligibleCount = dayGroups.reduce(0) { $0 + transcriptCount(in: $1) }
        let displayedCount = dayGroups.reduce(0) { count, group in
            count + (expandedDayKeys.contains(group.id) ? transcriptCount(in: group) : 0)
        }
        guard displayedCount == 0 else {
            lastDisplayDiagnosticSignature = nil
            return
        }

        let reason: String
        if eligibleCount > 0 {
            reason = "date_groups_collapsed"
        } else if let activeApplicationKey {
            reason = model.transcriptRecords.contains {
                $0.applicationKey == activeApplicationKey
            } ? "grouping_empty" : "application_filter_no_match"
        } else if model.transcriptRecords.allSatisfy({
            $0.endedAt < presentationNow.addingTimeInterval(
                -TranscriptHistoryPresentationPolicy.recentWindow
            )
        }) {
            reason = "outside_recent_window"
        } else {
            reason = "no_visible_records"
        }

        let applicationKey = activeApplicationKey ?? "all"
        let signature = "\(reason)|\(applicationKey)|\(loadedCount)|" +
            "\(eligibleCount)|\(displayedCount)"
        guard lastDisplayDiagnosticSignature != signature else { return }
        lastDisplayDiagnosticSignature = signature
        AppLogger.shared.write(
            "TRANSCRIPT HISTORY display_failed " +
                "reason=\(reason) application_key=\(applicationKey) " +
                "loaded_count=\(loadedCount) eligible_count=\(eligibleCount) " +
                "displayed_count=\(displayedCount)"
        )
    }

    private func normalizeExpandedDays() {
        let validKeys = Set(dayGroups.map(\.id))
        expandedDayKeys.formIntersection(validKeys)
        if expandedDayKeys.isEmpty {
            expandedDayKeys.formUnion(newestExpandableDayKeys)
        }
    }

    private func resetExpandedDays() {
        expandedDayKeys = newestExpandableDayKeys
    }

    private var newestExpandableDayKeys: Set<String> {
        Set(dayGroups.prefix(1).map(\.id))
    }

    private func transcriptCount(in group: TranscriptDayGroup) -> Int {
        group.entries.reduce(0) { count, entry in
            if case .transcript = entry { return count + 1 }
            return count
        }
    }

    private func toggleDay(_ dayKey: String) {
        if expandedDayKeys.contains(dayKey) {
            expandedDayKeys.remove(dayKey)
        } else {
            expandedDayKeys.insert(dayKey)
        }
    }

    private func confirmationAlert(_ request: TranscriptHistoryConfirmation) -> Alert {
        switch request {
        case let .removeAllowedApplication(_, bundleIdentifier, name):
            let title = String(
                format: localization.text(
                    "statistics.transcripts.allowed_apps.remove_confirm.title"
                ),
                locale: localization.locale,
                name
            )
            return Alert(
                title: Text(title),
                message: Text(localization.text(
                    "statistics.transcripts.allowed_apps.remove_confirm.message"
                )),
                primaryButton: .destructive(Text(localization.text(
                    "statistics.transcripts.allowed_apps.remove"
                ))) {
                    settings.removeAllowedTranscriptApplication(bundleIdentifier)
                    model.deleteTranscriptApplication(bundleIdentifier: bundleIdentifier)
                    model.deleteRecordingApplication(bundleIdentifier: bundleIdentifier)
                },
                secondaryButton: .cancel(Text(localization.text("common.action.cancel")))
            )
        case .addAllowedApplication:
            return Alert(
                title: Text(localization.text(
                    "statistics.transcripts.allowed_apps.add_confirm.title"
                )),
                message: Text(localization.text(
                    "statistics.transcripts.allowed_apps.add_confirm.message"
                )),
                primaryButton: .default(Text(localization.text(
                    "statistics.transcripts.allowed_apps.add_confirm.confirm"
                ))) {
                    DispatchQueue.main.async {
                        presentAllowedApplicationsPicker()
                    }
                },
                secondaryButton: .cancel(Text(localization.text("common.action.cancel")))
            )
        case .record:
            return deletionAlert(
                titleKey: "statistics.transcripts.delete_record_confirm.title",
                message: localization.text("statistics.transcripts.delete_record_confirm.message"),
                request: request
            )
        case .entry:
            return deletionAlert(
                titleKey: "statistics.transcripts.delete_entry_confirm.title",
                message: localization.text("statistics.transcripts.delete_entry_confirm.message"),
                request: request
            )
        case .recording:
            return deletionAlert(
                titleKey: "statistics.transcripts.recording_delete_confirm.title",
                message: localization.text("statistics.transcripts.recording_delete_confirm.message"),
                request: request
            )
        case .all:
            return deletionAlert(
                titleKey: "statistics.transcripts.delete_all_confirm.title",
                message: localization.text("statistics.transcripts.delete_all_confirm.message"),
                request: request
            )
        }
    }

    private func deletionAlert(
        titleKey: String,
        message: String,
        request: TranscriptHistoryConfirmation
    ) -> Alert {
        Alert(
            title: Text(localization.text(titleKey)),
            message: Text(message),
            primaryButton: .destructive(Text(localization.text("common.action.delete"))) {
                performDeletion(request)
            },
            secondaryButton: .cancel(Text(localization.text("common.action.cancel")))
        )
    }

    private func performDeletion(_ request: TranscriptHistoryConfirmation) {
        switch request {
        case let .record(record):
            model.deleteTranscriptRecord(record)
        case let .entry(record, recording):
            model.deleteTranscriptRecordAndRecording(record, recording: recording)
        case let .recording(asset):
            model.deleteRecording(asset)
        case .removeAllowedApplication, .addAllowedApplication:
            break
        case .all:
            model.deleteAllTranscripts()
            model.deleteAllRecordings()
        }
    }

    private func dayTitle(for dayKey: String, timeZoneIdentifier: String?) -> String {
        guard let timeZoneIdentifier,
              let timeZone = TimeZone(identifier: timeZoneIdentifier)
        else { return dayKey }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = Calendar(identifier: .gregorian)
        parser.timeZone = timeZone
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: dayKey) else { return dayKey }
        let formatter = DateFormatter()
        formatter.locale = localization.locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }

    private func timeText(_ record: TranscriptRecord) -> String {
        TranscriptHistoryFormatting.timeText(
            record.endedAt,
            timeZoneIdentifier: record.timeZoneIdentifier,
            locale: localization.locale
        )
    }

    private func timeText(_ date: Date, timeZoneIdentifier: String) -> String {
        TranscriptHistoryFormatting.timeText(
            date,
            timeZoneIdentifier: timeZoneIdentifier,
            locale: localization.locale
        )
    }

    private func localizedCount(_ count: Int) -> String {
        TranscriptHistoryFormatting.count(count, locale: localization.locale)
    }

    private func localizedEntryCount(_ count: Int) -> String {
        String(
            format: localization.text(count == 1
                ? "statistics.transcripts.entry_count_one"
                : "statistics.transcripts.entry_count"),
            locale: localization.locale,
            localizedCount(count)
        )
    }
}

private final class TranscriptAllowedAppsPickerDelegate: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        guard let bundleIdentifier = Bundle(url: url)?.bundleIdentifier else {
            return true
        }
        return !TranscriptAccessPolicy.isExcluded(bundleIdentifier: bundleIdentifier)
    }
}

enum TranscriptApplicationIconCache {
    private static let applicationURLs: NSCache<NSString, NSURL> = {
        let cache = NSCache<NSString, NSURL>()
        cache.countLimit = 128
        return cache
    }()
    private static let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 128
        return cache
    }()

    static func removeAll() {
        applicationURLs.removeAllObjects()
        images.removeAllObjects()
    }

    static func applicationURL(for bundleIdentifier: String) -> URL? {
        guard !bundleIdentifier.isEmpty else { return nil }
        let key = bundleIdentifier as NSString
        if let cached = applicationURLs.object(forKey: key) {
            return cached as URL
        }
        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: bundleIdentifier
        ) else { return nil }
        applicationURLs.setObject(url as NSURL, forKey: key)
        return url
    }

    static func icon(for bundleIdentifier: String) -> NSImage? {
        guard !bundleIdentifier.isEmpty else { return nil }
        let key = bundleIdentifier as NSString
        if let cached = images.object(forKey: key) {
            return cached
        }
        guard let applicationURL = applicationURL(for: bundleIdentifier) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: applicationURL.path)
        images.setObject(image, forKey: key)
        return image
    }
}

private enum TranscriptHistoryFormatting {
    private static let timeFormatters = NSCache<NSString, DateFormatter>()
    private static let countFormatters = NSCache<NSString, NumberFormatter>()

    static func timeText(
        _ date: Date,
        timeZoneIdentifier: String,
        locale: Locale
    ) -> String {
        let key = "\(locale.identifier)|\(timeZoneIdentifier)" as NSString
        let formatter: DateFormatter
        if let cached = timeFormatters.object(forKey: key) {
            formatter = cached
        } else {
            let created = DateFormatter()
            created.locale = locale
            created.timeZone = TimeZone(identifier: timeZoneIdentifier)
            created.dateStyle = .none
            created.timeStyle = .short
            timeFormatters.setObject(created, forKey: key)
            formatter = created
        }
        return formatter.string(from: date)
    }

    static func count(_ count: Int, locale: Locale) -> String {
        let key = locale.identifier as NSString
        let formatter: NumberFormatter
        if let cached = countFormatters.object(forKey: key) {
            formatter = cached
        } else {
            let created = NumberFormatter()
            created.locale = locale
            created.numberStyle = .decimal
            countFormatters.setObject(created, forKey: key)
            formatter = created
        }
        return formatter.string(from: NSNumber(value: count)) ?? String(count)
    }
}

private extension String {
    var nilIfBlank: String? {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}
