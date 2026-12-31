import AppKit
import SwiftUI
import VoiceTyping

@MainActor
enum SettingsScreenshotRenderer {
    private enum RenderingError: Error, LocalizedError {
        case invalidSize(String)
        case invalidAppearance(String)
        case invalidLanguage(String)
        case bitmapCreationFailed
        case pngCreationFailed

        var errorDescription: String? {
            switch self {
            case let .invalidSize(value):
                return "Unsupported settings screenshot size: \(value). Use WIDTHxHEIGHT."
            case let .invalidAppearance(value):
                return "Unsupported settings screenshot appearance: \(value)."
            case let .invalidLanguage(value):
                return "Unsupported settings screenshot language: \(value)."
            case .bitmapCreationFailed:
                return "The settings screenshot bitmap could not be created."
            case .pngCreationFailed:
                return "The settings screenshot bitmap could not be encoded as PNG."
            }
        }
    }

    private static let sections: [SettingsSection] = [
        .mapping,
        .voiceInput,
        .applications,
        .statistics,
        .transcripts,
        .connection,
        .about,
    ]

    static func renderAll(
        to outputDirectory: URL,
        sizeValue: String?,
        appearanceName: String?,
        languageName: String?
    ) throws {
        RemoteModelStill.isPreferred = true
        let size = try screenshotSize(from: sizeValue)
        let appearance = try screenshotAppearance(from: appearanceName)
        let language = try screenshotLanguage(from: languageName)
        let opensShortcutEditor = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_SHORTCUT_EDITOR"
        ] == "1"
        let opensActionEditor = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_ACTION_EDITOR"
        ] == "1"
        // 动作编辑区与按住编辑区一样可以针对任意按键截图，证据才能覆盖快捷键和 focus 绑定。
        let actionEditorButton = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_ACTION_BUTTON"
        ].flatMap(RemoteButton.init(rawValue:)) ?? .ok
        let opensHoldEditor = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_HOLD_EDITOR"
        ] == "1"
        // 按住编辑区可以针对任意按键截图：方向键才有「按住执行」入口，证据需要能选到它们。
        let holdEditorButton = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_HOLD_BUTTON"
        ].flatMap(RemoteButton.init(rawValue:)) ?? .ok
        let initialActionFilter = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_ACTION_FILTER"
        ]
        let opensMappingEditor = opensShortcutEditor || opensActionEditor
        let showsGestureTiming = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_GESTURE_TIMING"
        ] == "1"
        let selectsVoiceKey = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_KEY_SELECTED"
        ] == "1"
        let showsStandardKeyboard = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_SHORTCUT_MODE"
        ] == "keyboard"
        let expandsShare = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_EXPAND_SHARE"
        ] == "1"
        let showsRemoteCards = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_CARDS"
        ] == "1"
        let onlySection = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_SECTION"]
        // "behind" opens the window behind all others and leaves the focus where it is, for `screencapture -l`.
        let interactiveMode = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_INTERACTIVE"]
        let staysBehind = interactiveMode == "behind"
        let interactive = interactiveMode == "1" || staysBehind
        let scrollDistance = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_SCROLL"]
            .flatMap(Double.init).map { CGFloat($0) }
        let showsConfigurationDropTarget = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_DROP_TARGET"
        ] == "1"
        let opensMoreOptions = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_MORE"
        ] == "1"
        // "all", "none", or the granted ones separated by commas: bluetooth,inputMonitoring,accessibility,automation.
        let grantedPermissions = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_PERMISSIONS"
        ].map { value in
            Set(SettingsPermissionKind.allCases.filter {
                value == "all" || value.split(separator: ",").contains(Substring("\($0)"))
            })
        }
        let configurationImportRequests = ConfigurationImportRequestStore()
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_IMPORT"] == "invalid" {
            configurationImportRequests.enqueue(
                url: outputDirectory.appendingPathComponent("missing.clickmic"),
                source: "screenshot"
            )
        }
        let mappingScenario = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_MAPPING_SCENARIO"]
        let noticeFixture = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_NOTICE"
        ]
        try FileManager.default.createDirectory(
            at: outputDirectory,
            withIntermediateDirectories: true
        )

        let suiteName = "RemoteMic.SettingsScreenshot.\(UUID().uuidString)"
        guard let defaults = InMemoryUserDefaults(suiteName: suiteName) else {
            throw RenderingError.bitmapCreationFailed
        }
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = language
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_NO_REMOTE"] == "1" {
            settings.setOnboardingWithoutRemote()
        }
        settings.completeOnboarding()
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_HIDE_ICONS"] == "1" {
            settings.showDockIcon = false
            settings.showStatusBarIcon = false
        }
        // 显式截图夹具：默认值由产品设置决定，截图需要同时覆盖开关开/关。
        if let value = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_MOUSE_CLICK_ON_OK"
        ] {
            settings.mouseClickOnOKEnabled = value != "off"
            // 鼠标动作只有在按键映射开启时才可编辑；截图夹具同时打开映射，
            // 避免把开关渲染成只读的灰色状态。
            settings.customMappingEnabled = true
        }
        if let value = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_MOUSE_CURSOR_INDICATOR"
        ] {
            settings.mouseCursorIndicatorEnabled = value != "off"
            settings.customMappingEnabled = true
        }
        if let value = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_ACTION_FEEDBACK"
        ] {
            settings.showActionFeedback = value != "off"
        }
        if let value = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_ACTION_FEEDBACK_SUCCESS"
        ] {
            settings.showActionSuccessFeedback = value != "off"
        }
        if let modelName = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_MODEL"
        ], let remoteModel = XiaomiRemoteModel(rawValue: modelName) {
            let profileID = settings.registerHIDRemote(
                fingerprint: "settings-screenshot-\(remoteModel.rawValue)"
            )
            settings.updateRemoteProfileModel(profileID, model: remoteModel)
            settings.selectRemoteProfile(profileID)
        }
        if showsGestureTiming, let profileID = settings.selectedRemoteProfileID {
            settings.updateRemoteProfileModel(profileID, model: .rc003)
        }
        if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_APPLICATIONS_FIXTURE"
        ] == "1" {
            // 空路径和旧机器路径都要能显示本机 App 图标，供「聚焦与翻页」页面取证。
            settings.addCustomApplicationProfile(CustomApplicationProfile(
                displayName: language == .simplifiedChinese ? "备忘录" : "Notes",
                bundleIdentifier: "com.apple.Notes",
                applicationPath: ""
            ))
            settings.addCustomApplicationProfile(CustomApplicationProfile(
                displayName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                applicationPath: "/Applications/Does Not Exist.app"
            ))
            settings.addCustomApplicationProfile(CustomApplicationProfile(
                displayName: "Finder",
                bundleIdentifier: "com.apple.finder",
                applicationPath: "/Applications/Does Not Exist.app"
            ))
        }
        if let iconIdentifier = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_APP_ICON"
        ] {
            settings.appIconIdentifier = AppIconIdentifier(rawValue: iconIdentifier)
        }
        var remoteCardSystemNames: [UUID: String] = [:]
        var remoteCardBatteryLevels: [UUID: Int] = [:]
        var remoteCardPowerStates: [UUID: RemotePowerState] = [:]
        if showsRemoteCards {
            let xiaomiID = settings.registerBluetoothRemote(
                identifier: UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
            )
            settings.updateRemoteProfileModel(xiaomiID, model: .rc003)
            settings.bindHIDFingerprint("settings-screenshot-xiaomi", to: xiaomiID)
            settings.selectRemoteProfile(xiaomiID)
            remoteCardSystemNames = [xiaomiID: "书房遥控器"]
            remoteCardBatteryLevels = [xiaomiID: 78]
            remoteCardPowerStates = [xiaomiID: .charging]
        }
        if opensShortcutEditor {
            settings.customMappingEnabled = true
            settings.setAction(.customShortcut, for: .ok, trigger: .singleClick)
            settings.setShortcut(
                KeyboardShortcutPreset.spotlight.shortcut,
                for: .ok,
                trigger: .singleClick
            )
        }
        if let voiceKeyModeValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_KEY_MODE"
        ], let voiceKeyMode = VoiceKeyMode(rawValue: voiceKeyModeValue) {
            settings.voiceKeyMode = voiceKeyMode
        }
        if let voiceToolValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_TOOL"
        ], let voiceTool = VoiceInputTool(rawValue: voiceToolValue) {
            settings.voiceInputTool = voiceTool
            if voiceTool.requiresFunctionTap {
                settings.voiceKeyMode = .function
                settings.voiceFnTapModeEnabled = true
            }
        }
        // ClickMic's own voice typing: empty, downloading, installed or error.
        let languageScenario = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_LANGUAGES"
        ].flatMap(ScreenshotSpeechEngine.Scenario.init(rawValue:))
        if languageScenario != nil { settings.voiceInputTool = .builtIn }
        if let mode = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_RECOGNITION_MODE"]
            .flatMap(RecognitionMode.init(rawValue:)) {
            settings.voiceTyping.mode = mode
        }
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_WORDS"] == "1" {
            settings.voiceTyping.vocabulary = Vocabulary(entries: [
                VocabularyEntry(word: "ClickMic", misheard: ["click mike", "klick mic"]),
                VocabularyEntry(word: "Claude Code", misheard: ["cloud code"]),
                VocabularyEntry(word: "Xiaomi"),
            ])
        }
        if let voiceInputModeValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_INPUT_MODE"
        ], let voiceInputMode = VoiceInputMode(rawValue: voiceInputModeValue) {
            settings.voiceInputMode = voiceInputMode
        }
        if let value = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_AUTO_INPUT_SOURCE"
        ] {
            settings.automaticInputSourceSwitchEnabled = value != "off"
            let requestedTarget = ProcessInfo.processInfo.environment[
                "REMOTE_MIC_SETTINGS_SCREENSHOT_AUTO_INPUT_SOURCE_ID"
            ]
            let usesFixtureSources = ProcessInfo.processInfo.environment[
                "REMOTE_MIC_SETTINGS_SCREENSHOT_INPUT_SOURCE_NAMES"
            ] != nil
            if requestedTarget == "none" {
                settings.automaticInputSourceTargetID = nil
            } else {
                settings.automaticInputSourceTargetID = requestedTarget
                    ?? (usesFixtureSources
                        ? VoiceInputSettingsScreenshotFixture.sourceIDPrefix + "1"
                        : SystemInputSourceCatalog.selectableKeyboardSources().first?.id)
            }
            if let restore = ProcessInfo.processInfo.environment[
                "REMOTE_MIC_SETTINGS_SCREENSHOT_AUTO_INPUT_RESTORE"
            ] {
                settings.restorePreviousInputSourceEnabled = restore != "off"
            }
        }
        if let voiceTriggerValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_TRIGGER_SHORTCUT"
        ] {
            settings.voiceKeyMode = .function
            settings.voiceFnTapModeEnabled = true
            settings.voiceTriggerShortcut = voiceTriggerValue == "chord"
                ? CustomKeyboardShortcut(
                    keyCode: 63,
                    modifierFlags: [.function, .shift],
                    keyLabel: "Fn"
                )
                : CustomKeyboardShortcut(
                    keyCode: 1,
                    modifierFlags: [.function, .shift],
                    keyLabel: "S"
                )
        }
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_NO_STATISTICS"] != "1" {
            seedStatisticsForScreenshot(settings)
        }
        let historyDirectory = outputDirectory.appendingPathComponent(UUID().uuidString)
        let transcriptStore = TranscriptArchiveStore(
            rootDirectoryURL: historyDirectory.appendingPathComponent("transcripts")
        )
        let recordingStore = RecordingAssetStore(
            rootDirectoryURL: historyDirectory.appendingPathComponent("recordings")
        )
        let transcriptState = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_TRANSCRIPT_STATE"
        ]
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_MIXED_HISTORY"] == "1" {
            try seedMixedHistory(transcriptStore: transcriptStore, recordingStore: recordingStore)
        }
        if transcriptState == "off" {
            settings.localTranscriptHistoryEnabled = false
            settings.localTranscriptAllowedBundleIdentifiers = []
        } else if transcriptState == "empty" {
            settings.localTranscriptHistoryEnabled = true
            settings.localOriginalAudioRecordingEnabled = false
            settings.localTranscriptAllowedBundleIdentifiers = []
        } else if transcriptState == "populated" {
            settings.localTranscriptHistoryEnabled = true
            settings.localOriginalAudioRecordingEnabled = true
            settings.addAllowedTranscriptApplications([
                "com.apple.Notes",
                "com.apple.dt.Xcode",
            ])
        } else if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_MIXED_HISTORY"
        ] == "1" {
            settings.localTranscriptHistoryEnabled = true
            settings.localOriginalAudioRecordingEnabled = true
            settings.addAllowedTranscriptApplications([
                "com.apple.Notes",
                "com.apple.dt.Xcode",
            ])
        }
        if interactive && onlySection == SettingsSection.transcripts.rawValue {
            // Give interactive review a disposable record without accessing user history.
            try transcriptStore.append(TranscriptRecord(
                sessionID: UUID(), startedAt: Date().addingTimeInterval(-2), endedAt: Date(),
                applicationName: "ClickMic", bundleIdentifier: "com.example.screenshot",
                source: .unknown, originalTranscript: "ClickMic UI review"
            ))
            settings.localTranscriptHistoryEnabled = true
            settings.addAllowedTranscriptApplications(["com.example.screenshot"])
        }
        let model = BridgeAppModel(
            settings: settings,
            loginItemService: LoginItemService(controller: ScreenshotLoginItem(
                needsApproval: ProcessInfo.processInfo.environment[
                    "REMOTE_MIC_SETTINGS_SCREENSHOT_LOGIN_APPROVAL"
                ] == "1"
            )),
            transcriptArchiveStore: transcriptStore,
            recordingAssetStore: recordingStore
        )
        if let languageScenario {
            // All recognizers with their own abilities. The variable below chooses one by the value of its `SpeechEngineID`.
            let own = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_LANGUAGE"].map(SpeechLanguage.init(_:))
            model.makeSpeechEngines = {
                SpeechEngines.all().map { ScreenshotSpeechEngine(languageScenario, id: $0.id, features: $0.features, own: own) }
            }
            if let engine = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_ENGINE"] {
                settings.voiceTyping.engine = SpeechEngineID(rawValue: engine)
            }
            ScreenshotSpeechEngine.show(languageScenario, in: model.builtInVoiceTyping, settings: settings, own: own)
        }
        if let rawModel = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_MODEL"
        ], let remoteModel = XiaomiRemoteModel(rawValue: rawModel) {
            let profileID = settings.registerHIDRemote(fingerprint: "settings-screenshot-selected-remote")
            settings.updateRemoteProfileModel(profileID, model: remoteModel)
            model.selectRemoteProfile(profileID)
        }
        if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_MODEL"
        ] != nil,
           ProcessInfo.processInfo.environment[
               "REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_CONNECTED"
           ] == "1",
           let selectedID = settings.selectedRemoteProfileID {
            model.configureRemoteCardsForSettingsScreenshot(
                profileIDs: [selectedID],
                systemNames: [:],
                batteryLevels: [:],
                powerStates: [:]
            )
        }
        if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_MOUSE_MOVE"
        ] == "1" {
            // 鼠标移动动作与距离输入的生产截图夹具。必须在最终设备选择之后写入，
            // 否则后续 selectRemoteProfile 会切到另一台档案。
            settings.setBaseBinding(
                ConfiguredButtonAction(
                    action: .mouseMoveRight,
                    shortcut: nil,
                    mouseMoveDistance: 42
                ),
                for: .right,
                trigger: .singleClick,
                profileID: settings.selectedRemoteProfileID
            )
            settings.setHoldMode(.repeatSingle, for: .right)
        }
        if let state = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_MAC_MICROPHONE"] {
            model.configureMacMicrophoneForSettingsScreenshot(state)
        }
        if let state = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_OUTPUT"
        ] {
            model.configureVoiceOutputForSettingsScreenshot(state)
        }
        if showsRemoteCards {
            model.configureRemoteCardsForSettingsScreenshot(
                profileIDs: Set(remoteCardSystemNames.keys),
                systemNames: remoteCardSystemNames,
                batteryLevels: remoteCardBatteryLevels,
                powerStates: remoteCardPowerStates
            )
        }
        // Buttons that are held down on the real remote, separated by commas.
        if let held = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_HELD_BUTTONS"] {
            model.configureHeldButtonsForSettingsScreenshot(
                Set(held.split(separator: ",").compactMap { RemoteButton(rawValue: String($0)) })
            )
        }
        if let scenario = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_RECOVERY"] {
            model.configureRemoteRecoveryForSettingsScreenshot(scenario)
        }
        // "none" together with NO_REMOTE=1 shows the app of a person who has no remote.
        if let scenario = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_CARD_SCENARIO"], scenario != "none" {
            model.configureUnifiedRemoteCardsForSettingsScreenshot(scenario)
        }
        // An example keyboard, keyboard104 or candysign84, with changed keys, shown on the Buttons page.
        // KEYBOARD_KEY chooses a key, KEYBOARD_PRESSED holds one down, and KEYBOARD_NOTICES takes
        // disconnected, failed, permission and karabiner, separated by commas.
        if let look = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_KEYBOARD"]
            .flatMap(KeyboardLayoutID.init(rawValue:)) {
            seedKeyboardForScreenshot(look, model: model)
        }
        let localization = LocalizationStore(settings: settings, resourceBundle: RemoteMicResourceBundle.mainOrDevelopment)
        if let holdModeValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_HOLD_MODE"
        ], let holdMode = RemoteButtonHoldMode(rawValue: holdModeValue) {
            if holdMode == .repeatLong {
                settings.setAction(.returnKey, for: holdEditorButton, trigger: .longPress)
            }
            settings.setHoldMode(holdMode, for: holdEditorButton)
        } else if opensHoldEditor {
            settings.setAction(.returnKey, for: holdEditorButton, trigger: .longPress)
            settings.setHoldMode(.repeatLong, for: holdEditorButton)
        }
        // 「按住执行」只在按住目标是方向键时出现，证据截图必须能种出这个状态。
        if let holdActionValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_HOLD_ACTION"
        ], let holdAction = ButtonAction(rawValue: holdActionValue) {
            settings.setAction(holdAction, for: holdEditorButton, trigger: .longPress)
        }
        if let holdSingleValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_HOLD_SINGLE_ACTION"
        ], let holdSingle = ButtonAction(rawValue: holdSingleValue) {
            settings.setAction(holdSingle, for: holdEditorButton, trigger: .singleClick)
        }

        _ = NSApplication.shared
        AppIconController().apply(settings.appIconIdentifier, source: "screenshot")
        let previousAppearance = NSApp.appearance
        NSApp.appearance = appearance
        defer { NSApp.appearance = previousAppearance }
        if interactive {
            NSApp.setActivationPolicy(staysBehind ? .prohibited : .regular)
            NSApp.finishLaunching()
        }

        // Interactive review uses the production view, navigation and window geometry,
        // with the same isolated fixture settings as the offscreen renderer.
        if interactive {
            RemoteModelStill.isPreferred = false
            let section = sections.first { $0.rawValue == onlySection } ?? onlySection.map { SettingsSection(rawValue: $0) } ?? .mapping
            let controller = NSHostingController(rootView: SettingsView(
                model: model,
                configurationImportRequests: configurationImportRequests,
                initialSection: section,
                initialShareSection: section == .statistics && expandsShare ? section : nil,
                initialMappingEditingButton: section == .mapping && opensMappingEditor ? actionEditorButton : nil,
                initialMappingHoldEditingButton: section == .mapping && opensHoldEditor
                    ? holdEditorButton
                    : nil,
                initialMappingSaveScenario: section == .mapping ? mappingScenario : nil,
                initialShortcutPickerShowsKeyboard: showsStandardKeyboard,
                initialMappingActionFilter: initialActionFilter,
                initialMappingScrollsToGestureTiming: section == .mapping && showsGestureTiming,
                initialMappingVoiceKeySelected: selectsVoiceKey,
                initialConfigurationDropTargeted: showsConfigurationDropTarget && section == .about,
                initialMoreOptionsOpen: opensMoreOptions,
                screenshotGrantedPermissions: grantedPermissions
            ).environmentObject(localization).noticeHost())
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.title = "ClickMic — Settings Review"
            window.useFloatingLayers()
            window.isMovableByWindowBackground = false
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.minSize = size
            window.contentViewController = controller
            window.setContentSize(size)
            window.center()
            if staysBehind {
                window.orderBack(nil)
            } else {
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            if let scrollDistance {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { scrollContent(by: scrollDistance, in: window) }
            }
            showNoticeFixtureIfNeeded(noticeFixture, section: section, localization: localization)
            if ProcessInfo.processInfo.environment[
                "REMOTE_MIC_SETTINGS_SCREENSHOT_SCROLL_BOTTOM"
            ] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    scrollContentToBottom(in: window)
                }
            }
            NSApp.run()
            return
        }

        for section in sections where onlySection == nil || onlySection == section.rawValue {
            let rootView = SettingsView(
                model: model,
                configurationImportRequests: configurationImportRequests,
                initialSection: section,
                initialShareSection: section == .statistics && expandsShare ? section : nil,
                initialMappingEditingButton: section == .mapping && opensMappingEditor
                    ? actionEditorButton
                    : nil,
                initialMappingHoldEditingButton: section == .mapping && opensHoldEditor
                    ? holdEditorButton
                    : nil,
                initialMappingSaveScenario: section == .mapping ? mappingScenario : nil,
                initialShortcutPickerShowsKeyboard: showsStandardKeyboard,
                initialMappingActionFilter: initialActionFilter,
                initialMappingScrollsToGestureTiming: section == .mapping && showsGestureTiming,
                initialMappingVoiceKeySelected: selectsVoiceKey,
                initialConfigurationDropTargeted: showsConfigurationDropTarget && section == .about,
                initialMoreOptionsOpen: opensMoreOptions,
                screenshotGrantedPermissions: grantedPermissions,
                minimumContentSize: .zero
            )
            .environmentObject(localization)
            .frame(width: size.width, height: size.height)
            .noticeHost()
            let hostingController = NSHostingController(rootView: rootView)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: interactive ? [.titled, .closable, .resizable] : [.borderless],
                backing: .buffered,
                defer: false
            )
            window.contentViewController = hostingController
            window.title = "ClickMic — UI check"
            window.setContentSize(size)
            window.orderFront(nil)
            showNoticeFixtureIfNeeded(noticeFixture, section: section, localization: localization)
            if interactive {
                // The production settings view uses isolated screenshot data;
                // this bounded mode permits clicks without starting hardware.
                window.center()
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                let deadline = Date().addingTimeInterval(300)
                while window.isVisible && Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                }
            }
            if languageScenario != nil {
                let deadline = Date().addingTimeInterval(5)
                while model.builtInVoiceTyping.library?.states.isEmpty == true, Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                }
            }
            // A progress bar needs a moment to move to its place.
            RunLoop.current.run(until: Date().addingTimeInterval(languageScenario == .downloading ? 1.2 : 0.2))
            if ProcessInfo.processInfo.environment[
                "REMOTE_MIC_SETTINGS_SCREENSHOT_SCROLL_BOTTOM"
            ] == "1" {
                scrollContentToBottom(in: window)
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            if let scrollDistance {
                scrollContent(by: scrollDistance, in: window)
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()

            guard let contentView = window.contentView,
                  contentView.bounds.size == size,
                  let representation = contentView.bitmapImageRepForCachingDisplay(
                      in: contentView.bounds
                  )
            else {
                throw RenderingError.bitmapCreationFailed
            }
            contentView.cacheDisplay(in: contentView.bounds, to: representation)
            guard let png = representation.representation(using: .png, properties: [:]) else {
                throw RenderingError.pngCreationFailed
            }
            let filename = String(
                format: "%@-%dx%d.png",
                section.rawValue,
                Int(size.width),
                Int(size.height)
            )
            try png.write(to: outputDirectory.appendingPathComponent(filename))
            window.orderOut(nil)
            window.contentViewController = nil
            NoticeCenter.shared.dismiss()
        }

    }

    private static func seedKeyboardForScreenshot(_ look: KeyboardLayoutID, model: BridgeAppModel) {
        let identity = KeyboardIdentity(vendorID: 1, productID: 1)
        let name = look == .candysign84 ? "CANDYSIGN KB1" : "USB Keyboard"
        var profile = KeyboardProfile(identity: identity, name: name, layout: look)
        profile.setTarget(.globe, of: .key(0x4C))
        profile.setTarget(.key(0xE0), of: .key(0x39))
        let environment = ProcessInfo.processInfo.environment
        let notices = environment["REMOTE_MIC_SETTINGS_SCREENSHOT_KEYBOARD_NOTICES"] ?? ""
        // Only a changed letter needs the permission.
        if notices.contains("permission") { profile.setTarget(.key(0x05), of: .key(0x04)) }
        var preferences = KeyboardPreferences()
        preferences.keyboards = [profile]
        preferences.selectedID = profile.id
        model.settings.keyboards = preferences
        // The id of a key that is held down.
        let pressed = environment["REMOTE_MIC_SETTINGS_SCREENSHOT_KEYBOARD_PRESSED"]
            .flatMap { KeyboardKeyCatalog.keys[$0] }.map { KeyboardUsage.key($0.usage) }
        model.keyboards.configureForSettingsScreenshot(
            connected: notices.contains("disconnected")
                ? [] : [ConnectedKeyboard(identity: identity, name: name, isBluetooth: false)],
            states: notices.contains("failed") ? [identity: .failed] : [:],
            pressed: pressed.map { [$0] } ?? []
        )
    }

    /// 按需把提示气泡放进生产设置视图，供离屏截图复核视觉，不改变默认截图内容。
    private static func showNoticeFixtureIfNeeded(
        _ fixture: String?,
        section: SettingsSection,
        localization: LocalizationStore
    ) {
        guard section == .mapping, let fixture else { return }
        switch fixture {
        case "button-action-failed":
            NoticeCenter.shared.show(Notice(
                tier: .warning,
                title: localization.text("button_mapping.action_failed.title"),
                text: localization.text("button_mapping.action_failed.detail"),
                dismissal: .manual,
                position: .bottom,
                dismissible: false
            ))
        case "automation-permission-denied":
            NoticeCenter.shared.show(Notice(
                tier: .error,
                title: localization.text("action_feedback.failure.automation_permission_denied.context"),
                text: localization.text("permission.automation.denied_notice"),
                dismissal: .manual,
                position: .bottom
            ))
        default:
            return
        }
    }

    private static func seedMixedHistory(
        transcriptStore: TranscriptArchiveStore,
        recordingStore: RecordingAssetStore
    ) throws {
        let calendar = Calendar.current
        let now = Date()
        for day in 0..<4 {
            guard let date = calendar.date(byAdding: .day, value: -day, to: now) else { continue }
            let sessionID = UUID()
            if day != 2 {
                try transcriptStore.append(TranscriptRecord(
                    sessionID: sessionID,
                    startedAt: date.addingTimeInterval(-120),
                    endedAt: date.addingTimeInterval(-60),
                    applicationName: "Notes", bundleIdentifier: "com.apple.Notes",
                    source: .bluetoothRemote, originalTranscript: "日期排序测试 / Date order fixture",
                    calendar: calendar
                ))
            }
            for audioSessionID in day == 0 ? [sessionID, UUID()] : [UUID()] {
                let draft = try recordingStore.begin(sessionID: audioSessionID,
                    startedAt: date.addingTimeInterval(-30), source: .bluetoothRemote, calendar: calendar)
                let writer = try VoiceRecordingWriter(url: draft.temporaryMediaURL)
                writer.append(samples: Array(repeating: Int16(0), count: 16_000))
                let finished = DispatchSemaphore(value: 0)
                writer.finish { _ in finished.signal() }
                guard finished.wait(timeout: .now() + 3) == .success else {
                    throw RecordingAssetStoreError.invalidAsset
                }
                _ = try recordingStore.commit(draft: draft, endedAt: date.addingTimeInterval(-29),
                    mediaURL: draft.temporaryMediaURL,
                    applicationName: "Notes", bundleIdentifier: "com.apple.Notes")
            }
        }
        for offset in 0..<2 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else {
                continue
            }
            try transcriptStore.append(TranscriptRecord(
                sessionID: UUID(),
                startedAt: date.addingTimeInterval(-90),
                endedAt: date.addingTimeInterval(-30),
                applicationName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                source: .bluetoothRemote,
                originalTranscript: "Xcode fixture / 构建输出检查",
                calendar: calendar
            ))
        }
        if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_OLDER_HISTORY"
        ] == "1",
            let olderDate = calendar.date(byAdding: .day, value: -8, to: now) {
            try transcriptStore.append(TranscriptRecord(
                sessionID: UUID(),
                startedAt: olderDate.addingTimeInterval(-60),
                endedAt: olderDate,
                applicationName: "Notes", bundleIdentifier: "com.apple.Notes",
                source: .bluetoothRemote, originalTranscript: "更早记录测试 / Older history fixture",
                calendar: calendar
            ))
        }
    }

    private static func seedStatisticsForScreenshot(_ settings: AppSettings) {
        let calendar = StatisticsCalendarDay.calendar
        let today = calendar.startOfDay(for: Date())
        for offset in 0..<364 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let buttonCount = (offset % 17 == 0) ? 9 : (offset % 5 == 0 ? 4 : (offset % 3 == 0 ? 1 : 0))
            for index in 0..<buttonCount {
                let button = RemoteButton.allCases[(offset + index) % RemoteButton.allCases.count]
                settings.recordButtonPress(
                    control: .remoteButton(button),
                    at: date.addingTimeInterval(Double(index) * 11),
                    calendar: calendar
                )
            }
            if offset % 11 == 0 {
                settings.recordVoiceDuration(
                    TimeInterval(18 + (offset * 13) % 95),
                    startedAt: date.addingTimeInterval(3600),
                    source: .bluetoothRemote,
                    applicationName: ["Codex", "Claude", "Notion", "Zoom", "Slack"][(offset / 11) % 5],
                    at: date.addingTimeInterval(3660),
                    calendar: calendar
                )
            }
        }
        let topSessions: [(TimeInterval, String)] = [
            (85, "Codex"), (38, "Claude"), (38, "Notion"), (37, "Zoom"),
            (37, "Slack"), (29, "Figma"), (28, "VS Code"),
        ]
        for (index, session) in topSessions.enumerated() {
            let date = today.addingTimeInterval(-Double(index * 86_400 + 2_000))
            settings.recordVoiceDuration(
                session.0,
                startedAt: date.addingTimeInterval(-session.0),
                source: .bluetoothRemote,
                applicationName: session.1,
                at: date,
                calendar: calendar
            )
        }
    }

    private static func screenshotSize(from value: String?) throws -> NSSize {
        let value = value ?? "1020x772"
        let components = value.lowercased().split(separator: "x")
        guard components.count == 2,
              let width = Double(components[0]),
              let height = Double(components[1]),
              width >= 800,
              height >= 650
        else {
            throw RenderingError.invalidSize(value)
        }
        return NSSize(width: width, height: height)
    }

    private static func screenshotAppearance(from value: String?) throws -> NSAppearance? {
        switch value?.lowercased() ?? "light" {
        case "light": return NSAppearance(named: .aqua)
        case "dark": return NSAppearance(named: .darkAqua)
        case "system": return nil
        case let value: throw RenderingError.invalidAppearance(value)
        }
    }

    private static func screenshotLanguage(from value: String?) throws -> AppLanguage {
        let value = value ?? AppLanguage.simplifiedChinese.rawValue
        guard let language = AppLanguage(rawValue: value) else { throw RenderingError.invalidLanguage(value) }
        return language
    }

    private static func scrollContentToBottom(in window: NSWindow) {
        scrollContent(by: .infinity, in: window)
    }

    /// Scrolls the page by a number of points, at most to its end.
    private static func scrollContent(by distance: CGFloat, in window: NSWindow) {
        guard let contentView = window.contentView else { return }
        let scrollViews = descendants(of: contentView).compactMap { $0 as? NSScrollView }
        guard let scrollView = scrollViews.max(by: { $0.frame.width < $1.frame.width }),
              let documentView = scrollView.documentView
        else { return }
        let clipView = scrollView.contentView
        let maximumY = max(0, documentView.frame.height - clipView.bounds.height)
        clipView.scroll(to: NSPoint(x: 0, y: min(maximumY, clipView.bounds.minY + distance)))
        scrollView.reflectScrolledClipView(clipView)
    }

    private static func descendants(of view: NSView) -> [NSView] {
        view.subviews.reduce(into: view.subviews) { result, child in
            result.append(contentsOf: descendants(of: child))
        }
    }
}

/// Keeps a screenshot independent of the login items of this Mac, and never changes them.
private final class ScreenshotLoginItem: LoginItemControlling {
    let status: LoginItemRegistrationStatus

    init(needsApproval: Bool) {
        status = needsApproval ? .requiresApproval : .notRegistered
    }

    func register() throws {}
    func unregister() throws {}
    func openLoginItemsSettings() {}
}
