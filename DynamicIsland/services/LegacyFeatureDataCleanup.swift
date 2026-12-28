import Foundation
import Security

/// 一次性移除已下线功能留下的本地数据，避免旧内容和凭据继续占用空间。
enum LegacyFeatureDataCleanup {
    private static let cleanupMarkerKey = "didCleanRemovedFeatureDataV3"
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
        "extensionNotchExperienceCapacity"
    ]

    private static let removedKeychainAccounts = [
        "gemini-api-key",
        "openai-api-key",
        "claude-api-key",
        "groq-api-key",
        "openai-compatible-api-key"
    ]

    private static func deleteKeychainItem(account: String) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        return SecItemDelete(query as CFDictionary)
    }
}
