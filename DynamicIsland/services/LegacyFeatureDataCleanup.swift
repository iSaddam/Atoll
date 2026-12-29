import Foundation
import Security

/// 一次性移除已下线功能留下的本地数据，避免旧内容和凭据继续占用空间。
enum LegacyFeatureDataCleanup {
    private static let cleanupMarkerKey = "didCleanRemovedFeatureDataV5"
    private static let keychainService = "com.Ebullioscopic.Atoll.AIProviderKeys"

    static func performIfNeeded(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: cleanupMarkerKey) else { return }

        // 大目录删除可能耗时，移到后台队列避免拖慢启动。
        DispatchQueue.global(qos: .utility).async {
            guard !defaults.bool(forKey: cleanupMarkerKey) else { return }
            cleanup(defaults: defaults)
        }
    }

    private static func cleanup(defaults: UserDefaults) {
        var succeeded = true

        let documentDirectories = [
            "ClipboardData",
            "NoteImages",
            "ScreenAssistantAudio",
            "ScreenAssistantScreenshots",
            "CopiedItems"
        ]
        if let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            for directoryName in documentDirectories {
                let directoryURL = documentsURL.appendingPathComponent(directoryName, isDirectory: true)
                guard FileManager.default.fileExists(atPath: directoryURL.path) else { continue }
                do {
                    try FileManager.default.removeItem(at: directoryURL)
                } catch {
                    succeeded = false
                    Logger.log(
                        "[LegacyFeatureDataCleanup] Could not remove \(directoryName): \(error.localizedDescription)",
                        category: .warning
                    )
                }
            }
        }

        // 清理已下线的暂存器持久化数据；保留用户原文件。
        if let supportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let shelfURL = supportURL
                .appendingPathComponent("DynamicIsland", isDirectory: true)
                .appendingPathComponent("Shelf", isDirectory: true)
            if FileManager.default.fileExists(atPath: shelfURL.path) {
                do {
                    try FileManager.default.removeItem(at: shelfURL)
                } catch {
                    succeeded = false
                    Logger.log(
                        "[LegacyFeatureDataCleanup] Could not remove DynamicIsland/Shelf: \(error.localizedDescription)",
                        category: .warning
                    )
                }
            }

            // 扩展模块已移除，清理旧的扩展快照目录。
            let extensionsURL = supportURL.appendingPathComponent("AtollExtensions", isDirectory: true)
            if FileManager.default.fileExists(atPath: extensionsURL.path) {
                do {
                    try FileManager.default.removeItem(at: extensionsURL)
                } catch {
                    succeeded = false
                    Logger.log(
                        "[LegacyFeatureDataCleanup] Could not remove AtollExtensions: \(error.localizedDescription)",
                        category: .warning
                    )
                }
            }
        }

        for key in removedDefaultsKeys {
            defaults.removeObject(forKey: key)
        }

        for account in removedKeychainAccounts {
            let status = deleteKeychainItem(account: account)
            if status != errSecSuccess && status != errSecItemNotFound {
                succeeded = false
                Logger.log(
                    "[LegacyFeatureDataCleanup] Could not remove \(account) from Keychain (OSStatus \(status))",
                    category: .warning
                )
            }
        }

        for service in removedKeychainServices {
            let status = deleteKeychainItems(service: service)
            if status != errSecSuccess && status != errSecItemNotFound {
                succeeded = false
                Logger.log(
                    "[LegacyFeatureDataCleanup] Could not remove \(service) from Keychain (OSStatus \(status))",
                    category: .warning
                )
            }
        }

        // 仅在全部清理成功后落标记，失败项可在下次启动继续重试。
        if succeeded {
            defaults.set(true, forKey: cleanupMarkerKey)
        }
    }

    private static let removedDefaultsKeys = [
        "enableLockScreenTimerWidget",
        "lockScreenTimerVerticalOffset",
        "lockScreenTimerWidgetWidth",
        "lockScreenTimerGlassStyle",
        "lockScreenTimerGlassCustomizationMode",
        "lockScreenTimerLiquidGlassVariant",
        "lockScreenTimerWidgetUsesBlur",
        "enableTerminalFeature",
        "terminalShellPath",
        "terminalFontFamily",
        "terminalFontSize",
        "terminalOpacity",
        "terminalMaxHeightFraction",
        "terminalCursorStyle",
        "terminalScrollbackLines",
        "terminalOptionAsMeta",
        "terminalMouseReporting",
        "terminalBoldAsBright",
        "terminalBackgroundColor",
        "terminalForegroundColor",
        "terminalCursorColor",
        "terminalStickyMode",
        "terminalOpenWhileCommandRuns",
        "timerAlertDurationSeconds",
        "timerAlertRepeatIntervalMinutes",
        "enableTimerFeature",
        "timerDisplayMode",
        "timerPresets",
        "showTimerPresetsInNotchTab",
        "timerIconColorMode",
        "timerSolidColor",
        "timerShowsCountdown",
        "timerShowsLabel",
        "timerShowsProgress",
        "timerProgressStyle",
        "mirrorSystemTimer",
        "timerInputStyle",
        "timerControlWindowEnabled",
        "customTimerDuration",
        "customTimerSoundPath",
        "enableClipboardManager",
        "clipboardHistorySize",
        "persistClipboardHistory",
        "showClipboardIcon",
        "clipboardDisplayMode",
        "clipboardPanelOpensAtPointer",
        "clipboardProvider",
        "ClipboardHistory",
        "ClipboardPinnedItems",
        "didMigrateClipboardShortcutToV",
        "enableScreenAssistant",
        "geminiApiKey",
        "openaiApiKey",
        "claudeApiKey",
        "groqApiKey",
        "selectedAIProvider",
        "selectedAIModel",
        "enableThinkingMode",
        "localModelEndpoint",
        "openaiBaseURL",
        "openaiCustomModelID",
        "ScreenAssistantFiles",
        "enableNotes",
        "enableNotePinning",
        "enableNoteSearch",
        "enableNoteColorFiltering",
        "enableCreateFromClipboard",
        "enableNoteCharCount",
        "savedNotes",
        "enableAppleNotesSync",
        "appleNotesLastSyncDate",
        "dynamicShelf",
        "openShelfByDefault",
        "quickShareProvider",
        "localSendSelectedDeviceID",
        "localSendDevicePickerGlassMode",
        "localSendDevicePickerLiquidGlassVariant",
        "copyOnDrag",
        "allowMoveOnDrag",
        "autoRemoveShelfItems",
        "expandedDragDetection",
        "enableShelfConversion",
        "shelfConversionReplacesOriginalItem",
        "enableStatsFeature",
        "autoStartStatsMonitoring",
        "statsStopWhenNotchCloses",
        "statsUpdateInterval",
        "showCpuGraph",
        "showMemoryGraph",
        "showGpuGraph",
        "showNetworkGraph",
        "showDiskGraph",
        "cpuTemperatureUnit",
        "enableExtensionFileSharing",
        "enableThirdPartyExtensions",
        "enableExtensionLiveActivities",
        "enableExtensionLockScreenWidgets",
        "enableExtensionNotchExperiences",
        "enableExtensionNotchTabs",
        "enableExtensionNotchMinimalisticOverrides",
        "enableExtensionNotchInteractiveWebViews",
        "extensionAuthorizationEntries",
        "extensionRateLimitRecords",
        "extensionDiagnosticsLoggingEnabled",
        "extensionLiveActivityCapacity",
        "extensionLockScreenWidgetCapacity",
        "extensionNotchExperienceCapacity",
        // Color Picker 与 LLM Usage 已下线：清理对应的偏好设置。
        "ColorPickerHistory",
        "enableColorPickerFeature",
        "showColorFormats",
        "colorPickerDisplayMode",
        "colorHistorySize",
        "showColorPickerIcon",
        "enableLLMUsageFeature",
        "enableUsageRemainingDisplay",
        "enableClaudeProvider",
        "enableCodexProvider",
        "enableCopilotProvider",
        "copilotHost",
        "enableCursorProvider",
        "enableAntigravityProvider",
        "enableNewAPIProvider",
        "enableOpenRouterProvider",
        "enableDeepSeekProvider",
        "openRouterUsageAnalytics",
        "newAPIAccounts",
        // 独立锁屏提醒小组件链路已移除：清理遗留的偏好设置。
        "enableLockScreenReminderWidget",
        "lockScreenReminderWidgetHorizontalAlignment",
        "lockScreenReminderWidgetVerticalOffset"
    ]

    private static let removedKeychainAccounts = [
        "gemini-api-key",
        "openai-api-key",
        "claude-api-key",
        "groq-api-key",
        "openai-compatible-api-key"
    ]

    /// LLM Usage 写入过的 Keychain service（账号 ID / host 不固定，按 service 整体清理）。
    private static let removedKeychainServices = [
        "com.Ebullioscopic.Atoll.openrouter",
        "com.Ebullioscopic.Atoll.deepseek",
        "com.Ebullioscopic.Atoll.new-api",
        "com.Ebullioscopic.Atoll.copilot-usage"
    ]

    private static func deleteKeychainItem(account: String, service: String = keychainService) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        return SecItemDelete(query as CFDictionary)
    }

    private static func deleteKeychainItems(service: String) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return errSecSuccess }
        guard status == errSecSuccess else { return status }
        let items = result as? [[String: Any]] ?? []
        var finalStatus: OSStatus = errSecSuccess
        for item in items {
            guard let account = item[kSecAttrAccount as String] as? String else { continue }
            let deleteStatus = deleteKeychainItem(account: account, service: service)
            if deleteStatus != errSecSuccess && deleteStatus != errSecItemNotFound {
                finalStatus = deleteStatus
            }
        }
        return finalStatus
    }
}
