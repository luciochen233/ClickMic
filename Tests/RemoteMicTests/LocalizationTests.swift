import Foundation
import Testing
@testable import RemoteMic

@Suite("Application localization")
struct LocalizationTests {
    @Test func remoteCardStatusDetailsMatchTheApprovedDesign() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )
        #expect(chinese["remote.card.detail.connected"] == "设备已连接，当前应当可用的按键和语音功能均正常。")
        #expect(chinese["remote.card.detail.checking"] == "设备已连接，正在确认按键及语音功能；尚未确认一切正常。")
        #expect(chinese["remote.card.detail.confirming"] == "设备已连接，正在确认功能状态；确认完成前不标记为正常。")
        #expect(chinese["remote.card.detail.buttons_failed"] == "设备已连接，但按键功能出现问题。")
        #expect(chinese["remote.card.detail.voice_failed"] == "设备已连接，但语音功能出现问题。")
        #expect(chinese["remote.card.detail.device_failed"] == "设备已连接，但按键和语音功能均出现问题。")
        #expect(chinese["remote.card.recover_voice"] == "恢复语音")
        #expect(chinese["remote.card.recover_voice.help"] == "重新尝试启动语音输出")
        #expect(english["remote.card.recover_voice"] == "Restore")
        #expect(english["remote.card.recover_voice.help"] == "Restore Voice")
        #expect(chinese["remote.card.detail.connected"]?.contains("第三方 App") == false)
        #expect(english["remote.card.detail.connected"] == "Device connected. The button and voice functions that should be available are working normally.")
        #expect(english["remote.card.detail.checking"] == "Device connected. Checking the buttons and voice function; not yet confirmed normal.")
        #expect(english["remote.card.detail.confirming"] == "Device connected. Confirming functional status; not marked normal until confirmed.")
        #expect(english["remote.card.detail.buttons_failed"] == "Device connected, but the buttons are not working.")
        #expect(english["remote.card.detail.voice_failed"] == "Device connected, but the voice function is not working.")
        #expect(english["remote.card.detail.device_failed"] == "Device connected, but both the buttons and the voice function are not working.")
    }

    @Test func everyTextKeyUsedInCodeIsTranslated() throws {
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )
        let sources = try FileManager.default.contentsOfDirectory(
            at: repositoryRoot.appendingPathComponent("Sources/RemoteMic"),
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "swift" }
        let usage = try NSRegularExpression(
            pattern: #"(?:localization\.text|LocalizedMessage|Text|Button|Label|Toggle|Picker)\(\s*"([a-z0-9_]+(?:\.[a-z0-9_]+)+)""#
        )
        var checked = 0
        for source in sources {
            let text = try String(contentsOf: source, encoding: .utf8)
            for match in usage.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let key = String(text[try #require(Range(match.range(at: 1), in: text))])
                checked += 1
                #expect(english[key] != nil, "\(source.lastPathComponent): \(key)")
            }
        }
        #expect(checked > 500)
    }

    @Test func permissionDragHelperCopyUsesUnifiedProductNaming() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )

        #expect(chinese["permission.helper.product"] == "巧麦")
        #expect(english["permission.helper.product"] == "ClickMic")
        #expect(chinese["permission.helper.drag"] == "拖我")
        #expect(english["permission.helper.drag"] == "Drag me")
        #expect(chinese["permission.helper.hint"] == "拖入列表，或点 + 添加")
        #expect(english["permission.helper.hint"] == "Drag into the list, or click + to add")
        #expect(chinese["permission.helper.idle"] == "拖入后自动检查")
        #expect(english["permission.helper.idle"] == "Checked after you drop it")
        #expect(chinese["permission.helper.checking"] == "已拖入，正在检查权限…")
        #expect(english["permission.helper.checking"] == "Added. Checking permission…")
        #expect(chinese["permission.helper.waiting"] == "还在等待系统授权")
        #expect(english["permission.helper.waiting"] == "Waiting for macOS permission")
        #expect(chinese["permission.helper.added"] == "已添加")
        #expect(english["permission.helper.added"] == "Added")
        #expect(chinese["permission.helper.drag_failed"] == "拖动失败，请点 + 添加")
        #expect(english["permission.helper.drag_failed"] == "Couldn't drag. Click + to add.")
        #expect(chinese["permission.helper.reopen"] == "重新打开系统设置")
        #expect(english["permission.helper.reopen"] == "Reopen System Settings")
        #expect(chinese["permission.helper.accessibility_label"]?.contains("巧麦") == true)
        #expect(english["permission.helper.accessibility_label"]?.contains("ClickMic") == true)
        #expect(chinese["permission.helper.product"]?.contains("Remote Mic") == false)
        #expect(english["permission.helper.product"] == "ClickMic")
    }

    @Test func accessibilityPermissionCopyFollowsMacOSVersion() throws {
        let suiteName = "RemoteMicTests.Localization.AccessibilityEra.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        let versions: [(OperatingSystemVersion, String, String)] = [
            (
                OperatingSystemVersion(majorVersion: 26, minorVersion: 6, patchVersion: 2),
                "辅助功能",
                "Accessibility"
            ),
            (
                OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 1),
                "辅助功能（新名称：设备控制和数据访问）",
                "Accessibility (new name: Device Control and Data Access)"
            ),
            (
                OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0),
                "辅助功能（新名称：设备控制和数据访问）",
                "Accessibility (new name: Device Control and Data Access)"
            ),
            (
                OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0),
                "辅助功能（新名称：系统与 App 保护覆盖）",
                "Accessibility (new name: System & App Protection Override)"
            ),
            (
                OperatingSystemVersion(majorVersion: 28, minorVersion: 0, patchVersion: 0),
                "辅助功能（新名称：系统与 App 保护覆盖）",
                "Accessibility (new name: System & App Protection Override)"
            ),
        ]

        for (version, expectedChinese, expectedEnglish) in versions {
            settings.applicationLanguage = .simplifiedChinese
            let chinese = LocalizationStore(
                settings: settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
                operatingSystemVersion: version
            )
            #expect(chinese.text("permission.accessibility.title") == expectedChinese)
            let chineseStatus = chinese.text("button_mapping.permission.accessibility_required")
            #expect(chineseStatus.contains(expectedChinese))
            #expect(!chineseStatus.contains("%{"))

            settings.applicationLanguage = .english
            let english = LocalizationStore(
                settings: settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
                operatingSystemVersion: version
            )
            #expect(english.text("permission.accessibility.title") == expectedEnglish)
            let englishStatus = english.text("button_mapping.permission.accessibility_required")
            #expect(englishStatus.contains(expectedEnglish))
            #expect(!englishStatus.contains("%{"))
        }

        let latest = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        settings.applicationLanguage = .simplifiedChinese
        let chinese = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
            operatingSystemVersion: latest
        )
        #expect(chinese.text("voice_input.permission.title") == "需要「系统与 App 保护覆盖」权限")
        #expect(chinese.text("permission.guide.title") == "系统与 App 保护覆盖")
        #expect(chinese.text("permission.guide.step.add") == "点列表下方的“+”")
        #expect(chinese.text("permission.guide.step.choose_app").contains("最近请求"))
        #expect(chinese.text("permission.guide.step.override").contains("覆盖系统保护"))
        #expect(chinese.text("permission.guide.step.confirm").contains("允许系统与 App 保护覆盖"))
        #expect(chinese.text("permission.guide.scope.title") == "巧麦会做什么，不会做什么")
        #expect(chinese.text("permission.guide.scope.body").contains("不会读取你的照片"))
        #expect(chinese.text("permission.guide.scope.body").contains("不会在后台操作其他 App"))

        settings.applicationLanguage = .english
        let english = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
            operatingSystemVersion: latest
        )
        #expect(english.text("permission.guide.title") == "System & App Protection Override")
        #expect(english.text("permission.guide.step.confirm")
            .contains("Allow System & App Protection Override"))
        #expect(english.text("permission.guide.scope.title") == "What ClickMic does and does not do")
        #expect(english.text("permission.guide.scope.body").contains("does not read your photos"))
    }

    @Test func permissionBluetoothAndOnboardingCopyMatchButtons() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )

        #expect(chinese["permission.bluetooth.open_connection"] == "打开蓝牙连接")
        #expect(chinese["permission.bluetooth.open_privacy"] == "打开蓝牙权限")
        #expect(english["permission.bluetooth.open_connection"] == "Open Bluetooth Connection")
        #expect(english["permission.bluetooth.open_privacy"] == "Open Bluetooth Permission")
        #expect(chinese["onboarding.remote.open_bluetooth"] == "打开蓝牙连接")
        #expect(english["onboarding.remote.open_bluetooth"] == "Open Bluetooth Connection")
    }

    @Test func screenshotResourceFallbackLoadsRepositoryLocalizations() throws {
        let suiteName = "RemoteMicTests.Localization.ScreenshotFallback.(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .simplifiedChinese
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )

        #expect(
            localization.text("onboarding.control_source.detail") ==
                "选择你手上的小米蓝牙遥控器，接下来会一步步完成连接"
        )
    }

    @Test func languageSelectionPersistsAndUpdatesTheLocaleImmediately() throws {
        let suiteName = "RemoteMicTests.Localization.(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(settings: settings)

        localization.select(.english)
        #expect(localization.language == .english)
        #expect(localization.locale.identifier == "en")
        #expect(AppSettings(defaults: defaults).applicationLanguage == .english)

        localization.select(.simplifiedChinese)
        #expect(localization.language == .simplifiedChinese)
        #expect(localization.locale.identifier == "zh-Hans")
        #expect(AppSettings(defaults: defaults).applicationLanguage == .simplifiedChinese)
    }

    @Test func simplifiedChineseCopyAvoidsForwardSlashes() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        for (key, value) in chinese {
            #expect(!value.contains("/"), Comment(rawValue: key))
        }
    }

    @Test func localizationFilesUseSemanticCompleteKeysAndMatchingFormats() throws {
        let localizationDirectories = try sourceLocalizationDirectories()
        let englishDirectory = try #require(
            localizationDirectories.first { $0.lastPathComponent == "en.lproj" }
        )
        let simplifiedChineseDirectory = try #require(
            localizationDirectories.first { $0.lastPathComponent == "zh-Hans.lproj" }
        )
        let english = try strings(at: englishDirectory.appendingPathComponent("Localizable.strings"))
        let chinese = try strings(
            at: simplifiedChineseDirectory.appendingPathComponent("Localizable.strings")
        )
        let englishInfo = try strings(at: englishDirectory.appendingPathComponent("InfoPlist.strings"))

        #expect(english["action.command_delete"] == "Delete to Line Start")
        #expect(english["button_mapping.action_filter.all"] == "All")
        #expect(english["action.scroll_up"] == "Scroll Up")
        #expect(english["action.scroll_down"] == "Scroll Down")
        #expect(english["action.page_up_half"] == "Half Page Up")
        #expect(english["action.page_down_half"] == "Half Page Down")
        #expect(english["keyboard.key.delete"] == "Delete")
        #expect(english["keyboard.key.left"] == "Left")
        #expect(english["keyboard.key.right"] == "Right")
        #expect(english["keyboard.key.up"] == "Up")
        #expect(english["keyboard.key.down"] == "Down")
        #expect(english["onboarding.remote.first_pairing.wake"] == "Hold the TV button for about 2 seconds until the white light at the bottom starts flashing")
        #expect(english["onboarding.remote.first_pairing.pair"] == "Then hold Home + Menu together to enter Bluetooth pairing mode")
        #expect(english["onboarding.remote.button_waiting_detail"] == "Press the center OK button or an arrow button. Do not press the microphone/voice button")
        #expect(english["onboarding.remote.voice_button_mistake.title"] == "That was the voice button")
        #expect(english["onboarding.remote.voice_button_mistake.detail"] == "This step checks button controls. Press the center OK button or an arrow button instead")
        #expect(english["onboarding.voice_tool.other.title"] == "Voice Input Tool")
        #expect(english["onboarding.voice_tool.detail"]?.contains("voice typing") == true)
        // The view builds these keys from the file name of each setup picture.
        for image in ["wechat-app-shortcuts", "feishu-settings-remove-shortcuts", "system-fn", "vokie-step-1", "vokie-step-2"] {
            let key = "onboarding.voice_tool.guide.screenshot." + image.replacingOccurrences(of: "-", with: "_")
            #expect(english[key]?.isEmpty == false && chinese[key]?.isEmpty == false, "\(key)")
        }
        for (copy, name) in [(english, "WeChat"), (chinese, "微信")] {
            let hint = try #require(copy["onboarding.voice_tool.guide.screenshot.wechat_app_shortcuts"])
            #expect(hint.contains(name) && hint.contains("Fn"))
        }
        #expect(english.contains { entry in
            entry.key.hasPrefix("onboarding.") &&
                entry.value.localizedCaseInsensitiveContains("voice tool")
        } == false)
        #expect(english["onboarding.voice_tool.system_fn.conflict"] == "The macOS Fn action needs to be changed")

        // Counter words such as “次” do not exist in English, so this unit is intentionally empty.
        let intentionallyEmptyKeys: Set<String> = ["statistics.metric.count_unit"]
        #expect(!english.isEmpty)
        for (key, value) in english {
            #expect(key.range(of: #"^[a-z0-9]+(?:[._][a-z0-9]+)*$"#, options: .regularExpression) != nil)
            if !intentionallyEmptyKeys.contains(key) {
                #expect(!value.isEmpty)
            }
            #expect(value != key)
        }

        for directory in localizationDirectories {
            let localized = try strings(at: directory.appendingPathComponent("Localizable.strings"))
            let localizedInfo = try strings(at: directory.appendingPathComponent("InfoPlist.strings"))
            if directory.lastPathComponent == "zh-Hans.lproj" {
                #expect(localized["action.command_delete"] == "删除到行首")
                #expect(localized["button_mapping.action_filter.all"] == "全部")
                #expect(localized["action.scroll_up"] == "向上滚动")
                #expect(localized["action.scroll_down"] == "向下滚动")
                #expect(localized["action.page_up_half"] == "向上翻半页")
                #expect(localized["action.page_down_half"] == "向下翻半页")
                #expect(localized["onboarding.remote.first_pairing.wake"] == "长按 TV 键约 2 秒，直到遥控器底部白灯开始闪烁")
                #expect(localized["onboarding.remote.first_pairing.pair"] == "同时长按 Home（主页）+ Menu（菜单）键，进入蓝牙配对模式")
                #expect(localized["onboarding.remote.button_waiting_detail"] == "请短按圆盘中间的确定键或任意方向键，不要按语音键")
                #expect(localized["onboarding.remote.voice_button_mistake.title"] == "刚才按的是语音键")
                #expect(localized["onboarding.remote.voice_button_mistake.detail"] == "这一步检查普通控制键。请改为短按圆盘中间的确定键或任意方向键")
                #expect(localized["onboarding.voice_tool.system_fn.conflict"] == "系统仍在使用 Fn")
            }
            #expect(Set(localized.keys) == Set(english.keys))
            #expect(Set(localizedInfo.keys) == Set(englishInfo.keys))

            for key in english.keys {
                let englishValue = try #require(english[key])
                let localizedValue = try #require(localized[key])
                if !intentionallyEmptyKeys.contains(key) {
                    #expect(!localizedValue.isEmpty)
                }
                #expect(localizedValue != key)
                #expect(formatPlaceholders(in: localizedValue) == formatPlaceholders(in: englishValue))
                #expect(!containsRestrictedUserTerm(localizedValue))
            }
        }
    }

    @Test func microphonePermissionTextNamesTheBackupMicrophoneInBothLanguages() throws {
        let key = "NSMicrophoneUsageDescription"
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/InfoPlist.strings")
        )
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/InfoPlist.strings")
        )
        let info = try #require(
            PropertyListSerialization.propertyList(
                from: Data(contentsOf: repositoryRoot.appendingPathComponent("Resources/Info.plist")),
                format: nil
            ) as? [String: Any]
        )

        let englishText = try #require(english[key])
        let chineseText = try #require(chinese[key])
        #expect(englishText.contains("ClickMic") && englishText.contains("backup microphone"))
        #expect(chineseText.contains("巧麦") && chineseText.contains("备用麦克风"))
        // Info.plist holds the fallback, so it must say the same as the English translation.
        #expect(info[key] as? String == englishText)
    }

    @Test func remoteChoiceAndSharingTextsOnlyDescribeWhatTheAppDoes() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )

        #expect(chinese["onboarding.control_source.title"] == "选择你的遥控器")
        #expect(english["onboarding.control_source.title"] == "Choose Your Remote")
        #expect(chinese["share.card.description"] == "此二维码用于打开巧麦的项目主页。")
        #expect(english["share.card.description"] == "This QR code opens the ClickMic project page.")
        #expect(chinese["voice_input.steps.tap_remote"] == chinese["voice_input.steps.hold_remote"])
        #expect(english["voice_input.steps.tap_remote"] == english["voice_input.steps.hold_remote"])
    }

    @Test func focusAndScrollingPageUsesClearNames() throws {
        let localizationDirectories = try sourceLocalizationDirectories()
        let englishDirectory = try #require(
            localizationDirectories.first { $0.lastPathComponent == "en.lproj" }
        )
        let simplifiedChineseDirectory = try #require(
            localizationDirectories.first { $0.lastPathComponent == "zh-Hans.lproj" }
        )
        let english = try strings(at: englishDirectory.appendingPathComponent("Localizable.strings"))
        let chinese = try strings(
            at: simplifiedChineseDirectory.appendingPathComponent("Localizable.strings")
        )

        #expect(chinese["settings.section.applications"] == "聚焦与翻页")
        #expect(chinese["settings.section.applications.sidebar"] == "聚焦与翻页")
        #expect(english["settings.section.applications"] == "Focus & Scrolling")
        #expect(english["settings.section.applications.sidebar"] == "Focus/Scroll")
        #expect(chinese["custom_application.page.subtitle"]?.contains("不会改变按键绑定") == true)
        #expect(english["custom_application.page.subtitle"]?.contains("do not change button bindings") == true)
        #expect(chinese["custom_application.bindings.title"] == "哪些按键会打开它")
        #expect(english["custom_application.bindings.title"] == "Buttons that open it")
    }
}

private var repositoryRoot: URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}

private func sourceLocalizationDirectories() throws -> [URL] {
    let resourcesURL = repositoryRoot.appendingPathComponent("Resources")
    return try FileManager.default.contentsOfDirectory(
        at: resourcesURL,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    )
    .filter { $0.pathExtension == "lproj" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

private func strings(at url: URL) throws -> [String: String] {
    let data = try Data(contentsOf: url)
    let propertyList = try PropertyListSerialization.propertyList(
        from: data,
        options: [],
        format: nil
    )
    return try #require(propertyList as? [String: String])
}

private func formatPlaceholders(in value: String) -> [String] {
    let expression = try! NSRegularExpression(pattern: #"%(?:[0-9]+\$)?[a-zA-Z@]"#)
    let range = NSRange(value.startIndex..., in: value)
    return expression.matches(in: value, range: range).compactMap { match in
        guard let range = Range(match.range, in: value) else { return nil }
        return String(value[range])
    }.sorted()
}

private func containsRestrictedUserTerm(_ value: String) -> Bool {
    value.range(
        of: #"RC003|ATVV|\bHID\b|\bUUID\b|virtual[ -]transport"#,
        options: [.regularExpression, .caseInsensitive]
    ) != nil
}
