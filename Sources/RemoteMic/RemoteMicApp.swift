import AppKit
import Combine
import CoreBluetooth
import Darwin
import SwiftUI

enum SettingsWindowActivationPolicy {
    static func value(showDockIcon: Bool, isSettingsWindowOpen: Bool) -> NSApplication.ActivationPolicy {
        (showDockIcon || isSettingsWindowOpen) ? .regular : .accessory
    }
}

enum AppEntryPointVisibilityPolicy {
    static func shouldShowMainWindow(
        baseLaunchDecision: Bool,
        showDockIcon: Bool,
        showStatusBarIcon: Bool
    ) -> Bool {
        baseLaunchDecision || (!showDockIcon && !showStatusBarIcon)
    }
}

struct ConfigurationImportRequest: Equatable {
    let url: URL
    let operationID: UInt
    let source: String
}

final class ConfigurationImportRequestStore: ObservableObject {
    @Published private(set) var pendingRequest: ConfigurationImportRequest?
    private var nextOperationID: UInt = 0

    @discardableResult
    func enqueue(url: URL, source: String = "finder_file") -> ConfigurationImportRequest {
        nextOperationID += 1
        let request = ConfigurationImportRequest(
            url: url,
            operationID: nextOperationID,
            source: source
        )
        pendingRequest = request
        return request
    }

    func clear() {
        pendingRequest = nil
    }
}

@main
enum RemoteMicApp {
    @MainActor
    static func main() {
        if CoreProcess.runIfRequested() { return }
        if let screenshotDirectory = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ACTION_FEEDBACK_SCREENSHOT_DIR"
        ] {
            do {
                try ActionFeedbackScreenshotRenderer.renderAll(
                    to: URL(fileURLWithPath: screenshotDirectory, isDirectory: true)
                )
            } catch {
                fputs("Action feedback screenshot rendering failed: \(error)\n", stderr)
                exit(EXIT_FAILURE)
            }
            return
        }
        if let preview = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ACTION_FEEDBACK_PANEL_PREVIEW"
        ], preview == "success" || preview == "failure" {
            do {
                try ActionFeedbackScreenshotRenderer.presentPanelPreview(preview)
            } catch {
                fputs("Action feedback panel preview failed: \(error)\n", stderr)
                exit(EXIT_FAILURE)
            }
            return
        }
        if let screenshotDirectory = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"
        ] {
            do {
                try SettingsScreenshotRenderer.renderAll(
                    to: URL(fileURLWithPath: screenshotDirectory, isDirectory: true),
                    sizeValue: ProcessInfo.processInfo.environment[
                        "REMOTE_MIC_SETTINGS_SCREENSHOT_SIZE"
                    ],
                    appearanceName: ProcessInfo.processInfo.environment[
                        "REMOTE_MIC_SETTINGS_SCREENSHOT_APPEARANCE"
                    ],
                    languageName: ProcessInfo.processInfo.environment[
                        "REMOTE_MIC_SETTINGS_SCREENSHOT_LANGUAGE"
                    ]
                )
            } catch {
                fputs("Settings screenshot rendering failed: \(error)\n", stderr)
                exit(EXIT_FAILURE)
            }
            return
        }
        if let screenshotDirectory = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_DIR"
        ] {
            do {
                try OnboardingScreenshotRenderer.renderAll(
                    to: URL(fileURLWithPath: screenshotDirectory, isDirectory: true),
                    appearanceName: ProcessInfo.processInfo.environment[
                        "REMOTE_MIC_ONBOARDING_SCREENSHOT_APPEARANCE"
                    ]
                )
            } catch {
                fputs("Onboarding screenshot rendering failed: \(error)\n", stderr)
                exit(EXIT_FAILURE)
            }
            return
        }
        let bundleIdentifier = Bundle.main.bundleIdentifier
            ?? ApplicationInstanceGuard.fallbackBundleIdentifier
        // 后台核心进程在跑时，先让它退出，由当前 UI 进程接管。
        guard CoreProcess.stopRunningCore() else {
            AppLogger.shared.write(
                "APP INSTANCE phase=blocked result=core_stop_failed"
            )
            return
        }
        // runningApplications includes this process; expose the other-instance count
        // explicitly so a normal existing_instances=1 is not mistaken for a duplicate.
        let runningInstances = NSRunningApplication.runningApplications(
            withBundleIdentifier: bundleIdentifier
        ).count
        let otherInstances = max(0, runningInstances - 1)
        AppLogger.shared.write(
            "APP INSTANCE phase=launch bundle_id=\(bundleIdentifier) " +
                "pid=\(ProcessInfo.processInfo.processIdentifier) " +
                "existing_instances=\(runningInstances) other_instances=\(otherInstances)"
        )
        var instanceLock: ApplicationInstanceLock?
        if let lockURL = ApplicationInstanceGuard.defaultLockURL() {
            switch ApplicationInstanceLock.acquire(at: lockURL) {
            case let .acquired(lock):
                instanceLock = lock
                HardwareMappingWriteAuthorization.authorize()
            case .alreadyLocked:
                AppLogger.shared.write(
                    "APP INSTANCE phase=blocked result=existing_instance reason=lock_held"
                )
                ApplicationInstanceGuard.existingApplication(
                    bundleIdentifier: bundleIdentifier
                )?.activate(options: [.activateAllWindows])
                return
            case let .failed(reason):
                AppLogger.shared.write(
                    "APP INSTANCE phase=warning result=lock_unavailable reason=\(reason)"
                )
                fputs("Single-instance lock unavailable: \(reason)\n", stderr)
                // The lock failed for a reason other than another live instance.
                // Keep the established single-process behavior instead of
                // silently disabling voice-key mapping.
                HardwareMappingWriteAuthorization.authorize()
            }
        } else {
            AppLogger.shared.write(
                "APP INSTANCE phase=warning result=lock_unavailable reason=application_support_missing"
            )
            fputs("Single-instance lock unavailable: application_support_missing\n", stderr)
            HardwareMappingWriteAuthorization.authorize()
        }

        if let existingApplication = ApplicationInstanceGuard.existingApplication(
            bundleIdentifier: bundleIdentifier,
            requiresFinishedLaunch: true
        ) {
            AppLogger.shared.write(
                "APP INSTANCE phase=blocked result=existing_instance reason=finished_launch"
            )
            existingApplication.activate(options: [.activateAllWindows])
            return
        }

        let application = NSApplication.shared
        let delegate = RemoteMicAppDelegate()
        delegate.instanceLock = instanceLock
        instanceLock = nil
        application.delegate = delegate
        delegate.updateDockActivationPolicy(source: "launch")
        withExtendedLifetime(delegate) {
            application.run()
        }
    }
}

@MainActor
private final class RemoteMicAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation,
    NSWindowDelegate
{
    /// 设置窗口的默认尺寸与最小尺寸（整窗，含标题栏）。
    ///
    /// 默认值和最小值都绑这一个常量，
    /// 避免两处各写一遍后再次漂移。
    ///
    /// 760 必须等于 `LiquidGlass.minimumContentSize` 的高度 708 加标题栏 52：内容下限比
    /// 整窗下限高时，SwiftUI 会在首次布局后把窗口压回内容下限，常量就只剩记录作用。
    private static let settingsWindowFrameSize = NSSize(width: 1067, height: 760)

    private let model = BridgeAppModel()
    private lazy var appIconController = AppIconController()
    private lazy var localization = LocalizationStore(settings: model.settings)
    private var statusItem: NSStatusItem?
    private var statusItemPresentation: StatusItemPresentation = .disconnected
    private var appliedStatusItemPresentation: StatusItemPresentation?
    private var statusItemOperationID: UInt = 0
    private var statusItemWarningBlinkTimer: Timer?
    private var statusItemWarningBlinkVisible = true
    private var entryPointOperationID: UInt = 0
    private var statusMenu: NSMenu?
    private var statusMenuOperationID: UInt = 0
    private var activeStatusMenuOperation: (id: UInt, startedAt: TimeInterval, menu: NSMenu)?
    private var settingsWindowController: NSWindowController?
    private var isSettingsWindowOpen = false
    private var isTerminating = false
    fileprivate var instanceLock: ApplicationInstanceLock?
    private var didStopModelForCoreHandoff = false
    private var waitingForDownloads: Task<Void, Never>?
    private var subscriptions = Set<AnyCancellable>()
    private var terminationSignalSources: [DispatchSourceSignal] = []
    private var applicationShortcutMonitor: Any?
    private var workspaceAudioLifecycleObservers: [NSObjectProtocol] = []
    private let configurationImportRequests = ConfigurationImportRequestStore()
    private let settingsNavigation = SettingsNavigationStore()
    private let actionFeedbackWindow = ActionFeedbackWindowCoordinator()
    /// 「前往」菜单。`configureApplicationMenu()` 在语言切换后会重建菜单，
    /// 因此保存最新引用，供 `menuNeedsUpdate` 识别。
    private var goMenu: NSMenu?

    private let connectionItem = NSMenuItem()
    private let audioItem = NSMenuItem()
    private let hidItem = NSMenuItem()
    private let macMicrophoneItem = NSMenuItem()
    private let reconnectItem = NSMenuItem()
    private let copyLastTextItem = NSMenuItem()

    func applicationDidFinishLaunching(_ notification: Notification) {
        RemoteModelLibrary.shared.preload()
        AppLogger.shared.write(
            "APP BUILD diagnostic_schema=3 phase=completed result=metadata_observed " +
                FirstUseDiagnosticSnapshot.buildIdentityFields(Bundle.main.infoDictionary ?? [:])
        )
        if let environmentEvent = AppEnvironmentSnapshot.current(
            settings: model.settings
        ).diagnosticEvent {
            AppLogger.shared.record(environmentEvent)
        }
        let accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        let inputMonitoringGranted = HIDRemoteMonitor.isInputMonitoringGranted
        FnKeyDiagnostics.logSnapshot(
            source: "launch",
            voiceKeyMode: model.settings.voiceKeyMode.rawValue,
            voiceFnTap: model.settings.voiceFnTapModeEnabled,
            voiceTool: model.settings.onboardingVoiceTool.rawValue,
            accessibilityGranted: accessibilityGranted
        )
        let currentBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let completedUpdate = model.settings.recordLaunchAndDetectCompletedUpdate(
            currentBuild: currentBuild
        )
        observeAppIconPreference()
        installTerminationSignalHandlers()
        configureApplicationMenu()
        configureActionFeedback()
        installApplicationKeyboardShortcuts()
        applyStatusBarIconVisibility(
            model.settings.showStatusBarIcon,
            source: "launch"
        )
        observeModel()
        observeLocalization()
        installWorkspaceAudioLifecycleObservers()
        if OnboardingLaunchPolicy.shouldStartRuntime(
            isComplete: model.settings.isOnboardingComplete,
            step: model.settings.onboardingStep
        ) {
            model.startIfNeeded()
        }
        if model.settings.isOnboardingComplete,
           BridgeAppModel.shouldRecoverHIDAfterCompletedUpdate(
            completedUpdate: completedUpdate,
            customMappingEnabled: model.settings.customMappingEnabled
        ) {
            model.recoverHIDAfterCompletedUpdate()
        }
        let shouldOpenPermissionRepair = CompletedUpdatePermissionRepairPolicy.shouldOpenPermissions(
            isOnboardingComplete: model.settings.isOnboardingComplete,
            completedUpdate: completedUpdate,
            remoteAvailability: model.settings.isUsedWithoutRemote ? .noRemote : .hasRemote,
            voiceTool: model.settings.voiceInputTool.onboardingTool,
            bluetoothGranted: CBManager.authorization == .allowedAlways,
            inputMonitoringGranted: inputMonitoringGranted,
            accessibilityGranted: accessibilityGranted
        )
        if shouldOpenPermissionRepair {
            AppLogger.shared.write(
                "UPDATE PERMISSION_REPAIR bluetooth=\(CBManager.authorization == .allowedAlways) " +
                    "input=\(inputMonitoringGranted) " +
                    "accessibility=\(accessibilityGranted)"
            )
        }
        refreshMenuStatus()

        let baseLaunchDecision = OnboardingLaunchPolicy.shouldShowMainWindow(
            isComplete: model.settings.isOnboardingComplete,
            completedUpdate: completedUpdate,
            openMainWindowAtLaunch: model.settings.openMainWindowAtLaunch
        )
        let shouldShowMainWindow = AppEntryPointVisibilityPolicy.shouldShowMainWindow(
            baseLaunchDecision: baseLaunchDecision,
            showDockIcon: model.settings.showDockIcon,
            showStatusBarIcon: model.settings.showStatusBarIcon
        )
        if shouldShowMainWindow {
            if !baseLaunchDecision {
                AppLogger.shared.write(
                    "UI ENTRY_POINT phase=decision result=required source=launch_recovery " +
                        "show_dock=false show_status_bar=false decision=open_settings"
                )
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if shouldOpenPermissionRepair {
                    self.showSettingsWindow(initialSection: .about)
                } else {
                    self.showSettingsWindow()
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        isTerminating = true
        let accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        FnKeyDiagnostics.logSnapshot(
            source: "terminate_begin",
            voiceKeyMode: model.settings.voiceKeyMode.rawValue,
            voiceFnTap: model.settings.voiceFnTapModeEnabled,
            voiceTool: model.settings.onboardingVoiceTool.rawValue,
            accessibilityGranted: accessibilityGranted
        )
        if !didStopModelForCoreHandoff {
            model.stop()
        }
        actionFeedbackWindow.stop()
        FnKeyDiagnostics.logSnapshot(
            source: "terminate_end",
            voiceKeyMode: model.settings.voiceKeyMode.rawValue,
            voiceFnTap: model.settings.voiceFnTapModeEnabled,
            voiceTool: model.settings.onboardingVoiceTool.rawValue,
            accessibilityGranted: accessibilityGranted
        )
        model.settings.discardOnboardingVoiceTrial()
        terminationSignalSources.forEach { $0.cancel() }
        terminationSignalSources.removeAll()
        if let applicationShortcutMonitor {
            NSEvent.removeMonitor(applicationShortcutMonitor)
            self.applicationShortcutMonitor = nil
        }
        let workspaceNotificationCenter = NSWorkspace.shared.notificationCenter
        workspaceAudioLifecycleObservers.forEach(workspaceNotificationCenter.removeObserver)
        workspaceAudioLifecycleObservers.removeAll()
        AppLogger.shared.write("SYSTEM AUDIO observers_stopped")
        AppLogger.shared.flush()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshRemoteDiscovery()
        model.refreshRemoteDeviceNames(reason: .foreground)
        model.refreshHIDAfterPermissionChange()
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        showSettingsWindow()
        AppLogger.shared.write(
            "UI ENTRY_POINT phase=completed result=passed source=application_reopen " +
                "show_dock=\(model.settings.showDockIcon) " +
                "show_status_bar=\(model.settings.showStatusBarIcon) " +
                "decision=open_settings"
        )
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let configurationURL = urls.first(where: {
            $0.isFileURL &&
                $0.pathExtension.caseInsensitiveCompare(MacConfigurationBackup.fileExtension) == .orderedSame
        }) else { return }
        let request = configurationImportRequests.enqueue(url: configurationURL)
        AppLogger.shared.write(
            "CONFIGURATION IMPORT phase=requested result=accepted " +
                "source=\(request.source) operation_id=configuration_import_\(request.operationID)"
        )
        showSettingsWindow()
    }

    private func installTerminationSignalHandlers() {
        for signalNumber in [SIGTERM, SIGINT] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(
                signal: signalNumber,
                queue: .main
            )
            source.setEventHandler {
                NSApp.terminate(nil)
            }
            source.resume()
            terminationSignalSources.append(source)
        }
    }

    private func installWorkspaceAudioLifecycleObservers() {
        let notificationCenter = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, SystemAudioLifecycleEvent)] = [
            (NSWorkspace.screensDidSleepNotification, .screenDidSleep),
            (NSWorkspace.screensDidWakeNotification, .screenDidWake),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionDidResignActive),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionDidBecomeActive),
            (NSWorkspace.willSleepNotification, .systemWillSleep),
            (NSWorkspace.didWakeNotification, .systemDidWake),
        ]
        workspaceAudioLifecycleObservers = events.map { name, event in
            notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { [weak self] in
                    guard let self else { return }
                    self.model.handleSystemAudioLifecycle(event)
                }
            }
        }
        AppLogger.shared.write(
            "SYSTEM AUDIO observers_started events=\(events.map { $0.1.rawValue }.joined(separator: ","))"
        )
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        return menuItem !== macMicrophoneItem || model.macMicrophoneState != .stopping
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === statusMenu {
            refreshMenuStatus()
            copyLastTextItem.isHidden = !model.canCopyLastSpokenText
            reconnectItem.title = localization.text(
                model.settings.isUsedWithoutRemote ? "connection.no_remote.add" : "connection.action.reconnect"
            )
            StatusMenuBatterySection.update(
                in: menu, before: audioItem, profiles: model.settings.remoteDeviceProfiles,
                connectedIDs: model.connectedRemoteProfileIDs, levels: model.remoteBatteryLevels,
                powerStates: model.remotePowerStates, localization: localization
            )
            return
        }
        guard let goMenu, menu === goMenu else { return }
        menu.removeAllItems()
        for section in settingsNavigation.visibleSections {
            let shortcut = SettingsPageBehavior.sidebarShortcutOrder.firstIndex(of: section)
            let item = NSMenuItem(
                title: localization.text(section.titleKey),
                action: #selector(selectSettingsSection(_:)),
                keyEquivalent: ""
            )
            item.representedObject = section.rawValue
            if let shortcut, let key = SettingsPageBehavior.shortcutKey(for: shortcut) {
                item.keyEquivalent = key
                item.keyEquivalentModifierMask = .command
            }
            item.target = self
            menu.addItem(item)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        finishStatusMenuOperation(result: "cancelled", reason: "menu_replaced")
        statusMenuOperationID &+= 1
        let operationID = statusMenuOperationID
        let source: String
        switch NSApp.currentEvent?.type {
        case .leftMouseDown, .leftMouseUp: source = "left_click"
        case .rightMouseDown, .rightMouseUp: source = "right_click"
        case .keyDown, .keyUp: source = "keyboard"
        default: source = "other"
        }
        activeStatusMenuOperation = (operationID, ProcessInfo.processInfo.systemUptime, menu)
        AppLogger.shared.write(
            "UI STATUS_MENU operation_id=\(operationID) phase=requested source=\(source)"
        )
        refreshMenuStatus()
        AppLogger.shared.write(
            "UI STATUS_MENU operation_id=\(operationID) phase=started result=opening"
        )
    }

    func menuDidClose(_ menu: NSMenu) {
        guard let operation = activeStatusMenuOperation, menu === operation.menu else { return }
        finishStatusMenuOperation(result: "closed", reason: "menu_did_close")
    }

    @discardableResult
    private func configureStatusItem() -> Bool {
        guard statusItem == nil else {
            rebuildStatusMenu()
            refreshStatusItemPresentation()
            return false
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        connectionItem.isEnabled = false
        audioItem.isEnabled = false
        hidItem.isEnabled = false

        statusItem = item
        appliedStatusItemPresentation = nil
        statusItemPresentation = .resolve(
            physicalConnected: model.isConnected,
            isStreaming: model.isStreaming,
            voiceWarningLevel: model.voiceSessionWarningLevel
        )
        refreshStatusItemPresentation()
        rebuildStatusMenu()
        return true
    }

    @discardableResult
    private func removeStatusItem() -> Bool {
        guard let statusItem else { return false }
        finishStatusMenuOperation(result: "cancelled", reason: "status_item_hidden")
        stopStatusItemWarningBlinking()
        statusMenu?.removeItem(connectionItem)
        statusMenu?.removeItem(audioItem)
        statusMenu?.removeItem(hidItem)
        statusMenu?.removeItem(macMicrophoneItem)
        statusMenu?.removeItem(reconnectItem)
        statusMenu?.removeItem(copyLastTextItem)
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
        statusMenu = nil
        appliedStatusItemPresentation = nil
        return true
    }

    private func applyStatusBarIconVisibility(_ isVisible: Bool, source: String) {
        entryPointOperationID &+= 1
        let operationID = entryPointOperationID
        AppLogger.shared.write(
            "UI ENTRY_POINT operation_id=\(operationID) phase=requested source=\(source) " +
                "show_dock=\(model.settings.showDockIcon) show_status_bar=\(isVisible)"
        )
        let changed = isVisible ? configureStatusItem() : removeStatusItem()
        AppLogger.shared.write(
            "UI ENTRY_POINT operation_id=\(operationID) phase=completed result=passed " +
                "source=\(source) show_dock=\(model.settings.showDockIcon) show_status_bar=\(isVisible) " +
                "change=\(changed ? (isVisible ? "created" : "removed") : "none")"
        )
    }

    private func rebuildStatusMenu() {
        statusMenu?.removeItem(connectionItem)
        statusMenu?.removeItem(audioItem)
        statusMenu?.removeItem(hidItem)
        statusMenu?.removeItem(macMicrophoneItem)
        statusMenu?.removeItem(reconnectItem)
        statusMenu?.removeItem(copyLastTextItem)

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(menuItem("menu.open_settings", action: #selector(showSettingsFromStatusMenu)))
        menu.addItem(.separator())
        menu.addItem(connectionItem)
        menu.addItem(audioItem)
        menu.addItem(hidItem)
        menu.addItem(.separator())
        macMicrophoneItem.target = self
        macMicrophoneItem.action = #selector(toggleMacMicrophone)
        menu.addItem(macMicrophoneItem)
        copyLastTextItem.title = localization.text("menu.copy_last_text")
        copyLastTextItem.target = self
        copyLastTextItem.action = #selector(copyLastText)
        menu.addItem(copyLastTextItem)
        reconnectItem.target = self
        reconnectItem.action = #selector(reconnect)
        menu.addItem(reconnectItem)
        menu.addItem(menuItem("menu.show_logs", action: #selector(showLog)))
        menu.addItem(languageMenuItem())
        menu.addItem(.separator())
        menu.addItem(menuItem("menu.about", action: #selector(showAbout)))
        menu.addItem(versionMenuItem())
        menu.addItem(menuItem("about.support.github", action: #selector(openGitHub)))
        menu.addItem(.separator())
        menu.addItem(menuItem("common.action.quit", action: #selector(quit)))
        statusMenu = menu
        statusItem?.menu = menu
        refreshMenuStatus()
    }

    private func configureApplicationMenu() {
        let mainMenu = NSMenu()

        let applicationMenuItem = NSMenuItem()
        let applicationMenu = NSMenu(title: localization.text("app.name"))
        applicationMenu.addItem(menuItem("menu.about", action: #selector(showAbout)))
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(responderMenuItem(
            "common.action.hide",
            action: "hide:",
            keyEquivalent: "h"
        ))
        applicationMenu.addItem(responderMenuItem(
            "common.action.hide_others",
            action: "hideOtherApplications:",
            keyEquivalent: "h",
            modifierMask: [.command, .option]
        ))
        applicationMenu.addItem(responderMenuItem(
            "common.action.show_all",
            action: "unhideAllApplications:",
            keyEquivalent: ""
        ))
        applicationMenu.addItem(.separator())
        let quitItem = NSMenuItem(
            title: localization.text("common.action.quit"),
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = .command
        quitItem.target = self
        applicationMenu.addItem(quitItem)
        applicationMenuItem.submenu = applicationMenu
        mainMenu.addItem(applicationMenuItem)

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: localization.text("menu.file"))
        let closeItem = NSMenuItem(
            title: localization.text("common.action.close"),
            action: #selector(closeKeyWindow),
            keyEquivalent: "w"
        )
        closeItem.keyEquivalentModifierMask = .command
        closeItem.target = self
        fileMenu.addItem(menuItem("menu.open_log_folder", action: #selector(showLog)))
        fileMenu.addItem(.separator())
        fileMenu.addItem(closeItem)
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: localization.text("menu.edit"))
        editMenu.addItem(responderMenuItem("common.action.undo", action: "undo:", keyEquivalent: "z"))
        editMenu.addItem(responderMenuItem("common.action.redo", action: "redo:", keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(responderMenuItem("common.action.cut", action: "cut:", keyEquivalent: "x"))
        editMenu.addItem(responderMenuItem("common.action.copy", action: "copy:", keyEquivalent: "c"))
        editMenu.addItem(responderMenuItem("common.action.paste", action: "paste:", keyEquivalent: "v"))
        editMenu.addItem(.separator())
        editMenu.addItem(responderMenuItem("common.action.select_all", action: "selectAll:", keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let goMenuItem = NSMenuItem()
        let goMenu = NSMenu(title: localization.text("menu.go"))
        // 每次打开菜单时按当前可见页签重建，避免标题或快捷键标签陈旧。
        goMenu.delegate = self
        goMenuItem.submenu = goMenu
        self.goMenu = goMenu
        mainMenu.addItem(goMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: localization.text("menu.window"))
        windowMenu.addItem(responderMenuItem(
            "common.action.minimize",
            action: "performMiniaturize:",
            keyEquivalent: "m"
        ))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func responderMenuItem(
        _ titleKey: String,
        action: String,
        keyEquivalent: String,
        modifierMask: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(
            title: localization.text(titleKey),
            action: Selector(action),
            keyEquivalent: keyEquivalent
        )
        item.keyEquivalentModifierMask = modifierMask
        // A nil target lets AppKit route the standard editing action to the focused text field.
        item.target = nil
        return item
    }

    private func installApplicationKeyboardShortcuts() {
        applicationShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            let relevantModifiers = event.modifierFlags.intersection([
                .command, .control, .option, .shift,
            ])
            guard relevantModifiers == .command else { return event }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "q":
                self?.quit()
                return nil
            case "w":
                self?.closeKeyWindow()
                return nil
            case "1", "2", "3", "4", "5", "6", "7", "8", "9":
                // 与 ⌘Q / ⌘W 同一范式：本地监听先于菜单 keyEquivalent 派发，
                // 返回 nil 后按键路径由此统一处理，菜单项保留 ⌘N 用于显示与鼠标点击。
                self?.requestSettingsSection(from: event)
                return nil
            default:
                return event
            }
        }
    }

    private func requestSettingsSection(from event: NSEvent) {
        guard let digit = event.charactersIgnoringModifiers?.first,
              let index = SettingsPageBehavior.shortcutIndex(forDigit: String(digit))
        else { return }
        let section = SettingsPageBehavior.sidebarShortcutOrder[index - 1]
        requestSettingsSection(rawValue: section.rawValue)
    }

    @objc private func selectSettingsSection(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        requestSettingsSection(rawValue: raw)
    }

    private func requestSettingsSection(rawValue: String) {
        let section = SettingsSection(rawValue: rawValue)
        // 不可见的目标不生效，也不跳到别的页签；「前往」菜单本身就只列可见页签。
        guard settingsNavigation.visibleSections.contains(section) else { return }
        settingsNavigation.request(section: section)
    }

    private func menuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: localization.text(title), action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func languageMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: localization.text("menu.language"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for language in AppLanguage.allCases {
            let title = language == .system
                ? localization.text("language.system") : language.nativeDisplayName
            let languageItem = NSMenuItem(title: title, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            languageItem.target = self
            languageItem.representedObject = language.rawValue
            languageItem.state = language == localization.language ? .on : .off
            submenu.addItem(languageItem)
        }
        item.submenu = submenu
        return item
    }

    private func versionMenuItem() -> NSMenuItem {
        let shortVersion = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? localization.text("common.value.unknown")
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let title = build.map {
            String(
                format: localization.text("app.version_with_build"),
                locale: localization.locale,
                arguments: [shortVersion, $0]
            )
        } ?? String(
            format: localization.text("app.version"),
            locale: localization.locale,
            arguments: [shortVersion]
        )
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func observeModel() {
        model.$macMicrophoneState.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshMenuStatus() }
            .store(in: &subscriptions)
        StatusItemPresentation.publisher(
            physicalConnected: model.$isConnected.eraseToAnyPublisher(),
            isStreaming: model.$isStreaming.eraseToAnyPublisher(),
            voiceWarningLevel: model.$voiceSessionWarningLevel.eraseToAnyPublisher()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] presentation in
            // Consume the published snapshot, not properties that @Published has yet to set.
            self?.statusItemPresentation = presentation
            self?.refreshStatusItemPresentation()
        }
        .store(in: &subscriptions)

        Publishers.CombineLatest4(
            model.$connectionStatus,
            model.$audioStatus,
            model.$hidStatus,
            model.$isStreaming
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.refreshMenuStatus()
        }
        .store(in: &subscriptions)

    }

    private func observeLocalization() {
        localization.$locale
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshStatusItemPresentation()
                self.settingsWindowController?.window?.title = self.localization.text("app.name")
                self.configureApplicationMenu()
                if self.statusItem != nil {
                    self.rebuildStatusMenu()
                }
            }
            .store(in: &subscriptions)
    }

    private func observeAppIconPreference() {
        model.settings.$appIconIdentifier
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] identifier in
                self?.applyAppIcon(identifier, source: "preference")
            }
            .store(in: &subscriptions)
    }

    private func applyAppIcon(_ identifier: AppIconIdentifier, source: String) {
        appIconController.apply(identifier, source: source)
    }

    private func reapplyCurrentAppIcon(source: String) {
        applyAppIcon(model.settings.appIconIdentifier, source: source)
    }

    private func refreshMenuStatus() {
        connectionItem.title = model.connectionStatus.text(using: localization)
        audioItem.title = model.isStreaming
            ? localization.text("connection.status.voice_active")
            : model.audioStatus.text(using: localization)
        // Without voice, this line is about the virtual microphone.
        audioItem.isHidden = !model.isStreaming && !model.needsVirtualMicrophone
        hidItem.title = model.hidStatus.text(using: localization)
        macMicrophoneItem.title = model.macMicrophoneButtonTitle(using: localization)
        if model.macMicrophoneEnabled {
            macMicrophoneItem.attributedTitle = NSAttributedString(
                string: macMicrophoneItem.title,
                attributes: [.foregroundColor: NSColor.systemRed]
            )
        } else {
            macMicrophoneItem.attributedTitle = nil
        }
        macMicrophoneItem.toolTip = localization.text("audio.mac_microphone.help")
        macMicrophoneItem.state = model.macMicrophoneEnabled ? .on : .off
        macMicrophoneItem.isEnabled = model.macMicrophoneState != .stopping
        macMicrophoneItem.isHidden = !model.macMicrophoneSelectedDeviceIsReady ||
            model.backupMicrophoneMode != .manual
    }

    private func refreshStatusItemPresentation() {
        guard let button = statusItem?.button else { return }
        let description = LocalizedMessage(
            statusItemPresentation.descriptionKey,
            arguments: [localization.text("app.name")]
        ).text(using: localization)
        statusItemPresentation.apply(to: button, description: description)
        updateStatusItemWarningBlinking(button: button)
        guard appliedStatusItemPresentation != statusItemPresentation else { return }
        statusItemOperationID &+= 1
        AppLogger.shared.write(
            "UI STATUS_ITEM operation_id=\(statusItemOperationID) phase=completed result=applied " +
                "from=\(appliedStatusItemPresentation?.rawValue ?? "none") " +
                "to=\(statusItemPresentation.rawValue) " +
                "rendering=\(button.image == nil ? "text" : "image") " +
                "tooltip=\(button.toolTip == nil ? "disabled" : "enabled")"
        )
        appliedStatusItemPresentation = statusItemPresentation
    }

    private func updateStatusItemWarningBlinking(button: NSStatusBarButton) {
        guard statusItemPresentation == .streamingWarning else {
            stopStatusItemWarningBlinking()
            button.alphaValue = 1
            return
        }
        guard statusItemWarningBlinkTimer == nil else { return }
        statusItemWarningBlinkVisible = true
        button.alphaValue = 1
        let timer = Timer(
            timeInterval: 0.55,
            target: self,
            selector: #selector(handleStatusItemWarningBlink(_:)),
            userInfo: button,
            repeats: true
        )
        statusItemWarningBlinkTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func handleStatusItemWarningBlink(_ timer: Timer) {
        guard statusItemPresentation == .streamingWarning,
              let button = timer.userInfo as? NSStatusBarButton
        else {
            stopStatusItemWarningBlinking()
            return
        }
        statusItemWarningBlinkVisible.toggle()
        button.alphaValue = statusItemWarningBlinkVisible ? 1 : 0.35
    }

    private func stopStatusItemWarningBlinking() {
        statusItemWarningBlinkTimer?.invalidate()
        statusItemWarningBlinkTimer = nil
        statusItemWarningBlinkVisible = true
    }

    private func finishStatusMenuOperation(result: String, reason: String) {
        guard let operation = activeStatusMenuOperation else { return }
        activeStatusMenuOperation = nil
        let elapsedMilliseconds = max(
            0,
            Int((ProcessInfo.processInfo.systemUptime - operation.startedAt) * 1_000)
        )
        let batteryRows = operation.menu.items.filter { $0.identifier == StatusMenuBatterySection.itemIdentifier }.count
        AppLogger.shared.write(
            "UI STATUS_MENU operation_id=\(operation.id) phase=completed " +
                "result=\(result) reason=\(reason) elapsed_ms=\(elapsedMilliseconds) battery_rows=\(batteryRows)"
        )
    }

    @objc private func toggleMacMicrophone() {
        guard model.macMicrophoneState != .stopping else { return }
        model.toggleMacMicrophone(from: .statusMenu)
    }

    @objc private func copyLastText() {
        model.copyLastSpokenText()
    }

    @objc private func reconnect() {
        guard model.settings.isUsedWithoutRemote else {
            model.reconnect()
            return
        }
        // A search alone would skip the permissions and tests that a remote needs.
        model.settings.restartOnboarding(returnDestination: .connection)
        showSettingsWindow()
    }

    @objc private func showSettingsFromStatusMenu() {
        showSettingsWindow()
    }

    private func configureActionFeedback() {
        ActionFeedbackCenter.shared.configureStandardActions(
            openSystemSettings: {
                guard let url = URL(
                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                ) else { return }
                NSWorkspace.shared.open(url)
            },
            openAutomationSettings: {
                guard let url = URL(
                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
                ) else { return }
                NSWorkspace.shared.open(url)
            },
            reselectAction: { [weak self] in
                self?.showSettingsWindow(initialSection: .mapping)
            }
        )
        actionFeedbackWindow.start()
        showActionFeedbackPreviewIfRequested()
    }

    private func showActionFeedbackPreviewIfRequested() {
        guard let preview = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ACTION_FEEDBACK_PREVIEW"
        ], preview == "success" || preview == "failure" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self else { return }
            let localization = LocalizationStore(
                settings: model.settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
            )
            let strings = ActionFeedbackStrings(localization: localization)
            let event: ActionFeedbackEvent
            if preview == "success" {
                event = ActionFeedbackEvent(
                    operationID: "preview-success",
                    actionID: "openWeChat",
                    actionName: localization.text("action.open_wechat"),
                    result: .success,
                    elapsedMilliseconds: 96
                )
            } else {
                event = ActionFeedbackEvent(
                    operationID: "preview-failure",
                    actionID: "customShortcut",
                    actionName: localization.text("action.custom_shortcut"),
                    result: .failure(.shortcutNotDelivered),
                    elapsedMilliseconds: 128
                )
            }
            ActionFeedbackCenter.shared.record(
                event,
                strings: strings,
                handlers: ActionFeedbackActionHandlers(retry: {})
            )
        }
    }

    private func showSettingsWindow(initialSection: SettingsSection? = nil) {
        if settingsWindowController == nil {
            settingsWindowController = makeSettingsWindowController(
                initialSettingsSection: initialSection
            )
        }
        guard let windowController = settingsWindowController,
              let window = windowController.window else { return }
        isSettingsWindowOpen = true
        updateDockActivationPolicy(source: "window_open")
        windowController.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeSettingsWindowController(
        initialSettingsSection: SettingsSection? = nil
    ) -> NSWindowController {
        let hostingController = NSHostingController(
            rootView: RemoteMicRootView(
                model: model,
                configurationImportRequests: configurationImportRequests,
                settingsNavigation: settingsNavigation,
                setDockIconVisible: { [weak self] isVisible in
                    self?.setDockIconVisible(isVisible)
                },
                setStatusBarIconVisible: { [weak self] isVisible in
                    self?.setStatusBarIconVisible(isVisible)
                },
                syncEntryPointVisibility: { [weak self] in
                    self?.applyImportedEntryPointVisibility()
                },
                initialSettingsSection: initialSettingsSection
            )
            .environmentObject(localization)
        )
        // 窗口尺寸按设计稿给定的是**整窗**（含标题栏）。`NSWindow` 的初始化和
        // `setContentSize` 用的是内容区，直接传整窗数值会多出一个标题栏的高度，
        // 所以统一从目标 frame 反算内容区，默认值与最小值才能对齐同一张设计稿。
        let styleMask: NSWindow.StyleMask = [
            .titled, .closable, .miniaturizable, .resizable, .fullSizeContentView,
        ]
        let frameSize = Self.settingsWindowFrameSize
        let contentRect = NSWindow.contentRect(
            forFrameRect: NSRect(origin: .zero, size: frameSize),
            styleMask: styleMask
        )
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.title = localization.text("app.name")
        window.useFloatingLayers()
        window.isMovableByWindowBackground = false
        // A settings window must remain visible when the user switches to another app.
        // Closing it remains an explicit red-button or Command-W action.
        window.hidesOnDeactivate = false
        window.delegate = self
        window.contentViewController = hostingController
        window.isReleasedWhenClosed = false
        window.miniwindowImage = appIconController.catalog.image(
            for: model.settings.appIconIdentifier
        )
        window.minSize = frameSize
        window.setContentSize(contentRect.size)
        window.setFrameAutosaveName("RemoteMicSettings")
        window.center()
        return NSWindowController(window: window)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === settingsWindowController?.window
        else { return }
        isSettingsWindowOpen = false
        updateDockActivationPolicy(source: "window_close")
        // 后台常驻只需要蓝牙、HID 与音频链路。设置窗口关闭后释放窗口、
        // NSHostingController 和整棵 SwiftUI 视图树，以及窗口期间按需
        // 加载的图片缓存；下次打开设置时重新创建窗口。
        let closingWindow = window
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.settingsWindowController?.window === closingWindow
            else { return }
            closingWindow.contentViewController = nil
            self.settingsWindowController = nil
            TranscriptApplicationIconCache.removeAll()
            OnboardingView.clearImageCache()
            self.appIconController.releaseBackgroundImages()
            Self.relieveMallocPressure()
            self.handOffToCoreIfHidden()
        }
    }

    /// Without a window and icons, the small core process is enough. This one stays until its downloads are done.
    private func handOffToCoreIfHidden() {
        waitingForDownloads?.cancel()
        guard !isTerminating, !isSettingsWindowOpen, !didStopModelForCoreHandoff,
              model.settings.isOnboardingComplete,
              !model.settings.showDockIcon,
              !model.settings.showStatusBarIcon
        else { return }
        guard model.isDownloadingLanguage else { return handOffToCore() }
        waitingForDownloads = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.handOffToCoreIfHidden() }
        }
    }

    private func handOffToCore() {
        didStopModelForCoreHandoff = true
        model.stop()
        instanceLock = nil
        if CoreProcess.handOffToCore() {
            NSApp.terminate(nil)
            return
        }
        // 交接失败：恢复当前进程的 runtime；如果已有其他实例接管，则直接退出。
        didStopModelForCoreHandoff = false
        if let lock = CoreProcess.acquireInstanceLock(timeout: 0) {
            instanceLock = lock
            model.startIfNeeded()
            AppLogger.shared.write(
                "CORE HANDOFF phase=resumed result=ui_runtime_restarted"
            )
        } else {
            AppLogger.shared.write(
                "CORE HANDOFF phase=resumed result=no_instance_lock"
            )
            didStopModelForCoreHandoff = true
            NSApp.terminate(nil)
        }
    }

    /// SwiftUI 视图树释放后，malloc arena 里的空闲页仍会算进进程物理内存。
    /// 分两次把空闲页还给系统，避免窗口关闭后内存数字不回落。
    private static func relieveMallocPressure() {
        for delay in [0.5, 2.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                malloc_zone_pressure_relief(nil, 0)
            }
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === settingsWindowController?.window
        else { return }
        DispatchQueue.main.async { [weak self] in
            self?.reapplyCurrentAppIcon(source: "window_miniaturized")
        }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === settingsWindowController?.window
        else { return }
        DispatchQueue.main.async { [weak self] in
            self?.reapplyCurrentAppIcon(source: "window_deminiaturized")
        }
    }

    @objc private func showLog() {
        model.openLogFolder()
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let shortVersion = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? localization.text("common.value.unknown")
        let alert = NSAlert()
        alert.messageText = localization.text("app.name")
        alert.informativeText = String(
            format: localization.text("about.alert.description_with_version"),
            locale: localization.locale,
            arguments: [shortVersion]
        )
        alert.addButton(withTitle: localization.text("common.action.ok"))
        alert.runModal()
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let language = AppLanguage(rawValue: rawValue)
        else { return }
        localization.select(language)
    }

    private func setDockIconVisible(_ isVisible: Bool) {
        model.settings.showDockIcon = isVisible
        updateDockActivationPolicy(source: "dock_toggle")
    }

    private func setStatusBarIconVisible(_ isVisible: Bool) {
        model.settings.showStatusBarIcon = isVisible
        applyStatusBarIconVisibility(isVisible, source: "status_bar_toggle")
    }

    private func applyImportedEntryPointVisibility() {
        updateDockActivationPolicy(source: "configuration_import")
        applyStatusBarIconVisibility(
            model.settings.showStatusBarIcon,
            source: "configuration_import"
        )
    }

    func updateDockActivationPolicy(source: String) {
        entryPointOperationID &+= 1
        let startedAt = ProcessInfo.processInfo.systemUptime
        let policy = SettingsWindowActivationPolicy.value(
            showDockIcon: model.settings.showDockIcon,
            isSettingsWindowOpen: isSettingsWindowOpen
        )
        let fields = "operation_id=\(entryPointOperationID) source=\(source) " +
            "show_dock=\(model.settings.showDockIcon) window_open=\(isSettingsWindowOpen) " +
            "target_policy=\(policy == .regular ? "regular" : "accessory")"
        AppLogger.shared.write("UI DOCK_POLICY phase=requested \(fields)")
        let unchanged = NSApp.activationPolicy() == policy
        let applied = unchanged || NSApp.setActivationPolicy(policy)
        if applied && !unchanged {
            reapplyCurrentAppIcon(source: "activation_policy")
        }
        let elapsedMilliseconds = Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1_000)
        AppLogger.shared.write(
            "UI DOCK_POLICY phase=completed result=\(applied ? "applied" : "failed") " +
                "reason=\(applied ? "policy_active" : "appkit_rejected") " +
                "elapsed_ms=\(elapsedMilliseconds) dock_visible=unknown \(fields)"
        )
    }

    @objc private func openGitHub() {
        NSWorkspace.shared.open(AppLinks.githubRepository)
    }

    @objc private func closeKeyWindow() {
        NSApp.keyWindow?.performClose(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
