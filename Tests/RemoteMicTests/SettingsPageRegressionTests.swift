import AppKit
import Foundation
import SwiftUI
import Testing
@testable import RemoteMic

@Suite("Settings page regression")
struct SettingsPageRegressionTests {
    @MainActor @Test func sidebarWidthLeavesEqualInsetsAroundTheWidestRow() throws {
        let bounds = SettingsPageBehavior.sidebarWidthBounds
        let space = SettingsPageBehavior.sidebarRowInset * 2
            + SettingsPageBehavior.sidebarRowIconWidth
            + SettingsPageBehavior.sidebarRowIconSpacing
        for (language, texts) in try allTexts() {
            var labels: [CGFloat] = []
            for section in SettingsPageBehavior.sidebarSections() {
                let key = section == .applications ? "settings.section.applications.sidebar" : section.titleKey
                let title = try #require(texts[key], "\(language) \(key)")
                let label = SettingsPageBehavior.sidebarTextWidth(title, size: SettingsPageBehavior.sidebarRowFontSize)
                #expect((label + space).rounded(.up) <= bounds.upperBound, "\(language) \(key): “\(title)” is too wide")
                labels.append(label)
            }
            let width = SettingsPageBehavior.sidebarWidth(
                headerTitleWidth: 0,
                headerVersionWidth: 0,
                rowLabelWidths: labels
            )
            let widest = try #require(labels.max())
            #expect(width == max((widest + space).rounded(.up), bounds.lowerBound), "\(language)")
        }
    }

    @MainActor @Test func sidebarWidthStaysInsideBoundsForShortLabels() {
        let label = SettingsPageBehavior.sidebarTextWidth(
            "按键",
            size: SettingsPageBehavior.sidebarRowFontSize
        )
        let width = SettingsPageBehavior.sidebarWidth(
            headerTitleWidth: 0,
            headerVersionWidth: 0,
            rowLabelWidths: [label]
        )
        #expect(width == SettingsPageBehavior.sidebarWidthBounds.lowerBound)
        #expect(width < 136)
    }

    @MainActor @Test func sidebarWidthKeepsTheBrandHeaderInside() {
        let header = SettingsPageBehavior.sidebarHeaderTextWidth("ClickMic")
        let width = SettingsPageBehavior.sidebarWidth(
            headerTitleWidth: header,
            headerVersionWidth: 0,
            rowLabelWidths: [0]
        )
        let needed = (SettingsPageBehavior.sidebarRowInset * 2
            + SettingsPageBehavior.sidebarHeaderIconWidth
            + SettingsPageBehavior.sidebarHeaderIconSpacing + header).rounded(.up)
        #expect(width >= needed)
    }

    @MainActor @Test func sidebarRowsGrowForLongNamesWithoutShrinkingText() {
        func height(_ title: String) -> CGFloat {
            NSHostingView(rootView: SettingsSidebarRow(
                title: Text(verbatim: title), systemImage: "gearshape"
            ).frame(width: 124).fixedSize(horizontal: false, vertical: true)).fittingSize.height
        }
        #expect(height("Settings") == 40)
        #expect(height("Voice Input") == 40)
        #expect(height("Statistics Overview") == 40)
        #expect(height("Statistics Overview Settings") > 40)
        #expect(height(String(repeating: "longusername", count: 6)) > 40)
    }

    @Test func gestureSectionExplainsDisabledHoldOptionsAndShowsLearningProgress() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        // A disabled option must say what it is missing, and two disabled options must
        // explain themselves instead of leaving the editor blank.
        #expect(source.contains("Text(holdBlockerText(blocker))"))
        #expect(source.contains("button_mapping.hold.blocker.long_configured"))
        #expect(source.contains("button_mapping.hold.summary.repeat"))
        #expect(source.contains("button_mapping.hold.clear_long_to_enable"))
        // Both hold targets share one card height, so the pair cannot look ragged.
        #expect(source.contains("minHeight: 108, maxHeight: .infinity"))
        let holdPanelStart = try #require(source.range(of: "private func mappingHoldEditorPanel"))
        let holdPanelEnd = try #require(source.range(
            of: "private func mappingHoldOptionColumn",
            range: holdPanelStart.upperBound..<source.endIndex
        ))
        let holdPanel = source[holdPanelStart.lowerBound..<holdPanelEnd.lowerBound]
        // The panel is replaced by the next selection, so it needs no close button of its own.
        #expect(!holdPanel.contains("mappingHoldEditingButton = nil"))
        // One state colour only: no leftover orange warnings or link-blue actions.
        #expect(!holdPanel.contains(".orange"))
        #expect(!holdPanel.contains(".buttonStyle(.link)"))
        // Clicking the same hold entry again must still bring the editor into view.
        #expect(source.contains("mappingHoldEditingButton = button\n        requestMappingEditorScroll()"))
        #expect(source.contains(".onChange(of: mappingEditorScrollRequest)"))
        #expect(source.contains(".id(\"mapping-hold-editor\")"))
        // Learning must state the three steps instead of leaving the count implicit.
        #expect(source.contains("button_mapping.learning.progress"))
        #expect(source.contains("localization.text(\"button_mapping.learning.step_of\")"))
        #expect(!source.contains("\\(number)/\\(total)"))
        // Internal range/step maths stays out of the user-facing panel.
        #expect(!source.contains("button_mapping.learning.adjusted"))
        // The panel no longer floods itself with the system accent colour.
        #expect(!source.contains("Color.accentColor.opacity(0.07)"))
    }

    @Test func mappingPageSelectsTheDefaultXiaomiStyleOnlyWhenTheSectionOpens() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(source.contains("model.selectDefaultMappingRemoteIfAvailable()"))
        let hardwarePageStart = try #require(source.range(of: "private var mappingPage: some View"))
        let hardwarePageEnd = try #require(source.range(
            of: "private var configurationImportBanner",
            range: hardwarePageStart.upperBound..<source.endIndex
        ))
        let hardwarePage = source[hardwarePageStart.lowerBound..<hardwarePageEnd.lowerBound]
        #expect(!hardwarePage.contains("selectDefaultMappingRemoteIfAvailable"))
    }

    @Test func settingsSidebarAndPageUseTheSameBackgroundColor() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(
            settingsSource.contains(
                ".background(Color(nsColor: .controlBackgroundColor).ignoresSafeArea())"
            )
        )
        #expect(!settingsSource.contains(
            ".background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())"
        ))
    }

    @Test func connectionPageShowsCompatibilityAudioOnlyWhenMissing() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("audio.action.refresh_devices"))
        #expect(settingsSource.contains("model.hasCompatibleVoiceOutputDevice"))
        #expect(settingsSource.contains("audio.compatibility.missing_notice"))
        #expect(!settingsSource.contains("audioCompatibilityPanel"))
        #expect(!settingsSource.contains("audio.action.learn_virtual_microphones"))
    }

    @Test func connectionPageShowsVoiceKeyCompatibilityWarningOnlyFromModelState() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("model.voiceKeyCompatibilityWarning"))
        #expect(settingsSource.contains("model.refreshVoiceKeyCompatibilityWarning()"))
        #expect(settingsSource.contains("model.recheckRemoteInput()"))
        let summarySource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/ConnectionSummary.swift"),
            encoding: .utf8
        )
        #expect(settingsSource.contains("voiceKeyWarning: model.voiceKeyCompatibilityWarning"))
        #expect(summarySource.contains("voiceKeyWarning.messageKey"))
        #expect(summarySource.contains("connection.voice_key_compatibility.title"))
    }

    @Test func permissionRecoveryRequestsMissingPermissionsAndOpensExactSystemSettings() {
        #expect(SettingsPageBehavior.permissionAction(for: .inputMonitoring, isGranted: false) == .request)
        #expect(SettingsPageBehavior.permissionAction(for: .accessibility, isGranted: false) == .request)
        #expect(SettingsPageBehavior.permissionAction(for: .automation, isGranted: false) == .request)
        #expect(SettingsPageBehavior.permissionAction(for: .bluetooth, isGranted: false) == .openSystemSettings(
            "x-apple.systempreferences:com.apple.BluetoothSettings"
        ))
        #expect(SettingsPageBehavior.bluetoothPrivacyAction == .openSystemSettings(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
        ))
        #expect(SettingsPageBehavior.permissionAction(for: .inputMonitoring, isGranted: true) == .openSystemSettings(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        ))
        #expect(SettingsPageBehavior.permissionAction(for: .accessibility, isGranted: true) == .openSystemSettings(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ))
        #expect(SettingsPageBehavior.permissionAction(for: .automation, isGranted: true) == .openSystemSettings(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        ))

        var requestCount = 0
        var openedURLs: [String] = []
        SettingsPageBehavior.perform(
            .request,
            requestPermission: { requestCount += 1 },
            openSystemSettings: { openedURLs.append($0) }
        )
        SettingsPageBehavior.perform(
            SettingsPageBehavior.permissionAction(for: .accessibility, isGranted: true),
            requestPermission: { requestCount += 1 },
            openSystemSettings: { openedURLs.append($0) }
        )

        #expect(requestCount == 1)
        #expect(openedURLs == [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
        ])
        #expect(SettingsPermissionAction.request.titleKey == "permission.action.request")
        #expect(SettingsPageBehavior.permissionAction(
            for: .inputMonitoring,
            isGranted: true
        ).titleKey == "permission.action.open_settings")
    }

    @Test func permissionOverviewOnlyAsksForWhatThisMacNeeds() {
        let ready = SettingsPermissionOverview(
            bluetooth: .notNeeded, inputMonitoring: .granted, accessibility: .notNeeded, automation: .notNeeded
        )
        #expect(ready.isReady)
        #expect(ready.missing.isEmpty)
        #expect(ready.others == SettingsPermissionKind.allCases)
        #expect(!ready.mayNeedToBeGrantedAgain)

        let incomplete = SettingsPermissionOverview(
            bluetooth: .granted, inputMonitoring: .pending, accessibility: .granted, automation: .pending
        )
        #expect(!incomplete.isReady)
        #expect(incomplete.missing == [.inputMonitoring, .automation])
        #expect(incomplete.others == [.bluetooth, .accessibility])
        #expect(incomplete.mayNeedToBeGrantedAgain)

        // Every permission is always in exactly one of the two lists.
        let states: [PermissionVisualState] = [.granted, .pending, .notNeeded]
        for bluetooth in states { for input in states { for access in states { for automation in states {
            let overview = SettingsPermissionOverview(
                bluetooth: bluetooth, inputMonitoring: input, accessibility: access, automation: automation
            )
            #expect(Set(overview.missing).isDisjoint(with: overview.others))
            #expect(overview.missing.count + overview.others.count == SettingsPermissionKind.allCases.count)
            #expect(overview.isReady == ![bluetooth, input, access, automation].contains(.pending))
        } } } }
    }

    @Test func automationIsNeededOnlyWhileAButtonSwitchesTheAppearance() throws {
        let suite = "RemoteMicTests.Automation.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        #expect(!settings.needsAutomation)

        settings.setAction(.toggleDarkMode, for: .menu, trigger: .doubleClick)
        #expect(settings.needsAutomation)
        settings.customMappingEnabled = false
        #expect(!settings.needsAutomation)
        settings.customMappingEnabled = true

        // It also counts on a remote that is not the selected one.
        let first = settings.registerHIDRemote(fingerprint: "automation-first")
        settings.selectRemoteProfile(first)
        settings.setAction(.toggleDarkMode, for: .menu, trigger: .doubleClick)
        let second = settings.registerHIDRemote(fingerprint: "automation-second")
        settings.selectRemoteProfile(second)
        settings.setAction(.disabled, for: .menu, trigger: .doubleClick)
        #expect(settings.configuredAction(for: .menu, trigger: .doubleClick).action == .disabled)
        #expect(settings.needsAutomation)
    }

    @Test func automationAuthorizationOutcomesRouteToGrantDeniedRecoveryOrRefresh() {
        #expect(SettingsPageBehavior.automationAuthorizationResult(
            for: .authorized(isDark: true)
        ) == .granted)
        #expect(SettingsPageBehavior.automationAuthorizationResult(
            for: .authorized(isDark: false)
        ) == .granted)
        #expect(SettingsPageBehavior.automationAuthorizationResult(
            for: .permissionDenied
        ) == .denied)
        #expect(SettingsPageBehavior.automationAuthorizationResult(
            for: .timedOut
        ) == .refresh)
        #expect(SettingsPageBehavior.automationAuthorizationResult(
            for: .failed
        ) == .refresh)
    }

    @Test func toggleDarkModeCardRoutesDeniedAuthorizationToRecovery() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let cardStart = try #require(source.range(of: "if action == .toggleDarkMode"))
        let cardEnd = try #require(
            source.range(of: "if action.isMouseMove", range: cardStart.upperBound..<source.endIndex)
        )
        let cardHandler = source[cardStart.upperBound..<cardEnd.lowerBound]
        #expect(cardHandler.contains("requestAutomationPermission()"))
        #expect(!cardHandler.contains("model.requestSystemAppearanceAuthorization"))

        let presenterStart = try #require(
            source.range(of: "private func presentAutomationPermissionDenied()")
        )
        let presenterEnd = try #require(
            source.range(
                of: "private func clearAutomationDeniedNotice()",
                range: presenterStart.upperBound..<source.endIndex
            )
        )
        let presenter = source[presenterStart.upperBound..<presenterEnd.lowerBound]
        #expect(presenter.contains(
            "openSettingsURL(SystemAppearanceController.automationSettingsURL)"
        ))
        #expect(presenter.contains("\"permission.automation.denied_notice\""))
        #expect(presenter.contains("dismissal: .manual"))
    }

    @Test func diagnosticSummaryCopiesOnlyDeterministicSanitizedStatus() {
        let snapshot = SettingsDiagnosticSnapshot(
            appVersion: "1.2.3 (45)",
            bluetoothGranted: true,
            inputMonitoringGranted: false,
            accessibilityGranted: true,
            runtimeLogAvailable: true
        )
        var pastedValues: [String] = []
        var auditLogs: [String] = []

        SettingsPageBehavior.copyDiagnosticSummary(
            snapshot,
            writeToPasteboard: { pastedValues.append($0) },
            writeAuditLog: { auditLogs.append($0) }
        )

        #expect(pastedValues == [[
            "ClickMic settings diagnostics",
            "app_version=1.2.3 (45)",
            "permission_bluetooth=true",
            "permission_input_monitoring=false",
            "permission_accessibility=true",
            "runtime_log_available=true",
        ].joined(separator: "\n")])
        #expect(auditLogs == [
            "SETTINGS DIAGNOSTICS copied permission_bluetooth=true " +
                "permission_input_monitoring=false permission_accessibility=true",
        ])

        let copiedText = pastedValues[0].lowercased()
        for forbiddenField in ["/users/", "device_id", "transcript", "audio_content", "app_path"] {
            #expect(!copiedText.contains(forbiddenField))
        }
    }

    @Test func legacyPermissionNavigationResolvesToTheConsolidatedSettingsPage() {
        #expect(SettingsPageBehavior.visibleSection(for: .permissions) == .about)
        for section in SettingsSection.allCases where section != .permissions {
            #expect(SettingsPageBehavior.visibleSection(for: section) == section)
        }
    }

    @Test func settingsRouteIsTheConsolidatedSettingsPage() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(source.contains("case .about: return \"settings.section.settings\""))
        #expect(source.contains("switch SettingsPageBehavior.visibleSection(for: selectedSection)"))
        #expect(source.contains("performPermissionAction(action) { requestPermission(permission) }"))
        #expect(source.contains("case .inputMonitoring: model.requestInputMonitoringPermission()"))
        #expect(source.contains("case .accessibility: model.requestAccessibilityPermission()"))
        #expect(source.contains("case .automation: requestAutomationPermission()"))
        #expect(source.contains("SettingsPageBehavior.copyDiagnosticSummary("))
        #expect(source.contains("overview.isReady ? \"settings.permissions.ready\" : \"settings.permissions.missing\""))
        #expect(source.contains("CardHeading(title: localization.text(\"settings.general.title\"))"))
        #expect(source.contains("Button(\"about.configuration.export\", action: exportConfiguration)"))
        #expect(source.contains("Button(\"about.configuration.import\", action: importConfiguration)"))
        #expect(source.contains("about.preferences.show_status_bar_icon"))
        #expect(source.contains("about.preferences.launch_at_login"))
        #expect(source.contains("about.preferences.open_main_window_at_launch"))
        #expect(source.contains("diagnostics.logs.copy_summary"))
    }

    @Test func applicationEditMenuPreservesStandardTextEditingShortcuts() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        for key in ["copy:", "paste:", "cut:", "undo:", "redo:", "selectAll:"] {
            #expect(appSource.contains("action: \"\(key)\""))
        }
        #expect(appSource.contains("item.target = nil"))
        #expect(appSource.contains("common.action.copy"))
        #expect(appSource.contains("common.action.select_all"))
    }

    @Test func settingsScreenshotHarnessCoversSupportedSizesAndPages() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        let rendererSource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/SettingsScreenshotRenderer.swift"
            ),
            encoding: .utf8
        )

        #expect(appSource.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"))
        #expect(rendererSource.contains("width >= 800"))
        #expect(rendererSource.contains("height >= 650"))
        for section in ["connection", "mapping", "statistics", "about"] {
            #expect(rendererSource.contains(".\(section)"))
        }
        #expect(!rendererSource.contains("        .permissions,"))
    }

    /// The Buttons page is only about the buttons. Its switch is in the settings, and the remotes are in the sidebar.
    @Test func mappingPageShowsTheRemoteNextToItsButtons() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"), encoding: .utf8
        )
        func part(from start: String, to end: String) throws -> Substring {
            let lower = try #require(source.range(of: start))
            let upper = try #require(source.range(of: end, range: lower.upperBound..<source.endIndex))
            return source[lower.lowerBound..<upper.lowerBound]
        }
        let page = try part(from: "private var mappingPage: some View", to: "private var configurationImportBanner")
        #expect(page.contains("PageHeader(title: localization.text(\"button_mapping.page.title\"))"))
        #expect(!page.contains("Picker("))
        #expect(!page.contains("Toggle("))
        // The remote stays. Next to it is one layer, for one button or for all of them.
        let body = try part(from: "private var mappingRemoteAndSettings", to: "private var pressedMappingKeys")
        let remote = try #require(body.range(of: "RemoteModelView("))
        let choice = try #require(body.range(of: "if let selected {"))
        #expect(remote.lowerBound < choice.lowerBound)
        #expect(body.contains("mappingKeyPanel(selected)"))
        #expect(body.contains("mappingOverview"))
        // A click on the chosen button goes back to all buttons.
        #expect(try part(from: "private func selectMappingKey", to: "private func editMappingSlot")
            .contains("if key == selectedMappingKey {\n            showAllMappingButtons()"))
        // Both views share the header, and with it the way to close them. Neither draws glass or a card of its own.
        #expect(body.components(separatedBy: "mappingLayerHeader(selected, canClose: canClose)").count - 1 == 1)
        #expect(body.components(separatedBy: "action: closeMappingLayer").count - 1 == 1)
        #expect(body.components(separatedBy: ".floatingGlass()").count - 1 == 1)
        let close = try part(from: "private func closeMappingLayer", to: "private var mappingPage: some View")
        #expect(close.contains("closeMappingEditor()"))
        #expect(close.contains("settings.showsAllButtonSettings = false"))
        // Without a 3D remote there is nothing behind the layer, so it has the whole page and stays open.
        let alone = try part(from: "private var mappingWithoutRemote", to: "private func mappingNextTo")
        #expect(alone.contains("mappingLayer(selected, canClose: false)"))
        #expect(!alone.contains("closeMappingLayer"))
        #expect(!alone.contains("RemoteModelView("))
        #expect(!page.contains("remoteDeviceSelector"))
        #expect(!page.contains("button_mapping.toggle.enabled"))
        // Without the switch on the page, it must still say why nothing happens, and lead to the switch.
        // It does so in both places: below the 3D remote, and at the top of a page without one.
        #expect(page.components(separatedBy: "isMappingOffNoticeNeeded").count - 1 == 2)
        #expect(try part(from: "private var mappingOffNotice", to: "private var selectedMappingKey").contains("selectSidebarSection(.about)"))
        let settings = try part(from: "private var generalSettingsPanel", to: "private var loginItemProblem")
        #expect(settings.contains("\"button_mapping.toggle.enabled\""))
        #expect(settings.contains("set: setCustomMappingEnabled"))
    }

    /// Glass casts a shadow, and everything that scrolls cuts it off. So glass has one home, and cards are flat.
    @Test func onlyFloatingLayersAreGlass() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/RemoteMic")
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(files.count > 50)
        for file in files where file.lastPathComponent != "LiquidGlass.swift" {
            #expect(try !String(contentsOf: file, encoding: .utf8).contains(".glassEffect("), "\(file.lastPathComponent)")
        }
        let glass = try String(contentsOf: sources.appendingPathComponent("LiquidGlass.swift"), encoding: .utf8)
        let start = try #require(glass.range(of: "struct ContentCard"))
        let end = try #require(glass.range(of: "struct LayerButton", range: start.upperBound..<glass.endIndex))
        let card = glass[start.lowerBound..<end.lowerBound]
        #expect(!card.contains("glassEffect"))
        #expect(!card.contains(".shadow("))
        #expect(!card.contains("Material"))
    }

    @MainActor @Test func theSettingsOfAllButtonsStayClosedOnceClosed() throws {
        let name = "ClickMic.showsAllButtonSettings.\(UUID().uuidString)"
        let defaults = try #require(InMemoryUserDefaults(suiteName: name))
        #expect(AppSettings(defaults: defaults).showsAllButtonSettings)
        AppSettings(defaults: defaults).showsAllButtonSettings = false
        #expect(!AppSettings(defaults: defaults).showsAllButtonSettings)
    }

    /// The window can only be as small as its content allows, so both must agree.
    @Test func smallestWindowFitsItsContentAndTitleBar() {
        #expect(LiquidGlass.minimumContentSize.height + LiquidGlass.titleBarHeight == 760)
    }

    /// The columns fill the table exactly, also in the smallest window. Titles, names and the row of the voice
    /// button have to fit, because nothing shows the rest of them. A long action is cut off and has a tooltip,
    /// so only what stands in most cells has to fit: the names of keys and “Not set”.
    @Test(arguments: [496.0, 526, 548, 700, 1200] as [CGFloat])
    func tableColumnsFillTheTableAndFitTheirTexts(total: CGFloat) throws {
        typealias Font = (size: CGFloat, weight: NSFont.Weight)
        let title: Font = (12, .regular)
        let plain: Font = (13, .regular)
        let strong: Font = (13, .medium)
        for language in AppLanguage.translations {
            let localization = localizationStore(language)
            let widths = MappingRowLayout(titles: MappingSlot.all.map { $0.title(using: localization) }).widths(in: total)
            #expect(widths.count == MappingSlot.all.count + 1)
            #expect(abs(widths.reduce(0, +) + MappingRowLayout.spacing * CGFloat(widths.count - 1) - total) < 0.01)
            guard total >= 532 else { continue }
            // Four points of space on either side of each text. A name stands next to a symbol instead.
            let name = widths[0] - 26, press = widths[1] - 8, double = widths[2] - 8, long = widths[3] - 8
            let hold = widths[4] - 8
            var cells: [(key: String, font: Font, room: CGFloat)] = [
                ("button_mapping.list.button", title, widths[0]),
                ("trigger.single_click", title, press),
                ("trigger.double_click", title, double),
                ("trigger.long_press", title, long),
                ("button_mapping.hold.entry", title, hold),
                ("button_mapping.voice_button.title", strong, name),
                ("button_mapping.voice_button.summary", plain, press + double + long + 16 + MappingRowLayout.spacing * 2),
                ("button_mapping.voice_button.open", strong, hold),
                ("button_mapping.action.not_set", plain, min(press, double, long, hold)),
                ("button_mapping.hold.summary.repeat", strong, hold),
                ("button_mapping.hold.summary.hold", strong, hold),
            ]
            cells += RemoteButton.xiaomiCases.map { ("remote.button.full.\($0.rawValue)", strong, name) }
            cells += ["escape", "return_key", "delete_backspace", "arrow_up", "arrow_down", "arrow_left", "arrow_right"]
                .map { ("action.\($0)", strong, press) }
            for (key, font, room) in cells {
                let text = localization.text(key).replacingOccurrences(of: "%1$@", with: "↓")
                let width = SettingsPageBehavior.sidebarTextWidth(text, size: font.size, weight: font.weight)
                #expect(width <= room, "\(language.rawValue) \(key): “\(text)” does not fit")
            }
        }
    }

    /// Learning takes over the remote's buttons and a recorder takes over the keyboard.
    /// Neither may go on after the place where it was started is gone.
    @Test func learningAndRecordingEndWithTheirPlaceOnThePage() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"), encoding: .utf8
        )
        #expect(source.contains(".onDisappear { model.cancelButtonGestureLearning(reason: \"section_closed\") }"))
        for function in ["editMapping(", "editMappingHold(", "closeMappingEditor("] {
            let start = try #require(source.range(of: "private func \(function)"))
            let end = try #require(source.range(of: "\n    }\n", range: start.upperBound..<source.endIndex))
            #expect(source[start.lowerBound..<end.lowerBound].contains("stopShortcutCapture()"), "\(function)")
        }
        let section = try #require(source.range(of: ".onChange(of: selectedSection) { section in"))
        #expect(source[section.upperBound...].prefix(60).contains("stopShortcutCapture()"))
    }

    @Test func mappingSaveFailureCanRecoverCommittedValue() {
        var reloads = 0
        let result = ButtonMappingWriteRecovery.perform(write: { false }, reload: {
            reloads += 1
            return true
        }, matches: { true })
        #expect(result == .saved)
        #expect(reloads == 1)
    }

    @Test func remoteMappingScrollsResetWhenSwitchingProfilesAndConnectionPhotoFollowsModel() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let connectionPanel = try #require(source.range(of: "private var connectionDevicePanel"))
        let mappingPage = try #require(source.range(
            of: "private var mappingPage",
            range: connectionPanel.upperBound..<source.endIndex
        ))
        let connectionSource = source[connectionPanel.lowerBound..<mappingPage.lowerBound]
        // The picture follows the model, and a model that is not in the catalog gets none.
        #expect(connectionSource.contains("if isRecognized, let remote = RemoteModelLibrary.shared.remote(for: profile?.model) {"))
        #expect(connectionSource.contains("} else if connected, !isRecognized {\n            UnrecognizedRemotePhoto()"))
        #expect(connectionSource.contains("UnrecognizedRemotePhoto()"))

        let mappingEnd = try #require(source.range(
            of: "private func mappingEditorPanel",
            range: mappingPage.upperBound..<source.endIndex
        ))
        let mappingSource = source[mappingPage.lowerBound..<mappingEnd.lowerBound]
        #expect(mappingSource.contains(".id(settings.selectedRemoteProfileID)"))
        #expect(mappingSource.components(
            separatedBy: ".id(settings.selectedRemoteProfileID)"
        ).count == 2)
    }

    @Test func connectionPageFallsBackToAnOnlineRemoteWhenSelectionIsOffline() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let connectionPage = try #require(settingsSource.range(of: "private var connectionPage"))
        let connectionPageEnd = try #require(settingsSource.range(
            of: "private var connectionDevicePanel",
            range: connectionPage.upperBound..<settingsSource.endIndex
        ))
        let connectionSource = settingsSource[
            connectionPage.lowerBound..<connectionPageEnd.lowerBound
        ]
        #expect(connectionSource.contains("model.selectConnectedRemoteForConnectionPage()"))
        #expect(connectionSource.contains(".onChange(of: model.connectedRemoteProfileIDs)"))

        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let fallbackMethod = try #require(modelSource.range(
            of: "func selectConnectedRemoteForConnectionPage()"
        ))
        let fallbackMethodEnd = try #require(modelSource.range(
            of: "\n    }",
            range: fallbackMethod.upperBound..<modelSource.endIndex
        ))
        let fallbackSource = modelSource[
            fallbackMethod.lowerBound..<fallbackMethodEnd.lowerBound
        ]
        #expect(fallbackSource.contains("!remoteSelectionWasManual"))
        #expect(fallbackSource.contains("!isWaitingForPreviousRemote"))
        #expect(fallbackSource.contains("isRemoteConnected(selectedID)"))
        #expect(fallbackSource.contains("applyConnectedRemoteFallback(trigger: \"connection_page\")"))
    }

    @Test func voiceInputPageOwnsTheVoiceControlsWithoutFooterActions() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let voiceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
            encoding: .utf8
        )

        #expect(SettingsPageBehavior.sidebarSections().prefix(2) == [.mapping, .voiceInput])
        #expect(settingsSource.contains("case .voiceInput:"))
        #expect(settingsSource.contains("VoiceInputSettingsView(model: model, settings: settings)"))
        #expect(voiceSource.contains("voice_input.voice_key.title"))
        #expect(!voiceSource.contains("fnTapControl"))
        #expect(!voiceSource.contains("customModeAccessory"))
        #expect(!voiceSource.contains("customTriggerCard"))
        #expect(!voiceSource.contains("voice_input.custom.record"))
        #expect(voiceSource.contains("Link(\"voice_input.website\", destination: website)"))
        #expect(voiceSource.contains("settings.voiceInputTool == tool"))
        #expect(!voiceSource.contains("voice_input.tool.status.manual"))
        #expect(!voiceSource.contains("website.host"))
        #expect(voiceSource.contains("automaticInputSourceOptions"))
        #expect(voiceSource.contains("voice_input.auto_switch.title"))
        #expect(voiceSource.contains("toggleAutomaticInputSourceSwitch()"))
        #expect(voiceSource.contains("applyAutomaticInputSourceSwitchDefaultIfNeeded"))
        #expect(voiceSource.contains("currentInputSourceID: currentInputSourceID"))
        #expect(voiceSource.contains("voiceTestField"))
        #expect(voiceSource.contains("@State private var voiceTestText"))
        #expect(voiceSource.contains("voice_input.test.placeholder"))
        #expect(voiceSource.contains("Color.accentColor"))
        #expect(!voiceSource.contains("Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255)"))
        #expect(voiceSource.contains("isVoiceTestFieldFocused = true"))
        #expect(voiceSource.contains("model.automaticInputSourceSwitchFailed"))
        #expect(voiceSource.contains("voice_input.auto_switch.failed_hint"))
        #expect(voiceSource.contains("VoiceInputToolActionService.isRunning"))
        #expect(voiceSource.contains("runningTools"))
        #expect(voiceSource.contains("isToolRunning: tool.isApplication ? runningTools.contains(tool) : nil"))
        #expect(voiceSource.contains("voice_input.tool.status.opened"))
        #expect(voiceSource.contains("voice_input.tool.status.not_opened"))
        #expect(voiceSource.contains("runningTools.contains(tool)"))
        #expect(voiceSource.contains("NSWorkspace.didLaunchApplicationNotification"))
        #expect(voiceSource.contains("NSWorkspace.didTerminateApplicationNotification"))
        #expect(!voiceSource.contains("voice_input.auto_switch.detail"))
        #expect(!voiceSource.contains("autoSwitchStatusIcon"))
        #expect(!voiceSource.contains("selected ? adaptiveGreen : .secondary"))
        #expect(voiceSource.contains("Spacer(minLength: 24)"))
        #expect(voiceSource.contains("inputSourceDropdownList"))
        #expect(voiceSource.contains("isInputSourceListExpanded"))
        #expect(!voiceSource.contains(".popover"))
        #expect(!voiceSource.contains("Label(source.name, systemImage: \"checkmark\")"))
        #expect(!settingsSource.contains("Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255)"))
        #expect(settingsSource.contains("let selectedTint = Color.accentColor"))
        #expect(!settingsSource.contains("voiceHandoffRemainingCount"))
        #expect(!settingsSource.contains("voice_input.handoff.badge.remaining"))
        #expect(!voiceSource.contains("handoffCard"))
        #expect(!voiceSource.contains("VoiceToolHandoff"))

        // What is wrong and what fixes it is at the top of the page, not inside the closed options.
        let readinessStart = try #require(voiceSource.range(of: "private func readinessAction"))
        let readinessEnd = try #require(voiceSource.range(
            of: "private func readinessButton",
            range: readinessStart.upperBound..<voiceSource.endIndex
        ))
        let readinessSource = voiceSource[readinessStart.lowerBound..<readinessEnd.lowerBound]
        for action in [
            "voice_input.tool.install",
            "model.setVoiceKeyMode(.function)",
            "model.requestAccessibilityPermission(source: .settings)",
            "action: onOpenConnection",
            "isInputSourceListExpanded = true",
            "openToolButton(settings.voiceInputTool)",
        ] {
            #expect(readinessSource.contains(action), "\(action)")
        }
        let optionsStart = try #require(voiceSource.range(of: "private var optionsCard"))
        let optionsEnd = try #require(voiceSource.range(
            of: "private var setupInstructions",
            range: optionsStart.upperBound..<voiceSource.endIndex
        ))
        let optionsSource = voiceSource[optionsStart.lowerBound..<optionsEnd.lowerBound]
        #expect(optionsSource.components(separatedBy: "MoreOptions(").count - 1 == 2)
        #expect(optionsSource.contains("isOpen: inputSourceOptionsOpenings > 0"))
        #expect(optionsSource.contains("isOpen: newlyPickedTool == settings.voiceInputTool"))
        #expect(voiceSource.contains("guard automaticInputSourceNeedsAttention else { return }"))
        #expect(!voiceSource.contains("voice_input.settings.open_app_settings"))
        #expect(!voiceSource.contains("voice_input.tool.action.open_app"))
        #expect(!voiceSource.contains("voice_input.tool.activate.opened"))

        let selectStart = try #require(voiceSource.range(of: "private func selectTool"))
        let selectEnd = try #require(voiceSource.range(
            of: "private var readinessCard",
            range: selectStart.upperBound..<voiceSource.endIndex
        ))
        let selectSource = voiceSource[selectStart.lowerBound..<selectEnd.lowerBound]
        #expect(selectSource.contains("model.setVoiceInputTool(tool)"))
        #expect(!selectSource.contains("VoiceInputToolActionService.activate"))
        // 模式在 Fn 点按关闭时禁用；Typeless 在 Fn 语音键下自动启用 Fn 点按，不显示重复开关。
        // Tools, keys and modes share one button, which is off while a voice session is running.
        #expect(voiceSource.contains("choiceButton(selected: selected, enabled: fnTapReadyForVoiceInput)"))
        #expect(voiceSource.contains("isEnabled: enabled && !model.isVoiceTriggerShortcutEditingBlocked"))
        let choiceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/PageComponents.swift"), encoding: .utf8
        )
        #expect(choiceSource.contains(".disabled(!isEnabled)"))
        #expect(!voiceSource.contains("copySummary"))
        #expect(!voiceSource.contains("resetButton"))

        let bridgeSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let targetStart = try #require(bridgeSource.range(
            of: "private lazy var preferredInputSourceMonitor"
        ))
        let targetEnd = try #require(bridgeSource.range(
            of: "private lazy var voiceInputDestinationCoordinator",
            range: targetStart.upperBound..<bridgeSource.endIndex
        ))
        let targetSource = bridgeSource[targetStart.lowerBound..<targetEnd.lowerBound]
        #expect(targetSource.contains("automaticInputSourceTargetID ?? \"\""))
        #expect(bridgeSource.contains("availableInputSourceIDs: Set<String> = []"))
        #expect(bridgeSource.contains("applyAutomaticInputSourceSwitchDefaultIfNeeded"))
        let updateStart = try #require(bridgeSource.range(of: "private func updateVoiceKeyState"))
        let updateEnd = try #require(bridgeSource.range(
            of: "private func forceHardwareVoiceKeyRelease",
            range: updateStart.upperBound..<bridgeSource.endIndex
        ))
        let updateSource = bridgeSource[updateStart.lowerBound..<updateEnd.lowerBound]
        #expect(updateSource.contains("automaticInputSourceSwitchFailed = !prepared"))
        #expect(updateSource.contains("finishAfterAudioDrain(reason: \"pending_down_rejected\")"))
        let injectionStart = try #require(updateSource.range(
            of: "guard KeyboardInjector.setVoiceKeyPressed(mode, isPressed: shouldHold)"
        ))
        let injectionEnd = try #require(updateSource.range(
            of: "keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: \"event_submitted\")",
            range: injectionStart.upperBound..<updateSource.endIndex
        ))
        let injectionSource = updateSource[injectionStart.lowerBound..<injectionEnd.lowerBound]
        #expect(!injectionSource.contains("mode != .function"))
        #expect(injectionSource.contains("if shouldHold {"))
        #expect(injectionSource.contains("preferredInputSourceMonitor.endVoiceSession()"))
        #expect(injectionSource.contains("finishAfterAudioDrain(reason: \"event_submit_failed\")"))
        let endStart = try #require(bridgeSource.range(of: "private func endVoiceSessionIfNeeded"))
        let endEnd = try #require(bridgeSource.range(
            of: "private var currentVoiceUsageSource",
            range: endStart.upperBound..<bridgeSource.endIndex
        ))
        let endSource = bridgeSource[endStart.lowerBound..<endEnd.lowerBound]
        #expect(endSource.contains("preferredInputSourceMonitor.endVoiceSession()"))
        #expect(endSource.contains("preferredInputSourceMonitor.finishAfterAudioDrain"))
    }

    @Test func typelessSecondStepOmitsDuplicateFnTapSwitch() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let voiceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
            encoding: .utf8
        )
        let bridgeSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        #expect(!voiceSource.contains("fnTapControl"))
        #expect(!voiceSource.contains("voice_input.fn_tap.title"))
        #expect(voiceSource.contains("if settings.voiceInputTool == .typeless, selectedToolInstalled {"))
        #expect(voiceSource.contains("typelessModeButtons"))
        #expect(bridgeSource.contains("settings.voiceFnTapModeEnabled = true"))
        #expect(bridgeSource.contains("if settings.voiceInputTool.requiresFunctionTap {"))
        #expect(bridgeSource.contains("onSessionIdle:"))
        #expect(bridgeSource.contains("notifyVoiceFnTapCleanupStateChanged()"))
        #expect(bridgeSource.contains("objectWillChange.send()"))
        #expect(bridgeSource.contains("private var softwareFnHoldRequested: Bool"))
        #expect(bridgeSource.contains("softwareFnHold"))
        #expect(bridgeSource.contains("VOICE INPUT fn_hold"))
        #expect(bridgeSource.contains("VOICE INPUT source_ready"))
        #expect(bridgeSource.contains("waitForSoftwareVoiceKeyReleaseBeforeRestore"))
        #expect(bridgeSource.contains("VOICE INPUT voice_key_release"))
        #expect(bridgeSource.contains("voice_key_release phase=scheduled"))
        #expect(bridgeSource.contains("softwareVoiceKeyReleaseSettleMilliseconds = 1_500"))
        #expect(bridgeSource.contains("restoresPrevious: settings.restorePreviousInputSourceEnabled"))
        #expect(bridgeSource.contains("event_type=\\(eventType)"))
        #expect(bridgeSource.contains("waitForSoftwareFnSourceReady"))
        #expect(bridgeSource.contains("VOICE INPUT source_ready_settle"))
        #expect(bridgeSource.contains("lastExplicitSessionSwitchedInputSource"))
        #expect(bridgeSource.contains("hasActiveManagedInputSourceSwitch"))
        #expect(bridgeSource.contains("voiceKeyReleaseGeneration"))
        #expect(bridgeSource.contains("source_ready_settle result=aborted"))
        #expect(bridgeSource.contains("finishAfterAudioDrain(reason: \"source_ready_aborted\")"))
        #expect(voiceSource.contains("enabledInputSourcesDidChangeNotification"))
        #expect(voiceSource.contains("refreshInputSources(trigger: \"menu_open\")"))
        #expect(voiceSource.contains("refreshInputSources(trigger: \"enabled_sources_changed\")"))
        #expect(voiceSource.contains("source_catalog refresh"))
        #expect(voiceSource.contains("target_available="))
    }

    /// 语音键卡片只负责导航到独立的语音输入页，不再在按键页插入第二份编辑面板。
    @Test func voiceKeyCardNavigatesToTheDedicatedVoiceInputPage() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let voiceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("onVoiceSettings: openVoiceInputSettings"))
        #expect(settingsSource.contains("private func openVoiceInputSettings()"))
        #expect(settingsSource.contains("selectedSection = .voiceInput"))
        #expect(!settingsSource.contains("private func mappingVoiceSettingsPanel"))
        #expect(!settingsSource.contains("isMappingVoiceSettingsPresented"))
        #expect(voiceSource.contains("toolAndKeyCard"))
        #expect(voiceSource.contains("toolButton"))
        #expect(voiceSource.contains("typelessModeButtons"))
    }

    @Test func voiceSessionStopDoesNotTriggerInputFocus() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let voiceStart = try #require(source.range(of: "func bluetoothBridgeDidStartVoice"))
        let voiceStop = try #require(source.range(
            of: "func bluetoothBridgeDidStopVoice",
            range: voiceStart.upperBound..<source.endIndex
        ))
        let nextDelegate = try #require(source.range(
            of: "func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didDecode",
            range: voiceStop.upperBound..<source.endIndex
        ))
        let startSource = source[voiceStart.lowerBound..<voiceStop.lowerBound]
        let stopSource = source[voiceStop.lowerBound..<nextDelegate.lowerBound]

        #expect(!startSource.contains("focusFrontmostComposer"))
        #expect(!stopSource.contains("VoiceShortTapFocusPolicy"))
        #expect(!stopSource.contains("focusFrontmostComposer"))
        #expect(!stopSource.contains("voice_short_tap_focus"))
        #expect(!source.contains("settings.voiceShortTapFocusEnabled"))
    }

    @Test func settingsWindowDragsOnlyFromDedicatedTopArea() throws {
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
        let sidebarStart = try #require(settingsSource.range(of: "private var sidebar: some View {"))
        let visibleSectionsStart = try #require(settingsSource.range(
            of: "private var visibleSections: [SettingsSection]",
            range: sidebarStart.upperBound..<settingsSource.endIndex
        ))
        let sidebarSource = settingsSource[sidebarStart.lowerBound..<visibleSectionsStart.lowerBound]

        #expect(appSource.contains("window.isMovableByWindowBackground = false"))
        #expect(!appSource.contains("window.isMovableByWindowBackground = true"))
        #expect(settingsSource.contains("WindowDragArea()"))
        #expect(settingsSource.contains("window?.performDrag(with: event)"))
        #expect(settingsSource.contains("SettingsPageBehavior.sidebarTopDragHeight"))
        #expect(!sidebarSource.contains(".ignoresSafeArea(.container, edges: .top)"))
    }

    @MainActor
    @Test func whatScrollsUnderTheTitleOfAPageCannotBeSeen() throws {
        let size = NSSize(width: 300, height: 200)
        let page = NSHostingView(rootView: ScrollView {
            Color(red: 1, green: 0, blue: 0).frame(maxWidth: .infinity).frame(height: 2_000)
        }.pageBar { Color.clear.frame(height: LiquidGlass.titleBarHeight) })
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = page
        page.layoutSubtreeIfNeeded()
        func scrollView(in view: NSView) -> NSScrollView? {
            view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first
        }
        let scroll = try #require(scrollView(in: page))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 300))
        scroll.reflectScrolledClipView(scroll.contentView)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let picture = try #require(page.bitmapImageRepForCachingDisplay(in: page.bounds))
        page.cacheDisplay(in: page.bounds, to: picture)

        /// How red the page is, a number of points below its top.
        func redness(at y: CGFloat) throws -> CGFloat {
            let scale = CGFloat(picture.pixelsHigh) / size.height
            let color = try #require(picture.colorAt(x: picture.pixelsWide / 2, y: Int(y * scale))?
                .usingColorSpace(.deviceRGB))
            return color.redComponent - color.greenComponent
        }
        // The colors of the display change the numbers a little.
        let uncovered = try redness(at: 120)
        #expect(uncovered > 0.5)
        #expect(try redness(at: 10) < 0.02)
        #expect(try redness(at: 32) < 0.02)
        // It fades out, without a line.
        let middle = try redness(at: 45)
        #expect(middle > uncovered * 0.1 && middle < uncovered * 0.9)
        #expect(try redness(at: 60) == uncovered)
    }

    @Test func settingsWindowEstablishesItsFullSizeBeforeCentering() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )

        let frameSize = try #require(appSource.range(
            of: "private static let settingsWindowFrameSize = NSSize(width: 1067, height: 760)"
        ))
        let contentSize = try #require(appSource.range(
            of: "window.setContentSize(contentRect.size)"
        ))
        let autosave = try #require(appSource.range(
            of: "window.setFrameAutosaveName(\"RemoteMicSettings\")",
            range: contentSize.upperBound..<appSource.endIndex
        ))
        let center = try #require(appSource.range(
            of: "window.center()",
            range: autosave.upperBound..<appSource.endIndex
        ))

        #expect(frameSize.upperBound <= contentSize.lowerBound)
        #expect(contentSize.upperBound <= autosave.lowerBound)
        #expect(autosave.upperBound <= center.lowerBound)
    }

    @Test func settingsWindowKeepsStandardWindowActionsAndAppliesDockPreference() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )

        #expect(appSource.contains("window.hidesOnDeactivate = false"))
        #expect(appSource.contains("window.delegate = self"))
        #expect(appSource.contains("delegate.updateDockActivationPolicy(source: \"launch\")"))
        #expect(appSource.contains("isSettingsWindowOpen = true\n        updateDockActivationPolicy(source: \"window_open\")"))
        #expect(appSource.contains("isSettingsWindowOpen = false\n        updateDockActivationPolicy(source: \"window_close\")"))
        #expect(appSource.contains("model.settings.showDockIcon = isVisible\n        updateDockActivationPolicy(source: \"dock_toggle\")"))
        #expect(appSource.contains("updateDockActivationPolicy(source: \"configuration_import\")"))
        #expect(appSource.contains("func windowWillClose(_ notification: Notification)"))
        #expect(appSource.contains("func windowDidMiniaturize(_ notification: Notification)"))
        #expect(appSource.contains("func windowDidDeminiaturize(_ notification: Notification)"))
        #expect(appSource.contains("source: \"window_miniaturized\""))
        #expect(appSource.contains("source: \"window_deminiaturized\""))
        #expect(appSource.contains("#selector(showSettingsFromStatusMenu)"))
        #expect(!appSource.contains("window.canHide = false"))
        #expect(appSource.contains("NSApp.keyWindow?.performClose(nil)"))
        #expect(appSource.contains("performMiniaturize:"))
        #expect(appSource.contains("hideOtherApplications:"))
        #expect(appSource.contains("unhideAllApplications:"))
        #expect(appSource.contains("NSApp.windowsMenu = windowMenu"))
    }

    @Test(arguments: [false, true], [false, true])
    func dockPolicyHonorsPreferenceAndAnOpenSettingsWindow(
        showDockIcon: Bool,
        isSettingsWindowOpen: Bool
    ) {
        let policy = SettingsWindowActivationPolicy.value(
            showDockIcon: showDockIcon,
            isSettingsWindowOpen: isSettingsWindowOpen
        )
        #expect(policy == (!showDockIcon && !isSettingsWindowOpen ? .accessory : .regular))
    }

    @Test(arguments: [false, true], [false, true])
    func startupOpensSettingsIfBothEntryPointsAreDisabled(
        showDockIcon: Bool,
        showStatusBarIcon: Bool
    ) {
        #expect(AppEntryPointVisibilityPolicy.shouldShowMainWindow(
            baseLaunchDecision: false,
            showDockIcon: showDockIcon,
            showStatusBarIcon: showStatusBarIcon
        ) == (!showDockIcon && !showStatusBarIcon))
        #expect(AppEntryPointVisibilityPolicy.shouldShowMainWindow(
            baseLaunchDecision: true,
            showDockIcon: showDockIcon,
            showStatusBarIcon: showStatusBarIcon
        ))
    }

    @Test func menuBarVisibilityKeepsTheSystemReopenPath() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        #expect(appSource.contains("guard statusItem == nil else"))
        #expect(appSource.contains("NSStatusBar.system.removeStatusItem(statusItem)"))
        #expect(appSource.contains("source: \"configuration_import\""))
        #expect(appSource.contains("source=application_reopen"))
    }

    @Test func systemMediaAndVolumeSummariesUseUnambiguousLabels() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let remoteButtonsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteButtons.swift"),
            encoding: .utf8
        )

        // 各页面共用同一套动作语义名：
        // 不再有 Vol+ / Vol- 短标签，音量、方向与内置按键动作统一读语义名表。
        #expect(!settingsSource.contains("action.system_volume_up_short"))
        #expect(!settingsSource.contains("action.system_volume_down_short"))
        for (language, texts) in try allTexts() {
            for (arrow, symbol) in ["up": "↑", "down": "↓", "left": "←", "right": "→"] {
                #expect(texts["action.arrow_\(arrow)"] == symbol, "\(language)")
            }
        }
        // Two actions with one name could not be told apart in the list.
        for language in AppLanguage.translations {
            let localization = localizationStore(language)
            let names = ButtonAction.allCases.map { $0.displayName(using: localization) }
            let repeated = Dictionary(grouping: names) { $0 }.filter { $0.value.count > 1 }.keys.sorted()
            #expect(repeated == [], "\(language.rawValue)")
        }
        #expect(remoteButtonsSource.contains(#"case .appSwitcher: return localization.text("action.app_switcher")"#))
        #expect(remoteButtonsSource.contains("if self == .showDesktop"))
    }

    /// 「锁定当前按键」的开关已移除，但它的行为固定保留：按下实体遥控器不得移动选中项，
    /// 否则正在编辑的按键会被刚按下的按键顶掉。
    @Test func mappingSelectionNeverFollowsPhysicalPresses() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        // 没有开关、没有策略、也没有把 activeRemoteButtons 接回选中项的通路。
        #expect(!settingsSource.contains("isMappingSelectionLocked"))
        #expect(!settingsSource.contains("mappingSelectionLockControl"))
        #expect(!settingsSource.contains("MappingSelectionPolicy"))
        #expect(!settingsSource.contains(".onReceive(model.$activeRemoteButtons)"))
        #expect(!settingsSource.contains("button_mapping.selection_lock"))
        // 按键仍要在画布上显示按下态，锁定只影响选中项。
        #expect(settingsSource.contains("Set(model.activeRemoteButtons.map(RemoteModelKey.init))"))
        #expect(try !englishTexts().keys.contains { $0.hasPrefix("button_mapping.selection_lock") })
    }

    /// 已配置动作的文字跟随系统主题色；未配置动作仍保持次要文字色。
    @Test func configuredActionTextUsesAccentColor() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let canvas = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/ButtonMappingViews.swift"),
            encoding: .utf8
        )
        let settings = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        // Both the tiles next to the remote and the table use it.
        #expect(canvas.components(
            separatedBy: "summary.isConfigured ? Color.accentColor : Color.secondary"
        ).count - 1 == 2)
        #expect(settings.contains("isConfigured: mappingActionIsConfigured(for: button, trigger: trigger)"))
        #expect(settings.contains(
            "mappingConfiguration(for: button, trigger: trigger).action != .disabled"
        ))
    }

    @Test func customMappingPromptsOnlyWhenAnEnabledPermissionIsMissing() {
        #expect(MappingPermissionPolicy.requiresPrompt(
            enabled: true,
            inputMonitoringGranted: false,
            accessibilityGranted: true
        ))
        #expect(MappingPermissionPolicy.requiresPrompt(
            enabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: false
        ))
        #expect(!MappingPermissionPolicy.requiresPrompt(
            enabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true
        ))
        #expect(!MappingPermissionPolicy.requiresPrompt(
            enabled: false,
            inputMonitoringGranted: false,
            accessibilityGranted: false
        ))
    }

    @Test func redesignedPagesKeepEveryExistingUserAction() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let mappingCanvasSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/ButtonMappingViews.swift"),
            encoding: .utf8
        )
        let shortcutPickerSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/KeyboardShortcutPicker.swift"),
            encoding: .utf8
        )
        let voiceInputSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
            encoding: .utf8
        )
        let permissionSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsPermissionOverview.swift"),
            encoding: .utf8
        )
        let source = settingsSource + mappingCanvasSource + shortcutPickerSource + voiceInputSource + permissionSource

        for requiredAction in [
            "model.reconnect()",
            "model.applyAudioSettings()",
            "model.refreshAudioDevices()",
            "model.setAutomaticInputSourceSwitchEnabled",
            "setMappingAction(action, for: button, trigger: trigger)",
            "if action == .toggleDarkMode",
            "requestAutomationPermission()",
            "SettingsPageBehavior.automationAuthorizationResult(for: outcome)",
            "permission.automation.title",
            "permission.automation.denied_notice",
            "setMappingShortcut(",
            "pickCustomApplicationProfile(",
            "recordCustomApplicationInput(profileID:",
            "setMappingApplicationProfileID(",
            ".openCustomApplication",
            "settings.resetBindings()",
        ] {
            #expect(source.contains(requiredAction), Comment(rawValue: requiredAction))
        }

        #expect(source.contains("ButtonTrigger.allCases"))
        #expect(!source.contains("isMappingSelectionLocked"))
        #expect(!source.contains("remoteDeviceBindingPanel"))
        #expect(!source.contains("SidebarGlassModifier"))
        #expect(source.contains(".focusEffectDisabled()"))
        #expect(source.contains("SettingsPageBehavior.sidebarTopDragHeight"))
        let sidebarStart = try #require(source.range(of: "private var sidebar: some View {"))
        let visibleSectionsStart = try #require(source.range(
            of: "private var visibleSections: [SettingsSection]",
            range: sidebarStart.upperBound..<source.endIndex
        ))
        let sidebarSource = source[sidebarStart.lowerBound..<visibleSectionsStart.lowerBound]
        #expect(!sidebarSource.contains(".ignoresSafeArea(.container, edges: .top)"))
        #expect(source.contains("pressed: pressedMappingKeys"))
        #expect(source.contains("pressed: model.activeRemoteButtons"))
        #expect(source.contains(".toggleStyle(.switch)"))
        #expect(source.contains("button_mapping.permission_prompt.open"))
        #expect(source.contains("Text(\"button_mapping.rapid_press\")"))
        #expect(source.contains("set: { settings.setAllowsRapidPress($0, for: button) }"))
        #expect(source.contains("button_mapping.hold.rapid_press_description"))
        #expect(source.contains("button_mapping.rapid_press_help"))
        #expect(source.contains("openVoiceInputSettings"))
        #expect(source.contains("ScrollView(.horizontal, showsIndicators: false)"))
        #expect(source.contains("!snapshot.single.action.allowsRepeat"))
        #expect(source.contains("ButtonActionCategory.allCases"))
        #expect(source.contains("MappingActionFilter.visibleCases"))
        // 自定义按键紧接基础按键；之后是打开 App → 鼠标。
        #expect(MappingActionFilter.visibleCases() == [
            .all, .basicKeys, .customShortcuts, .systemAndMedia, .custom,
            .applications, .mouse,
        ])
        #expect(source.contains("MouseMoveDistanceEditor"))
        #expect(source.contains("button_mapping.mouse_distance.label"))
        #expect(source.contains("settings.mouseClickOnOKEnabled"))
        #expect(source.contains("button_mapping.mouse_click_on_ok.label"))
        #expect(source.contains("button_mapping.action_filter.mouse"))
        #expect(source.contains("mappingActionFilter = .customShortcuts"))
        #expect(source.contains("if category == .customShortcuts,"))
        #expect(source.contains("Button(\"button_mapping.action_filter.custom_shortcuts\")"))
        #expect(source.contains("source=basic_keys_header"))
        #expect(source.contains("result=editor_presented"))
        #expect(source.contains("configured: configured\n                    )\n                }\n            }"))
        // 点按键只打开动作编辑器，不能顺带把「按住」面板带出来。
        #expect(source.contains(
            "mappingHoldEditingButton = nil\n        mappingEditingTarget = ShortcutEditingTarget("
        ))
        // 点按键时落在它已配置动作所属的胶囊；未配置或禁用时回落到「全部」。
        #expect(source.contains("mappingFilterForConfiguredAction("))
        #expect(source.contains("MappingActionFilter.configuredAction("))
        #expect(source.contains("action == .disabled ? nil : action.category"))
        // 打开编辑器滚到胶囊而不是面板顶部，否则胶囊会被顶出视口。
        #expect(source.contains("? \"mapping-hold-editor\" : \"mapping-action-filter\""))
        #expect(source.contains("proxy.scrollTo(anchor, anchor: .top)"))
        #expect(source.contains("mappingActionFilterControl"))
        #expect(source.contains("customApplicationTargetPicker("))
        // 聚焦方式与滚动区域在独立的「聚焦与翻页」页面，按键编辑区只留只读状态与跳转。
        #expect(source.contains("applicationsPage"))
        #expect(source.contains("custom_application.go_configure"))
        #expect(source.contains("applicationBindingSection"))
        // APP 档案必须能移除，且移除前要有二次确认与绑定检查。
        #expect(source.contains("removeCustomApplicationProfile"))
        #expect(source.contains("custom_application.remove_blocked"))
        #expect(source.contains("custom_application.remove_confirm_title"))
        #expect(source.contains("settings.section.applications"))
        #expect(source.contains("settings.section.applications.sidebar"))
        #expect(!source.contains("applicationFocusEditor("))
        #expect(!source.contains("applicationFocusProfileID"))
        #expect(source.contains("custom_application.focus.scope_note"))
        // 「聚焦与翻页」只切换正在配置的 App，不得改写当前按键动作。
        #expect(!source.contains("bindCustomApplication("))
        // 聚焦方式与滚动区域不能折叠进「打开 App」的动作组。
        #expect(!source.contains("private func customApplicationEditor("))
        #expect(source.contains("ButtonActionCategory.allCases.filter(mappingActionFilter.includes)"))
        #expect(source.contains("category == .applications"))
        // Holding a button is its own tile, next to the three presses. Only one editor shows at a time.
        #expect(source.contains("} else if mappingHoldEditingButton == button {"))
        // The times for double and long presses stay closed until they are asked for.
        #expect(source.contains("mappingGestureTimingPanel()"))
        #expect(source.contains("MoreOptions(\n                localization.text(\"button_mapping.gesture.title\")"))
        // 语音键不是胶囊：它只在画布上的语音键卡片出现。
        #expect(!source.contains("case .voiceKey"))
        // 标题图标与按键名按视觉居中成组；不同 SF Symbol 字形高度不同，
        // 用固定基线偏移会让菜单键、上下键看起来忽高忽低。
        #expect(!source.contains("alignmentGuide(.firstTextBaseline)"))
        // 横向滚动容器内容左右各留 2pt，避免 ScrollView 裁掉首个分类胶囊的描边和圆角。
        #expect(settingsSource.contains(".padding(.horizontal, 2)"))
        // 每次点按键都发滚动请求：重复点同一颗键时不能只依赖 onChange。
        #expect(source.contains("mappingFilterScrollRequest &+= 1"))
        // 「输入框」分类只有一个动作：提示语放在它右侧，指向真正配置学习入口的页面。
        #expect(source.contains("inputFocusActionControls("))
        #expect(source.contains("button_mapping.focus_input.app_adaptation_hint"))
        // 提示语里的「聚焦与翻页」页面入口是可点跳转的按钮，不是死文字。
        #expect(source.contains("focus-input-app-adaptation-link"))
        // 「目标 APP」选择器属于「打开 App」分类，切到其他胶囊后必须一起隐藏，
        // 不能只凭当前动作是「打开自定义 APP」就常驻。
        #expect(source.contains("mappingActionFilter.includes(.applications)"))
        #expect(source.contains("button_mapping.action_filter.all"))
        #expect(source.contains(".frame(maxWidth: .infinity, alignment: .leading)"))
        #expect(source.contains("in: Capsule()"))
        #expect(source.contains(".accessibilityAddTraits(isSelected ? .isSelected : [])"))
        #expect(source.contains("LazyVGrid("))
        // 动作编辑面板保留停用开关，但不提供「关闭」按钮。
        let editorPanelStart = try #require(settingsSource.range(of: "private func mappingEditorPanel"))
        let editorPanelEnd = try #require(settingsSource.range(
            of: "private var connectedRemoteProfiles",
            range: editorPanelStart.upperBound..<settingsSource.endIndex
        ))
        let editorPanelSource = settingsSource[editorPanelStart.lowerBound..<editorPanelEnd.lowerBound]
        #expect(editorPanelSource.contains("button_mapping.action.disable_switch"))
        #expect(!editorPanelSource.contains("Button(\"common.action.close\")"))
        #expect(source.contains(").filter { $0 != .disabled }"))
        #expect(!source.contains("DisclosureGroup(isExpanded: $isPresetApplicationActionsExpanded)"))
        #expect(!source.contains("isPresetApplicationActionsExpanded"))
        #expect(source.contains("custom_application.accessibility.learn_help"))
        #expect(!source.contains(".popover(item: $mappingEditingTarget)"))
        #expect(!source.contains(".sheet(item: $shortcutEditingTarget)"))
        #expect(!source.contains("ApplicationShortcutEditorSheet"))
        #expect(source.contains("shortcut.editor.click_first_help"))
        #expect(source.contains("shortcut.editor.recording_prompt"))
        #expect(source.contains("shortcut.editor.success"))
        #expect(source.contains("KeyboardShortcutPicker("))
        #expect(source.contains(".accessibilityLabel(Text(detail()))"))
        #expect(source.contains("KeyboardShortcutPreset.allCases"))
        #expect(source.contains("StandardKeyboardKey.mainRows"))
        #expect(source.contains("StandaloneKeyboardModifier.allCases"))
        #expect(source.contains(".pickerStyle(.segmented)"))
        #expect(!source.contains("NSEvent.addLocalMonitorForEvents(matching: .keyDown)"))
        #expect(!mappingCanvasSource.contains("size: 8"))
        #expect(!mappingCanvasSource.contains("size: 9"))
        #expect(!mappingCanvasSource.contains("size: 10"))
        #expect(!mappingCanvasSource.contains("size: 11"))
        #expect(!mappingCanvasSource.contains("minimumScaleFactor"))
        #expect(source.contains("RemoteModelLibrary.shared.remote(for: settings.selectedRemoteProfile?.model)"))
        #expect(!mappingCanvasSource.contains("RemoteModelView"))

        let voiceFnToggle = "Toggle(\"connection.voice_fn_tap.enabled\""
        #expect(!source.contains(voiceFnToggle))
        #expect(source.contains("VoiceInputSettingsView(model: model, settings: settings)"))
    }

    @Test func mappingCardsKeepThreeActionColumnsAndUseASeparateHoldEditor() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let canvas = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/ButtonMappingViews.swift"),
            encoding: .utf8
        )
        let settings = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let renderer = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsScreenshotRenderer.swift"),
            encoding: .utf8
        )

        #expect(MappingSlot.all == [.press(.singleClick), .press(.doubleClick), .press(.longPress), .hold])
        #expect(canvas.components(separatedBy: "ForEach(MappingSlot.all)").count - 1 == 3)
        #expect(settings.contains("mappingHoldEditorPanel(button)"))
        #expect(settings.contains("RemoteButtonHoldMode.selectableCases"))
        #expect(settings.contains(".disabled(!blockers.isEmpty)"))
        #expect(settings.contains("reconcileMappingHoldMode(afterChanging: button, operationID: operationID)"))
        #expect(settings.contains("guard let mode = RemoteButtonHoldModeDefault.storedMode"))
        #expect(!settings.contains("resolvedMode == .repeatSingle, repeatSingle.unavailableReason != nil"))
        #expect(!settings.contains("mappingInteractionControl"))
        #expect(!settings.contains("holdSingle"))
        #expect(renderer.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_HOLD_EDITOR"))
        #expect(renderer.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_HOLD_MODE"))
        #expect(renderer.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_MODEL"))
        #expect(settings.contains("blockers.map(holdBlockerText)"))
        #expect(settings.contains("snapshot.allowsKeyHold = button.allowsKeyHold"))
        let panelStart = try #require(settings.range(of: "private func mappingHoldEditorPanel("))
        let modesStart = try #require(settings.range(of: "private func availableHoldModes("))
        let titleStart = try #require(settings.range(of: "private func mappingHoldOptionTitle("))
        let columnStart = try #require(settings.range(of: "private func mappingHoldOptionColumn("))
        let timingStart = try #require(settings.range(of: "private var mappingGestureTimingSection:"))
        let panel = settings[panelStart.lowerBound..<modesStart.lowerBound]
        #expect(!panel.contains("button_mapping.hold.current_setting"))
        #expect(!panel.contains("button_mapping.hold.timing_help"))
        let modes = settings[modesStart.lowerBound..<titleStart.lowerBound]
        #expect(modes.contains("snapshot.allowsKeyHold"))
        #expect(!modes.contains("blockers(for:"))
        let column = settings[columnStart.lowerBound..<timingStart.lowerBound]
        #expect(column.contains("button_mapping.hold.timing_help"))
        #expect(!settings.contains("button_mapping.hold.paused_tag"))
    }

    @Test func remoteCardsShowCompleteNamesWithoutDuplicateConnectionSummary() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        for (language, texts) in try allTexts() {
            #expect(texts["remote.device.model.rc001"] != texts["remote.device.model.rc003"], "\(language)")
        }

        let shared = try String(contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteDeviceCard.swift"), encoding: .utf8)
        #expect(settingsSource.contains("return RemoteDeviceCard("))
        #expect(settingsSource.contains("remoteDeviceCard(profile, history: true)"))
        #expect(shared.contains("Text(modelName)"))
        #expect(shared.contains("Text(systemName)"))
        #expect(shared.contains("Image(systemName: \"bolt.fill\")"))
        #expect(shared.contains("SettingsPageBehavior.mappingRemoteCardHeight"))
        #expect(shared.contains("SettingsPageBehavior.mappingRemoteCardWidth"))
        // The whole card must route to device selection; a background-only gesture
        // leaves the text rows as dead zones. Text and battery carry their own gestures
        // because macOS Text views consume the click before the background.
        #expect(shared.components(separatedBy: ".onTapGesture(perform: onSelect)").count - 1 >= 6)
        for symbol in ["battery.0percent", "battery.25percent", "battery.50percent", "battery.75percent", "battery.100percent"] {
            #expect(shared.contains(symbol))
        }

        let panelStart = try #require(settingsSource.range(of: "private var connectionDevicePanel"))
        let panelEnd = try #require(settingsSource.range(
            of: "private var mappingPage",
            range: panelStart.upperBound..<settingsSource.endIndex
        ))
        let panelSource = settingsSource[panelStart.lowerBound..<panelEnd.lowerBound]
        #expect(!panelSource.contains("Text(selectedRemoteDisplayName)"))

        #expect(appSource.contains(
            "fileMenu.addItem(menuItem(\"menu.open_log_folder\", action: #selector(showLog)))"
        ))
    }

    @Test func remoteCardBatteryTrailsActionButtonsForEveryModel() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteDeviceCard.swift"),
            encoding: .utf8
        )
        let connection = try #require(source.range(of: "if let connectionTitle {"))
        let battery = try #require(source.range(of: "if showsBattery { batteryLabel }"))
        #expect(connection.lowerBound < battery.lowerBound)
        #expect(source.components(separatedBy: "if showsBattery { batteryLabel }").count - 1 == 1)
    }

    /// The remotes are at the foot of the sidebar, in their own box above the statistics, on every page.
    @Test func sidebarShowsTheConnectedRemotesOrTheWayToConnectOne() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"), encoding: .utf8
        )
        func part(from start: String, to end: String) throws -> Substring {
            let lower = try #require(source.range(of: start))
            let upper = try #require(source.range(of: end, range: lower.upperBound..<source.endIndex))
            return source[lower.lowerBound..<upper.lowerBound]
        }
        let sidebar = try part(from: "private var sidebar: some View", to: "private var visibleSections")
        let sections = try #require(sidebar.range(of: "ForEach(visibleSections.filter"))
        let box = try #require(sidebar.range(of: "sidebarRemoteBox"))
        let statistics = try #require(sidebar.range(of: "sidebarButton(.statistics)"))
        #expect(sections.lowerBound < box.lowerBound && box.lowerBound < statistics.lowerBound)

        let profiles = try part(from: "private var connectedRemoteProfiles", to: "private var remoteDeviceSelector")
        #expect(profiles.contains("model.isRemoteConnected(profile.id)"))
        #expect(profiles.contains("RemoteDeviceNamePolicy.cardsWithoutRepeatedSerial("))
        #expect(profiles.contains("RemoteDeviceNamePolicy.sortedForCards("))
        let content = try part(from: "private var sidebarRemoteBox", to: "private func remoteShortName")
        #expect(content.contains("let profiles = connectedRemoteProfiles"))
        #expect(content.contains("model.selectRemoteProfile(id)"))
        #expect(content.contains("model.recoverRemoteVoiceAudio()"))
        #expect(content.contains("restartSetupForNewRemote(source: \"sidebar\")"))
        #expect(content.contains("model.reconnect()"))
        #expect(source.contains("remote.device.system_name_unknown"))
        #expect(SettingsPageBehavior.mappingRemoteCardWidth == 232)
        #expect(SettingsPageBehavior.mappingRemoteCardHeight == 72)
    }

    @Test func settingsPageKeepsVersionFeaturesTogetherAndLanguagesVisible() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        let settingsPage = try #require(source.components(separatedBy: "private var aboutPage").last)
        #expect(!settingsPage.contains("settings.application_updates.title"))
        #expect(!settingsPage.contains("about.version.recheck"))
        #expect(!settingsPage.contains("about.version.history"))
        #expect(settingsPage.contains("ForEach(AppLanguage.allCases)"))
        #expect(settingsPage.contains(".pickerStyle(.segmented)"))
        // The language is an everyday setting, so it must not move into the closed part of the page.
        let general = try #require(settingsPage.range(of: "private var generalSettingsPanel"))
        let more = try #require(settingsPage.range(of: "private var moreSettingsPanel"))
        let language = try #require(settingsPage.range(of: "Picker(\"about.preferences.language\""))
        #expect(general.lowerBound < language.lowerBound)
        #expect(language.lowerBound < more.lowerBound)
        // Setup, export and import, and logs stay reachable there.
        let morePanel = settingsPage[more.lowerBound...].prefix(4_000)
        #expect(morePanel.contains("MoreOptions("))
        #expect(morePanel.contains("settings.restartOnboarding(returnDestination: .settings)"))
        #expect(morePanel.contains("action: exportConfiguration"))
        #expect(morePanel.contains("action: importConfiguration"))
        #expect(morePanel.contains("model.openLogFolder()"))
        #expect(!settingsPage.contains("help.glossary.open"))
        #expect(!settingsPage.contains("openGlossary"))
    }

    @Test func statisticsVoiceSessionRankingUsesAccentColorForDecorativeHighlight() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let panelStart = try #require(source.range(of: "private var statisticsVoiceSessionRankingPanel"))
        let panelEnd = try #require(
            source.range(
                of: "private var sharePanel",
                range: panelStart.upperBound..<source.endIndex
            )
        )
        let panel = source[panelStart.lowerBound..<panelEnd.lowerBound]
        #expect(!panel.contains(".foregroundStyle(.orange)"))
        #expect(panel.contains(".foregroundStyle(Color.accentColor)"))
    }

    @Test func settingsPageUsesAnInlineAppIconPickerWithoutUnavailablePlaceholders() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let controllerSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/AppIconController.swift"),
            encoding: .utf8
        )
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        let verifySource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-app.sh"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("appIconPreferenceRow"))
        #expect(settingsSource.contains("ForEach(appIconCatalog.options)"))
        #expect(settingsSource.contains("settings.appIconIdentifier = option.id"))
        #expect(!settingsSource.contains("VStack(spacing: 5)"))
        #expect(settingsSource.contains(".accessibilityLabel(Text(LocalizedStringKey(option.titleKey)))"))
        #expect(!settingsSource.contains("Picker(\"about.preferences.app_icon\""))
        #expect(controllerSource.contains("struct AppIconIdentifier"))
        #expect(controllerSource.contains("let options: [AppIconOption]"))
        #expect(controllerSource.contains("subdirectory: \"AppIcons\""))
        #expect(controllerSource.contains("resourceName: \"dark\""))
        #expect(controllerSource.contains("contentScale: 0.92"))
        #expect(buildSource.contains("AppIcons"))
        #expect(verifySource.contains("AppIcons"))
    }

    @Test func settingsPageOffersAnOptInLoginItemWithSystemApprovalRecovery() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let serviceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/LoginItemService.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("about.preferences.launch_at_login"))
        #expect(settingsSource.contains("loginItemService.setEnabled"))
        #expect(settingsSource.contains("loginItemService.openLoginItemsSettings"))
        #expect(settingsSource.contains("loginItemService.refresh()"))
        #expect(serviceSource.contains("SMAppService.mainApp"))
        #expect(serviceSource.contains("SMAppService.openSystemSettingsLoginItems()"))
        #expect(!serviceSource.contains("UserDefaults"))
    }

    @Test func settingsPageDisplaysBuildAfterTheVersion() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let sidebar = try #require(
            settingsSource.components(separatedBy: "private var sidebar: some View").last?
                .components(separatedBy: "private var aboutPage").first
        )
        let aboutPage = try #require(settingsSource.components(separatedBy: "private var aboutPage").last)
        #expect(sidebar.contains("Text(currentVersion)"))
        #expect(!sidebar.contains("Text(currentVersionWithBuild)"))
        #expect(aboutPage.contains("Text(currentVersionWithBuild)"))
        #expect(settingsSource.contains("private var currentVersionWithBuild: String"))
        #expect(aboutPage.contains("about.version.current_with_build"))
        #expect(settingsSource.contains("CFBundleVersion"))
        for language in AppLanguage.translations {
            let version = text("about.version.current_with_build", "1.2.0", "3", in: language)
            #expect(version.contains("1.2.0") && version.contains("3"), "\(language.rawValue)")
        }
    }

    @Test func sidebarKeepsTheProductPriorityOrder() {
        #expect(SettingsPageBehavior.sidebarSections() == [
            .mapping,
            .voiceInput,
            .applications,
            .connection,
            .transcripts,
            .about,
            .statistics,
        ])
    }

    @Test func defaultSettingsPageTracksTheFirstVisibleSidebarSection() throws {
        let visibleSections = SettingsPageBehavior.sidebarSections()
        #expect(SettingsPageBehavior.initialSection(
            requestedSection: nil
        ) == visibleSections.first)
        #expect(SettingsPageBehavior.initialSection(
            requestedSection: .about
        ) == .about)

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let rootViewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicRootView.swift"),
            encoding: .utf8
        )
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("initialSection: SettingsSection? = nil"))
        #expect(settingsSource.contains("SettingsPageBehavior.initialSection("))
        #expect(settingsSource.contains("SettingsPageBehavior.sidebarSections("))
        #expect(rootViewSource.contains("initialSettingsSection: SettingsSection? = nil"))
        #expect(appSource.contains("showSettingsWindow()"))
        #expect(!appSource.contains("showSettingsWindow(initialSection: .connection)"))
    }

    @Test func settingsScreenshotGateCoversEveryReleaseVisiblePage() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/SettingsScreenshotRenderer.swift"
            ),
            encoding: .utf8
        )
        let sectionsStart = try #require(source.range(of: "private static let sections"))
        let listStart = try #require(source.range(
            of: "= [",
            range: sectionsStart.upperBound..<source.endIndex
        ))
        let listEnd = try #require(source.range(
            of: "]",
            range: listStart.upperBound..<source.endIndex
        ))
        let sections = source[listStart.lowerBound...listEnd.lowerBound]

        for section in [
            ".mapping",
            ".voiceInput",
            ".applications",
            ".statistics",
            ".transcripts",
            ".connection",
            ".about",
        ] {
            #expect(sections.contains(section))
        }
        #expect(source.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_ACTION_EDITOR"))
        #expect(source.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_ACTION_BUTTON"))
        #expect(source.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_SHORTCUT_EDITOR"))
        #expect(source.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_SHORTCUT_MODE"))
    }

    @Test func transcriptHistoryHasDedicatedSidebarPageAndUsesThePublicVoiceLifecycle() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let historySource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/TranscriptHistorySection.swift"
            ),
            encoding: .utf8
        )
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let captureSource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/TranscriptCaptureCoordinator.swift"
            ),
            encoding: .utf8
        )

        let statisticsPage = try #require(
            settingsSource.components(separatedBy: "private var statisticsPage").last?
                .components(separatedBy: "private var transcriptHistoryPage").first
        )
        let transcriptPage = try #require(
            settingsSource.components(separatedBy: "private var transcriptHistoryPage").last?
                .components(separatedBy: "private var inlinePermissionsSection").first
        )
        #expect(!statisticsPage.contains("TranscriptHistorySection(model: model, settings: settings)"))
        #expect(settingsSource.contains("static let transcripts = SettingsSection"))
        #expect(settingsSource.contains("case .transcripts: return \"settings.section.transcripts\""))
        #expect(transcriptPage.contains("TranscriptHistorySection(model: model, settings: settings)"))
        // While it is on, the header says what is saved and where deleted history goes, in full.
        let titlePosition = try #require(transcriptPage.range(
            of: "title: localization.text(\"statistics.transcripts.title\")"
        ))
        let privacyPosition = try #require(transcriptPage.range(of: "\"statistics.transcripts.privacy\""))
        let togglePosition = try #require(transcriptPage.range(
            of: "isOn: $settings.localTranscriptHistoryEnabled"
        ))
        #expect(titlePosition.lowerBound < privacyPosition.lowerBound)
        #expect(privacyPosition.lowerBound < togglePosition.lowerBound)
        #expect(!transcriptPage.contains(".lineLimit("))
        // While it is off, the card has the same facts and the one button that turns it on.
        let offStart = try #require(historySource.range(of: "private var offState"))
        let offEnd = try #require(historySource.range(
            of: "private func privacyFact",
            range: offStart.upperBound..<historySource.endIndex
        ))
        let offSource = historySource[offStart.lowerBound..<offEnd.lowerBound]
        for fact in ["fact.apps", "own.fact", "fact.local", "fact.trash", "disabled_detail", "own.disabled_detail"] {
            #expect(offSource.contains("statistics.transcripts.\(fact)"), "\(fact)")
        }
        #expect(offSource.contains("settings.localTranscriptHistoryEnabled = true"))
        // Saving audio can only be chosen while Reflections is on.
        let audioToggle = try #require(historySource.range(
            of: "isOn: $settings.localOriginalAudioRecordingEnabled"
        ))
        #expect(audioToggle.lowerBound > offEnd.lowerBound)
        #expect(!settingsSource.contains("$settings.localOriginalAudioRecordingEnabled"))
        // Everything that is saved can be seen, and nothing while History is off.
        #expect(settingsSource.contains("records: isOn ? model.transcriptRecords : []"))
        #expect(historySource.contains("settings.localTranscriptHistoryEnabled ? model.transcriptRecords : []"))
        #expect(historySource.contains("Set(allowedBundleIdentifiers + withEntries).map { bundleIdentifier in"))
        #expect(historySource.contains("private var savingOptionsPanel"))
        // With ClickMic's own voice typing, there are no apps to choose.
        #expect(historySource.contains("if !savesEverything { savingOptionsPanel }"))
        #expect(historySource.contains("if !savesEverything, allowedBundleIdentifiers.isEmpty {"))
        #expect(historySource.contains("private var applicationFilter"))
        #expect(!historySource.contains("private var allowedApplicationsSection"))
        #expect(historySource.contains("Dictionary(grouping: entries"))
        #expect(historySource.contains("Text(\"statistics.transcripts.all_applications\").tag(String?.none)"))
        #expect(historySource.contains("selectedApplicationKey = nil"))
        #expect(historySource.contains("applicationKey: activeApplicationKey"))
        #expect(historySource.contains("applicationKey: nil"))
        #expect(historySource.contains(".sorted { $0.id > $1.id }"))
        #expect(historySource.contains("latestEndedAt: max("))
        #expect(historySource.contains("LazyVGrid("))
        #expect(historySource.contains("private var expandedDayKeys: Set<String> = []"))
        #expect(!historySource.contains("ForEach(recordingDayGroups)"))
        #expect(historySource.contains("recordingAssetsBySessionID"))
        #expect(!historySource.contains("statistics.transcripts.view_more_by_application"))
        #expect(!historySource.contains("hasEarlierEntries"))
        #expect(historySource.contains("static let recentWindow: TimeInterval"))
        #expect(historySource.contains("private func toggleDay(_ dayKey: String)"))
        #expect(historySource.contains("LazyVStack(alignment: .leading, spacing: 0)"))
        #expect(historySource.contains(
            "TranscriptHistoryPresentationPolicy.timelineItems("
        ))
        #expect(historySource.contains("ForEach(Array(items.enumerated()), id: \\.element.id)"))
        #expect(historySource.contains("timelineEntryView(entry, isLast: isLast)"))
        #expect(!historySource.contains("dayGroupView(group)"))
        #expect(!historySource.contains(".frame(width: 250, alignment: .topLeading)"))
        #expect(historySource.contains("private var deleteAllRow"))
        #expect(historySource.contains("let panel = NSOpenPanel()"))
        #expect(historySource.contains("panel.allowedContentTypes = [.application]"))
        #expect(historySource.contains("TranscriptAllowedAppsPickerDelegate"))
        #expect(historySource.contains("confirmationRequest = .addAllowedApplication"))
        #expect(historySource.contains("statistics.transcripts.allowed_apps.add_confirm.title"))
        #expect(historySource.contains(
            "removeAllowedApplication(\n                    applicationKey: application.id"
        ))
        #expect(historySource.contains(
            "model.deleteTranscriptApplication(bundleIdentifier: bundleIdentifier)"
        ))
        #expect(historySource.contains(
            "model.deleteRecordingApplication(bundleIdentifier: bundleIdentifier)"
        ))
        #expect(modelSource.contains("let applicationKeys = Set(transcriptRecords.lazy"))
        #expect(modelSource.contains("let applicationKeys = Set(recordingAssets.lazy"))
        #expect(!historySource.contains("statistics.transcripts.delete_application"))
        #expect(historySource.contains(".buttonStyle(.borderless)"))
        #expect(!historySource.contains("private var overviewPanel"))
        #expect(!historySource.contains("private var privacyPanel"))
        #expect(historySource.contains("settings.localTranscriptHistoryEnabled"))
        #expect(historySource.contains("NSWorkspace.shared.urlForApplication"))
        #expect(historySource.contains("NSWorkspace.shared.icon(forFile:"))
        #expect(historySource.contains("applicationDisplayName"))
        #expect(historySource.contains("model.copyTranscript(record)"))
        #expect(!historySource.contains("model.revealRecording"))
        #expect(historySource.contains("model.deleteTranscriptRecord(record)"))
        #expect(historySource.contains("model.deleteTranscriptRecordAndRecording"))
        #expect(!historySource.contains("waveform.badge.minus"))
        #expect(historySource.contains("recordingPlaybackButton"))
        #expect(historySource.contains("recordingStopButton"))
        #expect(historySource.contains(
            "model.deleteTranscriptApplication(bundleIdentifier: bundleIdentifier)"
        ))
        #expect(historySource.contains(
            "model.deleteRecordingApplication(bundleIdentifier: bundleIdentifier)"
        ))
        #expect(historySource.contains("model.deleteAllTranscripts()"))
        #expect(historySource.contains("model.recordingPlaybackError"))
        #expect(historySource.contains("TRANSCRIPT HISTORY display_failed"))
        #expect(historySource.contains("reason = \"date_groups_collapsed\""))
        #expect(historySource.contains("displayed_count=\\(displayedCount)"))

        #expect(modelSource.contains("transcriptCaptureCoordinator.startSession("))
        #expect(modelSource.contains("if canCapture {"))
        #expect(modelSource.contains(
            "transcriptCaptureCoordinator.finishSession(endedAt: endedAt)"
        ))
        #expect(modelSource.contains("RECORDING ASSET playback_failed"))
        #expect(modelSource.contains("record_id=\\(asset.id.uuidString)"))
        #expect(modelSource.contains("session_id=\\(asset.sessionID.uuidString)"))
        #expect(modelSource.contains("AppLogger.stableToken(asset.applicationKey"))
        #expect(modelSource.contains("reason=\\(failure.logReason)"))
        #expect(modelSource.contains("stage=\\(stage.rawValue)"))
        #expect(modelSource.contains("RECORDING ASSET playback_integrity"))
        #expect(modelSource.contains("byte_count_match=\\(diagnostics.byteCountMatches)"))
        #expect(modelSource.contains("sha256_match=\\(diagnostics.sha256Matches)"))
        #expect(modelSource.contains("transcriptCaptureCoordinator.cancel()"))
        #expect(modelSource.contains("FrontmostApplicationMetadata.current()"))
        #expect(modelSource.contains("self.settings.localTranscriptHistoryEnabled &&"))
        #expect(modelSource.contains("!self.settings.localTranscriptAllowedBundleIdentifiers.isEmpty"))
        #expect(modelSource.contains("settings.transcriptAccessPolicy.isAllowed("))
        #expect(modelSource.contains("accessPolicy.canRecord("))
        #expect(modelSource.contains("cancelTranscriptAccessIfPolicyRevoked()"))
        #expect(modelSource.contains("reason: \"policy_revoked\""))
        #expect(modelSource.contains("recordingPlaybackAssetID"))
        #expect(modelSource.contains("isRecordingPlaybackPlaying"))
        #expect(modelSource.contains("audioPlayerDidFinishPlaying"))
        let refreshStart = try #require(modelSource.range(of: "func refreshTranscriptRecords()"))
        let refreshEnd = try #require(modelSource.range(of: "func playRecording("))
        let refreshBody = modelSource[refreshStart.lowerBound..<refreshEnd.lowerBound]
        #expect(refreshBody.contains("self.transcriptRecords != records"))
        #expect(refreshBody.contains("self.recordingAssets != assets"))
        #expect(!refreshBody.contains("recordingToggleCancellable ="))
        #expect(!captureSource.contains("API"))
    }

    @Test func statisticsPageShowsTheNumbersFirstAndSharingLast() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(!source.contains("Text(\"share.action\")"))
        #expect(!source.contains("share.sidebar.accessibility_label"))
        #expect(source.contains("if visibleSections.contains(.statistics)"))
        #expect(source.contains("sidebarButton(.statistics)"))
        #expect(source.contains("ShareCard(url: shareURL)"))
        #expect(!source.contains(".popover"))

        let pageStart = try #require(source.range(of: "private var statisticsPage"))
        let pageEnd = try #require(source.range(of: "private var statisticsSummaryGrid"))
        let page = source[pageStart.lowerBound..<pageEnd.lowerBound]
        let order = try ["statisticsSummaryGrid", "statisticsCalendarPanel", "statisticsRankingPanel", "sharePanel"]
            .map { try #require(page.range(of: $0)).lowerBound }
        #expect(order == order.sorted())
    }

    /// Presses are saved under the day it is on this Mac, so the calendar must not show them in another time zone.
    @MainActor
    @Test(arguments: [0, 8, 16, 23])
    func calendarShowsPressesOnTheDayOfThisMac(hour: Int) throws {
        #expect(StatisticsCalendarDay.calendar.timeZone == .current)
        let today = try #require(Calendar.current.date(bySettingHour: hour, minute: 30, second: 0, of: Date()))
        let settings = AppSettings(defaults: try #require(TestUserDefaults(suiteName: "RemoteMicTests.Day.\(UUID().uuidString)")))
        settings.recordButtonPress(control: .voice, at: today)
        let days = StatisticsCalendarDay.recentDays(settings: settings, endingAt: today, calendar: StatisticsCalendarDay.calendar)
        #expect(days.last?.buttonPressCount == 1)
        #expect(days.last.map { Calendar.current.isDate($0.date, inSameDayAs: today) } == true)
    }

    @MainActor
    @Test(arguments: 0..<7)
    func calendarEndsAtBottomRightForEveryWeekday(offset: Int) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let reference = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 10)))
        let today = try #require(calendar.date(byAdding: .day, value: offset, to: reference))
        let suite = "RemoteMicTests.Calendar.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.recordButtonPress(at: today, calendar: calendar)
        let days = StatisticsCalendarDay.recentDays(settings: settings, endingAt: today, calendar: calendar)
        #expect(days.count == 26 * 7)
        let dates = days.map(\.date)
        #expect(dates.first == calendar.date(byAdding: .day, value: -181, to: today))
        #expect(dates.last == today)
        #expect(days.last?.buttonPressCount == 1)
        for index in 1..<dates.count {
            #expect(calendar.date(byAdding: .day, value: 1, to: dates[index - 1]) == dates[index])
        }
        for locale in [Locale(identifier: "zh_Hans"), Locale(identifier: "en")] {
            let labels = StatisticsCalendarDay.weekdaySymbols(firstDate: dates.first, calendar: calendar, locale: locale)
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            for row in 0..<7 {
                let weekday = calendar.component(.weekday, from: dates[row]) - 1
                #expect(labels[row] == formatter.shortWeekdaySymbols[weekday])
                #expect(calendar.component(.weekday, from: dates[25 * 7 + row]) - 1 == weekday)
            }
        }
    }

    @Test(arguments: [CGFloat(260), 320, 500, 900])
    func calendarHeightFitsAllRowsWithoutReservedBlankSpace(width: CGFloat) {
        let metrics = StatisticsHeatmapMetrics(width: width, columns: 26)
        #expect(metrics.cellSize >= 14 && metrics.cellSize <= 28)
        #expect(metrics.height == 18 + 8 + 7 * metrics.cellSize + 6 * 3)
        #expect(metrics.gridWidth == 26 * metrics.cellSize + 25 * 3)
        if width < 400 {
            #expect(metrics.height == 142)
            #expect(metrics.gridWidth > width) // End anchoring is required here.
        }
    }

    @MainActor
    @Test func calendarCountsReflectionsOnceAndAdvancesAcrossMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 12)))
        let yesterday = today.addingTimeInterval(-60)
        let record = TranscriptRecord(sessionID: UUID(), startedAt: yesterday, endedAt: yesterday,
            applicationName: "Fixture", bundleIdentifier: "com.example.fixture", source: .unknown,
            originalTranscript: "fixture", calendar: calendar)
        func asset(sessionID: UUID) -> RecordingAssetManifest {
            RecordingAssetManifest(schemaVersion: 1, id: UUID(), sessionID: sessionID,
                startedAt: record.startedAt, endedAt: record.endedAt,
                localDateKey: record.localDateKey, timeZoneIdentifier: record.timeZoneIdentifier,
                source: .unknown, applicationKey: record.applicationKey,
                applicationName: record.applicationName, bundleIdentifier: record.bundleIdentifier,
                relativeMediaPath: "fixture.m4a", durationMilliseconds: 1_000,
                byteCount: 0, sha256: "", format: "m4a")
        }
        let suite = "RemoteMicTests.CalendarCounts.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let assets = [asset(sessionID: record.sessionID), asset(sessionID: UUID())]
        let before = StatisticsCalendarDay.recentDays(settings: settings, endingAt: yesterday,
            calendar: calendar, records: [record], assets: assets)
        let after = StatisticsCalendarDay.recentDays(settings: settings, endingAt: today,
            calendar: calendar, records: [record], assets: assets)
        #expect(before.last?.date == calendar.startOfDay(for: yesterday))
        #expect(before.last?.reflectionCount == 2)
        #expect(after.last?.date == today)
        #expect(after.last?.reflectionCount == 0)
        #expect(after[180].reflectionCount == 2)
        #expect(after.reduce(0) { $0 + $1.reflectionCount } == 2)
    }

    @Test func statisticsNumbersShareOneRowAndTheCalendarFillsItsCard() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let summary = try #require(source.range(of: "private var statisticsSummaryGrid"))
        let metrics = try #require(source.range(
            of: "private var statisticsMetrics",
            range: summary.upperBound..<source.endIndex
        ))
        let summarySource = source[summary.lowerBound..<metrics.lowerBound]
        #expect(summarySource.contains("HStack("))
        #expect(!summarySource.contains("Grid("))
        #expect(!summarySource.contains("ViewThatFits"))

        let heatmap = try #require(source.range(of: "private struct StatisticsHeatmap: View"))
        let heatmapEnd = try #require(source.range(of: "private enum ConfigurationFilePanel", range: heatmap.upperBound..<source.endIndex))
        let heatmapSource = source[heatmap.lowerBound..<heatmapEnd.lowerBound]
        #expect(heatmapSource.contains("ScrollView(.horizontal, showsIndicators: false)"))
        #expect(heatmapSource.contains("weekdayLabels"))
        #expect(heatmapSource.contains("StatisticsHeatmapMetrics(width: proxy.size.width"))
        #expect(heatmapSource.contains("scrollProxy.scrollTo(\"calendar-trailing\", anchor: .trailing)"))
        #expect(heatmapSource.contains(".help(summary(for: day))"))
        #expect(source.contains("TimelineView(.everyMinute)"))
        #expect(heatmapSource.contains("height: cellSize"))
        #expect(heatmapSource.contains("let index = column * 7 + row"))
        #expect(heatmapSource.contains("StatisticsCalendarDay.weekdaySymbols("))
        #expect(!heatmapSource.contains("Array(symbols.dropFirst()) + [symbols[0]]"))
        #expect(source.contains("dailyUsageStatistics(endingAt: date, days: 26 * 7, calendar: calendar)"))
        #expect(!source.contains("Array(repeating: StatisticsCalendarDay.empty"))
        #expect(source.contains("statisticsVoiceSessionRankingPanel"))
        #expect(source.contains("entries.prefix(visibleRankingCount)"))
        #expect(source.contains("settings.voiceSessionRanking.prefix(visibleRankingCount)"))
        #expect(source.contains("static let full = 10"))
        #expect(!heatmapSource.contains(".frame(height: 250"))
        #expect(source.contains("ForEach(0..<7, id: \\.self)"))
    }

    @Test func profileStatisticsReportsIntrinsicHeightForBottomContent() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let statisticsStart = try #require(source.range(of: "private var statisticsPage"))
        let summaryStart = try #require(source.range(
            of: "private var statisticsSummaryGrid",
            range: statisticsStart.upperBound..<source.endIndex
        ))
        let statisticsSource = source[statisticsStart.lowerBound..<summaryStart.lowerBound]

        #expect(!statisticsSource.contains("GeometryReader"))
        #expect(!statisticsSource.contains(".frame(minHeight: 648)"))
        #expect(source.contains("statistics.ranking.view_all"))
    }


    @Test func corruptedSettingsBannerIsNotShown() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        #expect(!settingsSource.contains("corruptedSettingsBanner"))
    }

    @Test func mappingPageResetsAllDeviceScopedStateAtStableParentLevel() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        #expect(source.contains(".id(\"mapping-page-top\")"))
        #expect(source.contains(".id(settings.selectedRemoteProfileID)"))
        // 清理监听必须在型号页面之外，跨型号切换才不会被移除。
        #expect(source.contains(".onChange(of: settings.selectedRemoteProfileID) { _ in"))
        #expect(source.contains("guard !mappingInteractionBelongsToSelectedRemote else { return }"))
        #expect(source.contains("resetMappingPageForRemoteChange()"))
        #expect(source.contains("private func resetMappingPageForRemoteChange()"))
        #expect(source.contains("mappingPageStateDeviceID = settings.selectedRemoteProfileID"))
        #expect(source.contains("mappingEditingTarget = nil"))
        #expect(source.contains("mappingActionFilter = .all"))
        #expect(source.contains("isMappingVoiceKeySelected = false"))
        #expect(source.contains("guard mappingInteractionBelongsToSelectedRemote else { return nil }"))
        #expect(source.contains("if mappingInteractionBelongsToSelectedRemote {"))
        #expect(!source.contains("proxy.scrollTo(\"mapping-page-top\", anchor: .top)"))
    }

    @Test func mappingActionShortcutHintsUseCompactStyleWithoutChangingTileHeight() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let gridStart = try #require(source.range(of: "private func mappingActionGrid("))
        let gridEnd = try #require(source.range(
            of: "private func inputFocusActionControls(",
            range: gridStart.upperBound..<source.endIndex
        ))
        let gridSource = source[gridStart.lowerBound..<gridEnd.lowerBound]
        #expect(gridSource.contains("shortcutHint: action.mappingShortcutHint(using: localization)"))

        let labelStart = try #require(source.range(of: "private func mappingActionLabel("))
        let labelEnd = try #require(source.range(
            of: "private func inlineShortcutEditor(",
            range: labelStart.upperBound..<source.endIndex
        ))
        let labelSource = source[labelStart.lowerBound..<labelEnd.lowerBound]
        #expect(labelSource.contains("shortcutHint: String? = nil"))
        #expect(labelSource.contains("Text(shortcutHint)"))
        #expect(labelSource.contains(".font(.system(size: 10, weight: .medium))"))
        #expect(labelSource.contains(".fixedSize(horizontal: true, vertical: false)"))
        #expect(labelSource.contains("minHeight: 34"))
        #expect(!labelSource.contains("minimumScaleFactor"))
    }
}
