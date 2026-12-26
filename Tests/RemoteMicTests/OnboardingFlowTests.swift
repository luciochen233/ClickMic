import AppKit
import Foundation
import Testing
import SwiftUI
@testable import RemoteMic

@Suite("First-run onboarding")
struct OnboardingFlowTests {


    @Test func onboardingRightPaneAndSourceScrollerUseTheApprovedLayoutRules() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        #expect(source.contains(".scrollIndicators(.hidden)"))
        #expect(source.contains("minHeight: max(0, proxy.size.height - 56)"))
        #expect(source.contains("alignment: .center"))
    }

    @Test func allAudioNamesKeepTheSavedSelectionAcrossResumeAndRerun() throws {
        for name in ["ClickMic", "BlackHole 2ch"] {
            let suite = "RemoteMicTests.Onboarding.AudioName.\(UUID().uuidString)"
            let defaults = try #require(TestUserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = AppSettings(defaults: defaults)
            let uid = name == "BlackHole 2ch" ? "BlackHole2ch_UID" : VirtualMicrophonePolicy.deviceUID
            settings.selectedAudioDeviceUID = uid
            settings.restartOnboarding()
            let resumed = AppSettings(defaults: defaults)
            #expect(resumed.selectedAudioDeviceUID == uid)
            #expect(OnboardingAudioSelectionPolicy.isSupportedDevice(uid: resumed.selectedAudioDeviceUID, name: name))
            #expect(OnboardingAudioSelectionPolicy.isSupportedDeviceSelected(
                selectedUID: resumed.selectedAudioDeviceUID,
                availableSupportedUIDs: [uid]
            ))
        }
    }

    @Test @MainActor func offscreenProductionViewCanBeHostedWithoutUnlockingMac() throws {
        let suiteName = "RemoteMicTests.Onboarding.Offscreen.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .simplifiedChinese
        settings.setOnboardingStep(.welcome)
        let model = BridgeAppModel(settings: settings)
        let probe = OnboardingInteractionProbe()
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        let rootView = OnboardingView(
            model: model,
            completeRuntimeReadyOverride: true,
            voiceToolAvailabilityOverride: [
                .typeless: .available,
                .vokie: .available,
                .other: .unknown,
            ],
            interactionProbe: probe
        )
        .environmentObject(localization)
        .frame(width: 1020, height: 772)

        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: 1020, height: 772),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        window.contentViewController = hostingController
        defer {
            window.contentViewController = nil
            window.orderOut(nil)
        }

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(window.contentView != nil)
        #expect(probe.actions.keys.contains("continue"))
        #expect(!probe.actions.keys.contains("back"))
        probe.invoke("continue")
        #expect(settings.onboardingStep == .remoteAvailability)
    }

    @Test func onboardingUserCopyDoesNotExposeInternalValidationLanguage() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let forbiddenPhrases = [
            "待验证", "待复核", "验证中", "未完成", "不确定", "状态未知",
            "默认值待", "安装状态待", "Needs validation", "Needs review",
            "versioned validation", "in development", "validation pending",
            "status unknown", "uncertain", "Radio"
        ]

        for relativePath in [
            "Resources/zh-Hans.lproj/Localizable.strings",
            "Resources/en.lproj/Localizable.strings",
        ] {
            let source = try String(
                contentsOf: root.appendingPathComponent(relativePath),
                encoding: .utf8
            )
            for line in source.split(whereSeparator: \.isNewline) {
                guard line.hasPrefix("\"onboarding.") else { continue }
                for phrase in forbiddenPhrases {
                    #expect(
                        !line.localizedCaseInsensitiveContains(phrase),
                        "Onboarding copy must not expose internal phrase: \(phrase)"
                    )
                }
            }
        }
    }

    @Test func firstRunDefaultsToVoiceInputToolAndRerunKeepsSavedApplication() throws {
        let freshSuite = "RemoteMicTests.Onboarding.DefaultVoiceTool.\(UUID().uuidString)"
        let freshDefaults = try #require(TestUserDefaults(suiteName: freshSuite))
        defer { freshDefaults.removePersistentDomain(forName: freshSuite) }
        let fresh = AppSettings(defaults: freshDefaults)
        #expect(fresh.onboardingVoiceTool == .unselected)
        fresh.prepareOnboardingVoiceToolSelectionIfNeeded()
        #expect(fresh.onboardingVoiceTool == .other)
        #expect(fresh.voiceInputTool == .other)

        for savedTool in [VoiceInputTool.vokie, .typeless, .other] {
            let suite = "RemoteMicTests.Onboarding.RerunVoiceTool.\(savedTool.rawValue).\(UUID().uuidString)"
            let defaults = try #require(TestUserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = AppSettings(defaults: defaults)
            settings.voiceInputTool = savedTool
            settings.completeOnboarding()
            settings.restartOnboarding()
            #expect(settings.onboardingVoiceTool == .unselected)
            settings.prepareOnboardingVoiceToolSelectionIfNeeded()
            #expect(settings.onboardingVoiceTool == savedTool.onboardingTool)
        }
    }

    @Test func voiceTestPromptDescribesHoldingTheRemote() {
        let chinese = OnboardingVoiceGesturePrompt.text(locale: Locale(identifier: "zh-Hans"))
        #expect(chinese.contains("按住"))
        #expect(!chinese.contains("Fn"))
        #expect(!chinese.contains("快捷键"))
        #expect(OnboardingVoiceGesturePrompt.text(locale: Locale(identifier: "en")).hasPrefix("Hold"))
    }

    @Test func controlSourcePresentationUsesSourceSpecificPairingAndButtons() throws {
        let xiaomiProPairing = OnboardingView.physicalRemotePairingGuide(xiaomiModel: .rc003)
        #expect(xiaomiProPairing.steps == [
            "onboarding.remote.first_pairing.wake",
            "onboarding.remote.first_pairing.pair",
        ])

        // 小米蓝牙遥控器 2 没有底部白灯：保留唤醒步骤，但只说到长按 2 秒。
        let xiaomi2Pairing = OnboardingView.physicalRemotePairingGuide(xiaomiModel: .rc001)
        #expect(xiaomi2Pairing.steps == [
            "onboarding.remote.first_pairing.wake_without_light",
            "onboarding.remote.first_pairing.pair",
        ])

        let unknownModelPairing = OnboardingView.physicalRemotePairingGuide(xiaomiModel: nil)
        #expect(unknownModelPairing.steps == [
            "onboarding.remote.first_pairing.wake_without_light",
            "onboarding.remote.first_pairing.pair",
        ])
    }

    @Test func xiaomiRemote2KeepsWakeStepWithoutWhiteLightCopy() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let zh = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let en = try String(
            contentsOf: root.appendingPathComponent("Resources/en.lproj/Localizable.strings"),
            encoding: .utf8
        )
        #expect(zh.contains(
            "\"onboarding.remote.first_pairing.wake_without_light\" = \"长按 TV 键约 2 秒\";"
        ))
        #expect(en.contains(
            "\"onboarding.remote.first_pairing.wake_without_light\" = \"Hold the TV button for about 2 seconds\";"
        ))
        #expect(!zh.contains(
            "\"onboarding.remote.first_pairing.wake_without_light\" = \"长按 TV 键约 2 秒，直到遥控器底部白灯开始闪烁\";"
        ))
    }

    @Test func physicalRemoteCardsSplitXiaomiAndFollowRequiredOrder() throws {
        #expect(OnboardingXiaomiRemoteModel.allCases == [.rc003, .rc001])
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        #expect(viewSource.contains("ForEach(OnboardingXiaomiRemoteModel.allCases) { remoteModel in"))
    }

    @Test func onboardingControlSourceSelectionRequiresXiaomiModel() {
        #expect(!OnboardingControlSourceSelectionPolicy.isComplete(
            source: .unselected,
            xiaomiModel: nil
        ))
        #expect(!OnboardingControlSourceSelectionPolicy.isComplete(
            source: .xiaomiRemote,
            xiaomiModel: nil
        ))
        #expect(OnboardingControlSourceSelectionPolicy.isComplete(
            source: .xiaomiRemote,
            xiaomiModel: .rc001
        ))
        #expect(OnboardingControlSourceSelectionPolicy.isComplete(
            source: .xiaomiRemote,
            xiaomiModel: .rc003
        ))
    }

    @Test func onboardingXiaomiModelPersistsAndRestartClearsIt() throws {
        let suiteName = "RemoteMicTests.Onboarding.XiaomiModel.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.onboardingXiaomiRemoteModel == nil)
        settings.setOnboardingXiaomiRemoteModel(.rc001)
        #expect(settings.onboardingXiaomiRemoteModel == .rc001)

        let resumed = AppSettings(defaults: defaults)
        #expect(resumed.onboardingXiaomiRemoteModel == .rc001)
        resumed.restartOnboarding()
        #expect(resumed.onboardingXiaomiRemoteModel == nil)
    }

    @Test func onboardingXiaomiEventPolicyProtectsSelectedModel() {
        #expect(OnboardingXiaomiEventPolicy.disposition(
            profileModel: .rc001,
            selectedModel: .rc001,
            controlSource: .xiaomiRemote
        ) == .accept)
        #expect(OnboardingXiaomiEventPolicy.disposition(
            profileModel: .rc003,
            selectedModel: .rc001,
            controlSource: .xiaomiRemote
        ) == .rejectOtherModel)
        #expect(OnboardingXiaomiEventPolicy.disposition(
            profileModel: .unknown,
            selectedModel: .rc001,
            controlSource: .xiaomiRemote
        ) == .pendingIdentity)
        #expect(OnboardingXiaomiEventPolicy.disposition(
            profileModel: .rc003,
            selectedModel: .rc001,
            controlSource: .unselected
        ) == .accept)

        #expect(OnboardingXiaomiEventPolicy.shouldAdoptSelection(
            profileModel: .rc001,
            selectedModel: .rc001,
            selectedModelProfileExists: true,
            controlSource: .xiaomiRemote
        ))
        #expect(!OnboardingXiaomiEventPolicy.shouldAdoptSelection(
            profileModel: .rc003,
            selectedModel: .rc001,
            selectedModelProfileExists: true,
            controlSource: .xiaomiRemote
        ))
        #expect(OnboardingXiaomiEventPolicy.shouldAdoptSelection(
            profileModel: .unknown,
            selectedModel: .rc001,
            selectedModelProfileExists: false,
            controlSource: .xiaomiRemote
        ))
        #expect(!OnboardingXiaomiEventPolicy.shouldAdoptSelection(
            profileModel: .unknown,
            selectedModel: .rc001,
            selectedModelProfileExists: true,
            controlSource: .xiaomiRemote
        ))
    }

    @Test func onboardingXiaomiIdentityRecoveryRequestsOnlyABoundedManualConnect() {
        #expect(OnboardingXiaomiIdentityRecoveryPolicy.shouldRequest(
            profileModel: .unknown,
            hasBluetoothIdentifier: true,
            isConnected: false,
            isConnectionBusy: false,
            manualAvailableAt: nil,
            now: 100,
            voiceSessionActive: false
        ))
        #expect(!OnboardingXiaomiIdentityRecoveryPolicy.shouldRequest(
            profileModel: .unknown,
            hasBluetoothIdentifier: true,
            isConnected: true,
            isConnectionBusy: false,
            manualAvailableAt: nil,
            now: 100,
            voiceSessionActive: false
        ))
        #expect(!OnboardingXiaomiIdentityRecoveryPolicy.shouldRequest(
            profileModel: .unknown,
            hasBluetoothIdentifier: true,
            isConnected: false,
            isConnectionBusy: true,
            manualAvailableAt: nil,
            now: 100,
            voiceSessionActive: false
        ))
        #expect(!OnboardingXiaomiIdentityRecoveryPolicy.shouldRequest(
            profileModel: .unknown,
            hasBluetoothIdentifier: true,
            isConnected: false,
            isConnectionBusy: false,
            manualAvailableAt: 105,
            now: 104,
            voiceSessionActive: false
        ))
        #expect(OnboardingXiaomiIdentityRecoveryPolicy.shouldRequest(
            profileModel: .unknown,
            hasBluetoothIdentifier: true,
            isConnected: false,
            isConnectionBusy: false,
            manualAvailableAt: 105,
            now: 105,
            voiceSessionActive: false
        ))
        #expect(!OnboardingXiaomiIdentityRecoveryPolicy.shouldRequest(
            profileModel: .unknown,
            hasBluetoothIdentifier: false,
            isConnected: false,
            isConnectionBusy: false,
            manualAvailableAt: nil,
            now: 100,
            voiceSessionActive: false
        ))
        #expect(!OnboardingXiaomiIdentityRecoveryPolicy.shouldRequest(
            profileModel: .unknown,
            hasBluetoothIdentifier: true,
            isConnected: false,
            isConnectionBusy: false,
            manualAvailableAt: nil,
            now: 100,
            voiceSessionActive: true
        ))
        #expect(!OnboardingXiaomiIdentityRecoveryPolicy.shouldRequest(
            profileModel: .rc003,
            hasBluetoothIdentifier: true,
            isConnected: false,
            isConnectionBusy: false,
            manualAvailableAt: nil,
            now: 100,
            voiceSessionActive: false
        ))
        #expect(!OnboardingXiaomiIdentityRecoveryPolicy.shouldRequest(
            profileModel: nil,
            hasBluetoothIdentifier: true,
            isConnected: false,
            isConnectionBusy: false,
            manualAvailableAt: nil,
            now: 100,
            voiceSessionActive: false
        ))
    }

    @Test func onboardingXiaomiIdentityRecoveryIsWiredToPendingButtonAndStepEntry() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        #expect(viewSource.contains("model.recoverOnboardingXiaomiModelIdentity(for: profileID)"))
        #expect(viewSource.contains(
            "model.recoverOnboardingXiaomiModelIdentity(for: settings.selectedRemoteProfileID)"
        ))
        #expect(viewSource.contains(
            "model.recoverOnboardingXiaomiModelIdentity(for: pendingRemoteButtonProfileID)"
        ))
        #expect(modelSource.contains(
            "func recoverOnboardingXiaomiModelIdentity(for preferredProfileID: UUID? = nil)"
        ))
        #expect(modelSource.contains(
            "ONBOARDING XIAOMI_IDENTITY recovery=requested reason=pending_model_identity"
        ))
        #expect(modelSource.contains("connectBluetoothIdentifier(identifier, manual: true)"))
    }

    @Test func voiceSessionAcceptsAnySameModelXiaomiProfile() {
        let profileID = UUID()
        #expect(OnboardingXiaomiEventPolicy.acceptsVoiceSessionProfile(
            activeProfileModel: .rc001,
            selectedModel: .rc001,
            activeProfileID: profileID
        ))
        #expect(!OnboardingXiaomiEventPolicy.acceptsVoiceSessionProfile(
            activeProfileModel: .rc003,
            selectedModel: .rc001,
            activeProfileID: profileID
        ))
        #expect(!OnboardingXiaomiEventPolicy.acceptsVoiceSessionProfile(
            activeProfileModel: .rc001,
            selectedModel: .rc001,
            activeProfileID: nil
        ))
        #expect(!OnboardingXiaomiEventPolicy.acceptsVoiceSessionProfile(
            activeProfileModel: .rc001,
            selectedModel: nil,
            activeProfileID: profileID
        ))
    }

    @Test func connectionPageCopyHasNoTrailingPeriods() throws {
        // 连接页统一不在文案末尾加句号；内部句子标点保留，避免整段失去停顿。
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let prefixes = [
            "onboarding.remote.",
            "onboarding.secure_input.",
            "onboarding.recovery.remote.",
        ]
        for resource in ["zh-Hans", "en"] {
            let text = try String(
                contentsOf: root.appendingPathComponent(
                    "Resources/\(resource).lproj/Localizable.strings"
                ),
                encoding: .utf8
            )
            for line in text.split(separator: "\n") {
                guard line.hasPrefix("\""),
                      let separator = line.range(of: "\" = \"") else { continue }
                let key = String(line[line.index(after: line.startIndex)..<separator.lowerBound])
                guard prefixes.contains(where: key.hasPrefix),
                      line.hasSuffix("。\";") || line.hasSuffix(".\";") else { continue }
                Issue.record("\(resource) 连接页文案以句号结尾：\(key)")
            }
        }
    }

    @Test func navigationOrderIsStableAndGroupedIntoThreePhases() {
        let path = OnboardingPath.withRemote
        #expect(path.previous(before: .welcome) == nil)
        #expect(path.next(after: .welcome) == .remoteAvailability)
        #expect(path.next(after: .remoteAvailability) == .permissions)
        #expect(path.next(after: .permissions) == .remote)
        #expect(path.next(after: .remote) == .audio)
        #expect(path.next(after: .audio) == .voiceTool)
        #expect(path.next(after: .voiceTool) == .voiceTest)
        #expect(path.next(after: .voiceTest) == .controls)
        #expect(path.next(after: .controls) == .complete)
        #expect(path.next(after: .complete) == nil)

        #expect(OnboardingPhase.phase(for: .welcome) == .prepare)
        #expect(OnboardingPhase.phase(for: .remoteAvailability) == .prepare)
        #expect(OnboardingPhase.phase(for: .permissions) == .setup)
        #expect(OnboardingPhase.phase(for: .complete) == .tryIt)
    }

    @Test func ordinaryButtonValidationSuppressesExistingMappingsOnlyOnControlsPage() {
        for source in [
            OnboardingControlSource.xiaomiRemote,
        ] {
            #expect(OnboardingControlValidationPolicy.suppressConfiguredActions(
                at: .controls,
                source: source
            ))
            #expect(!OnboardingControlValidationPolicy.suppressConfiguredActions(
                at: .voiceTest,
                source: source
            ))
        }
        #expect(!OnboardingControlValidationPolicy.suppressConfiguredActions(
            at: .controls,
            source: .unselected
        ))
    }

    @Test func secureInputWarningIsLimitedToConnectedPhysicalRemote() {
        #expect(OnboardingSecureInputPolicy.shouldMonitor(
            step: .remote,
            source: .xiaomiRemote
        ))
        #expect(!OnboardingSecureInputPolicy.shouldMonitor(
            step: .controls,
            source: .unselected
        ))
        #expect(!OnboardingSecureInputPolicy.shouldShowWarning(
            step: .controls,
            source: .xiaomiRemote,
            remoteConnected: false,
            remoteButtonObserved: false,
            secureInputActive: true,
            waitStartedAtUptime: 10,
            nowUptime: 20
        ))
        #expect(!OnboardingSecureInputPolicy.shouldShowWarning(
            step: .controls,
            source: .xiaomiRemote,
            remoteConnected: true,
            remoteButtonObserved: true,
            secureInputActive: true,
            waitStartedAtUptime: 10,
            nowUptime: 20
        ))
        #expect(OnboardingSecureInputPolicy.shouldShowWarning(
            step: .controls,
            source: .xiaomiRemote,
            remoteConnected: true,
            remoteButtonObserved: false,
            secureInputActive: true,
            waitStartedAtUptime: 10,
            nowUptime: 13
        ))
        #expect(OnboardingSecureInputPolicy.shouldShowWarning(
            step: .remote,
            source: .xiaomiRemote,
            remoteConnected: true,
            remoteButtonObserved: false,
            secureInputActive: true,
            waitStartedAtUptime: 10,
            nowUptime: 13
        ))
    }

    @Test func hidBusyWarningOnlyShowsForExclusiveAccessWhileWaitingForXiaomiButtons() {
        func warning(
            step: OnboardingStep = .remote,
            source: OnboardingControlSource = .xiaomiRemote,
            buttonObserved: Bool = false,
            statusKey: String
        ) -> OnboardingHIDBusyWarning? {
            OnboardingHIDBusyPolicy.warning(
                step: step,
                source: source,
                buttonObserved: buttonObserved,
                hidStatusKey: statusKey
            )
        }

        #expect(warning(
            statusKey: "button_mapping.error.exclusive_access.karabiner"
        ) == .karabiner)
        #expect(warning(
            statusKey: "button_mapping.error.exclusive_access"
        ) == .otherInputTool)
        #expect(OnboardingHIDBusyWarning.karabiner.titleKey
            == "onboarding.remote.hid_busy.title")
        #expect(OnboardingHIDBusyWarning.karabiner.detailKey
            == "onboarding.remote.hid_busy.karabiner_detail")
        #expect(OnboardingHIDBusyWarning.otherInputTool.detailKey
            == "onboarding.remote.hid_busy.detail")

        // 只有真的打开失败才提示；等待设备、已连接和权限类状态都不能归因为占用。
        #expect(warning(statusKey: "button_mapping.status.waiting_for_device") == nil)
        #expect(warning(statusKey: "button_mapping.status.connected") == nil)
        #expect(warning(statusKey: "button_mapping.permission.input_monitoring_required") == nil)
        #expect(warning(statusKey: "") == nil)

        // 普通按键已经收到、或不在遥控器页时，这条提示没有意义。
        #expect(warning(
            buttonObserved: true,
            statusKey: "button_mapping.error.exclusive_access.karabiner"
        ) == nil)
        #expect(warning(
            step: .controls,
            statusKey: "button_mapping.error.exclusive_access.karabiner"
        ) == nil)

        // 还没有选定遥控器时没有可以提示的设备。
        #expect(warning(
            source: .unselected,
            statusKey: "button_mapping.error.exclusive_access.karabiner"
        ) == nil)
    }

    @Test func everyControlMethodRequiresAllThreePermissions() {
        var capabilities = OnboardingCapabilities(
            bluetoothGranted: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true,
            remoteConnected: true,
            remoteButtonObserved: true
        )

        for method in [
            OnboardingControlMethod.physicalRemote,
        ] {
            #expect(method.requiresBluetoothPermission)
            #expect(method.requiresInputMonitoringPermission)
            #expect(OnboardingFlowPolicy.canContinue(
                from: .permissions,
                voiceTool: .typeless,
                remoteAvailability: .hasRemote,
                controlMethod: method,
                capabilities: capabilities
            ))

            capabilities.bluetoothGranted = false
            #expect(!OnboardingFlowPolicy.canContinue(
                from: .permissions,
                voiceTool: .typeless,
                remoteAvailability: .hasRemote,
                controlMethod: method,
                capabilities: capabilities
            ))
            capabilities.bluetoothGranted = true
            capabilities.inputMonitoringGranted = false
            #expect(!OnboardingFlowPolicy.canContinue(
                from: .permissions,
                voiceTool: .typeless,
                remoteAvailability: .hasRemote,
                controlMethod: method,
                capabilities: capabilities
            ))
            capabilities.inputMonitoringGranted = true
            capabilities.accessibilityGranted = false
            #expect(!OnboardingFlowPolicy.canContinue(
                from: .permissions,
                voiceTool: .typeless,
                remoteAvailability: .hasRemote,
                controlMethod: method,
                capabilities: capabilities
            ))
            capabilities.accessibilityGranted = true
        }

        #expect(!OnboardingControlMethod.unselected.requiresBluetoothPermission)
        #expect(!OnboardingControlMethod.unselected.requiresInputMonitoringPermission)

        #expect(!OnboardingFlowPolicy.canContinue(
            from: .remoteAvailability,
            voiceTool: .typeless,
            remoteAvailability: .unselected,
            capabilities: capabilities
        ))
        #expect(OnboardingFlowPolicy.canContinue(
            from: .remoteAvailability,
            voiceTool: .typeless,
            remoteAvailability: .hasRemote,
            capabilities: capabilities
        ))
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .permissions,
            voiceTool: .typeless,
            remoteAvailability: .unselected,
            controlMethod: .unselected,
            capabilities: capabilities
        ))

        #expect(OnboardingFlowPolicy.canContinue(
            from: .permissions,
            voiceTool: .typeless,
            controlMethod: .physicalRemote,
            capabilities: capabilities
        ))
    }

    /// 右栏引导图缩略图固定 220pt 高，竖版截图（如长菜单）几乎读不出内容。
    /// 点击缩略图要打开覆盖整窗的放大层，并且能通过右上角关闭按钮退出。
    @Test @MainActor func guideScreenshotOpensZoomOverlayAndCloses() throws {
        let fixture = try OnboardingOffscreenFixture(
            step: .voiceTool,
            voiceTool: .vokie,
            initialInputMethodGuideStep: 2
        )
        defer { fixture.close() }
        let probe = fixture.probe

        // 新建 fixture 时放大层还没打开，缩略图本身是可点的。
        #expect(probe.actions["guide.screenshot.zoom"] != nil)
        #expect(probe.stateEvents.isEmpty)

        probe.invoke("guide.screenshot.zoom")
        fixture.settleLayout()
        #expect(probe.actions["guide.screenshot.zoom.close"] != nil)
        #expect(probe.stateEvents == ["guide.screenshot.zoom=system-fn"])

        probe.invoke("guide.screenshot.zoom.close")
        fixture.settleLayout()
        #expect(probe.stateEvents == [
            "guide.screenshot.zoom=system-fn",
            "guide.screenshot.zoom=-",
        ])
    }

    @Test @MainActor func inputMethodReminderIsManualAndOnlyForOtherTools() throws {
        let id = "voice-test.confirm.input-method"
        for tool in [OnboardingVoiceTool.other, .typeless, .vokie] {
            let fixture = try OnboardingOffscreenFixture(step: .voiceTest, voiceTool: tool)
            defer { fixture.close() }
            let probe = fixture.probe
            if tool != .other {
                #expect(probe.actions[id] == nil)
                continue
            }
            #expect(probe.toggleValues[id] == false)
            probe.invoke(id)
            fixture.settleLayout()
            #expect(probe.toggleValues[id] == true)
            #expect(probe.toggleValues["voice-test.confirm.microphone"] == false)
            #expect(probe.toggleValues["voice-test.confirm.voice-key"] == false)
            probe.invoke(id)
            fixture.settleLayout()
            #expect(probe.toggleValues[id] == false)
        }
    }

    @Test @MainActor func guideScreenshotGroupOpensEachImageZoom() throws {
        let fixture = try OnboardingOffscreenFixture(
            step: .voiceTool,
            voiceTool: .other,
            initialInputMethodGuideStep: 3
        )
        defer { fixture.close() }
        let probe = fixture.probe

        #expect(probe.actions["guide.screenshot.zoom.wechat"] != nil)
        #expect(probe.actions["guide.screenshot.zoom.feishu"] != nil)

        probe.invoke("guide.screenshot.zoom.wechat")
        fixture.settleLayout()
        #expect(probe.stateEvents == [
            "guide.screenshot.zoom=wechat-app-shortcuts",
        ])
        probe.invoke("guide.screenshot.zoom.close")
        fixture.settleLayout()

        probe.invoke("guide.screenshot.zoom.feishu")
        fixture.settleLayout()
        #expect(probe.stateEvents.last ==
            "guide.screenshot.zoom=feishu-settings-remove-shortcuts")
    }

    @MainActor
    private func hostedOnboardingProbe(
        suite: String,
        method: OnboardingControlMethod,
        installed: Bool
    ) throws -> (probe: OnboardingInteractionProbe, teardown: () -> Void) {
        let suiteName = "\(suite).\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .simplifiedChinese
        settings.setOnboardingControlSource(.migrated(from: method))
        settings.setOnboardingStep(.permissions)
        let model = BridgeAppModel(settings: settings)
        let probe = OnboardingInteractionProbe()
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        let rootView = OnboardingView(
            model: model,
            completeRuntimeReadyOverride: true,
            voiceToolAvailabilityOverride: [
                .typeless: .available,
                .vokie: .available,
                .other: .unknown,
            ],
            interactionProbe: probe
        )
        .environmentObject(localization)
        .frame(width: 1020, height: 772)

        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: 1020, height: 772),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        window.contentViewController = hostingController
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        window.contentView?.layoutSubtreeIfNeeded()

        return (probe, {
            window.contentViewController = nil
            window.orderOut(nil)
            defaults.removePersistentDomain(forName: suiteName)
        })
    }

    @Test func permissionRowsRemainClickableAfterAuthorization() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )

        #expect(viewSource.contains("onboardingActionButton(id: id, action: action)"))
        #expect(viewSource.contains("action: requestBluetoothPermission"))
        #expect(viewSource.contains("action: requestInputMonitoringPermission"))
        #expect(viewSource.contains("action: requestAccessibilityPermission"))
        #expect(viewSource.contains("model.requestInputMonitoringPermission(source: .onboarding)"))
        #expect(viewSource.contains("model.requestAccessibilityPermission(source: .onboarding)"))
        #expect(viewSource.contains("if bluetoothAuthorization == .allowedAlways"))
        #expect(viewSource.contains("Privacy_Bluetooth"))
    }

    @Test func permissionRefreshIntervalIsReducedAndBackgroundQueriesAreSkipped() {
        #expect(OnboardingPermissionRefreshPolicy.permissionRefreshIntervalSeconds == 2)
        #expect(OnboardingPermissionRefreshPolicy.shouldRefreshPermissions(isApplicationActive: true))
        #expect(!OnboardingPermissionRefreshPolicy.shouldRefreshPermissions(isApplicationActive: false))
    }

    @Test func onboardingPermissionRefreshUsesThePolicyIntervalAndSkipsBackgroundQueries() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let rendererSource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/OnboardingScreenshotRenderer.swift"
            ),
            encoding: .utf8
        )

        // 权限降频不得改变安全输入、Fn 配置与工具存活检查的原有 1 秒周期。
        let permissionTickStart = try #require(viewSource.range(of: ".onReceive(permissionRefreshTimer)"))
        let nextHandler = try #require(viewSource.range(of: ".onReceive", range: permissionTickStart.upperBound..<viewSource.endIndex))
        let permissionTick = String(viewSource[permissionTickStart.lowerBound..<nextHandler.lowerBound])
        #expect(!permissionTick.contains("refreshSecureInputState()"))
        #expect(!permissionTick.contains("refreshSystemFunctionKeyUsage()"))
        #expect(!permissionTick.contains("refreshSelectedVoiceToolRuntimeState()"))
        #expect(viewSource.contains(".onReceive(runtimeRefreshTimer)"))

        // 周期必须走策略常量，避免再出现硬编码的 1 Hz。
        #expect(viewSource.contains(
            "every: OnboardingPermissionRefreshPolicy.permissionRefreshIntervalSeconds"
        ))
        #expect(viewSource.contains("private let runtimeRefreshTimer = Timer.publish(every: 1, on: .main, in: .common)"))
        // 周期权限刷新必须以前台为前提。
        #expect(viewSource.contains("if shouldRefreshPermissionStates {"))
        #expect(viewSource.contains("isApplicationActive: NSApplication.shared.isActive"))
        // 离屏渲染没有前台会话，宿主显式开启周期刷新。
        #expect(rendererSource.contains("permissionRefreshInForegroundOverride: true"))
        // 用户回到前台时必须立即刷新一次，不能被前台判定挡住。
        let activeStart = try #require(viewSource.range(
            of: "publisher(for: NSApplication.didBecomeActiveNotification)"
        ))
        let activeEnd = viewSource.range(
            of: ".onReceive",
            range: activeStart.upperBound..<viewSource.endIndex
        )?.lowerBound ?? viewSource.endIndex
        let activeHandler = String(viewSource[activeStart.upperBound..<activeEnd])
        #expect(activeHandler.contains("refreshPermissionStates()"))
    }

    @Test func everyProductionInteractiveControlUsesTheOffscreenProbe() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let helpersStart = try #require(viewSource.range(
            of: "private func onboardingActionButton"
        ))
        let productionBody = String(viewSource[..<helpersStart.lowerBound])

        #expect(!productionBody.contains("\n                    Button {"))
        #expect(!productionBody.contains("\n                Button {"))
        #expect(!productionBody.contains("\n            Button {"))
        #expect(!productionBody.contains("\n                    Link(destination:"))
        #expect(!productionBody.contains("\n            Link(destination:"))
        #expect(!productionBody.contains("Toggle(isOn:"))
        #expect(viewSource.contains("onboardingActionButton"))
        #expect(viewSource.contains("onboardingLink"))
        #expect(viewSource.contains("onboardingToggle"))
    }

    /// 视图不能自己再算一套门禁：页面状态、继续按钮与恢复卡必须走同一套策略，否则用户
    /// 依然会被挡住，而单元测试仍全绿。
    @Test func onboardingViewUsesTheSharedAudioGate() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )

        // 逐行比对完整调用形态，避免「别处也有一模一样的参数名」把接线缺失盖过去。
        #expect(viewSource.contains("""
                    controlMethod: settings.onboardingControlMethod,
                    capabilities: capabilities
                )
        """))
        #expect(viewSource.contains("""
                    controlMethod: settings.onboardingControlMethod,
                    capabilities: capabilities,
        """))
        #expect(viewSource.contains("""
                OnboardingAudioReadinessPolicy.isSatisfied(
                    audioOutputSelected: audioOutputSelected,
                    audioReady: model.isAudioOutputReady
                )
        """))
        #expect(viewSource.components(
            separatedBy: "sideCheck(\"onboarding.side.audio_ready\", isComplete: onboardingAudioReady)"
        ).count == 3)
    }

    @Test func connectedRemotePreselectionDoesNotSkipTheControlSourcePage() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )

        #expect(viewSource.contains("settings.onboardingControlSource == .unselected"))
        #expect(viewSource.contains("preselected=xiaomi_remote"))
        #expect(!viewSource.contains("to=permissions reason=connected_physical_remote"))
    }

    @Test func validatedRemoteButtonAlsoProvesThePhysicalRemoteIsRecognized() {
        #expect(OnboardingFlowPolicy.isPhysicalRemoteRecognized(
            at: .complete,
            voiceConnectionReady: true,
            validatedHIDButtonObserved: false
        ))
        #expect(OnboardingFlowPolicy.isPhysicalRemoteRecognized(
            at: .remote,
            voiceConnectionReady: false,
            validatedHIDButtonObserved: true
        ))
        #expect(!OnboardingFlowPolicy.isPhysicalRemoteRecognized(
            at: .remote,
            voiceConnectionReady: false,
            validatedHIDButtonObserved: false
        ))
        #expect(!OnboardingFlowPolicy.isPhysicalRemoteRecognized(
            at: .complete,
            voiceConnectionReady: false,
            validatedHIDButtonObserved: true
        ))
    }

    @Test func remoteInputDiagnosticDistinguishesVoiceFromControlButtons() {
        var diagnostic = FirstUseRemoteInputDiagnostic()

        diagnostic.recordVoiceButtonPress()
        diagnostic.recordVoiceButtonPress()

        #expect(diagnostic.voiceButtonPressCount == 2)
        #expect(diagnostic.controlButtonObservationCount == 0)
        #expect(diagnostic.lastInputKind == .voice)
        #expect(diagnostic.shouldShowVoiceButtonCorrection)

        diagnostic.recordControlButtonObservation()

        #expect(diagnostic.voiceButtonPressCount == 2)
        #expect(diagnostic.controlButtonObservationCount == 1)
        #expect(diagnostic.lastInputKind == .control)
        #expect(!diagnostic.shouldShowVoiceButtonCorrection)
    }

    @Test func everyRequiredCapabilityBlocksItsStepUntilVerified() {
        var capabilities = OnboardingCapabilities()

        #expect(OnboardingFlowPolicy.canContinue(
            from: .welcome,
            voiceTool: .unselected,
            capabilities: capabilities
        ))
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .voiceTool,
            voiceTool: .unselected,
            capabilities: capabilities
        ))
        #expect(OnboardingFlowPolicy.canContinue(
            from: .voiceTool,
            voiceTool: .typeless,
            capabilities: capabilities
        ))

        capabilities.bluetoothGranted = true
        capabilities.inputMonitoringGranted = true
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .permissions,
            voiceTool: .typeless,
            capabilities: capabilities
        ))
        capabilities.accessibilityGranted = true
        #expect(OnboardingFlowPolicy.canContinue(
            from: .permissions,
            voiceTool: .typeless,
            capabilities: capabilities
        ))

        capabilities.remoteConnected = true
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .remote,
            voiceTool: .typeless,
            capabilities: capabilities
        ))
        capabilities.remoteButtonObserved = true
        #expect(OnboardingFlowPolicy.canContinue(
            from: .remote,
            voiceTool: .typeless,
            capabilities: capabilities
        ))

        capabilities.audioReady = true
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .audio,
            voiceTool: .typeless,
            capabilities: capabilities
        ))
        capabilities.audioOutputSelected = true
        #expect(OnboardingFlowPolicy.canContinue(
            from: .audio,
            voiceTool: .typeless,
            capabilities: capabilities
        ))

        capabilities.voiceSessionStarted = true
        capabilities.voiceSamplesReceived = true
        capabilities.voiceSessionEnded = true
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .voiceTest,
            voiceTool: .typeless,
            capabilities: capabilities
        ))
        capabilities.transcriptionAppeared = true
        capabilities.manualTranscriptInputObserved = true
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .voiceTest,
            voiceTool: .typeless,
            capabilities: capabilities
        ))
        capabilities.manualTranscriptInputObserved = false
        #expect(OnboardingFlowPolicy.canContinue(
            from: .voiceTest,
            voiceTool: .typeless,
            capabilities: capabilities
        ))

        capabilities.testedRemoteButtonCount = 2
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .controls,
            voiceTool: .typeless,
            capabilities: capabilities
        ))
        capabilities.testedRemoteButtonCount = 3
        #expect(OnboardingFlowPolicy.canContinue(
            from: .controls,
            voiceTool: .typeless,
            capabilities: capabilities
        ))

        #expect(OnboardingFlowPolicy.canContinue(
            from: .complete,
            voiceTool: .typeless,
            capabilities: capabilities
        ))
        capabilities.remoteConnected = false
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .complete,
            voiceTool: .typeless,
            capabilities: capabilities
        ))
        capabilities.remoteConnected = true
        capabilities.remoteButtonObserved = false
        capabilities.voiceSessionStarted = false
        capabilities.voiceSamplesReceived = false
        capabilities.voiceSessionEnded = false
        capabilities.transcriptionAppeared = false
        capabilities.testedRemoteButtonCount = 0
        #expect(OnboardingFlowPolicy.canContinue(
            from: .complete,
            voiceTool: .typeless,
            capabilities: capabilities
        ))
    }

    @Test func voiceToolSelectionKeepsSystemFnInstructionAdvisory() {
        let capabilities = OnboardingCapabilities()

        #expect(OnboardingFlowPolicy.canContinue(
            from: .voiceTool,
            voiceTool: .other,
            capabilities: capabilities
        ))
        #expect(OnboardingFlowPolicy.canContinue(
            from: .voiceTool,
            voiceTool: .other,
            capabilities: capabilities
        ))
    }

    @Test func selectingVoiceToolAndRestartingPreserveTheFormalVoiceConfiguration() throws {
        let suiteName = "RemoteMicTests.Onboarding.FnOnlyPolicy.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        for tool in [OnboardingVoiceTool.vokie, .typeless, .other] {
            settings.voiceKeyMode = .rightCommand
            settings.voiceFnTapModeEnabled = true
            settings.setOnboardingVoiceTool(tool)
            #expect(settings.voiceKeyMode == .rightCommand)
            #expect(settings.voiceFnTapModeEnabled)
        }

        settings.voiceKeyMode = .rightCommand
        settings.voiceFnTapModeEnabled = true
        settings.restartOnboarding()
        #expect(settings.voiceKeyMode == .rightCommand)
        #expect(settings.voiceFnTapModeEnabled)
    }

    @Test func typelessUsesFnTapOnlyAfterItsPairingPlanIsStaged() throws {
        let suiteName = "RemoteMicTests.Onboarding.TypelessFnMode.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.voiceKeyMode = .leftCommand
        settings.setOnboardingVoiceTool(.typeless)

        #expect(settings.voiceKeyMode == .leftCommand)
        #expect(!settings.voiceFnTapModeEnabled)
        settings.setOnboardingControlSource(.xiaomiRemote)
        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .typeless,
            controlSource: .xiaomiRemote
        ))
        settings.beginOnboardingVoiceTrial(plan)
        #expect(settings.voiceKeyMode == .function)
        #expect(settings.voiceFnTapModeEnabled)
        #expect(OnboardingVoiceTool.typeless.applicationBundleIdentifier == "now.typeless.desktop")

        // 试用还没通过语音测试就重启时，恢复进入前的正式配置并清掉暂存绑定。
        let resumed = AppSettings(defaults: defaults)
        #expect(resumed.stagedVoiceToolBinding == nil)
        #expect(resumed.voiceKeyMode == .leftCommand)
        #expect(!resumed.voiceFnTapModeEnabled)
    }

    @Test func inputMethodSetupUsesProductionScreenshotsAndSafeScreenshotOverrides() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let rendererSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingScreenshotRenderer.swift"),
            encoding: .utf8
        )
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_KEY_MODE"))
        #expect(!viewSource.contains("selectOnboardingVoiceKeyMode"))
        #expect(viewSource.contains("binding_policy=function_key"))
        let verifySource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-app.sh"),
            encoding: .utf8
        )

        for resourceName in [
            "system-fn", "wechat-app-shortcuts",
            "feishu-settings-remove-shortcuts", "vokie-step-1", "vokie-step-2",
        ] {
            #expect(viewSource.contains(resourceName))
            for appearance in ["light", "dark"] {
                #expect(FileManager.default.fileExists(
                    atPath: root.appendingPathComponent(
                        "Resources/Onboarding/\(resourceName)-\(appearance).png"
                    ).path
                ))
            }
        }
        #expect(viewSource.contains("ensureSelectedVoiceToolRunning()"))
        #expect(!viewSource.contains("voiceToolSortRank"))
        #expect(!viewSource.contains("\n            ScrollView {"))
        #expect(viewSource.contains("GridItem(.flexible(), spacing: 8, alignment: .top)"))
        let card = try #require(viewSource.range(of: "private func voiceToolCard("))
        let guide = try #require(viewSource.range(of: "private var automaticInputSourceCard"))
        let cardSource = viewSource[card.lowerBound..<guide.lowerBound]
        #expect(cardSource.contains(".contentShape(RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius))"))
        #expect(cardSource.contains("OnboardingIconBadge(systemName: voiceToolIcon(tool))"))
        #expect(!cardSource.contains("height: 120"))
        #expect(!cardSource.contains("minHeight: tool =="))
        #expect(!viewSource.contains(".lineLimit(3, reservesSpace: true)"))
        #expect(viewSource.contains(".frame(minHeight: 54)"))
        let autoStart = try #require(viewSource.range(of: "private var automaticInputSourceCard"))
        let autoEnd = try #require(viewSource.range(
            of: "private var automaticInputSourceTargetAvailable",
            range: autoStart.upperBound..<viewSource.endIndex
        ))
        let autoSource = viewSource[autoStart.lowerBound..<autoEnd.lowerBound]
        #expect(!autoSource.contains("Divider()"))
        #expect(autoSource.contains(".frame(width: OnboardingStyle.voiceToolColumnWidth, alignment: .leading)"))
        #expect(viewSource.contains("OnboardingStyle.inputSourceListMaxVisibleRows"))
        #expect(viewSource.contains("OnboardingStyle.voiceToolColumnWidth"))
        #expect(viewSource.contains("static let voiceToolColumnWidth: CGFloat = 380"))
        let headerStart = try #require(viewSource.range(of: "private func onboardingPageHeader("))
        let headerEnd = try #require(viewSource.range(
            of: "private var voiceToolContent",
            range: headerStart.upperBound..<viewSource.endIndex
        ))
        #expect(!viewSource[headerStart.lowerBound..<headerEnd.lowerBound].contains("voiceToolColumnWidth"))
        #expect(viewSource.contains("NSEvent.addLocalMonitorForEvents"))
        #expect(viewSource.contains("inputSourceDropdownWindowFrame.contains(location)"))
        #expect(viewSource.contains("voiceToolCard(for: tool)\n                        if showsAutoSwitch {\n                            automaticInputSourceCard"))
        #expect(viewSource.contains("let physicalColumns = [GridItem(.flexible())]"))
        #expect(viewSource.contains("columns: physicalColumns"))
        #expect(viewSource.contains("inputMethodGuide(for: settings.onboardingVoiceTool)"))
        #expect(viewSource.contains("content: .systemFunctionKey"))
        #expect(viewSource.contains("content: .screenshotGroup"))
        #expect(viewSource.contains("onboarding.voice_tool.guide.release_system_fn"))
        #expect(viewSource.contains("onboarding.voice_tool.guide.release_wechat_feishu_fn"))
        #expect(viewSource.contains("feishu-settings-remove-shortcuts"))
        #expect(viewSource.contains("onboarding.voice_tool.guide.screenshot.feishu_app"))
        #expect(viewSource.contains("allRecognizedVoiceToolsUnavailable"))
        #expect(viewSource.contains("onboarding.voice_tool.none_detected"))
        #expect(viewSource.contains("automaticInputSourceCard"))
        #expect(viewSource.contains("voice-tool.auto-switch"))
        #expect(viewSource.contains("voice-tool.auto-target"))
        #expect(viewSource.contains("voice-tool.auto-source"))
        #expect(viewSource.contains("voice-tool.auto-restore"))
        #expect(viewSource.contains("model.setAutomaticInputSourceSwitchEnabled"))
        #expect(viewSource.contains("model.applyAutomaticInputSourceSwitchDefaultIfNeeded"))
        #expect(viewSource.contains("model.setAutomaticInputSourceTargetID"))
        #expect(viewSource.contains("model.setRestorePreviousInputSourceEnabled"))
        #expect(viewSource.contains("voice_input.auto_switch.target_label"))
        #expect(!viewSource.contains("voice_input.auto_switch.target\")"))
        #expect(viewSource.contains("voice_input.auto_switch.failed_hint_target_label"))
        #expect(!viewSource.contains("voice_input.auto_switch.failed_hint\")"))
        #expect(viewSource.contains("SystemInputSourceCatalog.selectableKeyboardSources()"))
        #expect(viewSource.contains("OnboardingInputSourceSwitcher.currentInputSourceID()"))
        #expect(viewSource.contains("automaticInputSourceConfigurationValid"))
        #expect(!viewSource.contains("PreferredInputSourceMonitor("))
        #expect(viewSource.contains("onboarding.voice_test.configuration.input_method_auto_switch_checkbox"))
        #expect(viewSource.contains("onboarding.voice_test.configuration.detail"))
        #expect(viewSource.contains("externalToolConfigurationConfirmationCard"))
        #expect(viewSource.contains("externalToolVoiceKeyConfirmed"))
        #expect(viewSource.contains("externalToolMicrophoneConfirmed"))
        #expect(viewSource.contains("localization.text(settings.onboardingVoiceTool.titleKey)"))
        #expect(rendererSource.contains(
            "systemFunctionKeyAvailableOverride: systemFunctionKeyAvailable"
        ))
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_GUIDE_STEP"))
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_SYSTEM_FN_AVAILABLE"))
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE"))
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_REMOTE_MODEL"))
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_ALL_VOICE_TOOLS_UNAVAILABLE"))
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_LANGUAGE"))
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_SOURCE"))
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_SOURCE_ID"))
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_RESTORE"))
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_LIST"))
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_CURRENT_INPUT_SOURCE_ID"))
        #expect(rendererSource.contains("Unsupported screenshot language"))
        #expect(rendererSource.contains(".remoteAvailability"))
        #expect(rendererSource.contains("let controlSource = requestedControlSource"))
        #expect(rendererSource.contains("settings.setOnboardingControlSource(controlSource)"))
        #expect(rendererSource.contains("return \"control-source\""))
        #expect(rendererSource.contains("case .voiceTest, .controls, .complete:"))
        #expect(rendererSource.contains("VirtualMicrophonePolicy.deviceUID"))
        #expect(buildSource.contains("Onboarding"))
        #expect(verifySource.contains("Onboarding"))
    }

    @Test func voiceTestReacquiresInputFocusAndRejectsManualKeyboardText() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )

        #expect(viewSource.contains(".onAppear {\n                requestTranscriptFocus()"))
        #expect(viewSource.contains("case .voiceTest:\n                refreshInputSourceState()\n                requestTranscriptFocus()"))
        #expect(!viewSource.contains("case .voiceTest:\n                switchToSelectedInputMethod()"))
        #expect(viewSource.contains("case .voiceTest:\n            refreshSelectedVoiceToolRuntimeState()\n            refreshInputSourceState()\n            ensureSelectedVoiceToolRunning()"))
        #expect(!viewSource.contains("OnboardingInputSourceSwitcher.selectIfNeeded"))
        #expect(viewSource.contains("private func requestTranscriptFocus()"))
        #expect(viewSource.contains("transcriptFocusRequest &+= 1"))
        #expect(viewSource.contains("window.makeFirstResponder(textView)"))
        #expect(viewSource.contains("placeholder: localization.text(\"onboarding.voice_test.placeholder\")"))
        #expect(viewSource.contains("NSColor.placeholderTextColor"))
        #expect(viewSource.contains(".onChange(of: transcript)"))
        #expect(!viewSource.contains(".onChange(of: transcript) { _, updatedText in"))
        #expect(viewSource.contains("OnboardingTranscriptInputPolicy.isConfirmedPhysicalKeyboardInput"))
        #expect(viewSource.contains("verifiedTranscriptionAppeared: verifiedTranscriptionAppeared"))
        #expect(viewSource.contains("selectedVoiceToolRuntimeReady"))
        #expect(viewSource.contains("externalToolConfigurationConfirmed"))
        #expect(viewSource.contains("appVoiceKeyConfigurationReady"))
        #expect(viewSource.contains("appAudioOutputConfigurationText"))
        // 音频输出那一行现在独立在核对卡外，就绪时绿勾、未就绪时红叉。
        #expect(viewSource.contains(".foregroundStyle(onboardingAudioReady ? Color.green : Color.red)"))
        #expect(viewSource.contains(".eventSourceStateID"))
        #expect(viewSource.contains(".eventSourceUnixProcessID"))
        #expect(viewSource.contains("manualTranscriptInputObserved = true"))
        #expect(viewSource.contains("ONBOARDING TRANSCRIPT manual_keyboard_input=true"))
        #expect(viewSource.contains("voiceSessionStarted = true"))
        #expect(viewSource.contains("transcript = \"\""))
        #expect(viewSource.contains("transcriptCommitRequest &+= 1"))
        #expect(viewSource.contains("textView.unmarkText()"))
        #expect(viewSource.contains("!textView.hasMarkedText"))
        #expect(viewSource.contains("restored_after_voice_release=true"))
        #expect(viewSource.contains("scheduleVoiceCompletionEvaluation(attemptID: voiceAttempt.attemptID)"))
        #expect(viewSource.contains("voiceAttempt.audioDelivery.result == .deliveredToSelectedDevice"))
    }

    @Test func voiceTestExplainsAndSharesTheOutputVolumeSlider() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let sliderSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OutputVolumeSlider.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(viewSource.contains("onboardingGainCard"))
        #expect(viewSource.contains("onboarding.voice_test.volume.title"))
        #expect(viewSource.contains("onboarding.voice_test.volume.detail"))
        // 引导页不再有独立的增益滑块，复用连接页那一个音量控件。
        #expect(viewSource.contains("OutputVolumeSlider("))
        #expect(viewSource.contains("accessibilityIdentifier: \"onboarding.voice-test.gain\""))
        #expect(!viewSource.contains("settings.gainDB = min("))
        #expect(viewSource.contains("ONBOARDING VOLUME editing="))

        // 连接页与引导页必须渲染同一份控件定义，范围与步长只写一次。
        #expect(settingsSource.contains("OutputVolumeSlider("))
        #expect(sliderSource.contains("in: VirtualAudioOutputLevelPolicy.percentRange"))
        #expect(sliderSource.contains("step: 20"))
    }

    @Test func ordinaryButtonDetectionDoesNotExecuteExistingMappings() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        #expect(modelSource.contains("!suppressConfiguredAction &&"))
        #expect(modelSource.contains("ONBOARDING CONTROLS"))
    }

    @Test func secureInputWarningUsesOnlyPublicBooleanSignal() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let monitorSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SecureInputMonitor.swift"),
            encoding: .utf8
        )
        #expect(monitorSource.contains("IsSecureEventInputEnabled()"))
        #expect(!monitorSource.contains("IORegistry"))
        #expect(!monitorSource.contains("processIdentifier"))
    }

    @Test @MainActor func markedTranscriptTextCanBeCommittedWithoutChangingItsVisibleText() {
        let textView = OnboardingTranscriptTextView(frame: .zero)
        textView.placeholder = "试着说"
        #expect(textView.showsPlaceholder)
        textView.setMarkedText(
            "测试文字",
            selectedRange: NSRange(location: 4, length: 0),
            replacementRange: NSRange(location: 0, length: 0)
        )

        #expect(textView.hasMarkedText())
        #expect(!textView.showsPlaceholder)
        #expect(textView.string == "测试文字")
        textView.unmarkText()
        #expect(!textView.hasMarkedText())
        #expect(textView.string == "测试文字")
        #expect(!textView.showsPlaceholder)
        textView.string = ""
        #expect(textView.showsPlaceholder)
        textView.string = "已输入"
        #expect(!textView.showsPlaceholder)
    }

    @Test func voiceStreamEndEndsAttemptAfterSourceIsCleared() {
        // `BridgeAppModel` sets isStreaming = false and then clears activeVoiceSource.
        // The release must still end the attempt even though the source is gone.
        #expect(OnboardingVoiceStreamPolicy.action(
            isStreaming: false,
            step: .voiceTest,
            voiceSessionStarted: true,
            sourceAccepted: false
        ) == .endVoiceAttempt)
    }

    @Test func voiceStreamEndWithoutStartedAttemptStaysIdle() {
        #expect(OnboardingVoiceStreamPolicy.action(
            isStreaming: false,
            step: .voiceTest,
            voiceSessionStarted: false,
            sourceAccepted: false
        ) == .ignore)
    }

    @Test func voiceStreamStartStillRequiresTheSelectedSource() {
        #expect(OnboardingVoiceStreamPolicy.action(
            isStreaming: true,
            step: .voiceTest,
            voiceSessionStarted: false,
            sourceAccepted: false
        ) == .ignore)
        #expect(OnboardingVoiceStreamPolicy.action(
            isStreaming: true,
            step: .voiceTest,
            voiceSessionStarted: false,
            sourceAccepted: true
        ) == .beginVoiceAttempt)
    }

    @Test func remoteVoiceObservationStillRequiresTheSelectedSource() {
        #expect(OnboardingVoiceStreamPolicy.action(
            isStreaming: true,
            step: .remote,
            voiceSessionStarted: false,
            sourceAccepted: false
        ) == .ignore)
        #expect(OnboardingVoiceStreamPolicy.action(
            isStreaming: true,
            step: .remote,
            voiceSessionStarted: false,
            sourceAccepted: true
        ) == .recordRemoteVoiceButtonPress)
    }

    @Test func holdOnlyRemoteAndToggleOnlyToolBridgeThroughFunctionTap() throws {
        // 小米遥控器只有按住；Typeless 只有按一下。两边交集为空，
        // 靠 Fn 点按把一次长按换算成「按一下开始、再按一下结束」。
        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .typeless,
            controlSource: .xiaomiRemote,
            forceFunctionKey: true
        ))
        #expect(plan.binding.gestureMode == .toggle)
        #expect(plan.fnTapModeEnabled)

        // 反过来：语音输入工具两种手势都支持，配上只能按住的遥控器仍然保持按住，不需要换算。
        let genericTool = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .other,
            controlSource: .xiaomiRemote,
            forceFunctionKey: true
        ))
        #expect(genericTool.binding.gestureMode == .hold)
        #expect(!genericTool.fnTapModeEnabled)
    }

    @Test func voiceTestCompletionRequiresConfigurationConfirmationForEveryTool() {
        #expect(OnboardingVoiceTestCompletionPolicy.canContinue(
            policyAllowsContinue: true,
            configurationConfirmed: true,
            requiresInputMethodAcknowledgment: false,
            inputMethodAcknowledged: false,
            verifiedTranscriptionAppeared: true,
            selectedVoiceToolRuntimeReady: true
        ))
        // 语音工具勾选、麦克风勾选、应用自身语音配置或音频路线任一未确认/未就绪都不能继续。
        #expect(!OnboardingVoiceTestCompletionPolicy.canContinue(
            policyAllowsContinue: true,
            configurationConfirmed: false,
            requiresInputMethodAcknowledgment: false,
            inputMethodAcknowledged: true,
            verifiedTranscriptionAppeared: true,
            selectedVoiceToolRuntimeReady: true
        ))
        // 其他语音工具必须额外确认手动切换输入法/全局唤起。
        #expect(!OnboardingVoiceTestCompletionPolicy.canContinue(
            policyAllowsContinue: true,
            configurationConfirmed: true,
            requiresInputMethodAcknowledgment: true,
            inputMethodAcknowledged: false,
            verifiedTranscriptionAppeared: true,
            selectedVoiceToolRuntimeReady: true
        ))
        #expect(OnboardingVoiceTestCompletionPolicy.canContinue(
            policyAllowsContinue: true,
            configurationConfirmed: true,
            requiresInputMethodAcknowledgment: true,
            inputMethodAcknowledged: true,
            verifiedTranscriptionAppeared: true,
            selectedVoiceToolRuntimeReady: true
        ))
        #expect(!OnboardingVoiceTestCompletionPolicy.canContinue(
            policyAllowsContinue: true,
            configurationConfirmed: true,
            requiresInputMethodAcknowledgment: false,
            inputMethodAcknowledged: true,
            verifiedTranscriptionAppeared: false,
            selectedVoiceToolRuntimeReady: true
        ))
        #expect(!OnboardingVoiceTestCompletionPolicy.canContinue(
            policyAllowsContinue: true,
            configurationConfirmed: true,
            requiresInputMethodAcknowledgment: false,
            inputMethodAcknowledged: true,
            verifiedTranscriptionAppeared: true,
            selectedVoiceToolRuntimeReady: false
        ))
    }

    @Test func verifiedTranscriptRequiresPassedAttempt() {
        #expect(OnboardingVoiceTranscriptVerificationPolicy.isVerified(
            transcriptionAppeared: true,
            manualInputObserved: false,
            attemptPhase: .passed
        ))
        #expect(!OnboardingVoiceTranscriptVerificationPolicy.isVerified(
            transcriptionAppeared: true,
            manualInputObserved: false,
            attemptPhase: .awaitingTranscript
        ))
        #expect(!OnboardingVoiceTranscriptVerificationPolicy.isVerified(
            transcriptionAppeared: true,
            manualInputObserved: false,
            attemptPhase: .failed
        ))
        #expect(!OnboardingVoiceTranscriptVerificationPolicy.isVerified(
            transcriptionAppeared: false,
            manualInputObserved: false,
            attemptPhase: .passed
        ))
        #expect(!OnboardingVoiceTranscriptVerificationPolicy.isVerified(
            transcriptionAppeared: true,
            manualInputObserved: true,
            attemptPhase: .passed
        ))
    }

    @Test func completionRequiresAppVoiceConfigurationStillReady() {
        #expect(OnboardingCompletionConfigurationPolicy.canContinue(
            policyAllowsContinue: true,
            voiceConfigurationReady: true
        ))
        #expect(!OnboardingCompletionConfigurationPolicy.canContinue(
            policyAllowsContinue: true,
            voiceConfigurationReady: false
        ))
        #expect(!OnboardingCompletionConfigurationPolicy.canContinue(
            policyAllowsContinue: false,
            voiceConfigurationReady: true
        ))
        // 能力退化优先回到对应修复页；能力都正常而语音配置异常时回到语音测试页。
        #expect(OnboardingCompletionRecoveryPolicy.recoveryStep(
            capabilityRecoveryStep: .remote,
            voiceConfigurationReady: false
        ) == .remote)
        #expect(OnboardingCompletionRecoveryPolicy.recoveryStep(
            capabilityRecoveryStep: nil,
            voiceConfigurationReady: false
        ) == .voiceTest)
        #expect(OnboardingCompletionRecoveryPolicy.recoveryStep(
            capabilityRecoveryStep: nil,
            voiceConfigurationReady: true
        ) == nil)
    }

    @Test func automaticHoldPreferenceKeepsAToggleOnlyTool() throws {
        // Typeless 只能按一次；单手势来源自动写入的按住偏好不能覆盖工具能力。
        let typelessBinding = VoiceToolUserBinding(
            tool: .typeless,
            shortcut: .function,
            gestureMode: .toggle,
            source: .documentedDefault,
            validationState: .verified,
            verifiedAt: nil
        )
        let typelessPlan = try #require(OnboardingVoicePairingPlan.resolveForOnboarding(
            tool: .typeless,
            controlSource: .xiaomiRemote,
            preferredGesture: .hold,
            userBinding: typelessBinding
        ))
        #expect(typelessPlan.binding.gestureMode == .toggle)
        #expect(typelessPlan.fnTapModeEnabled)
    }

    @Test func incompatibleSavedBindingFallsBackToDocumentedOnboardingPlan() throws {
        let saved = VoiceToolUserBinding(
            tool: .typeless,
            shortcut: .function,
            gestureMode: .hold,
            source: .userLearned,
            validationState: .verified,
            verifiedAt: nil
        )
        let plan = try #require(OnboardingVoicePairingPlan.resolveForOnboarding(
            tool: .typeless,
            controlSource: .xiaomiRemote,
            preferredGesture: .hold,
            userBinding: saved
        ))
        #expect(plan.binding.tool == .typeless)
        #expect(plan.binding.shortcut == .function)
        #expect(plan.binding.gestureMode == .toggle)
        // 底层 resolve 仍保留严格语义，避免影响诊断对不兼容绑定的判断。
        #expect(OnboardingVoicePairingPlan.resolve(
            tool: .typeless,
            controlSource: .xiaomiRemote,
            userBinding: saved
        ) == nil)
    }

    /// 小米遥控器只能按住，向导不提供手势选择，由配对计划决定是否换算。
    @Test @MainActor func remoteNeverOffersAGestureChoice() throws {
        #expect(VoiceToolAdapterProfile.profile(for: .other).supportedModes == [.hold])
        for tool in [OnboardingVoiceTool.typeless, .vokie, .other] {
            let fixture = try OnboardingOffscreenFixture(
                step: .voiceTool,
                controlMethod: .physicalRemote,
                voiceTool: tool
            )
            defer { fixture.close() }
            #expect(!fixture.probe.actions.keys.contains { $0.hasPrefix("gesture.") })
        }
    }

    @Test(.enabled(if: KeyboardInjector.isAccessibilityTrusted, "Needs the Accessibility permission"))
    @MainActor func resumingAtVoiceTestRestagesPairingPlan() throws {
        let fixture = try OnboardingOffscreenFixture(
            step: .voiceTest,
            voiceTool: .typeless,
            controlSource: .xiaomiRemote
        )
        defer { fixture.close() }
        // 正式配置在重启后会恢复为进入向导前的值；语音测试页必须重新暂存配对计划，
        // 不能因应用自身配置门禁把恢复路径卡死。
        #expect(fixture.settings.voiceKeyMode == .function)
        #expect(fixture.settings.voiceFnTapModeEnabled)
        #expect(fixture.settings.stagedVoiceToolBinding?.tool == .typeless)

        // 即使正式配置恰好与文档计划一致，重启后 staged Binding 已被清掉，
        // 也必须重新暂存，保证语音测试通过后能原子提交 verified Binding。
        let alreadyMatching = try OnboardingOffscreenFixture(
            step: .voiceTest,
            voiceTool: .other,
            controlSource: .xiaomiRemote
        )
        defer { alreadyMatching.close() }
        #expect(alreadyMatching.settings.voiceKeyMode == .function)
        #expect(!alreadyMatching.settings.voiceFnTapModeEnabled)
        #expect(alreadyMatching.settings.stagedVoiceToolBinding?.tool == .other)
    }

    @Test func voiceTestGestureCheckboxFollowsTheResolvedGesture() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        // 顶部操作提示按控制设备实际手势显示；第一条勾选确认语音工具侧设置。
        #expect(source.contains("OnboardingVoiceGesturePrompt.text(locale: localization.locale)"))
        #expect(!source.contains("for: plan.binding.gestureMode"))
        #expect(source.contains("private var resolvedVoiceGestureMode: VoiceGestureMode"))
        #expect(source.contains("proposedPairingPlan?.binding.gestureMode\n            ?? settings.onboardingPreferredGesture"))
        #expect(source.contains("\"onboarding.voice_test.configuration.gesture_checkbox.hold\""))
        #expect(source.contains("\"onboarding.voice_test.configuration.gesture_checkbox.toggle\""))
        #expect(!source.contains("\"onboarding.voice_test.configuration.voice_gesture_checkbox\""))
        #expect(source.contains("bridgedGestureHintVisible"))
        #expect(source.contains("proposedPairingPlan?.fnTapModeEnabled == true"))
    }

    @Test func rerunFromMainSurfaceCanCloseAndRestoresSavedConfiguration() throws {
        let suiteName = "RemoteMicTests.Onboarding.RerunClose.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.setAction(.escape, for: .ok)
        settings.setOnboardingVoiceTool(.other)
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingXiaomiRemoteModel(.rc003)
        settings.setOnboardingPreferredGesture(.hold)
        let originalPlan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .other,
            controlSource: .xiaomiRemote,
            preferredGesture: .hold,
            forceFunctionKey: true
        ))
        settings.beginOnboardingVoiceTrial(originalPlan)
        settings.verifyOnboardingVoiceBinding(at: Date(timeIntervalSince1970: 100))
        let originalVerifiedBinding = settings.verifiedVoiceToolBinding
        #expect(originalVerifiedBinding?.tool == .other)
        #expect(originalVerifiedBinding?.gestureMode == .hold)
        // 用与重跑不同的正式运行时配置，核对关闭后不只恢复向导字段。
        settings.voiceKeyMode = .rightOption
        settings.voiceFnTapModeEnabled = false
        settings.selectedAudioDeviceUID = VirtualMicrophonePolicy.deviceUID
        settings.outputVolumePercent = 120
        settings.customMappingEnabled = false
        settings.completeOnboarding()
        #expect(settings.isOnboardingComplete)

        settings.restartOnboarding(returnDestination: .connection)
        #expect(!settings.isOnboardingComplete)
        #expect(settings.canCancelOnboardingRerun)
        #expect(settings.onboardingRerunSnapshot?.returnDestination == .connection)
        #expect(settings.onboardingRerunSnapshot?.verifiedVoiceBinding == originalVerifiedBinding)
        #expect(settings.onboardingRerunSnapshot?.voiceKeyMode == .rightOption)
        #expect(settings.onboardingRerunSnapshot?.selectedAudioDeviceUID == VirtualMicrophonePolicy.deviceUID)
        #expect(settings.onboardingRerunSnapshot?.outputVolumePercent == 120)
        #expect(settings.onboardingRerunSnapshot?.customMappingEnabled == false)
        #expect(settings.onboardingStep == .welcome)

        // 重跑中完成语音验证会覆盖 verified Binding 并删除试用快照；
        // 此时关闭仍必须恢复进入前的正式绑定与运行时配置。
        settings.selectedAudioDeviceUID = "BlackHole2ch_UID"
        settings.outputVolumePercent = 400
        settings.customMappingEnabled = true
        settings.setOnboardingVoiceTool(.typeless)
        let trial = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .typeless,
            controlSource: .xiaomiRemote,
            forceFunctionKey: true
        ))
        settings.beginOnboardingVoiceTrial(trial)
        settings.verifyOnboardingVoiceBinding(at: Date(timeIntervalSince1970: 200))
        #expect(settings.voiceKeyMode == .function)
        #expect(settings.voiceFnTapModeEnabled)
        #expect(settings.verifiedVoiceToolBinding?.tool == .typeless)
        #expect(defaults.data(forKey: "onboarding.trialSnapshot") == nil)

        #expect(settings.cancelOnboardingRerun())
        #expect(settings.isOnboardingComplete)
        #expect(!settings.canCancelOnboardingRerun)
        #expect(settings.onboardingStep == .complete)
        #expect(settings.onboardingVoiceTool == .other)
        #expect(settings.onboardingControlSource == .xiaomiRemote)
        #expect(settings.onboardingXiaomiRemoteModel == .rc003)
        #expect(settings.onboardingPreferredGesture == .hold)
        #expect(settings.verifiedVoiceToolBinding == originalVerifiedBinding)
        #expect(settings.voiceKeyMode == .rightOption)
        #expect(!settings.voiceFnTapModeEnabled)
        #expect(settings.selectedAudioDeviceUID == VirtualMicrophonePolicy.deviceUID)
        #expect(settings.outputVolumePercent == 120)
        #expect(!settings.customMappingEnabled)
        #expect(settings.lastOnboardingExitDestination == .connection)
        #expect(settings.action(for: .ok) == .escape)
    }

    @Test func freshnessAndRelaunchRulesForRerunClose() throws {
        let freshSuite = "RemoteMicTests.Onboarding.FreshClose.\(UUID().uuidString)"
        let freshDefaults = try #require(TestUserDefaults(suiteName: freshSuite))
        defer { freshDefaults.removePersistentDomain(forName: freshSuite) }
        let fresh = AppSettings(defaults: freshDefaults)
        #expect(!fresh.isOnboardingComplete)
        fresh.restartOnboarding(returnDestination: .settings)
        #expect(!fresh.canCancelOnboardingRerun)
        #expect(!fresh.cancelOnboardingRerun())

        let rerunSuite = "RemoteMicTests.Onboarding.RelaunchClose.\(UUID().uuidString)"
        let rerunDefaults = try #require(TestUserDefaults(suiteName: rerunSuite))
        defer { rerunDefaults.removePersistentDomain(forName: rerunSuite) }
        let completed = AppSettings(defaults: rerunDefaults)
        completed.completeOnboarding()
        completed.restartOnboarding(returnDestination: .settings)
        let resumed = AppSettings(defaults: rerunDefaults)
        #expect(resumed.canCancelOnboardingRerun)
        #expect(resumed.onboardingRerunSnapshot?.returnDestination == .settings)
        #expect(resumed.cancelOnboardingRerun())
        #expect(resumed.isOnboardingComplete)
        #expect(resumed.lastOnboardingExitDestination == .settings)
    }

    @Test @MainActor func rerunFromMainSurfaceShowsCloseButtonAndReturnsToMainSurface() throws {
        let fixture = try OnboardingOffscreenFixture(
            step: .welcome,
            controlSource: .xiaomiRemote
        )
        defer { fixture.close() }
        // 首次用户没有整体关闭按钮。
        #expect(fixture.probe.actions["close-onboarding"] == nil)

        fixture.settings.completeOnboarding()
        fixture.settings.restartOnboarding(returnDestination: .settings)
        fixture.settleLayout()
        #expect(fixture.probe.actions["close-onboarding"] != nil)

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let closeStart = try #require(source.range(of: "if settings.canCancelOnboardingRerun"))
        let closeEnd = try #require(source.range(
            of: "private var leftPane",
            range: closeStart.upperBound..<source.endIndex
        ))
        let closeBody = String(source[closeStart.lowerBound..<closeEnd.lowerBound])
        #expect(closeBody.contains("xmark.circle.fill"))
        #expect(closeBody.contains(".buttonStyle(.plain)"))
        #expect(!closeBody.contains(".buttonStyle(.bordered)"))
        #expect(!closeBody.contains("Label {"))

        fixture.probe.invoke("close-onboarding")
        fixture.settleLayout()
        #expect(fixture.settings.isOnboardingComplete)
        #expect(!fixture.settings.canCancelOnboardingRerun)
        #expect(fixture.settings.lastOnboardingExitDestination == .settings)
    }

    @Test func voiceTestFailureHintDoesNotMentionGlobalActivation() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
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
        // 这些工具没有「全局唤起语音」，失败提示不能把用户指向那个开关。
        #expect(source.contains("\"onboarding.voice_test.configuration.no_commit.no_global\""))
        #expect(chinese.contains("\"onboarding.voice_test.configuration.no_commit.no_global\""))
        #expect(english.contains("\"onboarding.voice_test.configuration.no_commit.no_global\""))
        #expect(!chinese.contains("重新核对上面的语音输入方式、全局唤起和麦克风设置"))
    }

    @Test func onboardingAutoSwitchCopyUsesSharedVoiceInputSourceLabel() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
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
        // 两个页面必须引用同一个「语音输入法」标签与失败提示，不能再各自维护目标输入法文案。
        for source in [viewSource, settingsSource] {
            #expect(source.contains("voice_input.auto_switch.target_label"))
            #expect(source.contains("voice_input.auto_switch.failed_hint_target_label"))
            #expect(!source.contains("voice_input.auto_switch.target\")"))
            #expect(!source.contains("voice_input.auto_switch.failed_hint\")"))
        }
        #expect(chinese.contains("\"voice_input.auto_switch.target_label\" = \"语音输入法\";"))
        #expect(english.contains("\"voice_input.auto_switch.target_label\" = \"Voice input source\";"))
        #expect(chinese.contains(
            "\"onboarding.voice_tool.guide.input_source_hint\" = \"请选择可用的语音输入法\";"
        ))
        #expect(english.contains(
            "\"onboarding.voice_tool.guide.input_source_hint\" = \"Choose an available voice input source\";"
        ))
        #expect(chinese.contains(
            "\"onboarding.voice_test.configuration.input_method_auto_switch_checkbox\" = \"语音输入前会自动切换到语音输入法；我已确认语音输入工具可以正常使用\";"
        ))
        #expect(english.contains(
            "\"onboarding.voice_test.configuration.input_method_auto_switch_checkbox\" = \"Auto-switch changes to the voice input source before voice input; I confirmed Voice Input Tool is ready to use\";"
        ))
        #expect(!chinese.contains("\"voice_input.auto_switch.target\""))
        #expect(!english.contains("\"voice_input.auto_switch.target\""))
        #expect(!chinese.contains("\"voice_input.auto_switch.failed_hint\""))
        #expect(!english.contains("\"voice_input.auto_switch.failed_hint\""))
    }

    @Test func voiceTestDropsKeysNoViewEverRendered() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let chinese = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let english = try String(
            contentsOf: root.appendingPathComponent("Resources/en.lproj/Localizable.strings"),
            encoding: .utf8
        )
        for key in [
            "\"onboarding.voice_test.configuration.binding_expected\"",
            "\"onboarding.voice_test.microphone_confirmation.title\"",
            "\"onboarding.voice_test.microphone_confirmation.detail\"",
            "\"onboarding.voice_test.other_detail\"",
        ] {
            #expect(!chinese.contains(key))
            #expect(!english.contains(key))
        }
    }

    @Test func audioOutputStatusSitsOutsideTheToolChecklistCard() throws {
        // 「音频输出设备」讲的是这一侧把声音送到哪个设备，语音工具并不知道这一行。
        // 它挂在「测试前在 X 里核对」的标题下面，会被读成「去语音工具里核对音频输出设备」。
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let cardStart = try #require(source.range(
            of: "private var externalToolConfigurationConfirmationCard"
        ))
        let cardEnd = try #require(source.range(
            of: "private var externalToolAudioOutputRow",
            range: cardStart.upperBound..<source.endIndex
        ))
        let cardBody = String(source[cardStart.lowerBound..<cardEnd.lowerBound])
        #expect(!cardBody.contains("configurationStatusRow"))
        // 它必须在卡片之前出现——先确认声音从哪出去，再核对对方要用的名字。
        #expect(source.contains("externalToolAudioOutputRow\n\n            externalToolConfigurationConfirmationCard"))
        #expect(source.contains("private var externalToolAudioOutputRow: some View"))
    }

    @Test func remoteConnectionPageDoesNotRepeatChecksInTheSidePanel() throws {
        // 连接页左栏已经用状态卡展示连接和按键结果，右栏再放一份「连接检查」
        // 既重复又挤掉遥控器。这里锁住右栏面板的移除，避免以后又长回来。
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let panelStart = try #require(source.range(of: "private var sideStatusPanel"))
        let panelEnd = try #require(source.range(
            of: "private func sidePanel",
            range: panelStart.upperBound..<source.endIndex
        ))
        let panel = String(source[panelStart.lowerBound..<panelEnd.lowerBound])
        #expect(!panel.contains("case .remote:"))
        #expect(!panel.contains("onboarding.side.remote"))
        #expect(!panel.contains("onboarding.side.button_received"))
    }

    @Test func voiceTestConfigurationCopyDoesNotPromiseAFixedNumberOfChecks() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let chinese = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let english = try String(
            contentsOf: root.appendingPathComponent("Resources/en.lproj/Localizable.strings"),
            encoding: .utf8
        )
        // 文案里写死数量会在多数工具上自相矛盾，所以标题和说明都不许出现计数。
        // 只查这两个键：别的页面写「三项权限」是准确的事实描述，不该被这条规则波及。
        for (strings, banned) in [
            (chinese, ["核对这三项", "三条都勾上", "这三条"]),
            (english, ["these three", "all three", "the three"]),
        ] {
            for key in [
                "onboarding.voice_test.configuration.title",
                "onboarding.voice_test.configuration.detail",
            ] {
                let line = try #require(strings.split(separator: "\n").first {
                    $0.hasPrefix("\"\(key)\"")
                })
                for fragment in banned {
                    #expect(!line.lowercased().contains(fragment.lowercased()))
                }
            }
        }
    }

    @Test func selectingVoiceToolDoesNotChangeInputSourceOrReorderCards() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let selectionStart = try #require(source.range(of: "private func selectVoiceTool"))
        let selectionEnd = try #require(source.range(
            of: "private func stageCurrentDocumentedPairingPlanIfPossible",
            range: selectionStart.upperBound..<source.endIndex
        ))
        let selectionBody = String(source[selectionStart.lowerBound..<selectionEnd.lowerBound])
        #expect(!selectionBody.contains("selectIfNeeded(tool)"))
        #expect(!selectionBody.contains("model.setVoiceInputTool"))
        #expect(source.contains("OnboardingVoiceToolVisibilityPolicy.visibleTools"))
    }

    @Test @MainActor func uninstalledOptionalVoiceToolsAreHiddenWhileVokieRemainsVisible() throws {
        let unavailable: [OnboardingVoiceTool: OnboardingVoiceToolAvailability] = [
            .vokie: .notInstalled,
            .typeless: .notInstalled,
            .other: .unknown,
        ]
        #expect(OnboardingVoiceToolVisibilityPolicy.visibleTools(availability: unavailable) == [
            .other, .vokie,
        ])

        let fixture = try OnboardingOffscreenFixture(
            step: .voiceTool,
            voiceTool: .vokie,
            controlSource: .xiaomiRemote,
            voiceToolAvailability: unavailable
        )
        defer { fixture.close() }
        #expect(fixture.probe.actions["voice-tool.vokie"] != nil)
        #expect(fixture.probe.actions["voice-tool.other"] != nil)
        #expect(fixture.probe.actions["voice-tool.typeless"] == nil)

        var installed = unavailable
        installed[.typeless] = .available
        #expect(OnboardingVoiceToolVisibilityPolicy.visibleTools(availability: installed) == [
            .other, .vokie, .typeless,
        ])
    }

    @Test @MainActor func onboardingAutomaticInputSourceCardReusesSettingsAndGatesContinue() throws {
        let fixture = try OnboardingOffscreenFixture(
            step: .voiceTool,
            voiceTool: .other,
            controlSource: .xiaomiRemote
        )
        defer { fixture.close() }
        #expect(fixture.probe.actions["voice-tool.auto-switch"] != nil)
        #expect(fixture.probe.actions["voice-tool.auto-target"] != nil)
        #expect(fixture.settings.automaticInputSourceSwitchEnabled)
        #expect(fixture.settings.automaticInputSourceTargetID == "com.example.input.doubao")
        #expect(fixture.probe.toggleValues["voice-tool.auto-restore"] == true)

        // 关闭后清空目标，再次开启时复用共享 model 方法预填当前系统输入法。
        fixture.probe.invoke("voice-tool.auto-switch")
        fixture.settleLayout()
        #expect(!fixture.settings.automaticInputSourceSwitchEnabled)
        fixture.model.setAutomaticInputSourceTargetID(nil)
        fixture.settleLayout()
        fixture.probe.invoke("voice-tool.auto-switch")
        fixture.settleLayout()
        #expect(fixture.settings.automaticInputSourceSwitchEnabled)
        #expect(fixture.settings.automaticInputSourceTargetID == "com.example.input.doubao")
        #expect(fixture.probe.actions["voice-tool.auto-target"] != nil)

        for index in 0...3 {
            fixture.probe.invoke("input-guide.\(index)")
        }
        fixture.settleLayout()

        // 目标不可用时，即使步骤已完成也不能继续。
        fixture.model.setAutomaticInputSourceTargetID("com.example.input.missing")
        fixture.settleLayout()
        fixture.probe.invoke("continue")
        #expect(fixture.settings.onboardingStep == .voiceTool)

        // 通过卡片内列表重新选择目标后恢复继续门禁。
        fixture.probe.invoke("voice-tool.auto-target")
        fixture.settleLayout()
        #expect(fixture.probe.actions["voice-tool.auto-source.0"] != nil)
        fixture.probe.invoke("voice-tool.auto-source.0")
        fixture.settleLayout()
        #expect(fixture.settings.automaticInputSourceTargetID == "com.apple.keylayout.ABC")
        fixture.probe.invoke("continue")
        #expect(fixture.settings.onboardingStep == .voiceTest)

        #expect(!OnboardingVoiceTestCompletionPolicy.canContinue(
            policyAllowsContinue: true,
            configurationConfirmed: true,
            requiresInputMethodAcknowledgment: true,
            inputMethodAcknowledged: true,
            verifiedTranscriptionAppeared: true,
            selectedVoiceToolRuntimeReady: true,
            automaticInputSourceReady: false
        ))
    }

    @Test func closingRerunRestoresVoiceInputToolAndAutomaticInputSourceSettings() throws {
        let suiteName = "RemoteMicTests.Onboarding.RerunAutoInput.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.voiceInputTool = .vokie
        settings.automaticInputSourceSwitchEnabled = true
        settings.automaticInputSourceTargetID = "com.apple.keylayout.ABC"
        settings.restorePreviousInputSourceEnabled = false
        settings.completeOnboarding()
        settings.restartOnboarding(returnDestination: .settings)

        settings.setOnboardingVoiceTool(.other)
        settings.automaticInputSourceSwitchEnabled = false
        settings.automaticInputSourceTargetID = "com.example.input.doubao"
        settings.restorePreviousInputSourceEnabled = true

        #expect(settings.cancelOnboardingRerun())
        #expect(settings.voiceInputTool == .vokie)
        #expect(settings.automaticInputSourceSwitchEnabled)
        #expect(settings.automaticInputSourceTargetID == "com.apple.keylayout.ABC")
        #expect(!settings.restorePreviousInputSourceEnabled)
    }

    @Test func independentVoiceToolsAreAutoLaunchedAndMustBeRunningToComplete() throws {
        #expect(OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(for: .typeless))
        #expect(OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(for: .vokie))
        #expect(!OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(for: .other))
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let canContinueStart = try #require(source.range(of: "private var canContinue"))
        let visibleToolsStart = try #require(source.range(
            of: "private var visibleVoiceTools",
            range: canContinueStart.upperBound..<source.endIndex
        ))
        let canContinueBody = String(source[canContinueStart.lowerBound..<visibleToolsStart.lowerBound])
        #expect(canContinueBody.contains("selectedVoiceToolRuntimeReady"))
        #expect(source.contains("ensureSelectedVoiceToolRunning()"))
        #expect(source.contains("onboarding.voice_tool.runtime.reopen"))
    }

    @Test func transcriptInputPolicyRejectsSyntheticAndUnknownEventSources() {
        #expect(OnboardingTranscriptInputPolicy.isConfirmedPhysicalKeyboardInput(
            eventTypeRawValue: 10,
            sourceStateID: 1,
            sourceUnixProcessID: 0
        ))
        #expect(OnboardingTranscriptInputPolicy.isConfirmedPhysicalKeyboardInput(
            eventTypeRawValue: 10,
            sourceStateID: 1,
            sourceUnixProcessID: -1
        ))

        #expect(!OnboardingTranscriptInputPolicy.isConfirmedPhysicalKeyboardInput(
            eventTypeRawValue: 11,
            sourceStateID: 1,
            sourceUnixProcessID: 0
        ))
        #expect(!OnboardingTranscriptInputPolicy.isConfirmedPhysicalKeyboardInput(
            eventTypeRawValue: 10,
            sourceStateID: 0,
            sourceUnixProcessID: 0
        ))
        #expect(!OnboardingTranscriptInputPolicy.isConfirmedPhysicalKeyboardInput(
            eventTypeRawValue: 10,
            sourceStateID: -1,
            sourceUnixProcessID: 0
        ))
        #expect(!OnboardingTranscriptInputPolicy.isConfirmedPhysicalKeyboardInput(
            eventTypeRawValue: 10,
            sourceStateID: 99,
            sourceUnixProcessID: 0
        ))
        #expect(!OnboardingTranscriptInputPolicy.isConfirmedPhysicalKeyboardInput(
            eventTypeRawValue: 10,
            sourceStateID: 1,
            sourceUnixProcessID: 42
        ))
        #expect(!OnboardingTranscriptInputPolicy.isConfirmedPhysicalKeyboardInput(
            eventTypeRawValue: nil,
            sourceStateID: nil,
            sourceUnixProcessID: nil
        ))
        #expect(!OnboardingTranscriptInputPolicy.isConfirmedPhysicalKeyboardInput(
            eventTypeRawValue: 10,
            sourceStateID: 1,
            sourceUnixProcessID: nil
        ))
    }

    @Test func voiceSamplePresentationPublishesOnlyTheFirstNonemptyBatchPerSession() {
        var hasReceivedSamples = false
        var publicationCount = 0

        #expect(!VoiceSamplePresentationPolicy.shouldPublishReceipt(
            hasReceivedSamples: hasReceivedSamples,
            sampleCount: 0
        ))

        for _ in 0..<4_000 {
            if VoiceSamplePresentationPolicy.shouldPublishReceipt(
                hasReceivedSamples: hasReceivedSamples,
                sampleCount: 240
            ) {
                hasReceivedSamples = true
                publicationCount += 1
            }
        }

        #expect(hasReceivedSamples)
        #expect(publicationCount == 1)

        hasReceivedSamples = false
        #expect(VoiceSamplePresentationPolicy.shouldPublishReceipt(
            hasReceivedSamples: hasReceivedSamples,
            sampleCount: 240
        ))
    }

    @Test func rootViewObservesSettingsWithoutSubscribingToTheWholeBridgeModel() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicRootView.swift"),
            encoding: .utf8
        )

        #expect(source.contains("let model: BridgeAppModel"))
        #expect(!source.contains("@ObservedObject var model: BridgeAppModel"))
        #expect(source.contains("@ObservedObject private var settings: AppSettings"))
    }

    @Test func observedRemoteButtonRequestsOnlyOneRecoveryWhileBluetoothIsDisconnected() {
        #expect(!OnboardingFlowPolicy.shouldRequestRemoteReconnect(
            remoteConnected: false,
            remoteButtonObserved: false,
            recoveryRequested: false
        ))
        #expect(!OnboardingFlowPolicy.shouldRequestRemoteReconnect(
            remoteConnected: true,
            remoteButtonObserved: true,
            recoveryRequested: false
        ))
        #expect(!OnboardingFlowPolicy.shouldRequestRemoteReconnect(
            remoteConnected: false,
            remoteButtonObserved: true,
            recoveryRequested: true
        ))
        #expect(OnboardingFlowPolicy.shouldRequestRemoteReconnect(
            remoteConnected: false,
            remoteButtonObserved: true,
            recoveryRequested: false
        ))
    }

    @Test func remoteRecoveryIsWiredToButtonObservationAndCanStartMissingBluetoothBridge() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let buttonReceiveStart = try #require(viewSource.range(
            of: ".onReceive(model.$lastRemoteButtonPress.compactMap { $0 })"
        ))
        let buttonReceiveEnd = try #require(viewSource.range(
            of: ".onReceive(model.$isStreaming",
            range: buttonReceiveStart.upperBound..<viewSource.endIndex
        ))
        let buttonReceiveSource = viewSource[buttonReceiveStart.lowerBound..<buttonReceiveEnd.lowerBound]
        #expect(buttonReceiveSource.contains("handleXiaomiRemoteButton(button)"))
        let confirmedStart = try #require(viewSource.range(
            of: "private func recordConfirmedXiaomiRemoteButton("
        ))
        let confirmedEnd = try #require(viewSource.range(
            of: "private func reconcilePendingRemoteButtons()",
            range: confirmedStart.upperBound..<viewSource.endIndex
        ))
        let confirmedSource = viewSource[confirmedStart.lowerBound..<confirmedEnd.lowerBound]
        #expect(confirmedSource.contains("recoverRemoteConnectionIfNeeded()"))

        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let reconnectStart = try #require(modelSource.range(of: "func reconnect()"))
        let reconnectEnd = try #require(modelSource.range(
            of: "func openBluetoothPrivacySettings()",
            range: reconnectStart.upperBound..<modelSource.endIndex
        ))
        let reconnectSource = modelSource[reconnectStart.lowerBound..<reconnectEnd.lowerBound]
        #expect(reconnectSource.contains("guard started else { return }"))
        #expect(reconnectSource.contains("bluetoothBridges.isEmpty && discoveryBluetoothBridge == nil"))
        #expect(reconnectSource.contains("startBluetoothConnections()"))
    }

    @Test func returningFromBluetoothSettingsRefreshesDiscovery() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let activeStart = try #require(viewSource.range(
            of: "NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)"
        ))
        let activeEnd = try #require(viewSource.range(
            of: ".onReceive(model.$activeRemoteButtons)",
            range: activeStart.upperBound..<viewSource.endIndex
        ))
        let activeSource = viewSource[activeStart.lowerBound..<activeEnd.lowerBound]
        #expect(activeSource.contains("prepareSelectedControlConnection()"))

        let prepareStart = try #require(viewSource.range(
            of: "private func prepareSelectedControlConnection()"
        ))
        let prepareEnd = try #require(viewSource.range(
            of: "private func selectedControlAccepts",
            range: prepareStart.upperBound..<viewSource.endIndex
        ))
        let prepareSource = viewSource[prepareStart.lowerBound..<prepareEnd.lowerBound]
        #expect(prepareSource.contains("model.findRemoteDevices()"))
        #expect(prepareSource.contains("model.applyHIDSettings()"))

        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let refreshStart = try #require(modelSource.range(of: "func refreshRemoteDiscovery()"))
        let refreshEnd = try #require(modelSource.range(
            of: "func refreshAudioDevices()",
            range: refreshStart.upperBound..<modelSource.endIndex
        ))
        let refreshSource = modelSource[refreshStart.lowerBound..<refreshEnd.lowerBound]
        #expect(refreshSource.contains("discoveryBluetoothBridge?.refreshDiscovery()"))
        #expect(refreshSource.contains("hasBusyBluetoothTarget"))
        #expect(refreshSource.contains("cancelAutomaticDiscovery()"))
        #expect(!refreshSource.contains("discoveryBluetoothBridge?.reconnectNow()"))
    }

    @Test func returningToAudioSetupRefreshesAvailableOutputs() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let activeStart = try #require(viewSource.range(
            of: "NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)"
        ))
        let activeEnd = try #require(viewSource.range(
            of: ".onReceive(model.$activeRemoteButtons)",
            range: activeStart.upperBound..<viewSource.endIndex
        ))
        let activeSource = viewSource[activeStart.lowerBound..<activeEnd.lowerBound]
        #expect(activeSource.contains("case .audio:"))
        #expect(activeSource.contains("model.refreshAudioDevices()"))
        #expect(activeSource.contains("case .complete:"))
        #expect(activeSource.contains("prepareSelectedControlConnection()"))
    }

    @Test func remoteStepUsesUserFacingButtonGuidanceAndRoutesRecoveryToExistingRuntime() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let remoteStart = try #require(viewSource.range(of: "private var physicalRemoteContent"))
        let remoteEnd = try #require(viewSource.range(
            of: "private var audioContent",
            range: remoteStart.upperBound..<viewSource.endIndex
        ))
        let remoteSource = viewSource[remoteStart.lowerBound..<remoteEnd.lowerBound]
        #expect(!remoteSource.contains("model.hidStatus.text(using: localization)"))
        #expect(!remoteSource.contains("onboarding.remote.listener_status"))
        #expect(remoteSource.contains("OnboardingHIDBusyPolicy.warning("))
        #expect(remoteSource.contains("physicalRemotePairingGuide.title"))
        #expect(remoteSource.contains("ForEach(Array(physicalRemotePairingGuide.steps.enumerated())"))
        #expect(!remoteSource.contains("ViewThatFits(in: .horizontal)"))
        let recoveryStart = try #require(viewSource.range(of: "private func performRecovery"))
        let recoveryEnd = try #require(viewSource.range(
            of: "private func resetVoiceTestForRetry",
            range: recoveryStart.upperBound..<viewSource.endIndex
        ))
        let recoverySource = viewSource[recoveryStart.lowerBound..<recoveryEnd.lowerBound]
        #expect(recoverySource.contains("case .remoteButtonNotReady, .controlsNotConfirmed:"))
        #expect(recoverySource.contains("model.applyHIDSettings()"))
        #expect(viewSource.contains("Text(recoveryTitleText(for: failure))"))
        #expect(viewSource.contains("if failure == .remoteButtonNotReady, let hidBusyWarning"))
    }

    @Test func remoteStepCorrectsVoiceButtonMistakesWithoutWeakeningTheControlGate() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let rendererSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingScreenshotRenderer.swift"),
            encoding: .utf8
        )

        #expect(viewSource.contains("recordRemoteVoiceButtonPress()"))
        #expect(viewSource.contains("onboarding.remote.voice_button_mistake.title"))
        #expect(viewSource.contains("onboarding.remote.voice_button_mistake.detail"))
        #expect(viewSource.contains("onboarding.remote.button_waiting_detail"))
        #expect(viewSource.contains("ONBOARDING REMOTE_INPUT observed=voice"))
        #expect(viewSource.contains("ONBOARDING REMOTE_INPUT observed=control"))
        #expect(viewSource.contains("isComplete: !observedRemoteButtons.isEmpty"))
        #expect(rendererSource.contains("REMOTE_MIC_ONBOARDING_SCREENSHOT_REMOTE_INPUT"))
    }

    @Test func completionPageExplainsARegressedRuntimeCondition() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let completeStart = try #require(viewSource.range(of: "private var completeContent"))
        let completeEnd = try #require(viewSource.range(
            of: "private var rightPane",
            range: completeStart.upperBound..<viewSource.endIndex
        ))
        let completeSource = viewSource[completeStart.lowerBound..<completeEnd.lowerBound]
        #expect(completeSource.contains("if !canContinue"))
        #expect(completeSource.contains("recoveryCard(for: .completeRuntimeRegressed)"))

        let rendererSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingScreenshotRenderer.swift"),
            encoding: .utf8
        )
        #expect(rendererSource.contains("completeRuntimeReadyOverride: true"))
    }

    @Test func permissionsPageNoLongerShowsTheNextPageCheckCard() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )

        // 权限页不重复展示连接提示卡。
        let permissionsStart = try #require(viewSource.range(of: "private var permissionsContent"))
        let permissionsEnd = try #require(viewSource.range(
            of: "private var physicalRemoteContent",
            range: permissionsStart.upperBound..<viewSource.endIndex
        ))
        let permissionsSource = viewSource[permissionsStart.lowerBound..<permissionsEnd.lowerBound]
        #expect(!permissionsSource.contains("statusCard("))
    }

    @Test func audioStepOnlyOffersSupportedVirtualAudioDevices() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        let audioStart = try #require(viewSource.range(of: "private var audioContent"))
        let audioEnd = try #require(viewSource.range(
            of: "private var voiceTestContent",
            range: audioStart.upperBound..<viewSource.endIndex
        ))
        let audioSource = viewSource[audioStart.lowerBound..<audioEnd.lowerBound]

        #expect(audioSource.contains("ForEach(supportedAudioDevices"))
        #expect(!audioSource.contains("ForEach(model.audioDevices"))
        #expect(!audioSource.contains("Picker("))
        #expect(audioSource.contains("showsStandaloneRecovery"))
        #expect(audioSource.contains("if !showsStandaloneRecovery {"))
        #expect(audioSource.contains("settings.selectedAudioDeviceUID = device.uid"))
        #expect(audioSource.contains("model.prepareOnboardingAudioOutput(reason: \"onboarding_audio_device_selected\")"))
        #expect(viewSource.contains("OnboardingAudioSelectionPolicy.isSupportedDevice"))
    }

    /// 音频页不能要求用户先点重试才配置输出。进入页面、设备枚举完成和重新回到前台
    /// 都要主动准备；离开页面必须解除临时租约，避免把没有语音来源的引擎长期保留。
    @Test func onboardingAudioStepPreparesAndReleasesTheTemporaryOutputLease() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )

        #expect(viewSource.contains("model.prepareOnboardingAudioOutput(reason: \"onboarding_audio_entered\")"))
        #expect(viewSource.contains("model.prepareOnboardingAudioOutput(reason: \"onboarding_audio_devices_refreshed\")"))
        #expect(viewSource.contains("model.prepareOnboardingAudioOutput(reason: \"onboarding_audio_became_active\")"))
        #expect(viewSource.contains("model.prepareOnboardingAudioOutput(reason: \"onboarding_audio_device_selected\")"))
        #expect(viewSource.contains("model.prepareOnboardingAudioOutput(reason: \"onboarding_recovery\")"))
        #expect(viewSource.contains("model.endOnboardingAudioPreparation(reason: \"onboarding_step_\\(step.rawValue)\")"))
        #expect(viewSource.contains("model.endOnboardingAudioPreparation(reason: \"onboarding_view_disappeared\")"))
        #expect(!viewSource.contains("model.applyAudioSettings(reason: \"onboarding_recovery\")"))
    }

    @Test func onlyClickMicAndBlackHoleCanSatisfyTheAudioSelectionGate() {
        #expect(OnboardingAudioSelectionPolicy.isSupportedDevice(uid: VirtualMicrophonePolicy.deviceUID, name: "ClickMic"))
        #expect(OnboardingAudioSelectionPolicy.isSupportedDevice(
            uid: VirtualMicrophonePolicy.deviceUID,
            name: "ClickMic"
        ))
        #expect(OnboardingAudioSelectionPolicy.isSupportedDevice(
            uid: "BlackHole2ch_UID",
            name: "BlackHole 2ch"
        ))
        #expect(!OnboardingAudioSelectionPolicy.isSupportedDevice(
            uid: "Beosound_UID",
            name: "Beosound A1 2nd Gen"
        ))
        #expect(!OnboardingAudioSelectionPolicy.isSupportedDevice(
            uid: "BuiltInOutputDevice",
            name: "MacBook Pro Speakers"
        ))

        let availableSupportedUIDs = [VirtualMicrophonePolicy.deviceUID, "BlackHole2ch_UID"]
        #expect(OnboardingAudioSelectionPolicy.isSupportedDeviceSelected(
            selectedUID: VirtualMicrophonePolicy.deviceUID,
            availableSupportedUIDs: availableSupportedUIDs
        ))
        #expect(OnboardingAudioSelectionPolicy.isSupportedDeviceSelected(
            selectedUID: "BlackHole2ch_UID",
            availableSupportedUIDs: availableSupportedUIDs
        ))
        #expect(!OnboardingAudioSelectionPolicy.isSupportedDeviceSelected(
            selectedUID: "Beosound_UID",
            availableSupportedUIDs: availableSupportedUIDs
        ))
        #expect(!OnboardingAudioSelectionPolicy.isSupportedDeviceSelected(
            selectedUID: "",
            availableSupportedUIDs: availableSupportedUIDs
        ))
        #expect(!OnboardingAudioSelectionPolicy.isSupportedDeviceSelected(
            selectedUID: VirtualMicrophonePolicy.deviceUID,
            availableSupportedUIDs: ["BlackHole2ch_UID"]
        ))
    }

    @Test func progressVoiceToolAndCompletionPersistAcrossLaunches() throws {
        let suiteName = "RemoteMicTests.Onboarding.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(!settings.isOnboardingComplete)
        #expect(settings.onboardingStep == .welcome)
        #expect(settings.onboardingVoiceTool == .unselected)
        #expect(settings.onboardingRemoteAvailability == .unselected)
        #expect(settings.onboardingControlMethod == .unselected)

        settings.setOnboardingVoiceTool(.other)
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingStep(.audio)

        let resumed = AppSettings(defaults: defaults)
        #expect(resumed.onboardingStep == .audio)
        #expect(resumed.onboardingVoiceTool == .other)
        #expect(resumed.onboardingRemoteAvailability == .hasRemote)
        #expect(resumed.onboardingControlMethod == .physicalRemote)
        #expect(!resumed.isOnboardingComplete)

        resumed.completeOnboarding()
        let completed = AppSettings(defaults: defaults)
        #expect(completed.isOnboardingComplete)
        #expect(completed.onboardingCompletedVersion == AppSettings.currentOnboardingVersion)
        #expect(completed.onboardingStep == .complete)
        #expect(completed.onboardingVoiceTool == .other)
        #expect(completed.onboardingRemoteAvailability == .hasRemote)
        #expect(completed.onboardingControlMethod == .physicalRemote)

        completed.selectedAudioDeviceUID = "BlackHole2ch_UID"
        completed.customMappingEnabled = true
        completed.showDockIcon = false
        completed.openMainWindowAtLaunch = false
        completed.setAction(.escape, for: .ok)

        completed.restartOnboarding()
        let restarted = AppSettings(defaults: defaults)
        #expect(!restarted.isOnboardingComplete)
        #expect(restarted.onboardingStep == .welcome)
        #expect(restarted.onboardingVoiceTool == .unselected)
        #expect(restarted.onboardingRemoteAvailability == .unselected)
        #expect(restarted.onboardingControlMethod == .unselected)
        #expect(restarted.selectedAudioDeviceUID == "BlackHole2ch_UID")
        #expect(restarted.customMappingEnabled)
        #expect(!restarted.showDockIcon)
        #expect(!restarted.openMainWindowAtLaunch)
        #expect(restarted.action(for: .ok) == .escape)
    }

    /// The keys and values that version 1.0.0 stores, one of which is no longer read.
    @Test func setupInterruptedInVersion100ResumesOnTheSamePage() throws {
        for preference in [nil, "documented_default", "learn_current"] {
            for step in OnboardingStep.allCases {
                let suiteName = "RemoteMicTests.Onboarding.Version100.\(UUID().uuidString)"
                let defaults = try #require(TestUserDefaults(suiteName: suiteName))
                defer { defaults.removePersistentDomain(forName: suiteName) }
                defaults.set(step.rawValue, forKey: "onboarding.step")
                defaults.set("has_remote", forKey: "onboarding.remoteAvailability")
                defaults.set("physical_remote", forKey: "onboarding.controlMethod")
                defaults.set("xiaomi_remote", forKey: "onboarding.controlSource")
                defaults.set("rc001", forKey: "onboarding.xiaomiRemoteModel")
                defaults.set("typeless", forKey: "onboarding.voiceTool")
                defaults.set("hold", forKey: "onboarding.preferredGesture")
                defaults.set(preference, forKey: "onboarding.voiceBindingPreference")

                let settings = AppSettings(defaults: defaults)
                #expect(settings.onboardingStep == step)
                #expect(!settings.isOnboardingComplete)
                #expect(settings.onboardingRemoteAvailability == .hasRemote)
                #expect(settings.onboardingControlMethod == .physicalRemote)
                #expect(settings.onboardingControlSource == .xiaomiRemote)
                #expect(settings.onboardingXiaomiRemoteModel == .rc001)
                #expect(settings.onboardingVoiceTool == .typeless)
                #expect(settings.onboardingPreferredGesture == .hold)
                #expect(settings.corruptedSettingKeys.isEmpty)
            }
        }
    }

    @Test func rerunInterruptedInVersion100CanStillBeClosed() throws {
        let suiteName = "RemoteMicTests.Onboarding.Version100Rerun.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(OnboardingStep.audio.rawValue, forKey: "onboarding.step")
        defaults.set(Data("""
        {"completedVersion":1,"step":"complete","remoteAvailability":"has_remote",
         "controlMethod":"physical_remote","controlSource":"xiaomi_remote","xiaomiRemoteModel":"rc001",
         "voiceTool":"vokie","voiceBindingPreference":"learn_current","preferredGesture":"hold",
         "verifiedVoiceBinding":{"tool":"vokie","shortcut":"right_command","gestureMode":"hold",
          "source":"user_learned","validationState":"verified","verifiedAt":1},
         "voiceKeyMode":"right_command","voiceFnTapModeEnabled":false,
         "selectedAudioDeviceUID":"BlackHole2ch_UID","outputVolumePercent":150,
         "customMappingEnabled":true,"returnDestination":"connection","voiceInputTool":"vokie",
         "automaticInputSourceSwitchEnabled":false,"automaticInputSourceTargetID":"",
         "restorePreviousInputSourceEnabled":true}
        """.utf8), forKey: "onboarding.rerunSnapshot")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.onboardingStep == .audio)
        #expect(settings.corruptedSettingKeys.isEmpty)
        #expect(settings.cancelOnboardingRerun())
        #expect(settings.isOnboardingComplete)
        #expect(settings.onboardingStep == .complete)
        #expect(settings.onboardingVoiceTool == .vokie)
        #expect(settings.onboardingXiaomiRemoteModel == .rc001)
        #expect(settings.onboardingPreferredGesture == .hold)
        #expect(settings.verifiedVoiceToolBinding?.source == .userLearned)
        #expect(settings.verifiedVoiceToolBinding?.shortcut == .rightCommand)
        #expect(settings.voiceKeyMode == .rightCommand)
        #expect(settings.selectedAudioDeviceUID == "BlackHole2ch_UID")
        #expect(settings.outputVolumePercent == 150)
        #expect(settings.lastOnboardingExitDestination == .connection)
    }

    @Test func onboardingPairingPlanControlsFnTapWithoutToolSelectionSideEffects() throws {
        let suiteName = "RemoteMicTests.OnboardingFnTap.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.setOnboardingVoiceTool(.typeless)
        #expect(!settings.voiceFnTapModeEnabled)

        let resumed = AppSettings(defaults: defaults)
        #expect(!resumed.voiceFnTapModeEnabled)

        resumed.setOnboardingControlSource(.xiaomiRemote)
        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .typeless,
            controlSource: .xiaomiRemote
        ))
        resumed.beginOnboardingVoiceTrial(plan)
        #expect(resumed.voiceFnTapModeEnabled)

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        #expect(viewSource.contains("settings.beginOnboardingVoiceTrial(plan)"))
        #expect(viewSource.contains("model.setVoiceFnTapModeEnabled(plan.fnTapModeEnabled)"))
    }

    @Test func newAndResumedFlowsRemainRequired() throws {
        let freshSuiteName = "RemoteMicTests.Onboarding.Fresh.\(UUID().uuidString)"
        let freshDefaults = try #require(TestUserDefaults(suiteName: freshSuiteName))
        defer { freshDefaults.removePersistentDomain(forName: freshSuiteName) }

        let firstFreshLaunch = AppSettings(defaults: freshDefaults)
        #expect(!firstFreshLaunch.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "102"
        ))
        #expect(!firstFreshLaunch.isOnboardingComplete)

        let secondFreshLaunch = AppSettings(defaults: freshDefaults)
        #expect(secondFreshLaunch.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "103"
        ))
        #expect(!secondFreshLaunch.isOnboardingComplete)
        #expect(secondFreshLaunch.onboardingStep == .welcome)

        let resumedSuiteName = "RemoteMicTests.Onboarding.Resumed.\(UUID().uuidString)"
        let resumedDefaults = try #require(TestUserDefaults(suiteName: resumedSuiteName))
        defer { resumedDefaults.removePersistentDomain(forName: resumedSuiteName) }
        resumedDefaults.set("101", forKey: "launch.lastLaunchedBuild")
        resumedDefaults.set(OnboardingStep.audio.rawValue, forKey: "onboarding.step")
        resumedDefaults.set(OnboardingVoiceTool.typeless.rawValue, forKey: "onboarding.voiceTool")

        let resumedSettings = AppSettings(defaults: resumedDefaults)
        #expect(resumedSettings.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "102"
        ))
        #expect(!resumedSettings.isOnboardingComplete)
        #expect(resumedSettings.onboardingStep == .audio)
        #expect(resumedSettings.onboardingVoiceTool == .typeless)
        #expect(resumedSettings.onboardingRemoteAvailability == .hasRemote)
        #expect(resumedSettings.onboardingControlMethod == .physicalRemote)

        resumedSettings.completeOnboarding()
        resumedSettings.restartOnboarding()
        let restartedSettings = AppSettings(defaults: resumedDefaults)
        _ = restartedSettings.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "103"
        )
        #expect(!restartedSettings.isOnboardingComplete)
        #expect(restartedSettings.onboardingStep == .welcome)
    }

    @Test func incompleteFlowAlwaysShowsItsWindowAndDelaysRuntimeUntilSetup() {
        #expect(OnboardingLaunchPolicy.shouldShowMainWindow(
            isComplete: false,
            completedUpdate: false,
            openMainWindowAtLaunch: false
        ))
        #expect(!OnboardingLaunchPolicy.shouldStartRuntime(
            isComplete: false,
            step: .welcome
        ))
        #expect(OnboardingLaunchPolicy.shouldStartRuntime(
            isComplete: false,
            step: .voiceTool
        ))
        #expect(!OnboardingLaunchPolicy.shouldStartRuntime(
            isComplete: false,
            step: .remoteAvailability
        ))
        #expect(OnboardingLaunchPolicy.shouldStartRuntime(
            isComplete: false,
            step: .permissions
        ))
        #expect(OnboardingLaunchPolicy.shouldStartRuntime(
            isComplete: true,
            step: .welcome
        ))
        #expect(!OnboardingLaunchPolicy.shouldShowMainWindow(
            isComplete: true,
            completedUpdate: false,
            openMainWindowAtLaunch: false
        ))
    }

    @Test func completedUpdateOpensPermissionRepairOnlyWhenARequiredPermissionIsMissing() throws {
        #expect(CompletedUpdatePermissionRepairPolicy.shouldOpenPermissions(
            isOnboardingComplete: true,
            completedUpdate: true,
            bluetoothGranted: false,
            inputMonitoringGranted: true,
            accessibilityGranted: true
        ))
        #expect(CompletedUpdatePermissionRepairPolicy.shouldOpenPermissions(
            isOnboardingComplete: true,
            completedUpdate: true,
            bluetoothGranted: true,
            inputMonitoringGranted: false,
            accessibilityGranted: true
        ))
        #expect(CompletedUpdatePermissionRepairPolicy.shouldOpenPermissions(
            isOnboardingComplete: true,
            completedUpdate: true,
            bluetoothGranted: true,
            inputMonitoringGranted: true,
            accessibilityGranted: false
        ))
        #expect(!CompletedUpdatePermissionRepairPolicy.shouldOpenPermissions(
            isOnboardingComplete: true,
            completedUpdate: true,
            bluetoothGranted: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true
        ))
        #expect(!CompletedUpdatePermissionRepairPolicy.shouldOpenPermissions(
            isOnboardingComplete: true,
            completedUpdate: false,
            bluetoothGranted: false,
            inputMonitoringGranted: false,
            accessibilityGranted: false
        ))
        #expect(!CompletedUpdatePermissionRepairPolicy.shouldOpenPermissions(
            isOnboardingComplete: false,
            completedUpdate: true,
            bluetoothGranted: false,
            inputMonitoringGranted: false,
            accessibilityGranted: false
        ))

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        let rootViewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicRootView.swift"),
            encoding: .utf8
        )
        #expect(appSource.contains("showSettingsWindow(initialSection: .about)"))
        #expect(appSource.contains("UPDATE PERMISSION_REPAIR"))
        #expect(rootViewSource.contains("initialSection: returnedSettingsSection"))
        #expect(rootViewSource.contains("return initialSettingsSection"))
    }

    @Test func firstUseFailuresPointToTheExactRecoveryStep() {
        var capabilities = OnboardingCapabilities()
        var context = FirstUseDiagnosticContext(
            step: .permissions,
            capabilities: capabilities,
            hasSelectedAudioUID: false
        )
        #expect(context.failureReason == .bluetoothPermissionDenied)
        capabilities.bluetoothGranted = true
        context = FirstUseDiagnosticContext(
            step: .permissions,
            capabilities: capabilities,
            hasSelectedAudioUID: false
        )
        #expect(context.failureReason == .inputMonitoringPermissionDenied)

        capabilities.inputMonitoringGranted = true
        capabilities.accessibilityGranted = true
        capabilities.remoteConnected = true
        capabilities.remoteButtonObserved = true
        context = FirstUseDiagnosticContext(
            step: .audio,
            capabilities: capabilities,
            hasSelectedAudioUID: true
        )
        #expect(context.failureReason == .audioSelectedDeviceMissing)

        capabilities.voiceSessionStarted = true
        capabilities.voiceSamplesReceived = true
        capabilities.voiceSessionEnded = true
        capabilities.transcriptionAppeared = true
        capabilities.manualTranscriptInputObserved = true
        context = FirstUseDiagnosticContext(
            step: .voiceTest,
            capabilities: capabilities,
            hasSelectedAudioUID: true,
            voiceAttempt: FirstUseVoiceAttemptDiagnostic(phase: .failed, result: .manualInput)
        )
        #expect(context.failureReason == .voiceManualInput)

        capabilities.audioOutputSelected = true
        capabilities.audioReady = true
        capabilities.manualTranscriptInputObserved = false
        #expect(OnboardingFlowPolicy.recoveryStep(capabilities: capabilities) == nil)

        capabilities.remoteConnected = false
        #expect(OnboardingFlowPolicy.recoveryStep(capabilities: capabilities) == .remote)
    }

    @Test func voiceAttemptUsesOneTerminalCauseAfterTheSessionEnds() {
        #expect(FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: true,
            transcriptionAppeared: true,
            triggerReady: true,
            focusReadyAtDeadline: true,
            audioDeliveryResult: .deliveredToSelectedDevice,
            finalObservation: true
        ) == .passed)
        #expect(FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: false,
            transcriptionAppeared: false,
            triggerReady: true,
            focusReadyAtDeadline: true,
            audioDeliveryResult: .noSamples,
            finalObservation: true
        ) == .noSamples)
        #expect(FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: true,
            transcriptionAppeared: false,
            triggerReady: false,
            focusReadyAtDeadline: true,
            audioDeliveryResult: .deliveredToSelectedDevice,
            finalObservation: true
        ) == .inputTargetNotReady)
        #expect(FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: true,
            transcriptionAppeared: false,
            triggerReady: true,
            focusReadyAtDeadline: false,
            audioDeliveryResult: .deliveredToSelectedDevice,
            finalObservation: true
        ) == .inputTargetFocusLost)
        #expect(FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: true,
            transcriptionAppeared: false,
            triggerReady: true,
            focusReadyAtDeadline: true,
            audioDeliveryResult: .enqueueFailed,
            finalObservation: true
        ) == .audioDeliveryFailed)
        #expect(FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: true,
            transcriptionAppeared: false,
            triggerReady: true,
            focusReadyAtDeadline: true,
            audioDeliveryResult: .deliveredToSelectedDevice,
            finalObservation: true
        ) == .externalToolNoCommit)
        #expect(FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: true,
            transcriptionAppeared: false,
            triggerReady: true,
            focusReadyAtDeadline: true,
            audioDeliveryResult: .playbackPending,
            finalObservation: false
        ) == .externalToolNoCommit)
        #expect(FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: true,
            transcriptionAppeared: false,
            triggerReady: true,
            focusReadyAtDeadline: true,
            audioDeliveryResult: .playbackPending,
            finalObservation: true
        ) == .audioDeliveryFailed)
    }

    @Test func voiceTranscriptDeadlineAllowsSlowTypelessTranscription() throws {
        #expect(FirstUseVoiceAttemptPolicy.transcriptDeadlineSeconds >= 10)
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )
        #expect(viewSource.contains(
            "DispatchQueue.main.asyncAfter(deadline: .now() + FirstUseVoiceAttemptPolicy.transcriptDeadlineSeconds)"
        ))
        #expect(!viewSource.contains("DispatchQueue.main.asyncAfter(deadline: .now() + 3)"))
    }

    @Test func voiceAttemptIntermediatePhasesAreNotFailures() {
        let capabilities = OnboardingCapabilities(
            voiceSessionStarted: true,
            voiceSamplesReceived: true
        )
        var attempt = FirstUseVoiceAttemptDiagnostic(
            attemptID: 1,
            phase: .recording,
            triggerPath: UsageEventSource.bluetoothRemote.rawValue,
            triggerReady: true,
            editorMounted: true,
            windowKeyAtStart: true,
            firstResponderAtStart: true
        )
        var context = FirstUseDiagnosticContext(
            step: .voiceTest,
            capabilities: capabilities,
            hasSelectedAudioUID: true,
            voiceAttempt: attempt
        )
        #expect(context.failureReason == nil)

        attempt.phase = .awaitingTranscript
        context = FirstUseDiagnosticContext(
            step: .voiceTest,
            capabilities: capabilities,
            hasSelectedAudioUID: true,
            voiceAttempt: attempt
        )
        #expect(context.failureReason == nil)

        attempt.phase = .failed
        attempt.result = .externalToolNoCommit
        context = FirstUseDiagnosticContext(
            step: .voiceTest,
            capabilities: capabilities,
            hasSelectedAudioUID: true,
            voiceAttempt: attempt
        )
        #expect(context.failureReason == .voiceExternalToolNoCommit)
    }

    @Test func recoveredTransientFocusLossDoesNotOverrideTheExternalToolBoundary() {
        let result = FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: true,
            transcriptionAppeared: false,
            triggerReady: true,
            focusReadyAtDeadline: true,
            audioDeliveryResult: .deliveredToSelectedDevice,
            finalObservation: true
        )
        var attempt = FirstUseVoiceAttemptDiagnostic(
            phase: .failed,
            focusLost: true,
            focusLossCount: 1,
            focusRecovered: true,
            focusReadyAtDeadline: true,
            externalToolVoiceKeyUserConfirmed: true,
            externalToolMicrophoneUserConfirmed: true,
            result: result
        )
        attempt.audioDelivery = deliveredAudioDiagnostic()

        #expect(result == .externalToolNoCommit)
        #expect(attempt.probableCause == "external_tool_no_commit")
        #expect(!attempt.probableCauseConfirmed)
    }

    @Test func focusStillMissingAtTheDeadlineIsAConfirmedAppFailure() {
        let result = FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: true,
            transcriptionAppeared: false,
            triggerReady: true,
            focusReadyAtDeadline: false,
            audioDeliveryResult: .deliveredToSelectedDevice,
            finalObservation: true
        )

        #expect(result == .inputTargetFocusLost)
        #expect(FirstUseVoiceAttemptDiagnostic(
            phase: .failed,
            focusReadyAtDeadline: false,
            result: result
        ).probableCauseConfirmed)
    }

    @Test func unconfirmedExternalMicrophoneIsReportedAsAnUnverifiedNextCheck() {
        var attempt = FirstUseVoiceAttemptDiagnostic(
            phase: .failed,
            focusReadyAtDeadline: true,
            externalToolVoiceKeyUserConfirmed: true,
            externalToolMicrophoneUserConfirmed: false,
            result: .externalToolNoCommit
        )
        attempt.audioDelivery = deliveredAudioDiagnostic()

        #expect(attempt.probableCause == "external_tool_microphone_not_confirmed")
        #expect(!attempt.probableCauseConfirmed)
        #expect(attempt.result.diagnosticBoundary == "external_tool_internal_state_unavailable")
    }

    @Test func unconfirmedExternalVoiceKeyIsReportedBeforeOtherExternalChecks() {
        var attempt = FirstUseVoiceAttemptDiagnostic(
            phase: .failed,
            focusReadyAtDeadline: true,
            externalToolVoiceKeyUserConfirmed: false,
            externalToolMicrophoneUserConfirmed: false,
            result: .externalToolNoCommit
        )
        attempt.audioDelivery = deliveredAudioDiagnostic()

        #expect(attempt.probableCause == "external_tool_voice_key_not_confirmed")
        #expect(!attempt.probableCauseConfirmed)
    }

    @Test func voiceTestUsesNativeFirstResponderAsTheFocusFact() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )

        #expect(viewSource.contains("struct OnboardingTranscriptEditor: NSViewRepresentable"))
        #expect(viewSource.contains("window.makeFirstResponder(textView)"))
        #expect(viewSource.contains("window?.firstResponder === textView"))
        #expect(!viewSource.contains("@FocusState private var transcriptFocused"))
    }

    @Test func firstUseEventsDeduplicatePollingAndKeepExplicitRetries() throws {
        let suiteName = "RemoteMicTests.Onboarding.Diagnostics.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        settings.recordFirstUseEvent(.entered, step: .permissions, at: now)
        settings.recordFirstUseEvent(
            .blocked,
            step: .permissions,
            failureReason: .bluetoothPermissionDenied,
            at: now.addingTimeInterval(1)
        )
        settings.recordFirstUseEvent(
            .blocked,
            step: .permissions,
            failureReason: .bluetoothPermissionDenied,
            at: now.addingTimeInterval(2)
        )
        settings.recordFirstUseEvent(
            .retry,
            step: .permissions,
            failureReason: .bluetoothPermissionDenied,
            at: now.addingTimeInterval(3)
        )
        settings.recordFirstUseEvent(
            .retry,
            step: .permissions,
            failureReason: .bluetoothPermissionDenied,
            at: now.addingTimeInterval(4)
        )

        #expect(settings.firstUseEvents.count == 4)
        #expect(settings.firstUseEvents.last?.elapsedMilliseconds == 4_000)
    }

    @Test func firstUseEventsPersistVoiceAttemptIdentityAndDecodeLegacyEvents() throws {
        let suiteName = "RemoteMicTests.Onboarding.VoiceDiagnostics.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        settings.recordFirstUseEvent(
            .blocked,
            step: .voiceTest,
            failureReason: .voiceExternalToolNoCommit,
            voiceAttemptID: 3,
            voiceResult: .externalToolNoCommit
        )
        #expect(settings.firstUseEvents.last?.voiceAttemptID == 3)
        #expect(settings.firstUseEvents.last?.voiceResult == .externalToolNoCommit)

        let legacyData = Data("""
        [{"timestamp":0,"kind":"entered","step":"voiceTest","elapsedMilliseconds":0,"failureReason":null}]
        """.utf8)
        let legacyEvents = try JSONDecoder().decode([FirstUseEvent].self, from: legacyData)
        #expect(legacyEvents.first?.voiceAttemptID == nil)
        #expect(legacyEvents.first?.voiceResult == nil)
    }

    @Test func firstUseEventsHaveStableRuntimeLogMessages() {
        let event = FirstUseEvent(
            timestamp: Date(timeIntervalSinceReferenceDate: 0),
            kind: .blocked,
            step: .voiceTest,
            elapsedMilliseconds: 1_234,
            failureReason: .voiceExternalToolNoCommit,
            voiceAttemptID: 7,
            voiceResult: .externalToolNoCommit
        )

        #expect(event.runtimeLogMessage ==
            "ONBOARDING EVENT kind=blocked step=voiceTest elapsed_ms=1234 " +
                "failure=voice.external_tool_no_commit attempt=7 voice_result=external_tool_no_commit"
        )
    }

    @Test func diagnosticSummaryContainsOnlyNormalizedState() {
        let capabilities = OnboardingCapabilities(
            bluetoothGranted: true,
            inputMonitoringGranted: false,
            accessibilityGranted: false,
            remoteConnected: false,
            remoteButtonObserved: false,
            audioReady: false,
            audioOutputSelected: false,
            voiceSessionStarted: false,
            voiceSamplesReceived: false,
            voiceSessionEnded: false,
            transcriptionAppeared: false,
            testedRemoteButtonCount: 0
        )
        let snapshot = FirstUseDiagnosticSnapshot(
            appVersion: "1.2.3",
            appBuild: "45",
            systemMajorVersion: 14,
            architecture: "arm64",
            voiceTool: .typeless,
            voiceKeyMode: .function,
            voiceFnTapModeEnabled: true,
            context: FirstUseDiagnosticContext(
                step: .permissions,
                capabilities: capabilities,
                hasSelectedAudioUID: false,
                remoteInput: FirstUseRemoteInputDiagnostic(
                    voiceButtonPressCount: 2,
                    controlButtonObservationCount: 0,
                    lastInputKind: .voice
                )
            ),
            voiceAttempt: FirstUseVoiceAttemptDiagnostic(
                attemptID: 2,
                phase: .failed,
                triggerPath: UsageEventSource.bluetoothRemote.rawValue,
                triggerReady: true,
                editorMounted: true,
                windowKeyAtStart: true,
                firstResponderAtStart: true,
                firstResponderAtEnd: true,
                firstSampleLatencyMilliseconds: 24,
                sessionDurationMilliseconds: 1_500,
                transcriptWaitMilliseconds: 3_000,
                externalToolVoiceKeyUserConfirmed: true,
                externalToolExpectedVoiceKey: "fn_tap",
                result: .externalToolNoCommit
            ),
            bluetoothStatus: "connection.status.searching",
            buttonStatus: "button_mapping.status.disabled",
            audioStatus: "audio.output.none_selected",
            events: [],
            appLanguage: "zh-Hans",
            controlSource: .xiaomiRemote,
            voiceBinding: VoiceToolUserBinding(
                tool: .typeless,
                shortcut: .function,
                gestureMode: .toggle,
                source: .documentedDefault,
                validationState: .staged,
                    verifiedAt: nil
            )
        )

        let text = snapshot.redactedText
        #expect(text.contains("failure=permission.input_monitoring_denied"))
        #expect(text.contains("voice_attempt=2"))
        #expect(text.contains("diagnostic_schema=3"))
        #expect(text.contains("app_version=1.2.3"))
        #expect(text.contains("app_build=45"))
        #expect(text.contains("onboarding_voice_key_policy=profile_or_user_binding"))
        #expect(text.contains("voice_fn_tap_mode_enabled=true"))
        #expect(text.contains("voice_key_policy_compliant=true"))
        #expect(text.contains("control_source=xiaomi_remote"))
        #expect(text.contains("voice_gesture=toggle"))
        #expect(text.contains("voice_binding_source=documented_default"))
        #expect(text.contains("voice_binding_validation=staged"))
        #expect(text.contains("remote_voice_button_press_count=2"))
        #expect(text.contains("remote_control_button_observation_count=0"))
        #expect(text.contains("remote_last_input_kind=voice"))
        #expect(text.contains("remote_voice_button_mistake_detected=true"))
        #expect(text.contains("macos_version="))
        #expect(text.contains("macos_build="))
        #expect(text.contains("app_language=zh-Hans"))
        #expect(text.contains("voice_terminal_result=external_tool_no_commit"))
        #expect(text.contains("voice_probable_cause_confirmed=false"))
        #expect(text.contains("voice_external_tool_voice_key_observable=false"))
        #expect(text.contains("voice_external_tool_voice_key_user_confirmed=true"))
        #expect(text.contains("voice_external_tool_expected_voice_key=fn_tap"))
        #expect(text.contains("voice_external_tool_microphone_observable=false"))
        #expect(text.contains("voice_external_tool_expected_microphone=unavailable"))
        #expect(text.contains("voice_external_tool_next_checks=trigger_matches_binding"))
        #expect(text.contains("voice_audio_delivery_result=unavailable"))
        #expect(text.contains("voice_focus_ready_at_deadline=unknown"))
        #expect(text.contains("voice_first_sample_latency_ms=24"))
        #expect(text.contains("voice_diagnostic_boundary=external_tool_internal_state_unavailable"))
        #expect(!text.contains("/Users/"))
        #expect(!text.contains("UUID"))
        #expect(!text.contains("巧麦已经连接成功"))
    }

    @Test @MainActor func offscreenOnboardingRegistersAndDrivesEveryInteractiveControl() throws {
        func invoke(_ id: String, on fixture: OnboardingOffscreenFixture) {
            #expect(fixture.probe.actions[id] != nil, "missing action: \(id)")
            fixture.probe.invoke(id)
            #expect(fixture.probe.invokedActions.last == id)
        }

        func invokeIfPresent(_ id: String, on fixture: OnboardingOffscreenFixture) {
            guard fixture.probe.actions[id] != nil else { return }
            invoke(id, on: fixture)
        }

        let welcome = try OnboardingOffscreenFixture(step: .welcome)
        defer { welcome.close() }
        #expect(Set(welcome.probe.actions.keys) == ["continue"])
        invoke("continue", on: welcome)
        #expect(welcome.settings.onboardingStep == .remoteAvailability)

        let voiceTool = try OnboardingOffscreenFixture(
            step: .voiceTool,
            voiceTool: .other,
            systemFunctionKeyAvailable: false,
            initialInputMethodGuideStep: 2,
            controlSource: .xiaomiRemote,
            voiceToolAvailability: [
                .typeless: .available,
                .vokie: .available,
                .other: .unknown,
            ]
        )
        defer { voiceTool.close() }
        #expect(voiceTool.probe.actions.keys.contains("back"))
        for id in ["continue"] {
            #expect(voiceTool.probe.actions.keys.contains(id), "missing voice-tool action: \(id)")
        }
        for index in 0...3 {
            #expect(voiceTool.probe.actions.keys.contains("input-guide.\(index)"))
        }
        #expect(voiceTool.probe.actions.keys.contains("keyboard-settings.open"))
        invoke("keyboard-settings.open", on: voiceTool)
        #expect(voiceTool.probe.openedURLs.last?.absoluteString ==
            "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
        #expect(voiceTool.probe.actions.keys.contains("voice-tool.auto-switch"))
        #expect(voiceTool.probe.actions.keys.contains("voice-tool.auto-target"))
        #expect(voiceTool.settings.automaticInputSourceSwitchEnabled)
        #expect(voiceTool.settings.automaticInputSourceTargetID == "com.example.input.doubao")
        #expect(voiceTool.probe.toggleValues["voice-tool.auto-restore"] == true)
        invoke("voice-tool.auto-switch", on: voiceTool)
        voiceTool.settleLayout()
        #expect(!voiceTool.settings.automaticInputSourceSwitchEnabled)
        voiceTool.model.setAutomaticInputSourceTargetID(nil)
        voiceTool.settleLayout()
        invoke("voice-tool.auto-switch", on: voiceTool)
        voiceTool.settleLayout()
        #expect(voiceTool.settings.automaticInputSourceSwitchEnabled)
        #expect(voiceTool.settings.automaticInputSourceTargetID == "com.example.input.doubao")
        #expect(voiceTool.probe.actions.keys.contains("voice-tool.auto-target"))
        invoke("voice-tool.auto-target", on: voiceTool)
        voiceTool.settleLayout()
        invoke("voice-tool.auto-source.0", on: voiceTool)
        voiceTool.settleLayout()
        #expect(voiceTool.settings.automaticInputSourceTargetID == "com.apple.keylayout.ABC")
        invoke("voice-tool.auto-restore", on: voiceTool)
        voiceTool.settleLayout()
        #expect(!voiceTool.settings.restorePreviousInputSourceEnabled)
        invoke("voice-tool.auto-switch", on: voiceTool)
        voiceTool.settleLayout()
        #expect(!voiceTool.settings.automaticInputSourceSwitchEnabled)
        for tool in [OnboardingVoiceTool.vokie, .typeless, .other] {
            let id = "voice-tool.\(tool.rawValue)"
            invoke(id, on: voiceTool)
            voiceTool.settleLayout()
            #expect(voiceTool.settings.onboardingVoiceTool == tool)
            #expect(!voiceTool.settings.voiceFnTapModeEnabled)
        }
        invoke("voice-tool.typeless", on: voiceTool)
        voiceTool.settleLayout()
        invoke("continue", on: voiceTool)
        #expect(voiceTool.settings.onboardingStep == .voiceTool)
        for index in 0...3 {
            invoke("input-guide.\(index)", on: voiceTool)
        }
        invoke("continue", on: voiceTool)
        #expect(voiceTool.settings.onboardingStep == .voiceTest)
        invoke("back", on: voiceTool)

        let remoteSource = try OnboardingOffscreenFixture(
            step: .remoteAvailability,
            voiceTool: .other,
            controlSource: .unselected
        )
        defer { remoteSource.close() }
        for model in OnboardingXiaomiRemoteModel.allCases {
            invoke("control-source.xiaomi_remote.\(model.rawValue)", on: remoteSource)
            #expect(remoteSource.settings.onboardingControlSource == .xiaomiRemote)
            #expect(remoteSource.settings.onboardingXiaomiRemoteModel == model)
        }
        invoke("control-source.xiaomi_remote.rc001", on: remoteSource)
        invoke("continue", on: remoteSource)
        invoke("back", on: remoteSource)

        let vokieSource = try OnboardingOffscreenFixture(
            step: .voiceTool,
            voiceTool: .vokie,
            controlSource: .xiaomiRemote
        )
        defer { vokieSource.close() }
        #expect(vokieSource.probe.actions["voice-tool.vokie.website"] != nil)
        #expect(vokieSource.probe.actions["voice-tool.auto-switch"] == nil)
        invoke("voice-tool.vokie.website", on: vokieSource)
        #expect(vokieSource.probe.openedURLs.last == AppLinks.vokieWebsite)
        #expect(AppLinks.vokieWebsite.query == nil)
        for index in 0...3 {
            #expect(vokieSource.probe.actions.keys.contains("input-guide.\(index)"))
        }
        let permissions = try OnboardingOffscreenFixture(
            step: .permissions,
            remoteAvailability: .hasRemote,
            controlMethod: .physicalRemote,
            voiceTool: .other
        )
        defer { permissions.close() }
        for id in [
            "permission.bluetooth", "permission.input-monitoring", "permission.accessibility",
            "continue",
        ] {
            #expect(permissions.probe.actions.keys.contains(id), "missing permission action: \(id)")
        }
        invoke("permission.bluetooth", on: permissions)
        invoke("permission.input-monitoring", on: permissions)
        invoke("permission.accessibility", on: permissions)
        invoke("continue", on: permissions)
        invoke("back", on: permissions)

        let remote = try OnboardingOffscreenFixture(
            step: .remote,
            remoteAvailability: .hasRemote,
            controlMethod: .physicalRemote,
            voiceTool: .other
        )
        defer { remote.close() }
        invoke("bluetooth.settings.open", on: remote)
        #expect(remote.probe.openedURLs.last?.absoluteString == "x-apple.systempreferences:com.apple.BluetoothSettings")
        #expect(remote.probe.actions["recovery.remote.not_found"] == nil)
        invokeIfPresent("diagnostics.copy", on: remote)
        invoke("back", on: remote)

        let audio = try OnboardingOffscreenFixture(
            step: .audio,
            remoteAvailability: .hasRemote,
            controlMethod: .physicalRemote,
            voiceTool: .other
        )
        defer { audio.close() }
        invoke("recovery.audio.no_output_device", on: audio)
        invoke("diagnostics.copy", on: audio)
        invoke("audio.device.\(VirtualMicrophonePolicy.deviceUID)", on: audio)
        #expect(audio.settings.selectedAudioDeviceUID == VirtualMicrophonePolicy.deviceUID)
        invoke("audio.device.BlackHole2ch_UID", on: audio)
        #expect(audio.settings.selectedAudioDeviceUID == "BlackHole2ch_UID")
        invoke("back", on: audio)

        let voiceTest = try OnboardingOffscreenFixture(
            step: .voiceTest,
            remoteAvailability: .hasRemote,
            controlMethod: .physicalRemote,
            voiceTool: .typeless
        )
        defer { voiceTest.close() }
        for id in [
            "voice-test.confirm.voice-key", "voice-test.confirm.microphone", "continue",
        ] {
            #expect(voiceTest.probe.actions.keys.contains(id), "missing voice-test action: \(id)")
        }
        #expect(voiceTest.probe.actions.keys.contains("voice-test.volume.set-400"))
        invoke("voice-test.volume.set-400", on: voiceTest)
        #expect(voiceTest.settings.outputVolumePercent == 400)
        invoke("voice-test.confirm.voice-key", on: voiceTest)
        invoke("voice-test.confirm.microphone", on: voiceTest)
        #expect(voiceTest.probe.toggleValues["voice-test.confirm.voice-key"] == true)
        invoke("voice-test.confirm.voice-key", on: voiceTest)
        #expect(voiceTest.probe.toggleValues["voice-test.confirm.voice-key"] == false)
        invoke("voice-tool.reopen", on: voiceTest)
        #expect(voiceTest.probe.launchedVoiceTools.last == .typeless)
        invokeIfPresent("diagnostics.copy", on: voiceTest)
        invoke("back", on: voiceTest)

        let controls = try OnboardingOffscreenFixture(
            step: .controls,
            remoteAvailability: .hasRemote,
            controlMethod: .physicalRemote,
            voiceTool: .other
        )
        defer { controls.close() }
        invoke("recovery.controls.not_confirmed", on: controls)
        invoke("diagnostics.copy", on: controls)
        invoke("back", on: controls)

        let complete = try OnboardingOffscreenFixture(
            step: .complete,
            remoteAvailability: .hasRemote,
            controlMethod: .physicalRemote,
            voiceTool: .other
        )
        defer { complete.close() }
        invoke("continue", on: complete)
        #expect(complete.settings.isOnboardingComplete)
        invoke("back", on: complete)
    }

    private func deliveredAudioDiagnostic() -> VoiceAudioDeliveryDiagnostic {
        let start = VirtualAudioOutputDiagnosticSnapshot(
            selectedDeviceKind: .clickMicVirtual,
            actualDeviceKind: .clickMicVirtual,
            engineRunning: true,
            playerPlaying: true,
            boundToSelectedDevice: true
        )
        var observation = start
        observation.counters = VirtualAudioPlaybackCounters(
            scheduledBuffers: 1,
            scheduledSamples: 320,
            playedBuffers: 1,
            playedSamples: 320
        )
        return VoiceAudioDeliveryDiagnostic(
            generation: 1,
            source: UsageEventSource.bluetoothRemote.rawValue,
            route: .virtualAudioDirect,
            sessionEnded: true,
            receivedBatches: 1,
            receivedSamples: 320,
            outputAtStart: start,
            outputAtObservation: observation
        )
    }
}

@MainActor
final class OnboardingOffscreenFixture {
    let suiteName: String
    let defaults: UserDefaults
    let settings: AppSettings
    let model: BridgeAppModel
    let probe: OnboardingInteractionProbe
    let window: NSWindow

    init(
        step: OnboardingStep,
        remoteAvailability: OnboardingRemoteAvailability = .unselected,
        controlMethod: OnboardingControlMethod = .unselected,
        voiceTool: OnboardingVoiceTool = .other,
        systemFunctionKeyAvailable: Bool = true,
        initialInputMethodGuideStep: Int? = nil,
        controlSource: OnboardingControlSource? = nil,
        xiaomiModel: OnboardingXiaomiRemoteModel? = nil,
        voiceToolAvailability: [OnboardingVoiceTool: OnboardingVoiceToolAvailability]? = nil,
        inputSourceSnapshot: OnboardingInputSourceSnapshot? = nil,
        initialInputSourceListExpanded: Bool = false,
        autoSwitchEnabled: Bool? = nil,
        autoSwitchTargetID: String? = nil,
        autoSwitchRestore: Bool? = nil,
        selectedAudioDeviceUID: String? = nil,
        readyAudioStatus: LocalizedMessage? = nil,
        macMicrophones: [AudioDeviceInfo] = [],
        completeRuntimeReady: Bool? = true,
        permissions: PermissionStatusProbe.Snapshot? = nil
    ) throws {
        let suiteName = "RemoteMicTests.Onboarding.Fixture.\(UUID().uuidString)"
        guard let defaults = TestUserDefaults(suiteName: suiteName) else {
            throw FixtureError.defaultsUnavailable
        }
        self.suiteName = suiteName
        self.defaults = defaults
        settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .simplifiedChinese
        settings.setOnboardingVoiceTool(voiceTool)
        if let autoSwitchEnabled {
            settings.automaticInputSourceSwitchEnabled = autoSwitchEnabled
        }
        if let autoSwitchTargetID {
            settings.automaticInputSourceTargetID = autoSwitchTargetID
        }
        if let autoSwitchRestore {
            settings.restorePreviousInputSourceEnabled = autoSwitchRestore
        }
        let resolvedControlSource = controlSource ?? .migrated(from: controlMethod)
        settings.setOnboardingControlSource(resolvedControlSource)
        if let xiaomiModel {
            settings.setOnboardingXiaomiRemoteModel(xiaomiModel)
        } else if resolvedControlSource == .xiaomiRemote,
                  step != .remoteAvailability {
            settings.setOnboardingXiaomiRemoteModel(.rc003)
        }
        if remoteAvailability == .noRemote {
            settings.setOnboardingWithoutRemote()
        }
        if let selectedAudioDeviceUID {
            settings.selectedAudioDeviceUID = selectedAudioDeviceUID
        }
        if let microphone = macMicrophones.first {
            settings.macMicrophoneInputUID = microphone.uid
        }
        settings.setOnboardingStep(step)
        probe = OnboardingInteractionProbe(openURL: { _ in })
        model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [
                AudioDeviceInfo(id: 1, uid: VirtualMicrophonePolicy.deviceUID, name: VirtualMicrophonePolicy.deviceName),
                AudioDeviceInfo(id: 2, uid: "BlackHole2ch_UID", name: "BlackHole 2ch"),
            ],
            initialMacMicrophoneDevices: macMicrophones,
            initialReadyAudioStatus: readyAudioStatus
        )
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        let view = OnboardingView(
            model: model,
            completeRuntimeReadyOverride: completeRuntimeReady,
            systemFunctionKeyAvailableOverride: systemFunctionKeyAvailable,
            voiceToolAvailabilityOverride: voiceToolAvailability ?? [
                .typeless: .available,
                .vokie: .available,
                .other: .unknown,
            ],
            initialInputMethodGuideStep: initialInputMethodGuideStep,
            interactionProbe: probe,
            permissionRefreshInForegroundOverride: permissions == nil ? nil : true,
            inputSourceSnapshotOverride: inputSourceSnapshot ?? Self.defaultInputSourceSnapshot,
            permissionProbe: permissions.map { snapshot in
                PermissionStatusProbe(label: "test.onboarding.permissions") { snapshot }
            } ?? .shared,
            initialInputSourceListExpanded: initialInputSourceListExpanded
        )
        .environmentObject(localization)
        .frame(width: 1020, height: 772)
        let hostingController = NSHostingController(rootView: view)
        window = NSWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: 1020, height: 772),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        window.contentViewController = hostingController
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    func close() {
        window.contentViewController = nil
        window.orderOut(nil)
        defaults.removePersistentDomain(forName: suiteName)
    }

    /// 状态变化后需要一轮 run loop 让 SwiftUI 重新求值 body，
    /// 探针才会注册新出现的控件 action。
    func settleLayout() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    /// 权限快照在后台查询，经主队列交付后「继续」才会放行，因此逐轮重试到目标页或超时。
    /// 主队列不可重入，必须真正挂起，嵌套的 run loop 不会交付快照。
    func continueUntil(_ step: OnboardingStep) async throws {
        let deadline = Date().addingTimeInterval(20)
        while settings.onboardingStep != step, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
            settleLayout()
            probe.invoke("continue")
        }
    }

    private enum FixtureError: Error {
        case defaultsUnavailable
    }

    static let defaultInputSourceSnapshot = OnboardingInputSourceSnapshot(
        currentSourceID: "com.example.input.doubao",
        selectableSources: [
            SystemInputSource(id: "com.apple.keylayout.ABC", name: "ABC"),
            SystemInputSource(id: "com.example.input.baidu", name: "百度拼音"),
            SystemInputSource(id: "com.example.input.doubao", name: "豆包输入法"),
            SystemInputSource(id: "com.example.input.sogou", name: "搜狗拼音"),
        ]
    )
}
