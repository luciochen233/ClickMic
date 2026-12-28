import AppKit
import SwiftUI

@MainActor
enum OnboardingScreenshotRenderer {
    private enum RenderingError: Error, LocalizedError {
        case invalidAppearance(String)
        case invalidLanguage(String)
        case missingFrameView
        case bitmapCreationFailed
        case pngCreationFailed

        var errorDescription: String? {
            switch self {
            case let .invalidAppearance(value):
                return "Unsupported screenshot appearance: \(value). Use light, dark, or system."
            case let .invalidLanguage(value):
                return "Unsupported screenshot language: \(value). Use zh-Hans, en, or system."
            case .missingFrameView:
                return "The offscreen window frame view is unavailable."
            case .bitmapCreationFailed:
                return "The offscreen window bitmap could not be created."
            case .pngCreationFailed:
                return "The offscreen window bitmap could not be encoded as PNG."
            }
        }
    }

    private enum ScreenshotAppearance: String {
        case light
        case dark
        case system

        init(environmentValue: String?) throws {
            let value = environmentValue?.lowercased() ?? Self.light.rawValue
            guard let appearance = Self(rawValue: value) else {
                throw RenderingError.invalidAppearance(value)
            }
            self = appearance
        }

        var appKitAppearance: NSAppearance? {
            switch self {
            case .light:
                return NSAppearance(named: .aqua)
            case .dark:
                return NSAppearance(named: .darkAqua)
            case .system:
                return nil
            }
        }
    }

    static func renderAll(to outputDirectory: URL, appearanceName: String?) throws {
        RemoteModelStill.isPreferred = true
        // Glass has nothing to show in an image file; this name makes cards draw a plain background.
        setenv("REMOTE_MIC_SETTINGS_SCREENSHOT_DIR", outputDirectory.path, 0)
        let screenshotAppearance = try ScreenshotAppearance(environmentValue: appearanceName)
        let languageName = ProcessInfo.processInfo.environment[
                "REMOTE_MIC_ONBOARDING_SCREENSHOT_LANGUAGE"
            ] ?? AppLanguage.simplifiedChinese.rawValue
        guard let screenshotLanguage = AppLanguage(rawValue: languageName) else {
            throw RenderingError.invalidLanguage(languageName)
        }
        try FileManager.default.createDirectory(
            at: outputDirectory,
            withIntermediateDirectories: true
        )

        let suiteName = "RemoteMic.OnboardingScreenshot.\(UUID().uuidString)"
        guard let defaults = InMemoryUserDefaults(suiteName: suiteName) else {
            throw RenderingError.bitmapCreationFailed
        }
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = screenshotLanguage
        // 模拟「已进入过主页面」的用户从设置页重新打开向导，才能核对整体关闭按钮。
        if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_RERUN_FROM_MAIN"
        ] == "1" {
            settings.completeOnboarding()
            settings.restartOnboarding(returnDestination: .settings)
        }
        let requestedVoiceTool = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_TOOL"
        ].flatMap(OnboardingVoiceTool.init(rawValue:))
        let requestedVoiceKeyMode = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_KEY_MODE"
        ].flatMap(VoiceKeyMode.init(rawValue:))
        let requestedGuideStep = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_GUIDE_STEP"
        ].flatMap(Int.init)
        // 放大层是点击后才出现的状态，离屏渲染没有鼠标交互；用资源名直接注入，
        // 才能对「点击查看大图」的版式出图。资源名与 `Resources/Onboarding` 一致。
        let requestedGuideZoom = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_GUIDE_ZOOM"
        ].flatMap { $0.isEmpty ? nil : $0 }
        let requestedControlSource = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE"
        ].flatMap(OnboardingControlSource.init(rawValue:))
        let systemFunctionKeyAvailable = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_SYSTEM_FN_AVAILABLE"
        ].map { $0 != "0" } ?? true
        let allVoiceToolsUnavailable = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_ALL_VOICE_TOOLS_UNAVAILABLE"
        ] == "1"
        let screenshotInputSourceNames: [(id: String, zh: String, en: String)] = [
            ("com.example.input.baidu", "百度拼音", "Baidu Pinyin"),
            ("com.example.input.doubao", "豆包输入法", "Doubao Input"),
            ("com.example.input.qianwen", "千问输入法", "Qianwen Input"),
            ("com.example.input.weixin", "微信输入法", "WeChat Input"),
            ("com.apple.keylayout.ABC", "ABC", "ABC"),
            ("com.example.input.chatterfly", "Chatterfly", "Chatterfly"),
        ]
        let inputSourceUsesEnglish = screenshotLanguage != .simplifiedChinese
        let screenshotInputSources = screenshotInputSourceNames.map {
            SystemInputSource(
                id: $0.id,
                name: inputSourceUsesEnglish ? $0.en : $0.zh
            )
        }
        let defaultCurrentInputSourceID = "com.example.input.doubao"
        let requestedCurrentInputSourceID = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_CURRENT_INPUT_SOURCE_ID"
        ] ?? defaultCurrentInputSourceID
        let requestedAutoInputSourceMode = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_SOURCE"
        ]
        let requestedAutoInputSourceID = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_SOURCE_ID"
        ]
        let expandedAutoInputSourceList = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_LIST"
        ] == "expanded"
        let remoteInputDiagnostic = switch ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_REMOTE_INPUT"
        ] {
        case "voice":
            FirstUseRemoteInputDiagnostic(
                voiceButtonPressCount: 1,
                controlButtonObservationCount: 0,
                lastInputKind: .voice
            )
        default:
            FirstUseRemoteInputDiagnostic()
        }
        let hidStatusOverride: LocalizedMessage? = switch ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_HID_BUSY"
        ] {
        case "karabiner":
            LocalizedMessage("button_mapping.error.exclusive_access.karabiner")
        case "other":
            LocalizedMessage("button_mapping.error.exclusive_access")
        default:
            nil
        }
        // States that need a real remote: buttons that were pressed, and how a voice test ended.
        let previewState = OnboardingPreviewState(
            pressedButtons: Set((ProcessInfo.processInfo.environment[
                "REMOTE_MIC_ONBOARDING_SCREENSHOT_PRESSED_BUTTONS"
            ] ?? "").split(separator: ",").compactMap { RemoteButton(rawValue: String($0)) }),
            voiceResult: ProcessInfo.processInfo.environment[
                "REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_RESULT"
            ].flatMap(FirstUseVoiceAttemptResult.init(rawValue:)) ?? .none,
            opensMoreOptions: ProcessInfo.processInfo.environment[
                "REMOTE_MIC_ONBOARDING_SCREENSHOT_MORE_OPTIONS"
            ] == "open"
        )
        let remoteConnected: Bool? = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_REMOTE_CONNECTED"
        ] == "1" ? true : nil
        let completeRuntimeReady = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_COMPLETE_READY"
        ] != "0"
        let size = windowSize(ProcessInfo.processInfo.environment["REMOTE_MIC_ONBOARDING_SCREENSHOT_SIZE"])
        let controlSource = requestedControlSource ?? .xiaomiRemote
        if let requestedVoiceKeyMode {
            settings.voiceKeyMode = requestedVoiceKeyMode
        }
        settings.setOnboardingVoiceTool(requestedVoiceTool ?? .builtIn)
        settings.setOnboardingControlSource(controlSource)
        // 「我还没有遥控器」的流程页数更少，页面列表和编号都跟随这条流程。
        let usesNoRemote = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_NO_REMOTE"
        ] == "1"
        if usesNoRemote {
            settings.setOnboardingWithoutRemote()
        }
        switch requestedAutoInputSourceMode {
        case "on":
            settings.automaticInputSourceSwitchEnabled = true
            settings.automaticInputSourceTargetID = requestedAutoInputSourceID
                ?? requestedCurrentInputSourceID
        case "missing":
            settings.automaticInputSourceSwitchEnabled = true
            settings.automaticInputSourceTargetID = nil
        case "unavailable":
            settings.automaticInputSourceSwitchEnabled = true
            settings.automaticInputSourceTargetID = requestedAutoInputSourceID
                ?? "com.example.input.unavailable"
        case "off":
            settings.automaticInputSourceSwitchEnabled = false
            settings.automaticInputSourceTargetID = requestedAutoInputSourceID
        default:
            break
        }
        if let restoreSetting = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_RESTORE"
        ] {
            settings.restorePreviousInputSourceEnabled = restoreSetting != "off"
        }
        if let rawGesture = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_PREFERRED_GESTURE"
        ], let gesture = VoiceGestureMode(rawValue: rawGesture) {
            settings.setOnboardingPreferredGesture(gesture)
        }
        if let modelName = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_REMOTE_MODEL"
        ], let remoteModel = XiaomiRemoteModel(rawValue: modelName) {
            let profileID = settings.registerHIDRemote(
                fingerprint: "onboarding-screenshot-\(remoteModel.rawValue)"
            )
            settings.updateRemoteProfileModel(profileID, model: remoteModel)
            settings.selectRemoteProfile(profileID)
            if let onboardingModel = OnboardingXiaomiRemoteModel(rawValue: remoteModel.rawValue) {
                settings.setOnboardingXiaomiRemoteModel(onboardingModel, source: "screenshot")
            }
        }
        if controlSource == .xiaomiRemote, !usesNoRemote {
            if ProcessInfo.processInfo.environment[
                "REMOTE_MIC_ONBOARDING_SCREENSHOT_XIAOMI_MODEL"
            ] == "none" {
                settings.setOnboardingXiaomiRemoteModel(nil)
            } else if settings.onboardingXiaomiRemoteModel == nil {
                settings.setOnboardingXiaomiRemoteModel(.rc003, source: "screenshot_default")
            }
        }
        let hasVirtualAudioDevice = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUDIO_DEVICES"
        ] != "none"
        let screenshotAudioDevices = [
            AudioDeviceInfo(id: 1, uid: VirtualMicrophonePolicy.deviceUID, name: VirtualMicrophonePolicy.deviceName),
            AudioDeviceInfo(id: 2, uid: "BlackHole2ch_UID", name: "BlackHole 2ch"),
        ]
        let screenshotMicrophone = AudioDeviceInfo(
            id: 3,
            uid: "screenshot-mic",
            name: inputSourceUsesEnglish ? "MacBook Pro Microphone" : "MacBook Pro 麦克风"
        )
        let hasMacMicrophone = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_MAC_MICROPHONE"
        ] != "none"
        settings.macMicrophoneInputUID = screenshotMicrophone.uid
        if let mode = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_BACKUP_MODE"
        ].flatMap(BackupMicrophoneMode.init(rawValue:)) {
            settings.backupMicrophoneMode = mode
        }
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: hasVirtualAudioDevice ? screenshotAudioDevices : [],
            initialMacMicrophoneDevices: hasMacMicrophone ? [screenshotMicrophone] : [],
            // 离屏渲染不启动输出引擎；要出「可以继续」这一态时显式给出就绪状态。
            initialReadyAudioStatus: ProcessInfo.processInfo.environment[
                "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUDIO_READY"
            ] == "1"
                ? LocalizedMessage("audio.output.current_format", arguments: [VirtualMicrophonePolicy.deviceName])
                : nil
        )
        // The languages of ClickMic's own voice typing: empty, downloading, installed or error.
        let speechLanguages = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_SPEECH_LANGUAGES"
        ].flatMap(ScreenshotSpeechEngine.Scenario.init(rawValue:)) ?? .empty
        model.makeSpeechEngines = { [ScreenshotSpeechEngine(speechLanguages)] }
        ScreenshotSpeechEngine.show(speechLanguages, in: model.builtInVoiceTyping, settings: settings)
        // The person went on without a language.
        settings.onboardingSkipsVoiceTest = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_LANGUAGE_SKIPPED"
        ] == "1"
        // 权限默认读取当前进程的真实状态；显式指定后可以稳定地出「全部已授权」和「都没有授权」。
        let permissionProbe: PermissionStatusProbe = switch ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_PERMISSIONS"
        ] {
        case "granted":
            PermissionStatusProbe(label: "screenshot.permissions.granted") {
                .init(bluetooth: .allowedAlways, inputMonitoring: true, accessibility: true)
            }
        case "missing":
            PermissionStatusProbe(label: "screenshot.permissions.missing") {
                .init(bluetooth: .notDetermined, inputMonitoring: false, accessibility: false)
            }
        default:
            .shared
        }
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )

        _ = NSApplication.shared
        let previousAppearance = NSApp.appearance
        NSApp.appearance = screenshotAppearance.appKitAppearance
        NSApp.setActivationPolicy(.regular)
        defer { NSApp.appearance = previousAppearance }

        // 音频页的默认夹具故意不选设备，
        // 需要出这一态时显式打开，避免改变其余页面的既有基线。
        let selectsDeviceOnAudioStep = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUDIO_SELECTED"
        ] == "1"
        for (step, filename) in pages(for: settings) {
            settings.selectedAudioDeviceUID = switch step {
            case .voiceTest, .controls, .complete:
                VirtualMicrophonePolicy.deviceUID
            case .audio where selectsDeviceOnAudioStep:
                VirtualMicrophonePolicy.deviceUID
            default:
                ""
            }
            settings.setOnboardingStep(step)
            let rootView = OnboardingView(
                model: model,
                completeRuntimeReadyOverride: completeRuntimeReady,
                systemFunctionKeyAvailableOverride: systemFunctionKeyAvailable,
                voiceToolAvailabilityOverride: [
                    .typeless: allVoiceToolsUnavailable ? .notInstalled : .available,
                    .vokie: allVoiceToolsUnavailable ? .notInstalled : .available,
                    .other: .unknown,
                ],
                initialInputMethodGuideStep: requestedGuideStep,
                initialGuideImageZoomResource: requestedGuideZoom,
                remoteInputDiagnosticOverride: remoteInputDiagnostic,
                hidStatusOverride: hidStatusOverride,
                remoteConnectedOverride: hidStatusOverride == nil ? remoteConnected : true,
                permissionRefreshInForegroundOverride: true,
                inputSourceSnapshotOverride: OnboardingInputSourceSnapshot(
                    currentSourceID: requestedCurrentInputSourceID,
                    selectableSources: screenshotInputSources
                ),
                permissionProbe: permissionProbe,
                initialInputSourceListExpanded: expandedAutoInputSourceList
                    && settings.automaticInputSourceSwitchEnabled,
                previewState: previewState
            )
                .environmentObject(localization)
                .frame(width: size.width, height: size.height)
            let hostingController = NSHostingController(rootView: rootView)
            let window = makeWindow(hostingController: hostingController, size: size)

            window.makeKeyAndOrderFront(nil)
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()

            guard let frameView = window.contentView?.superview else {
                throw RenderingError.missingFrameView
            }
            frameView.layoutSubtreeIfNeeded()
            frameView.displayIfNeeded()

            let bounds = frameView.bounds
            guard let representation = frameView.bitmapImageRepForCachingDisplay(in: bounds) else {
                throw RenderingError.bitmapCreationFailed
            }
            frameView.cacheDisplay(in: bounds, to: representation)
            guard let png = representation.representation(using: .png, properties: [:]) else {
                throw RenderingError.pngCreationFailed
            }
            try png.write(to: outputDirectory.appendingPathComponent(filename))
            window.orderOut(nil)
            window.contentViewController = nil
        }
    }

    private static func pages(for settings: AppSettings) -> [(OnboardingStep, String)] {
        OnboardingPath.path(
            for: settings.onboardingRemoteAvailability,
            voiceTool: settings.onboardingVoiceTool,
            skipsVoiceTest: settings.onboardingSkipsVoiceTest
        ).steps.enumerated().map { index, step in
            let number = String(format: "%02d", index + 1)
            return (step, "\(number)-\(filenameComponent(for: step)).png")
        }
    }

    private static func filenameComponent(for step: OnboardingStep) -> String {
        switch step {
        case .welcome: return "welcome"
        case .voiceTool: return "voice-tool"
        case .remoteAvailability: return "control-source"
        case .permissions: return "permissions"
        case .remote: return "remote"
        case .audio: return "audio"
        case .voiceTest: return "voice-test"
        case .controls: return "controls"
        case .complete: return "complete"
        }
    }

    /// "980x732", or the usual size of the pictures.
    private static func windowSize(_ value: String?) -> NSSize {
        let numbers = (value ?? "").split(separator: "x").compactMap { Double($0) }
        guard numbers.count == 2 else { return NSSize(width: 1020, height: 772) }
        return NSSize(width: numbers[0], height: numbers[1])
    }

    private static func makeWindow<Content: View>(
        hostingController: NSHostingController<Content>,
        size: NSSize
    ) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "ClickMic"
        window.titleVisibility = .hidden
        window.useFloatingLayers()
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = false
        window.contentViewController = hostingController
        window.minSize = size
        window.setContentSize(size)
        window.center()
        return window
    }
}
