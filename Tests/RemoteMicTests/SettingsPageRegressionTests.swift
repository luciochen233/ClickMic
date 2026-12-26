import AppKit
import Foundation
import SwiftUI
import Testing
@testable import RemoteMic

@Suite("Settings page regression")
struct SettingsPageRegressionTests {
    @MainActor @Test func sidebarWidthLeavesEqualInsetsAroundTheWidestRow() {
        let inset = SettingsPageBehavior.sidebarRowInset
        let label = SettingsPageBehavior.sidebarTextWidth(
            "Permissions",
            size: SettingsPageBehavior.sidebarRowFontSize
        )
        let width = SettingsPageBehavior.sidebarWidth(
            headerTitleWidth: 0,
            headerVersionWidth: 0,
            rowLabelWidths: [label]
        )
        let expected = (label + inset * 2
            + SettingsPageBehavior.sidebarRowIconWidth
            + SettingsPageBehavior.sidebarRowIconSpacing).rounded(.up)
        #expect(width == expected)
        #expect(width <= SettingsPageBehavior.sidebarWidthBounds.upperBound)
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
        #expect(source.contains("button_mapping.hold.repeat_prefix"))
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
        #expect(source.contains("mappingHoldEditingButton = button\n                    requestMappingEditorScroll()"))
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
        let hardwarePageStart = try #require(source.range(of: "private func hardwareMappingPage"))
        let hardwarePageEnd = try #require(source.range(
            of: "private var configurationImportBanner",
            range: hardwarePageStart.upperBound..<source.endIndex
        ))
        let hardwarePage = source[hardwarePageStart.lowerBound..<hardwarePageEnd.lowerBound]
        #expect(!hardwarePage.contains("selectDefaultMappingRemoteIfAvailable"))
    }

    @Test func remoteSelectorKeepsTheSelectedCardInView() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let selectorStart = try #require(source.range(of: "private func remoteDeviceSelector"))
        let selectorEnd = try #require(source.range(
            of: "private func remoteDeviceCard",
            range: selectorStart.upperBound..<source.endIndex
        ))
        let selectorSource = source[selectorStart.lowerBound..<selectorEnd.lowerBound]

        // 多只遥控器同时在线时卡片行放不下；选中的可能排在最后，
        // 不主动滚动就完全看不见，用户会以为画布和顶部高亮对不上。
        #expect(selectorSource.contains("ScrollViewReader { proxy in"))
        #expect(selectorSource.contains(".id(profile.id)"))
        #expect(selectorSource.contains("revealSelectedRemoteCard(using: proxy"))
        #expect(selectorSource.contains(".onChange(of: settings.selectedRemoteProfileID)"))
        #expect(source.contains("proxy.scrollTo(selectedProfileID, anchor: .center)"))
    }

    @Test func holdChipUsesTheSharedCanvasChrome() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let canvasSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMappingCanvas.swift"),
            encoding: .utf8
        )

        // 「按住」胶囊必须使用共享规格，不能在画布里再写一遍数值。
        #expect(canvasSource.contains("enum RemoteMappingCardChrome"))
        #expect(canvasSource.contains("static let background = AnyShapeStyle(.quaternary)"))
        let chipStart = try #require(canvasSource.range(of: "Text(holdSummary(button))"))
        let remainder = canvasSource[chipStart.lowerBound...]
        let chipEnd = try #require(remainder.range(of: ".background("))
        let chip = remainder[..<chipEnd.upperBound]
        #expect(chip.contains("RemoteMappingCardChrome.HoldChip"))
        #expect(!chip.contains("size: 12"))
        #expect(!chip.contains("padding(.horizontal, 6)"))
        #expect(!chip.contains("cornerRadius: 5"))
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
        #expect(settingsSource.contains("warning.messageKey"))
        #expect(settingsSource.contains("connection.voice_key_compatibility.title"))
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
        #expect(source.contains("performPermissionAction(inputMonitoringAction)"))
        #expect(source.contains("SettingsPageBehavior.copyDiagnosticSummary("))
        #expect(source.contains("Text(\"settings.permissions.title\")"))
        #expect(source.contains("Text(\"settings.general.title\")"))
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

    @Test func mappingHeaderUsesCompactLayoutAtMinimumWindowWidth() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        let mappingPage = try #require(settingsSource.range(of: "private var mappingPage: some View"))
        let sharedPage = try #require(settingsSource.range(
            of: "private func hardwareMappingPage<HardwareCanvas: View>",
            range: mappingPage.upperBound..<settingsSource.endIndex
        ))
        let editorPanel = try #require(settingsSource.range(
            of: "private func mappingEditorPanel",
            range: sharedPage.upperBound..<settingsSource.endIndex
        ))
        let mappingSource = settingsSource[sharedPage.lowerBound..<editorPanel.lowerBound]

        let headerStart = try #require(settingsSource.range(of: "private var mappingPageHeader"))
        let headerSource = settingsSource[headerStart.lowerBound..<mappingPage.lowerBound]
        let title = try #require(headerSource.range(of: "PageHeader(title:"))
        let subtitle = try #require(headerSource.range(of: "Text(localization.text(\"button_mapping.page.subtitle\"))"))
        let toggle = try #require(headerSource.range(of: "mappingHeaderToggle"))
        #expect(title.lowerBound < subtitle.lowerBound)
        #expect(subtitle.lowerBound < toggle.lowerBound)
        #expect(headerSource.contains("VStack(alignment: .leading, spacing: 6)"))
        #expect(!headerSource.contains("HStack(spacing: 16)"))
        // 卡片按底边对齐页头：底边固定后，页头到工具行的间距不再随控制器卡片高度变化。
        #expect(mappingSource.contains("HStack(alignment: .bottom, spacing: 14)"))
        #expect(!mappingSource.contains("HStack(alignment: .top, spacing: 14)"))
        // 页头间距：上 8 / 下 8。
        #expect(mappingSource.contains(".padding(.top, 8)"))
        #expect(mappingSource.contains(".padding(.bottom, 8)"))

        #expect(!mappingSource.contains("ViewThatFits(in: .horizontal)"))
        #expect(mappingSource.contains("private var mappingHeaderToggle"))
        #expect(!mappingSource.contains(".frame(width: 400)"))
        #expect(!mappingSource.contains(".frame(width: 320)"))
        #expect(mappingSource.contains(".frame(maxWidth: .infinity, alignment: .trailing)"))
        #expect(mappingSource.contains(".fixedSize(horizontal: true, vertical: false)"))

        #expect(settingsSource.contains("hardwareMappingPage {"))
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
        #expect(connectionSource.contains("private var connectionRemotePhoto"))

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
            of: "private func voiceKeyCompatibilityWarningPanel(",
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
        #expect(voiceSource.contains("showsWebsiteLink(for:"))
        #expect(voiceSource.contains("Link(destination: website)"))
        #expect(voiceSource.contains("if selected, tool.isApplication"))
        #expect(voiceSource.contains("settings.voiceInputTool == tool"))
        #expect(!voiceSource.contains("voice_input.tool.status.manual"))
        #expect(!voiceSource.contains("website.host"))
        #expect(voiceSource.contains("automaticInputSourceCard"))
        #expect(voiceSource.contains("voice_input.auto_switch.title"))
        #expect(voiceSource.contains("toggleAutomaticInputSourceSwitch()"))
        #expect(voiceSource.contains("applyAutomaticInputSourceSwitchDefaultIfNeeded"))
        #expect(voiceSource.contains("currentInputSourceID: currentInputSourceID"))
        #expect(voiceSource.contains("voiceTestCard"))
        #expect(voiceSource.contains("@State private var voiceTestText"))
        #expect(voiceSource.contains("voice_input.test.placeholder"))
        #expect(voiceSource.contains("Color(nsColor: .controlAccentColor)"))
        #expect(!voiceSource.contains("Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255)"))
        #expect(voiceSource.contains("isVoiceTestFieldFocused = true"))
        #expect(voiceSource.contains("model.automaticInputSourceSwitchFailed"))
        #expect(voiceSource.contains("voice_input.auto_switch.failed_hint"))
        #expect(voiceSource.contains("VoiceInputToolActionService.isRunning"))
        #expect(voiceSource.contains("runningTools"))
        #expect(voiceSource.contains("isWarning: needsOpen"))
        #expect(voiceSource.contains("voice_input.tool.status.opened"))
        #expect(voiceSource.contains("voice_input.tool.status.not_opened"))
        #expect(voiceSource.contains("runningTools.contains(tool)"))
        #expect(voiceSource.contains("case danger"))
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

        let triggerStart = try #require(voiceSource.range(of: "private var triggerColumn"))
        let triggerEnd = try #require(voiceSource.range(
            of: "private var automaticInputSourceTargetName",
            range: triggerStart.upperBound..<voiceSource.endIndex
        ))
        #expect(!voiceSource[triggerStart.lowerBound..<triggerEnd.lowerBound].contains(
            "toolAvailabilityCard"
        ))
        let toolButtonStart = try #require(voiceSource.range(of: "private func toolButton"))
        let toolButtonEnd = try #require(voiceSource.range(
            of: "private func showsWebsiteLink",
            range: toolButtonStart.upperBound..<voiceSource.endIndex
        ))
        let toolButtonSource = voiceSource[toolButtonStart.lowerBound..<toolButtonEnd.lowerBound]
        #expect(toolButtonSource.contains(".frame(width: 14, height: 14)"))
        #expect(toolButtonSource.contains("lineWidth: selected ? 4 : 1.5"))
        let instructionsStart = try #require(voiceSource.range(of: "private var instructionsColumn"))
        let instructionsEnd = try #require(voiceSource.range(
            of: "private func blockedStateCard",
            range: instructionsStart.upperBound..<voiceSource.endIndex
        ))
        let instructionsSource = voiceSource[instructionsStart.lowerBound..<instructionsEnd.lowerBound]
        #expect(instructionsSource.contains(
            "if installationState(for: settings.voiceInputTool) != .manual"
        ))
        #expect(instructionsSource.contains("toolAvailabilityCard"))
        let cardStart = try #require(voiceSource.range(of: "private var toolAvailabilityCard"))
        let cardEnd = try #require(voiceSource.range(
            of: "private func toolPrimaryButton",
            range: cardStart.upperBound..<voiceSource.endIndex
        ))
        let cardSource = voiceSource[cardStart.lowerBound..<cardEnd.lowerBound]
        #expect(!cardSource.contains("voice_input.settings.open_app_settings"))
        #expect(!cardSource.contains("voice_input.tool.action.open_app"))
        #expect(cardSource.contains("voice_input.settings.open_app"))
        #expect(cardSource.contains("voice_input.tool.status.opened"))
        #expect(cardSource.contains("voice_input.tool.status.installed"))
        #expect(!cardSource.contains("toolStateTitle"))
        #expect(!cardSource.contains("voice_input.tool.activate.opened"))
        #expect(!cardSource.contains("openToolSettings"))
        #expect(!cardSource.contains("secondaryActionButton"))

        let selectStart = try #require(voiceSource.range(of: "private func selectTool"))
        let selectEnd = try #require(voiceSource.range(
            of: "private var pageHeader",
            range: selectStart.upperBound..<voiceSource.endIndex
        ))
        let selectSource = voiceSource[selectStart.lowerBound..<selectEnd.lowerBound]
        #expect(selectSource.contains("model.setVoiceInputTool(tool)"))
        #expect(!selectSource.contains("VoiceInputToolActionService.activate"))
        // 模式在 Fn 点按关闭时禁用；Typeless 在 Fn 语音键下自动启用 Fn 点按，不显示重复开关。
        #expect(voiceSource.contains("let enabled = fnTapReadyForVoiceInput && !model.isVoiceTriggerShortcutEditingBlocked"))
        #expect(voiceSource.contains("disabled(!enabled)"))
        #expect(voiceSource.contains("disabled(blocked)"))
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
        #expect(voiceSource.contains("else if settings.voiceInputTool == .typeless"))
        #expect(voiceSource.contains("typelessModeCards"))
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
        #expect(voiceSource.contains("guidePanel"))
        #expect(voiceSource.contains("toolButton"))
        #expect(voiceSource.contains("typelessModeCards"))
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
        let chinese = try String(
            contentsOf: root.appendingPathComponent(
                "Resources/zh-Hans.lproj/Localizable.strings"
            ),
            encoding: .utf8
        )
        let english = try String(
            contentsOf: root.appendingPathComponent(
                "Resources/en.lproj/Localizable.strings"
            ),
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
        #expect(chinese.contains(#""action.system_volume_up" = "增大音量""#))
        #expect(chinese.contains(#""action.system_volume_down" = "减小音量""#))
        #expect(chinese.contains(#""action.previous_command_left" = "上一首""#))
        #expect(chinese.contains(#""action.next_command_right" = "下一首""#))
        #expect(chinese.contains(#""action.show_desktop" = "显示桌面""#))
        #expect(chinese.contains(#""action.arrow_up" = "↑""#))
        #expect(english.contains(#""action.previous_command_left" = "Previous Track""#))
        #expect(english.contains(#""action.next_command_right" = "Next Track""#))
        #expect(english.contains(#""action.show_desktop" = "Show Desktop""#))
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
        #expect(settingsSource.contains("activeButtons: model.activeRemoteButtons"))
        for language in ["zh-Hans", "en"] {
            let strings = try String(
                contentsOf: root.appendingPathComponent(
                    "Resources/\(language).lproj/Localizable.strings"
                ),
                encoding: .utf8
            )
            #expect(!strings.contains("button_mapping.selection_lock"))
        }
    }

    /// 已配置动作的文字跟随系统主题色；未配置动作仍保持次要文字色。
    @Test func configuredActionTextUsesAccentColor() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let canvas = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMappingCanvas.swift"),
            encoding: .utf8
        )
        let settings = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(canvas.contains("var actionConfigured: ((RemoteButton, ButtonTrigger) -> Bool)?"))
        #expect(canvas.contains("actionConfigured?(button, trigger) == true"))
        #expect(canvas.contains("? Color.accentColor"))
        #expect(settings.contains("actionConfigured: { button, trigger in"))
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

    @Test func remoteMappingLayoutCoversEveryRealButtonWithExactConnectorAnchors() throws {
        let placements = RemoteMappingLayout.buttonPlacements
        #expect(placements.count == RemoteButton.xiaomiCases.count)
        #expect(Set(placements.map(\.button)) == Set(RemoteButton.xiaomiCases))

        let expectedAnchors: [RemoteButton: UnitPoint] = [
            .power: UnitPoint(x: 0.386, y: 0.099),
            .up: UnitPoint(x: 0.502, y: 0.179),
            .left: UnitPoint(x: 0.362, y: 0.246),
            .ok: UnitPoint(x: 0.502, y: 0.246),
            .right: UnitPoint(x: 0.638, y: 0.246),
            .down: UnitPoint(x: 0.502, y: 0.317),
            .back: UnitPoint(x: 0.406, y: 0.389),
            .volumeUp: UnitPoint(x: 0.604, y: 0.390),
            .home: UnitPoint(x: 0.406, y: 0.479),
            .volumeDown: UnitPoint(x: 0.604, y: 0.480),
            .menu: UnitPoint(x: 0.406, y: 0.569),
            .tv: UnitPoint(x: 0.604, y: 0.569),
        ]
        for placement in placements {
            let expected = expectedAnchors[placement.button]
            #expect(placement.anchor.x == expected?.x)
            #expect(placement.anchor.y == expected?.y)
            #expect((0...1).contains(placement.targetY))
        }

        let canvasWidth: CGFloat = 866
        let cardWidth: CGFloat = 250
        let leftEnd = RemoteMappingLayout.cardEdgePoint(
            side: .left,
            targetY: 0.5,
            canvasWidth: canvasWidth,
            cardWidth: cardWidth
        )
        let rightEnd = RemoteMappingLayout.cardEdgePoint(
            side: .right,
            targetY: 0.5,
            canvasWidth: canvasWidth,
            cardWidth: cardWidth
        )
        #expect(leftEnd == CGPoint(x: cardWidth, y: RemoteMappingLayout.canvasHeight / 2))
        #expect(rightEnd == CGPoint(x: canvasWidth - cardWidth, y: RemoteMappingLayout.canvasHeight / 2))
        #expect(RemoteMappingLayout.voiceAnchor == UnitPoint(x: 0.630, y: 0.099))
        #expect(RemoteMappingLayout.cardWidth(for: canvasWidth) == 300)

        let menuPlacement = try #require(placements.first { $0.button == .menu })
        let tvPlacement = try #require(placements.first { $0.button == .tv })
        let homePlacement = try #require(placements.first { $0.button == .home })
        let volumeDownPlacement = try #require(placements.first { $0.button == .volumeDown })
        #expect(menuPlacement.side == .left)
        #expect(tvPlacement.side == .right)
        #expect(homePlacement.side == .left)
        #expect(volumeDownPlacement.side == .right)

        for side in [RemoteMappingSide.left, .right] {
            let orderedAnchors = placements
                .filter { $0.side == side }
                .sorted { $0.targetY < $1.targetY }
                .map(\.anchor.y)
            #expect(zip(orderedAnchors, orderedAnchors.dropFirst()).allSatisfy { $0 <= $1 })
        }

        let start = CGPoint(x: canvasWidth / 2, y: 100)
        let leftEndPoint = CGPoint(x: 285, y: 160)
        let leftControls = RemoteMappingLayout.connectionControlPoints(
            start: start,
            end: leftEndPoint,
            side: .left
        )
        #expect(leftControls.start.x < start.x)
        #expect(leftControls.end.x > leftEndPoint.x)

        let rightEndPoint = CGPoint(x: canvasWidth - 285, y: 160)
        let rightControls = RemoteMappingLayout.connectionControlPoints(
            start: start,
            end: rightEndPoint,
            side: .right
        )
        #expect(rightControls.start.x > start.x)
        #expect(rightControls.end.x < rightEndPoint.x)

        #expect(RemoteMappingLayout.arrowTip(cardEdge: leftEndPoint, side: .left).x == leftEndPoint.x + 7)
        #expect(RemoteMappingLayout.arrowTip(cardEdge: rightEndPoint, side: .right).x == rightEndPoint.x - 7)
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
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMappingCanvas.swift"),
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
        let source = settingsSource + mappingCanvasSource + shortcutPickerSource + voiceInputSource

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
        #expect(source.contains("showsAnchor: activeButtons.contains(placement.button)"))
        #expect(source.contains(".toggleStyle(.switch)"))
        #expect(source.contains("button_mapping.permission_prompt.open"))
        #expect(source.contains("Text(\"button_mapping.rapid_press\")"))
        #expect(source.contains("set: { settings.setAllowsRapidPress($0, for: button) }"))
        #expect(source.contains("button_mapping.hold.rapid_press_description"))
        #expect(source.contains("button_mapping.rapid_press_help"))
        #expect(source.contains("hardwareMappingPage {"))
        #expect(source.contains("openVoiceInputSettings"))
        #expect(source.contains("ScrollView(.horizontal, showsIndicators: false)"))
        #expect(RemoteMappingLayout.remoteSize.height == 510)
        #expect(source.contains("!snapshot.single.action.allowsRepeat"))
        #expect(source.contains("ButtonActionCategory.allCases"))
        #expect(source.contains("MappingActionFilter.visibleCases"))
        // 自定义按键紧接基础按键；之后是打开 App → 鼠标 → 按住 → 按键速度。
        #expect(MappingActionFilter.visibleCases() == [
            .all, .basicKeys, .customShortcuts, .systemAndMedia, .custom,
            .applications, .mouse, .hold, .buttonSpeed,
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
        #expect(source.contains("case .hold, .buttonSpeed:"))
        // 点按键只打开动作编辑器，不能顺带把「按住」面板带出来。
        #expect(source.contains(
            "mappingHoldEditingButton = nil\n                    mappingEditingTarget = ShortcutEditingTarget("
        ))
        // 点按键时落在它已配置动作所属的胶囊；未配置或禁用时回落到「全部」。
        #expect(source.contains("mappingFilterForConfiguredAction("))
        #expect(source.contains("MappingActionFilter.configuredAction("))
        #expect(source.contains("action == .disabled ? nil : action.category"))
        // 打开编辑器滚到胶囊而不是面板顶部，否则胶囊会被顶出视口。
        #expect(source.contains("proxy.scrollTo(\"mapping-action-filter\", anchor: .top)"))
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
        // 「按住」「按键速度」是整块面板，只在「全部」或选中自己那颗胶囊时渲染；
        // 选中它们时动作编辑面板整块隐藏，避免两层边框和两个标题。
        #expect(source.contains("mappingActionFilter == .hold"))
        #expect(source.contains("mappingActionFilter == .buttonSpeed"))
        #expect(source.contains("mapping-hold-tab"))
        #expect(source.contains("mapping-button-speed-tab"))
        #expect(source.contains("mappingActionFilter != .hold"))
        #expect(source.contains("mappingActionFilter != .buttonSpeed"))
        // 语音键不是胶囊：它只在画布上的语音键卡片出现。
        #expect(!source.contains("case .voiceKey"))
        // 标题图标与按键名按视觉居中成组；不同 SF Symbol 字形高度不同，
        // 用固定基线偏移会让菜单键、上下键看起来忽高忽低。
        #expect(!source.contains("alignmentGuide(.firstTextBaseline)"))
        // 横向滚动容器内容左右各留 2pt，避免 ScrollView 裁掉首个元素的描边和圆角：
        // 遥控器卡片和分类胶囊两处都要有。
        #expect(settingsSource.components(separatedBy: ".padding(.horizontal, 2)").count - 1 >= 2)
        // 每次点按键都发滚动请求：重复点同一颗键时不能只依赖 onChange。
        #expect(source.contains("mappingFilterScrollRequest &+= 1"))
        // 「输入框」分类只有一个动作：提示语放在它右侧，指向真正配置学习入口的页面。
        #expect(source.contains("inputFocusActionControls("))
        #expect(source.contains("button_mapping.focus_input.app_adaptation_hint.prefix"))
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
            of: "private func remoteDeviceSelector",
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
        #expect(source.contains("remoteModel: settings.selectedRemoteProfile?.model"))
        let remotePhoto = try #require(source.range(of: "MappingRemotePhoto(model: remoteModel)"))
        let connectionLines = try #require(source.range(of: "connectionLines(metrics: metrics)"))
        #expect(remotePhoto.lowerBound < connectionLines.lowerBound)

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
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMappingCanvas.swift"),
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
        let chinese = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )

        #expect(canvas.contains("ForEach(ButtonTrigger.allCases)"))
        #expect(canvas.contains("Text(holdSummary(button))"))
        #expect(canvas.contains("onEditHold(button)"))
        #expect(canvas.contains("let cardHeight: CGFloat = 72"))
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
        #expect(chinese.contains("\"button_mapping.hold.repeat_prefix\" = \"按住时 重复单击动作 \""))
        #expect(chinese.contains("相当于按住键盘上的 %@，直到松手。"))
        #expect(chinese.contains("重复执行单击动作"))
        #expect(chinese.contains("重复执行长按动作"))
        #expect(settings.contains("blockers.map(holdBlockerText)"))
        #expect(chinese.contains("长按已设置为「%@」。要启用“重复执行单击动作”"))
        #expect(chinese.contains("或改选“重复执行长按动作”"))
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
        let chinese = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let english = try String(
            contentsOf: root.appendingPathComponent("Resources/en.lproj/Localizable.strings"),
            encoding: .utf8
        )

        #expect(chinese.contains(#""remote.device.model.rc001" = "小米蓝牙遥控器 2";"#))
        #expect(chinese.contains(#""remote.device.model.rc003" = "小米蓝牙遥控器 2 Pro";"#))
        #expect(english.contains(#""remote.device.model.rc001" = "Xiaomi Bluetooth Remote 2";"#))
        #expect(english.contains(#""remote.device.model.rc003" = "Xiaomi Bluetooth Remote 2 Pro";"#))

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

    @Test func remoteSelectorsKeepConnectedCardsAndDiscoveryFallback() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        let selectorStart = try #require(source.range(of: "private func remoteDeviceSelector"))
        let selectorEnd = try #require(source.range(
            of: "private func remoteDeviceCard",
            range: selectorStart.upperBound..<source.endIndex
        ))
        let selectorSource = source[selectorStart.lowerBound..<selectorEnd.lowerBound]

        #expect(selectorSource.contains("model.isRemoteConnected(profile.id)"))
        #expect(selectorSource.contains("RemoteDeviceNamePolicy.sortedForCards("))
        #expect(selectorSource.contains("modelName: remoteModelName"))
        #expect(selectorSource.contains("systemName: { model.systemDeviceName(for: $0) }"))
        #expect(selectorSource.contains("ForEach(visibleProfiles)"))
        #expect(selectorSource.contains("if visibleProfiles.isEmpty {\n            remoteDeviceEmptyState\n"))
        #expect(!selectorSource.contains("fillsWidth: visibleProfiles.count == 2"))
        #expect(selectorSource.contains("ViewThatFits(in: .horizontal)"))
        #expect(selectorSource.contains("cards.fixedSize(horizontal: true, vertical: false)"))
        #expect(selectorSource.contains(".frame(maxWidth: .infinity, alignment: .trailing)"))
        #expect(selectorSource.contains("ScrollView(.horizontal, showsIndicators: false)"))
        #expect(!selectorSource.contains("ScrollView(.horizontal, showsIndicators: true)"))
        #expect(!selectorSource.contains("ForEach(settings.remoteDeviceProfiles)"))
        #expect(source.contains("Button(\"connection.action.reconnect\")"))
        #expect(source.contains("remote.device.system_name_unknown"))
    }

    /// 按键页空状态与已连接设备卡共用页头 HStack 的底边。
    /// 空状态一旦比设备卡高或宽，遥控器连上的瞬间就会把分隔线和整页内容顶上去。
    @Test func mappingEmptyRemoteStateMatchesRemoteCardSize() throws {
        #expect(SettingsPageBehavior.mappingRemoteCardWidth == 232)
        #expect(SettingsPageBehavior.mappingRemoteCardHeight == 72)

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        let emptyStart = try #require(source.range(of: "private var remoteDeviceEmptyState"))
        let emptyEnd = try #require(source.range(
            of: "private func remoteDeviceCard",
            range: emptyStart.upperBound..<source.endIndex
        ))
        let emptySource = source[emptyStart.lowerBound..<emptyEnd.lowerBound]

        #expect(emptySource.contains("VStack(alignment: .leading, spacing: 4)"))
        #expect(emptySource.contains("width: SettingsPageBehavior.mappingRemoteCardWidth"))
        #expect(emptySource.contains("height: SettingsPageBehavior.mappingRemoteCardHeight"))
        #expect(emptySource.contains(".lineLimit(2)"))
        #expect(emptySource.contains(".fixedSize(horizontal: false, vertical: true)"))
        #expect(emptySource.contains(".layoutPriority(1)"))
        #expect(emptySource.contains("Button(\"connection.action.reconnect\")"))
        #expect(source.contains("return RemoteDeviceCard("))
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
        #expect(settingsPage.contains("settingsPage(contentPadding: 28)"))
        #expect(!settingsPage.contains("settings.application_updates.title"))
        #expect(!settingsPage.contains("about.version.recheck"))
        #expect(!settingsPage.contains("about.version.history"))
        #expect(settingsPage.contains("ForEach(AppLanguage.allCases)"))
        #expect(settingsPage.contains(".pickerStyle(.segmented)"))
        let languageSectionStart = try #require(
            settingsPage.range(of: "Text(\"about.preferences.language\")")
        )
        let languageSectionEnd = try #require(
            settingsPage.range(
                of: "Text(\"about.preferences.restart_onboarding\")",
                range: languageSectionStart.upperBound..<settingsPage.endIndex
            )
        )
        let languageSection = settingsPage[languageSectionStart.lowerBound..<languageSectionEnd.lowerBound]
        #expect(languageSection.contains(".frame(width: 300)"))
        #expect(languageSection.contains(".frame(maxWidth: .infinity, alignment: .leading)"))
        let languageRowIcon = settingsPage[..<languageSectionStart.lowerBound].suffix(200)
        #expect(languageRowIcon.contains("SettingsRowHeader(systemName: \"globe\""))
        #expect(!languageRowIcon.contains(".foregroundStyle(.green)"))
        let rowIconSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsRowIcon.swift"),
            encoding: .utf8
        )
        #expect(rowIconSource.contains(".resizable()"))
        #expect(rowIconSource.contains(".frame(width: 18, height: 18)"))
        #expect(rowIconSource.contains(".frame(width: 34, height: 18)"))
        #expect(rowIconSource.contains("HStack(alignment: .center"))
        #expect(rowIconSource.contains("VStack(alignment: .leading, spacing: detailSpacing)"))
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
                of: "private var transcriptHistoryPage",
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
        let englishLocalization = try String(
            contentsOf: root.appendingPathComponent("Resources/en.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let chineseLocalization = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )

        let sidebar = try #require(
            settingsSource.components(separatedBy: "private var sidebar").last?
                .components(separatedBy: "private var aboutPage").first
        )
        let aboutPage = try #require(settingsSource.components(separatedBy: "private var aboutPage").last)
        #expect(sidebar.contains("Text(currentVersion)"))
        #expect(!sidebar.contains("Text(currentVersionWithBuild)"))
        #expect(aboutPage.contains("Text(currentVersionWithBuild)"))
        #expect(settingsSource.contains("private var currentVersionWithBuild: String"))
        #expect(aboutPage.contains("about.version.current_with_build"))
        #expect(settingsSource.contains("CFBundleVersion"))
        #expect(englishLocalization.contains(
            "about.version.current_with_build\" = \"Version %1$@ (Build %2$@)\""
        ))
        #expect(chineseLocalization.contains(
            "about.version.current_with_build\" = \"版本 %1$@（Build %2$@）\""
        ))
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
        #expect(transcriptPage.contains(
            "PageHeader(title: localization.text(\"statistics.transcripts.title\"))\n"
                + "                    .fixedSize(horizontal: true, vertical: false)\n"
                + "                    .layoutPriority(2)"
        ))
        let titlePosition = try #require(transcriptPage.range(
            of: "PageHeader(title: localization.text(\"statistics.transcripts.title\"))"
        ))
        let privacyPosition = try #require(transcriptPage.range(
            of: "Text(localization.text(\"statistics.transcripts.privacy\"))"
        ))
        let spacerPosition = try #require(transcriptPage.range(of: "Spacer(minLength: 16)"))
        let togglePosition = try #require(transcriptPage.range(
            of: "Toggle(\n                    \"statistics.transcripts.enable\""
        ))
        #expect(titlePosition.lowerBound < privacyPosition.lowerBound)
        #expect(privacyPosition.lowerBound < spacerPosition.lowerBound)
        #expect(spacerPosition.lowerBound < togglePosition.lowerBound)
        #expect(transcriptPage.contains("$settings.localTranscriptHistoryEnabled"))
        #expect(transcriptPage.contains(".disabled(!settings.localTranscriptHistoryEnabled)"))
        #expect(settingsSource.contains("let policy = settings.transcriptAccessPolicy"))
        #expect(settingsSource.contains("policy.isAllowed(bundleIdentifier: $0.bundleIdentifier)"))
        #expect(transcriptPage.contains(".lineLimit(2)"))
        #expect(transcriptPage.contains(".fixedSize(horizontal: false, vertical: true)"))
        #expect(historySource.contains("allowedBundleIdentifiers.map { bundleIdentifier in"))
        #expect(historySource.contains("private var applicationManagementPanel"))
        #expect(historySource.contains("private var applicationSwitcherContent"))
        #expect(!historySource.contains("private var allowedApplicationsSection"))
        #expect(historySource.contains("xmark.circle.fill"))
        #expect(historySource.contains("Dictionary(grouping: entries"))
        #expect(historySource.contains("allApplicationsButton"))
        #expect(historySource.contains("selectedApplicationKey = nil"))
        #expect(historySource.contains("applicationKey: activeApplicationKey"))
        #expect(historySource.contains("applicationKey: nil"))
        #expect(historySource.contains(".sorted { $0.id > $1.id }"))
        #expect(historySource.contains("latestEndedAt: max("))
        #expect(historySource.contains("private var isApplicationSwitcherExpanded = false"))
        #expect(historySource.contains("ScrollViewReader { proxy in"))
        #expect(historySource.contains("LazyVGrid("))
        #expect(historySource.contains("private var expandedDayKeys: Set<String> = []"))
        #expect(!historySource.contains("ForEach(recordingDayGroups)"))
        #expect(historySource.contains("recordingAssetsBySessionID"))
        #expect(historySource.contains("statistics.transcripts.expand_applications"))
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

    @Test func profileOwnsSharingAboveStatisticsWithoutASidebarEntry() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(!source.contains("sharePanel(for: .about)"))
        #expect(!source.contains("Text(\"share.action\")"))
        #expect(!source.contains("share.sidebar.accessibility_label"))
        #expect(source.contains("if visibleSections.contains(.statistics)"))
        #expect(source.contains("sidebarButton(.statistics)"))
        #expect(source.contains("ShareCard(url: shareURL)"))
        #expect(!source.contains(".popover"))

        let profileStart = try #require(source.range(of: "private var statisticsPage"))
        let summaryStart = try #require(source.range(of: "private var statisticsSummaryGrid"))
        let profileSource = source[profileStart.lowerBound..<summaryStart.lowerBound]
        let sharePosition = try #require(profileSource.range(of: "sharePanel(for: .statistics)"))
        let metricsPosition = try #require(profileSource.range(of: "statisticsSummaryGrid"))
        #expect(sharePosition.lowerBound < metricsPosition.lowerBound)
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

    @Test func profileMetricsKeepApprovedWideSingleRowLayout() throws {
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

        #expect(summarySource.contains("ViewThatFits(in: .horizontal)"))
        #expect(summarySource.contains(".frame(minWidth: 170, maxWidth: .infinity)"))
        #expect(summarySource.contains("GridItem(.flexible()), GridItem(.flexible())"))
        #expect(source.contains("approved layout as one row at the default width"))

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
        #expect(source.contains("let rankingWidth = max(360, availableWidth * 0.42)"))
        #expect(source.contains("ProposedViewSize(width: rankingWidth, height: nil)"))
        #expect(source.contains("statisticsVoiceSessionRankingPanel"))
        #expect(source.contains("statisticsCalendarPanel\n                        statisticsVoiceSessionRankingPanel"))
        #expect(source.contains("entries.prefix(10)"))
        #expect(source.contains("settings.voiceSessionRanking.prefix(10)"))
        #expect(source.contains(".frame(maxWidth: .infinity, alignment: .top)"))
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
        let layoutStart = try #require(source.range(of: "private struct StatisticsColumnsLayout"))
        let settingsStart = try #require(source.range(of: "struct SettingsView"))
        let layoutSource = source[layoutStart.lowerBound..<settingsStart.lowerBound]
        let statisticsStart = try #require(source.range(of: "private var statisticsPage"))
        let summaryStart = try #require(source.range(
            of: "private var statisticsSummaryGrid",
            range: statisticsStart.upperBound..<source.endIndex
        ))
        let statisticsSource = source[statisticsStart.lowerBound..<summaryStart.lowerBound]

        #expect(layoutSource.contains("max(leftSize.height, rightSize.height)"))
        #expect(layoutSource.contains("ProposedViewSize(width: rankingWidth, height: nil)"))
        #expect(statisticsSource.contains("StatisticsColumnsLayout"))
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
        #expect(source.contains("selectedRemoteButton = .ok"))
        #expect(source.contains("if mappingInteractionBelongsToSelectedRemote,"))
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
