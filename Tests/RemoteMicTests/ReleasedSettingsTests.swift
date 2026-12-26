import Foundation
import Testing
@testable import RemoteMic

/// An update must not lose or change anything that ClickMic 1.0.0 stored, and must not open the
/// setup guide again. The 1.0.0 code itself wrote the settings at the end of this file.
@Suite("Settings stored by ClickMic 1.0.0")
struct ReleasedSettingsTests {
    private static let otherInputSource = { "com.apple.keylayout.US" as String? }
    private static let livingRoom = UUID(uuidString: "C1000000-0000-4000-8000-000000000001")!
    private static let secondRemote = UUID(uuidString: "C1000000-0000-4000-8000-000000000002")!
    private static let notes = UUID(uuidString: "A9900000-0000-4000-8000-000000000001")!

    @Test func finishedSetupAndAllSettingsAreKept() throws {
        let stored = try Self.storedSettings(Self.finishedSetup)
        let (defaults, cleanUp) = try Self.defaults(with: stored)
        defer { cleanUp() }

        let updated = AppSettings(defaults: defaults)
        #expect(updated.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "2", currentSelectableInputSourceID: Self.otherInputSource
        ))
        try Self.expectFinishedSetupAndAllSettings(updated)
        Self.expectUnchanged(stored, in: defaults)

        // The next normal launch reads what this version left behind.
        let restarted = AppSettings(defaults: defaults)
        #expect(!restarted.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "2", currentSelectableInputSourceID: Self.otherInputSource
        ))
        try Self.expectFinishedSetupAndAllSettings(restarted)
        Self.expectUnchanged(stored, in: defaults)
    }

    @Test func setupOpenedAgainCanStillBeClosed() throws {
        var stored = try Self.storedSettings(Self.finishedSetup)
        for key in [
            "onboarding.diagnostics.lastSignature", "onboarding.diagnostics.stepStartedAt",
            "onboarding.xiaomiRemoteModel",
        ] { stored[key] = nil }
        stored.merge(try Self.storedSettings(Self.setupOpenedAgain)) { _, changed in changed }
        let (defaults, cleanUp) = try Self.defaults(with: stored)
        defer { cleanUp() }

        let settings = AppSettings(defaults: defaults)
        _ = settings.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "2", currentSelectableInputSourceID: Self.otherInputSource
        )
        #expect(!settings.isOnboardingComplete)
        #expect(settings.onboardingStep == .remoteAvailability)
        #expect(settings.canCancelOnboardingRerun)
        Self.expectUnchanged(stored, in: defaults)

        #expect(settings.cancelOnboardingRerun())
        #expect(settings.lastOnboardingExitDestination == .connection)
        try Self.expectFinishedSetupAndAllSettings(settings)
    }

    /// 1.0.0 was opened, but the first page of the setup guide was not left.
    @Test func setupThatWasNotStartedStaysOpen() throws {
        let (defaults, cleanUp) = try Self.defaults(with: [
            "automaticInputSourceSwitchEnabled": true,
            "launch.lastLaunchedBuild": "1",
            "localTranscript.policyVersion": 1,
            "onboarding.installStateMigrationVersion": 1,
            "onboarding.migrationVersion": 1,
            "voiceInput.autoSwitchMigrationVersion": 1,
        ])
        defer { cleanUp() }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "2", currentSelectableInputSourceID: Self.otherInputSource
        ))
        #expect(!settings.isOnboardingComplete)
        #expect(settings.onboardingStep == .welcome)
        #expect(settings.onboardingControlSource == .unselected)
        #expect(settings.automaticInputSourceTargetID == nil)
    }

    /// 1.0.0 stopped during the voice test, which uses temporary voice key settings.
    @Test func voiceKeyFromBeforeAnInterruptedVoiceTestIsRestored() throws {
        let (defaults, cleanUp) = try Self.defaults(with: [
            "launch.lastLaunchedBuild": "1",
            "onboarding.controlMethod": "physical_remote",
            "onboarding.controlSource": "xiaomi_remote",
            "onboarding.migrationVersion": 1,
            "onboarding.remoteAvailability": "has_remote",
            "onboarding.step": "voiceTest",
            "onboarding.voiceTool": "vokie",
            "onboarding.stagedVoiceBinding": Data(#"""
                {"gestureMode": "hold", "shortcut": "fn", "source": "documented_default",
                 "tool": "vokie", "validationState": "staged"}
                """#.utf8),
            "onboarding.trialSnapshot":
                Data(#"{"voiceFnTapModeEnabled": false, "voiceKeyMode": "right_option"}"#.utf8),
            "voiceKeyMode": "fn",
        ])
        defer { cleanUp() }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.voiceKeyMode == .rightOption)
        #expect(settings.stagedVoiceToolBinding == nil)
        #expect(settings.verifiedVoiceToolBinding == nil)
        #expect(settings.onboardingStep == .voiceTest)
        #expect(settings.onboardingVoiceTool == .vokie)
        #expect(settings.corruptedSettingKeys.isEmpty)
        #expect(defaults.object(forKey: "onboarding.trialSnapshot") == nil)
    }

    /// Every action that the 1.0.0 pickers offered, by its stored name.
    @Test func everyButtonActionStillHasItsStoredName() {
        let names = """
            disabled escape returnKey commandReturn shiftReturn commandCopy commandPaste
            commandClose commandQuit commandCut commandSelectAll commandUndo commandRedo
            commandFind commandSave commandDelete commandMinimize toggleFullScreen commandNewTab
            commandPreviousTab commandNextTab commandNextWindow commandHide commandNew arrowUp
            arrowDown arrowLeft arrowRight scrollUp scrollDown pageUp pageDown pageUpHalf
            pageDownHalf scrollToTop scrollToBottom deleteBackward mouseMoveUp mouseMoveDown
            mouseMoveLeft mouseMoveRight showDesktop contextMenu appSwitcher missionControl
            applicationWindows spaceLeft spaceRight lockScreen screenshot toggleDarkMode
            volumeUp volumeDown volumeMute playPause previousCommandLeft nextCommandRight
            customShortcut focusInput openCustomApplication openRemoteMic openCodex
            openWorkBuddy openClaude openCmux openWeChat openCursor openXcode openSlack
            openWeCom openNeteaseMusic openChrome openSafari openZed openDimAgent
            """.split(whereSeparator: \.isWhitespace).map(String.init)
        #expect(names.filter { ButtonAction(rawValue: $0) == nil } == [])
    }

    // MARK: - Checks

    private static func expectFinishedSetupAndAllSettings(_ settings: AppSettings) throws {
        #expect(settings.corruptedSettingKeys == [])

        // Setup guide.
        #expect(settings.isOnboardingComplete)
        #expect(settings.onboardingStep == .complete)
        #expect(settings.onboardingRemoteAvailability == .hasRemote)
        #expect(settings.onboardingControlMethod == .physicalRemote)
        #expect(settings.onboardingControlSource == .xiaomiRemote)
        #expect(settings.onboardingXiaomiRemoteModel == .rc003)
        #expect(settings.onboardingVoiceTool == .typeless)
        #expect(!settings.canCancelOnboardingRerun)
        #expect(settings.firstUseEvents.map(\.kind) == [.entered, .blocked, .passed, .completed])
        let verified = try #require(settings.verifiedVoiceToolBinding)
        #expect(verified.tool == .vokie)
        #expect(verified.gestureMode == .hold)
        #expect(verified.shortcut == .function)
        #expect(verified.source == .documentedDefault)
        #expect(verified.validationState == .verified)

        // Remotes and buttons.
        let space = CustomKeyboardShortcut(keyCode: 49, modifierFlags: [.command, .shift], keyLabel: "Space")
        #expect(settings.remoteDeviceProfiles.map(\.id) == [livingRoom, secondRemote])
        #expect(settings.remoteDeviceProfiles.map(\.model) == [.rc003, .rc001])
        #expect(settings.selectedRemoteProfileID == livingRoom)
        #expect(settings.hasKnownRemote)
        let remote = try #require(settings.selectedRemoteProfile)
        #expect(remote.customName == "Living room")
        #expect(remote.lastKnownBluetoothName == "Living room remote")
        #expect(remote.bluetoothIdentifier == UUID(uuidString: "B1E00000-0000-4000-8000-000000000001"))
        #expect(remote.hidFingerprint == RemoteIdentityFingerprint.fingerprint(
            for: UUID(uuidString: "B1E00000-0000-4000-8000-000000000001")!
        ))
        #expect(settings.customMappingEnabled)
        func action(_ button: RemoteButton, _ trigger: ButtonTrigger, on profile: UUID) -> ConfiguredButtonAction {
            settings.configuredAction(for: button, trigger: trigger, profileID: profile)
        }
        let openNotes = ConfiguredButtonAction(
            action: .openCustomApplication, shortcut: nil, applicationProfileID: notes
        )
        #expect(action(.home, .singleClick, on: livingRoom) == .init(action: .customShortcut, shortcut: space))
        #expect(action(.up, .singleClick, on: livingRoom)
            == .init(action: .mouseMoveUp, shortcut: nil, mouseMoveDistance: 35))
        #expect(action(.power, .singleClick, on: livingRoom) == .disabled)
        #expect(action(.menu, .singleClick, on: livingRoom) == openNotes)
        #expect(action(.menu, .longPress, on: livingRoom) == .init(action: .customShortcut, shortcut: space))
        #expect(action(.tv, .doubleClick, on: livingRoom) == openNotes)
        #expect(action(.ok, .singleClick, on: livingRoom).action == .returnKey)
        #expect(action(.ok, .longPress, on: livingRoom) == .disabled)
        #expect(action(.ok, .longPress, on: secondRemote).action == .playPause)
        #expect(action(.home, .singleClick, on: secondRemote).action == .showDesktop)
        #expect(settings.allowsRapidPress(for: .volumeUp))
        #expect(settings.interactionSettings.mode(for: .left) == .singleHold)
        #expect(settings.interactionSettings.mode(for: .volumeUp) == .repeatSingle)
        #expect(settings.buttonGestureTiming(for: .rc001) == RemoteButtonGestureTiming())
        #expect(settings.buttonGestureTiming(for: .rc003) == RemoteButtonGestureTiming(
            doubleClickMilliseconds: 350, longPressMilliseconds: 650, repeatSingleStartMilliseconds: 400
        ))
        #expect(settings.buttonGestureLearning(for: .rc003) == StoredButtonGestureLearning(
            singleClickMilliseconds: 90, doubleClickMilliseconds: 210, longPressMilliseconds: 700,
            suggestedDoubleClickMilliseconds: 350, suggestedLongPressMilliseconds: 650
        ))

        // Apps.
        #expect(settings.customApplicationProfiles.map(\.id) == [notes])
        let app = try #require(settings.customApplicationProfile(id: notes))
        #expect(app.displayName == "Notes")
        #expect(app.bundleIdentifier == "com.apple.Notes")
        #expect(app.applicationPath == "/System/Applications/Notes.app")
        #expect(app.focusStrategy == .recordedAccessibility)
        #expect(app.focusShortcut?.keyLabel == "N")
        #expect(app.accessibilityTarget?.identifier == "Note Body")
        #expect(app.accessibilityTarget?.normalizedFrame?.height == 0.75)
        #expect(app.scrollRegionTarget?.source == .learned)
        #expect(app.scrollRegionTarget?.strategy == .lineWheel)

        // Sound, appearance and behavior.
        #expect(settings.outputVolumePercent == 250)
        #expect(settings.selectedAudioDeviceUID == "BlackHole2ch_UID")
        #expect(settings.lastKnownAudioDeviceUID == "BlackHole2ch_UID")
        #expect(settings.lastUserSelectedInputDeviceUID == "BuiltInMicrophoneDevice")
        #expect(settings.macMicrophoneInputUID == "BuiltInMicrophoneDevice")
        #expect(settings.macMicrophoneShortcut
            == CustomKeyboardShortcut(keyCode: 46, modifierFlags: [.control, .option], keyLabel: "M"))
        #expect(settings.backupMicrophoneMode == .onDemand)
        #expect(settings.applicationLanguage == .simplifiedChinese)
        #expect(settings.appIconIdentifier == .standard)
        #expect(!settings.showDockIcon)
        #expect(!settings.showStatusBarIcon)
        #expect(settings.showActionFeedback)
        #expect(!settings.showActionSuccessFeedback)
        #expect(settings.mouseClickOnOKEnabled)
        #expect(!settings.mouseCursorIndicatorEnabled)
        #expect(!settings.openMainWindowAtLaunch)

        // Voice input.
        #expect(settings.voiceInputTool == .typeless)
        #expect(settings.voiceInputMode == .translate)
        #expect(settings.voiceKeyMode == .function)
        #expect(settings.voiceFnTapModeEnabled)
        #expect(settings.voiceTriggerShortcut
            == CustomKeyboardShortcut(keyCode: 1, modifierFlags: [.function, .shift], keyLabel: "S"))
        #expect(settings.effectiveVoiceInputTriggerPlan.startShortcut == .typelessTranslateStart)
        #expect(settings.automaticInputSourceSwitchEnabled)
        #expect(settings.automaticInputSourceTargetID == "com.apple.inputmethod.SCIM.ITABC")
        #expect(!settings.restorePreviousInputSourceEnabled)

        // Reflections and statistics.
        #expect(settings.localTranscriptHistoryEnabled)
        #expect(settings.localOriginalAudioRecordingEnabled)
        #expect(settings.localTranscriptAllowedBundleIdentifiers == ["com.apple.Notes", "com.apple.TextEdit"])
        #expect(settings.totalButtonPressCount == 2)
        #expect(settings.totalVoiceDuration == 12.5)
        #expect(settings.voiceSessionRanking.map(\.duration) == [12.5])
        #expect(settings.voiceSessionRanking.first?.applicationName == "Notes")
        #expect(settings.usageStatistics(for: .total) == UsageStatistics(buttonPressCount: 2, voiceDuration: 12.5))
    }

    /// Compares the stored values themselves, including those that no property shows.
    private static func expectUnchanged(_ stored: [String: Any], in defaults: UserDefaults) {
        for (key, value) in stored where key != "launch.lastLaunchedBuild" {
            #expect(comparable(value).isEqual(comparable(defaults.object(forKey: key))), "\(key) changed")
        }
    }

    private static func comparable(_ value: Any?) -> NSObject {
        guard let data = value as? Data else { return value as? NSObject ?? NSNull() }
        guard var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (try? JSONSerialization.jsonObject(with: data)) as? NSObject ?? data as NSData
        }
        // Part of the saved setup in 1.0.0, always the same value, and no longer used.
        object["voiceBindingPreference"] = nil
        return object as NSDictionary
    }

    // MARK: - Stored settings

    private static func defaults(
        with stored: [String: Any]
    ) throws -> (defaults: TestUserDefaults, cleanUp: () -> Void) {
        let suite = "ReleasedSettingsTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defaults.setPersistentDomain(stored, forName: suite)
        return (defaults, { TestUserDefaults.cleanupForTesting(suite) })
    }

    /// `encoded` holds the values that are stored as JSON data.
    private static func storedSettings(_ json: String) throws -> [String: Any] {
        let groups = try #require(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [String: Any]]
        )
        var stored = groups["plain"] ?? [:]
        for (key, seconds) in groups["dates"] as? [String: Double] ?? [:] {
            stored[key] = Date(timeIntervalSinceReferenceDate: seconds)
        }
        for (key, object) in groups["encoded"] ?? [:] {
            stored[key] = try JSONSerialization.data(withJSONObject: object)
        }
        for key in [
            "buttonGestureLearningsByModel", "buttonGestureTimingsByModel", "customApplicationProfiles",
            "remoteDeviceProfiles", "unifiedBaseBindings",
        ] where stored[key] != nil {
            stored["\(key)PreviousBackup"] = stored[key]
        }
        if let remotes = stored["remoteDeviceProfiles"] {
            stored["buttonInteractionMigrationBackup"] = remotes
        }
        return stored
    }

    /// A finished setup with two remotes. Nearly every setting differs from its default.
    private static let finishedSetup = #"""
    {
      "dates": {"onboarding.diagnostics.stepStartedAt": 819800000},
      "encoded": {
        "buttonApplicationProfileIDs": {"menu": "A9900000-0000-4000-8000-000000000001"},
        "buttonBindings": {
          "back": "deleteBackward",
          "down": "arrowDown",
          "home": "customShortcut",
          "left": "arrowLeft",
          "menu": "openCustomApplication",
          "ok": "returnKey",
          "power": "disabled",
          "right": "arrowRight",
          "tv": "appSwitcher",
          "up": "mouseMoveUp",
          "volume_down": "volumeDown",
          "volume_up": "volumeUp"
        },
        "buttonGestureLearningsByModel": {
          "rc003": {
            "doubleClickMilliseconds": 210,
            "longPressMilliseconds": 700,
            "singleClickMilliseconds": 90,
            "suggestedDoubleClickMilliseconds": 350,
            "suggestedLongPressMilliseconds": 650
          }
        },
        "buttonGestureTimingsByModel": {
          "rc001": {"doubleClickMilliseconds": 300, "longPressMilliseconds": 550},
          "rc003": {
            "doubleClickMilliseconds": 350,
            "longPressMilliseconds": 650,
            "repeatSingleStartMilliseconds": 400
          }
        },
        "buttonInteractionSettings": {
          "doubleClickMilliseconds": 300,
          "longPressMilliseconds": 550,
          "migratedRepeatButtons": ["up", "right", "down", "back", "volume_down"],
          "modes": {
            "back": "repeatSingle",
            "down": "repeatSingle",
            "left": "singleHold",
            "right": "repeatSingle",
            "up": "repeatSingle",
            "volume_down": "repeatSingle",
            "volume_up": "repeatSingle"
          }
        },
        "buttonMouseMoveDistances": {"up": 35},
        "buttonRapidPressEnabled": {"volume_up": true},
        "buttonShortcuts": {"home": {"keyCode": 49, "keyLabel": "Space", "modifierFlagsRawValue": 1179648}},
        "customApplicationProfiles": [
          {
            "accessibilityTarget": {
              "context": "AXScrollArea",
              "description": "note",
              "help": "",
              "identifier": "Note Body",
              "normalizedFrame": {"height": 0.75, "width": 0.5, "x": 0.25, "y": 0.125},
              "placeholder": "",
              "role": "AXTextArea",
              "title": "",
              "windowTitle": "Notes"
            },
            "applicationPath": "/System/Applications/Notes.app",
            "bundleIdentifier": "com.apple.Notes",
            "displayName": "Notes",
            "focusShortcut": {"keyCode": 45, "keyLabel": "N", "modifierFlagsRawValue": 1048576},
            "focusStrategy": "recordedAccessibility",
            "id": "A9900000-0000-4000-8000-000000000001",
            "scrollRegionTarget": {
              "context": "AXSplitGroup",
              "identifier": "",
              "normalizedFrame": {"height": 1, "width": 0.75, "x": 0.25, "y": 0},
              "role": "AXScrollArea",
              "source": "learned",
              "strategy": "lineWheel",
              "windowTitle": "Notes"
            }
          }
        ],
        "macMicrophoneShortcut": {"keyCode": 46, "keyLabel": "M", "modifierFlagsRawValue": 786432},
        "onboarding.diagnostics.events": [
          {"elapsedMilliseconds": 0, "kind": "entered", "step": "voiceTest", "timestamp": 819800000},
          {
            "elapsedMilliseconds": 5000,
            "failureReason": "voice.no_samples",
            "kind": "blocked",
            "step": "voiceTest",
            "timestamp": 819800005,
            "voiceAttemptID": 1,
            "voiceResult": "no_samples"
          },
          {"elapsedMilliseconds": 10000, "kind": "passed", "step": "voiceTest", "timestamp": 819800010},
          {
            "elapsedMilliseconds": 208939043,
            "kind": "completed",
            "step": "complete",
            "timestamp": 820008939.043481
          }
        ],
        "onboarding.verifiedVoiceBinding": {
          "gestureMode": "hold",
          "shortcut": "fn",
          "source": "documented_default",
          "tool": "vokie",
          "validationState": "verified",
          "verifiedAt": 819800000
        },
        "remoteDeviceProfiles": [
          {
            "bluetoothIdentifier": "B1E00000-0000-4000-8000-000000000001",
            "customName": "Living room",
            "hidFingerprint": "c6f96726745a812513893c77655035c9b83f9a3601804d80f9ed60eb2183ff83",
            "id": "C1000000-0000-4000-8000-000000000001",
            "lastKnownBluetoothName": "Living room remote",
            "mappings": {
              "buttonApplicationProfileIDs": {"menu": "A9900000-0000-4000-8000-000000000001"},
              "buttonBindings": {
                "back": "deleteBackward",
                "down": "arrowDown",
                "home": "customShortcut",
                "left": "arrowLeft",
                "menu": "openCustomApplication",
                "ok": "returnKey",
                "power": "disabled",
                "right": "arrowRight",
                "tv": "appSwitcher",
                "up": "mouseMoveUp",
                "volume_down": "volumeDown",
                "volume_up": "volumeUp"
              },
              "buttonMouseMoveDistances": {"up": 35},
              "buttonRapidPressEnabled": {"volume_up": true},
              "buttonShortcuts": {"home": {"keyCode": 49, "keyLabel": "Space", "modifierFlagsRawValue": 1179648}},
              "interactionSettings": {
                "doubleClickMilliseconds": 300,
                "longPressMilliseconds": 550,
                "migratedRepeatButtons": ["up", "right", "down", "back", "volume_down"],
                "modes": {
                  "back": "repeatSingle",
                  "down": "repeatSingle",
                  "left": "singleHold",
                  "right": "repeatSingle",
                  "up": "repeatSingle",
                  "volume_down": "repeatSingle",
                  "volume_up": "repeatSingle"
                }
              },
              "secondaryButtonBindings": {
                "menu": {
                  "longPress": {
                    "action": "customShortcut",
                    "shortcut": {"keyCode": 49, "keyLabel": "Space", "modifierFlagsRawValue": 1179648}
                  }
                },
                "tv": {
                  "doubleClick": {
                    "action": "openCustomApplication",
                    "applicationProfileID": "A9900000-0000-4000-8000-000000000001"
                  }
                }
              }
            },
            "model": "rc003"
          },
          {
            "customName": "",
            "hidFingerprint": "1111111111111111111111111111111111111111111111111111111111111111",
            "id": "C1000000-0000-4000-8000-000000000002",
            "mappings": {
              "buttonBindings": {
                "back": "deleteBackward",
                "down": "arrowDown",
                "home": "showDesktop",
                "left": "arrowLeft",
                "menu": "contextMenu",
                "ok": "returnKey",
                "power": "escape",
                "right": "arrowRight",
                "tv": "appSwitcher",
                "up": "arrowUp",
                "volume_down": "volumeDown",
                "volume_up": "volumeUp"
              },
              "buttonShortcuts": {},
              "interactionSettings": {"doubleClickMilliseconds": 300, "longPressMilliseconds": 550, "modes": {}},
              "secondaryButtonBindings": {"ok": {"longPress": {"action": "playPause"}}}
            },
            "model": "rc001"
          }
        ],
        "secondaryButtonBindings": {
          "menu": {
            "longPress": {
              "action": "customShortcut",
              "shortcut": {"keyCode": 49, "keyLabel": "Space", "modifierFlagsRawValue": 1179648}
            }
          },
          "tv": {
            "doubleClick": {
              "action": "openCustomApplication",
              "applicationProfileID": "A9900000-0000-4000-8000-000000000001"
            }
          }
        },
        "unifiedBaseBindings": [
          {
            "button": "ok",
            "configured": {"action": "playPause"},
            "remoteProfileID": "C1000000-0000-4000-8000-000000000002",
            "trigger": "longPress"
          },
          {
            "button": "home",
            "configured": {
              "action": "customShortcut",
              "shortcut": {"keyCode": 49, "keyLabel": "Space", "modifierFlagsRawValue": 1179648}
            },
            "remoteProfileID": "C1000000-0000-4000-8000-000000000001",
            "trigger": "singleClick"
          },
          {
            "button": "up",
            "configured": {"action": "mouseMoveUp", "mouseMoveDistance": 35},
            "remoteProfileID": "C1000000-0000-4000-8000-000000000001",
            "trigger": "singleClick"
          },
          {
            "button": "tv",
            "configured": {
              "action": "openCustomApplication",
              "applicationProfileID": "A9900000-0000-4000-8000-000000000001"
            },
            "remoteProfileID": "C1000000-0000-4000-8000-000000000001",
            "trigger": "doubleClick"
          },
          {
            "button": "menu",
            "configured": {
              "action": "customShortcut",
              "shortcut": {"keyCode": 49, "keyLabel": "Space", "modifierFlagsRawValue": 1179648}
            },
            "remoteProfileID": "C1000000-0000-4000-8000-000000000001",
            "trigger": "longPress"
          },
          {
            "button": "power",
            "configured": {"action": "disabled"},
            "remoteProfileID": "C1000000-0000-4000-8000-000000000001",
            "trigger": "singleClick"
          },
          {
            "button": "menu",
            "configured": {
              "action": "openCustomApplication",
              "applicationProfileID": "A9900000-0000-4000-8000-000000000001"
            },
            "remoteProfileID": "C1000000-0000-4000-8000-000000000001",
            "trigger": "singleClick"
          }
        ],
        "usage.dailyStatistics": {
          "2026-12-24": {
            "buttonPressCount": 2,
            "metadata": {
              "buttonPressCountByControl": {"button.ok": 1, "voice": 1},
              "buttonPressCountByHour": {"10": 2},
              "buttonPressCountBySource": {"bluetooth_remote": 2},
              "calendarIdentifiers": ["gregorian"],
              "firstActivityAt": 819800000,
              "lastActivityAt": 819800072.5,
              "longestVoiceSessionDuration": 12.5,
              "longestVoiceSessionDurationBySource": {"bluetooth_remote": 12.5},
              "schemaVersion": 1,
              "timeZoneIdentifiers": ["GMT"],
              "voiceDurationByEndHour": {"10": 12.5},
              "voiceDurationBySource": {"bluetooth_remote": 12.5},
              "voiceSessionCount": 1,
              "voiceSessionCountByEndHour": {"10": 1},
              "voiceSessionCountBySource": {"bluetooth_remote": 1}
            },
            "voiceDuration": 12.5
          }
        },
        "usage.localSummary.v1": {
          "days": {
            "2026-12-24": {
              "button_count": 2,
              "longest_voice_ms": 12500,
              "voice_duration_ms": 12500,
              "voice_session_count": 1
            }
          },
          "first_day": "2026-12-27",
          "incomplete_days": ["2026-12-27"],
          "last_observed_day": "2026-12-27",
          "lifetime": {
            "button_count": 2,
            "longest_voice_ms": 12500,
            "voice_duration_ms": 12500,
            "voice_session_count": 1
          },
          "schema_version": 1
        },
        "usage.voiceSessionRanking": [
          {
            "applicationName": "Notes",
            "duration": 12.5,
            "endedAt": 819800072.5,
            "id": "5E550000-0000-4000-8000-000000000001",
            "source": "bluetooth_remote",
            "startedAt": 819800060
          }
        ],
        "voiceTriggerShortcut": {"keyCode": 1, "keyLabel": "S", "modifierFlagsRawValue": 8519680}
      },
      "plain": {
        "appIconIdentifier": "standard",
        "applicationLanguage": "zh-Hans",
        "automaticInputSourceSwitchEnabled": true,
        "automaticInputSourceTargetID": "com.apple.inputmethod.SCIM.ITABC",
        "backupMicrophoneMode": "on_demand",
        "buttonGestureLearningsByModelSchemaVersion": 1,
        "buttonGestureTimingsByModelSchemaVersion": 1,
        "customApplicationProfilesSchemaVersion": 1,
        "customMappingEnabled": true,
        "experimentalContinuousRecordingEnabled": false,
        "lastKnownAudioDeviceUID": "BlackHole2ch_UID",
        "lastUserSelectedInputDeviceUID": "BuiltInMicrophoneDevice",
        "launch.lastLaunchedBuild": "1",
        "localOriginalAudioRecordingEnabled": true,
        "localTranscript.allowedBundleIdentifiers": ["com.apple.Notes", "com.apple.TextEdit"],
        "localTranscript.policyVersion": 1,
        "localTranscriptHistoryEnabled": true,
        "macMicrophoneInputUID": "BuiltInMicrophoneDevice",
        "mouseClickOnOKEnabled": true,
        "mouseCursorIndicatorEnabled": false,
        "onboarding.completedVersion": 1,
        "onboarding.controlMethod": "physical_remote",
        "onboarding.controlSource": "xiaomi_remote",
        "onboarding.diagnostics.lastSignature": "completed|complete|none|none|none",
        "onboarding.installStateMigrationVersion": 1,
        "onboarding.migrationVersion": 1,
        "onboarding.remoteAvailability": "has_remote",
        "onboarding.step": "complete",
        "onboarding.voiceBindingPreference": "documented_default",
        "onboarding.voiceTool": "typeless",
        "onboarding.xiaomiRemoteModel": "rc003",
        "openMainWindowAtLaunch": false,
        "outputVolumePercent": 250,
        "remoteDeviceProfilesSchemaVersion": 1,
        "restorePreviousInputSourceEnabled": false,
        "selectedAudioDeviceUID": "BlackHole2ch_UID",
        "selectedRemoteProfileID": "C1000000-0000-4000-8000-000000000001",
        "showActionFeedback": true,
        "showActionSuccessFeedback": false,
        "showDockIcon": false,
        "showStatusBarIcon": false,
        "unifiedBaseBindingsSchemaVersion": 1,
        "usage.totalButtonPressCount": 2,
        "usage.totalVoiceDuration": 12.5,
        "voiceFnTapModeEnabled": true,
        "voiceInput.autoSwitchMigrationVersion": 1,
        "voiceInputMode": "translate",
        "voiceInputTool": "typeless",
        "voiceKeyMode": "fn"
      }
    }
    """#

    /// What changes when the setup guide is opened again and left on its second page.
    private static let setupOpenedAgain = #"""
    {
      "dates": {},
      "encoded": {
        "onboarding.rerunSnapshot": {
          "automaticInputSourceSwitchEnabled": true,
          "automaticInputSourceTargetID": "com.apple.inputmethod.SCIM.ITABC",
          "completedVersion": 1,
          "controlMethod": "physical_remote",
          "controlSource": "xiaomi_remote",
          "customMappingEnabled": true,
          "outputVolumePercent": 250,
          "remoteAvailability": "has_remote",
          "restorePreviousInputSourceEnabled": false,
          "returnDestination": "connection",
          "selectedAudioDeviceUID": "BlackHole2ch_UID",
          "step": "complete",
          "verifiedVoiceBinding": {
            "gestureMode": "hold",
            "shortcut": "fn",
            "source": "documented_default",
            "tool": "vokie",
            "validationState": "verified",
            "verifiedAt": 819800000
          },
          "voiceBindingPreference": "documented_default",
          "voiceFnTapModeEnabled": true,
          "voiceInputTool": "typeless",
          "voiceKeyMode": "fn",
          "voiceTool": "typeless",
          "xiaomiRemoteModel": "rc003"
        }
      },
      "plain": {
        "onboarding.completedVersion": 0,
        "onboarding.controlMethod": "unselected",
        "onboarding.controlSource": "unselected",
        "onboarding.remoteAvailability": "unselected",
        "onboarding.step": "remoteAvailability",
        "onboarding.voiceTool": "unselected"
      }
    }
    """#
}
