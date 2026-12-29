/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

import AppKit
import ApplicationServices
import Foundation

/// 播放器菜单栏当前显示的随机/循环状态。
struct MenuDrivenPlaybackModes: Equatable {
    let isShuffled: Bool
    let repeatMode: RepeatMode
}

/// 读取/操作播放器菜单栏的公共 AX 工具。
///
/// 网易云音乐与 QQ 音乐都没有 AppleScript 字典，MediaRemote 也不转交随机、循环和喜欢命令；
/// 它们自带的菜单栏项是唯一既能看到状态又能触发动作的公开接口。所有跨进程 AX 调用都放到
/// 后台串行队列并设置单元素超时，避免播放器卡住时拖慢主线程。
enum MenuBarPlayerAX {
    static let messagingTimeout: Float = 1

    private static let queue = DispatchQueue(
        label: "com.atoll.menuBarPlayerControls",
        qos: .userInitiated
    )

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func runningApplication(bundleIdentifier: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .first { !$0.isTerminated }
    }

    static func onQueue<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: work())
            }
        }
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> Any? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    static func role(_ element: AXUIElement) -> String {
        attribute(element, kAXRoleAttribute) as? String ?? ""
    }

    static func title(_ element: AXUIElement) -> String {
        (attribute(element, kAXTitleAttribute) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func isChecked(_ element: AXUIElement) -> Bool {
        !((attribute(element, kAXMenuItemMarkCharAttribute) as? String) ?? "").isEmpty
    }

    static func commandCharacter(_ element: AXUIElement) -> String? {
        attribute(element, "AXMenuItemCmdChar") as? String
    }

    static func press(_ element: AXUIElement) -> Bool {
        if let enabled = attribute(element, kAXEnabledAttribute) as? Bool, !enabled {
            return false
        }
        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    /// 返回所有顶层菜单里的直接菜单项；需要访问子菜单时再调用 ``submenuItems(of:)``。
    static func topLevelMenuItems(bundleIdentifier: String) -> [AXUIElement]? {
        guard isTrusted,
              let app = runningApplication(bundleIdentifier: bundleIdentifier) else { return nil }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, messagingTimeout)
        guard let menuBarValue = attribute(appElement, kAXMenuBarAttribute) else { return nil }
        let menuBar = menuBarValue as! AXUIElement
        AXUIElementSetMessagingTimeout(menuBar, messagingTimeout)

        var items: [AXUIElement] = []
        for barItem in (attribute(menuBar, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            AXUIElementSetMessagingTimeout(barItem, messagingTimeout)
            for menu in (attribute(barItem, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                guard role(menu) == kAXMenuRole else { continue }
                AXUIElementSetMessagingTimeout(menu, messagingTimeout)
                for item in (attribute(menu, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                    AXUIElementSetMessagingTimeout(item, messagingTimeout)
                    if role(item) == kAXMenuItemRole {
                        items.append(item)
                    }
                }
            }
        }
        return items.isEmpty ? nil : items
    }

    /// 菜单项下一层子菜单（若存在）里的菜单项。
    static func submenuItems(of item: AXUIElement) -> [AXUIElement] {
        let children = (attribute(item, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        for child in children where role(child) == kAXMenuRole {
            AXUIElementSetMessagingTimeout(child, messagingTimeout)
            let items = ((attribute(child, kAXChildrenAttribute) as? [AXUIElement]) ?? [])
                .filter { role($0) == kAXMenuItemRole }
            if !items.isEmpty { return items }
        }
        return []
    }

    /// 轮询直到读到期望值；读不到（nil）视为尚未稳定，不会误判成功。
    static func waitFor(_ value: Bool, polls: Int, interval: TimeInterval, read: () -> Bool?) -> Bool {
        for _ in 0..<max(polls, 0) {
            if interval > 0 { Thread.sleep(forTimeInterval: interval) }
            if read() == value { return true }
        }
        return false
    }
}

// MARK: - QQ 音乐

/// QQ 音乐菜单栏「播放控制」里的喜欢与播放模式。
///
/// 「喜欢歌曲」与「取消喜欢」是同一项的两种标题；「播放模式」子菜单提供顺序播放、随机播放、
/// 单曲循环三档，并给当前档打勾。QQ 没有列表循环，所以循环只在关闭与单曲循环之间切换。
enum QQMusicMenuControl {
    static let bundleIdentifier = "com.tencent.QQMusicMac"

    private static let likedTitles: Set<String> = ["取消喜欢", "取消喜歡", "从我喜欢删除", "從我喜歡刪除"]
    private static let notLikedTitles: Set<String> = [
        "喜欢歌曲", "喜歡歌曲", "添加到我喜欢", "添加到喜歡", "喜欢", "喜歡", "Like"
    ]
    private static let sequentialTitles: Set<String> = ["顺序播放", "順序播放"]
    private static let shuffleTitles: Set<String> = ["随机播放", "隨機播放"]
    private static let repeatOneTitles: Set<String> = ["单曲循环", "單曲循環"]

    private enum PlaybackModeKind {
        case sequential
        case shuffle
        case repeatOne
    }

    static var isAvailable: Bool {
        MenuBarPlayerAX.isTrusted
            && RunningApplicationsCache.shared.isRunning(bundleIdentifier)
    }

    static func favoriteState(forTitle title: String, checked: Bool) -> Bool? {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if likedTitles.contains(normalized) { return true }
        if notLikedTitles.contains(normalized) { return checked }
        return nil
    }

    static func readFavorited() async -> Bool? {
        guard isAvailable else { return nil }
        return await MenuBarPlayerAX.onQueue { readFavoritedSync() }
    }

    @discardableResult
    static func setFavorited(_ favorited: Bool) async -> Bool {
        guard isAvailable else { return false }
        return await MenuBarPlayerAX.onQueue { setFavoritedSync(favorited) }
    }

    static func readModes() async -> MenuDrivenPlaybackModes? {
        guard isAvailable else { return nil }
        return await MenuBarPlayerAX.onQueue { readModesSync() }
    }

    @discardableResult
    static func setShuffled(_ shuffled: Bool) async -> Bool {
        guard isAvailable else { return false }
        return await MenuBarPlayerAX.onQueue { setShuffledSync(shuffled) }
    }

    @discardableResult
    static func setRepeatMode(_ mode: RepeatMode) async -> Bool {
        guard isAvailable else { return false }
        return await MenuBarPlayerAX.onQueue { setRepeatModeSync(mode) }
    }

    // MARK: Synchronous AX work (always runs on the shared background queue)

    private static func readFavoritedSync() -> Bool? {
        guard let items = MenuBarPlayerAX.topLevelMenuItems(bundleIdentifier: bundleIdentifier) else {
            return nil
        }
        return favoriteItem(in: items)?.state
    }

    private static func setFavoritedSync(_ favorited: Bool) -> Bool {
        guard let items = MenuBarPlayerAX.topLevelMenuItems(bundleIdentifier: bundleIdentifier),
              let match = favoriteItem(in: items) else { return false }
        if match.state == favorited { return true }
        guard MenuBarPlayerAX.press(match.element) else { return false }
        // QQ 的标题大约 1 秒内翻转；确认翻转后再算成功，失败由调用方回滚 UI。
        return MenuBarPlayerAX.waitFor(favorited, polls: 20, interval: 0.1) {
            guard let fresh = MenuBarPlayerAX.topLevelMenuItems(bundleIdentifier: bundleIdentifier) else {
                return nil
            }
            return favoriteItem(in: fresh)?.state
        }
    }

    private static func favoriteItem(in items: [AXUIElement]) -> (element: AXUIElement, state: Bool)? {
        var fallback: (element: AXUIElement, state: Bool)?
        for item in items {
            let title = MenuBarPlayerAX.title(item)
            guard let state = favoriteState(forTitle: title, checked: MenuBarPlayerAX.isChecked(item)) else {
                continue
            }
            // 英文 “Like” 太常见，优先匹配带 ⌘L 的那一项，避免误按其它菜单。
            if title == "Like", MenuBarPlayerAX.commandCharacter(item) == "L" {
                return (item, state)
            }
            if fallback == nil { fallback = (item, state) }
        }
        return fallback
    }

    private static func modeKind(for title: String) -> PlaybackModeKind? {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if sequentialTitles.contains(normalized) { return .sequential }
        if shuffleTitles.contains(normalized) { return .shuffle }
        if repeatOneTitles.contains(normalized) { return .repeatOne }
        return nil
    }

    private static func modeItems(in items: [AXUIElement]) -> [AXUIElement]? {
        for item in items {
            let submenu = MenuBarPlayerAX.submenuItems(of: item)
            guard submenu.count >= 2 else { continue }
            let known = submenu.filter { modeKind(for: MenuBarPlayerAX.title($0)) != nil }
            if known.count >= 2 { return known }
        }
        // 部分版本把三种播放模式直接列在菜单里，而不是收进子菜单。
        let direct = items.filter { modeKind(for: MenuBarPlayerAX.title($0)) != nil }
        return direct.count >= 2 ? direct : nil
    }

    private static func readModesSync() -> MenuDrivenPlaybackModes? {
        guard let items = MenuBarPlayerAX.topLevelMenuItems(bundleIdentifier: bundleIdentifier),
              let modes = modeItems(in: items),
              let checked = modes.first(where: MenuBarPlayerAX.isChecked) else { return nil }
        switch modeKind(for: MenuBarPlayerAX.title(checked)) {
        case .sequential:
            return MenuDrivenPlaybackModes(isShuffled: false, repeatMode: .off)
        case .shuffle:
            return MenuDrivenPlaybackModes(isShuffled: true, repeatMode: .off)
        case .repeatOne:
            return MenuDrivenPlaybackModes(isShuffled: false, repeatMode: .one)
        case nil:
            return nil
        }
    }

    private static func setShuffledSync(_ shuffled: Bool) -> Bool {
        guard let current = readModesSync() else { return false }
        if current.isShuffled == shuffled { return true }
        guard let items = MenuBarPlayerAX.topLevelMenuItems(bundleIdentifier: bundleIdentifier),
              let modes = modeItems(in: items) else { return false }
        let targets = shuffled ? shuffleTitles : sequentialTitles
        guard let target = modes.first(where: { targets.contains(MenuBarPlayerAX.title($0)) }) else {
            return false
        }
        guard MenuBarPlayerAX.press(target) else { return false }
        // QQ 要 0.6~2 秒才移动勾选；等勾选落定再返回，否则紧随其后的菜单轮询会读回旧状态覆盖 UI。
        return MenuBarPlayerAX.waitFor(shuffled, polls: 30, interval: 0.1) {
            readModesSync()?.isShuffled
        }
    }

    private static func setRepeatModeSync(_ mode: RepeatMode) -> Bool {
        guard let current = readModesSync() else { return false }
        if !current.isShuffled && current.repeatMode == mode { return true }
        let targets: Set<String>
        switch mode {
        case .off: targets = sequentialTitles
        case .one: targets = repeatOneTitles
        case .all: return false
        }
        guard let items = MenuBarPlayerAX.topLevelMenuItems(bundleIdentifier: bundleIdentifier),
              let modes = modeItems(in: items),
              let target = modes.first(where: { targets.contains(MenuBarPlayerAX.title($0)) }) else {
            return false
        }
        guard MenuBarPlayerAX.press(target) else { return false }
        return MenuBarPlayerAX.waitFor(true, polls: 30, interval: 0.1) {
            guard let fresh = readModesSync() else { return nil }
            return !fresh.isShuffled && fresh.repeatMode == mode
        }
    }
}

// MARK: - 网易云音乐

/// 网易云音乐菜单栏「控制」里的喜欢、随机与循环。
///
/// 「喜欢歌曲」与「取消喜欢」是同一项的两种标题（英文界面为 Like / Dislike），部分版本还用勾号
/// 标记已喜欢；随机播放是带勾的开关项，「循环播放」子菜单包含关、单曲、全部三档。
/// 如果正在运行的客户端不在菜单里暴露这些勾选状态，读取会返回 nil，调用方回退到原有行为。
enum NetEaseMenuControl {
    static let bundleIdentifier = "com.netease.163music"

    private static let likedTitles: Set<String> = ["取消喜欢", "取消喜歡", "Dislike", "Unlike"]
    private static let notLikedTitles: Set<String> = ["喜欢歌曲", "喜歡歌曲", "喜欢", "喜歡", "Like"]
    private static let shuffleTitles: Set<String> = ["随机播放", "隨機播放", "随机", "Shuffle"]
    private static let repeatMenuTitles: Set<String> = ["循环播放", "循環播放", "Repeat"]
    private static let repeatOffTitles: Set<String> = ["关", "關", "关闭", "關閉", "Off"]
    private static let repeatOneTitles: Set<String> = ["单曲", "單曲", "单曲循环", "單曲循環", "One"]
    private static let repeatAllTitles: Set<String> = ["全部", "列表循环", "清單循環", "All"]

    static var isAvailable: Bool {
        MenuBarPlayerAX.isTrusted
            && RunningApplicationsCache.shared.isRunning(bundleIdentifier)
    }

    static func favoriteState(forTitle title: String, checked: Bool) -> Bool? {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if likedTitles.contains(normalized) { return true }
        if notLikedTitles.contains(normalized) { return checked }
        return nil
    }

    static func readFavorited() async -> Bool? {
        guard isAvailable else { return nil }
        return await MenuBarPlayerAX.onQueue { readFavoritedSync() }
    }

    @discardableResult
    static func setFavorited(_ favorited: Bool) async -> Bool {
        guard isAvailable else { return false }
        return await MenuBarPlayerAX.onQueue { setFavoritedSync(favorited) }
    }

    static func readModes() async -> MenuDrivenPlaybackModes? {
        guard isAvailable else { return nil }
        return await MenuBarPlayerAX.onQueue { readModesSync() }
    }

    @discardableResult
    static func setShuffled(_ shuffled: Bool) async -> Bool {
        guard isAvailable else { return false }
        return await MenuBarPlayerAX.onQueue { setShuffledSync(shuffled) }
    }

    @discardableResult
    static func setRepeatMode(_ mode: RepeatMode) async -> Bool {
        guard isAvailable else { return false }
        return await MenuBarPlayerAX.onQueue { setRepeatModeSync(mode) }
    }

    // MARK: Synchronous AX work (always runs on the shared background queue)

    private static func readFavoritedSync() -> Bool? {
        guard let items = MenuBarPlayerAX.topLevelMenuItems(bundleIdentifier: bundleIdentifier) else {
            return nil
        }
        return favoriteItem(in: items)?.state
    }

    private static func setFavoritedSync(_ favorited: Bool) -> Bool {
        guard let items = MenuBarPlayerAX.topLevelMenuItems(bundleIdentifier: bundleIdentifier),
              let match = favoriteItem(in: items) else { return false }
        if match.state == favorited { return true }
        guard MenuBarPlayerAX.press(match.element) else { return false }
        // 网易云约 1.5 秒内更新标题；确认翻转后再算成功，失败由调用方回滚 UI。
        return MenuBarPlayerAX.waitFor(favorited, polls: 25, interval: 0.1) {
            guard let fresh = MenuBarPlayerAX.topLevelMenuItems(bundleIdentifier: bundleIdentifier) else {
                return nil
            }
            return favoriteItem(in: fresh)?.state
        }
    }

    private static func favoriteItem(in items: [AXUIElement]) -> (element: AXUIElement, state: Bool)? {
        var fallback: (element: AXUIElement, state: Bool)?
        for item in items {
            let title = MenuBarPlayerAX.title(item)
            guard let state = favoriteState(forTitle: title, checked: MenuBarPlayerAX.isChecked(item)) else {
                continue
            }
            // 英文界面里 Like/Dislike 都是常见词，优先认快捷键为 ⌘L 的那一项。
            if isLatinFavoriteTitle(title), MenuBarPlayerAX.commandCharacter(item) == "L" {
                return (item, state)
            }
            if fallback == nil { fallback = (item, state) }
        }
        return fallback
    }

    private static func isLatinFavoriteTitle(_ title: String) -> Bool {
        let lower = title.lowercased()
        return lower == "like" || lower == "dislike" || lower == "unlike"
    }

    private static func repeatItems(in items: [AXUIElement]) -> [AXUIElement]? {
        for item in items where repeatMenuTitles.contains(MenuBarPlayerAX.title(item)) {
            let submenu = MenuBarPlayerAX.submenuItems(of: item)
            let known = submenu.filter { submenuItemKind(forTitle: MenuBarPlayerAX.title($0)) != nil }
            if !known.isEmpty { return submenu }
        }
        // 父项名称随版本变化时，退而查找包含多个循环档位的子菜单。
        for item in items {
            let submenu = MenuBarPlayerAX.submenuItems(of: item)
            guard submenu.count >= 2 else { continue }
            let known = submenu.filter { submenuItemKind(forTitle: MenuBarPlayerAX.title($0)) != nil }
            if known.count >= 2 { return submenu }
        }
        return nil
    }

    private static func submenuItemKind(forTitle title: String) -> RepeatMode? {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if repeatOffTitles.contains(normalized) { return .off }
        if repeatOneTitles.contains(normalized) { return .one }
        if repeatAllTitles.contains(normalized) { return .all }
        return nil
    }

    private static func shuffleItem(in items: [AXUIElement]) -> AXUIElement? {
        items.first { item in
            let title = MenuBarPlayerAX.title(item)
            return shuffleTitles.contains(title)
                || title.contains("随机")
                || title.contains("隨機")
                || title.caseInsensitiveCompare("Shuffle") == .orderedSame
        }
    }

    private static func readModesSync() -> MenuDrivenPlaybackModes? {
        guard let items = MenuBarPlayerAX.topLevelMenuItems(bundleIdentifier: bundleIdentifier) else {
            return nil
        }
        // 随机开启时「循环播放」子菜单可能仍保留旧勾选，优先看随机开关的勾。
        if let shuffle = shuffleItem(in: items), MenuBarPlayerAX.isChecked(shuffle) {
            return MenuDrivenPlaybackModes(isShuffled: true, repeatMode: .off)
        }
        guard let repeatItems = repeatItems(in: items),
              let checked = repeatItems.first(where: MenuBarPlayerAX.isChecked),
              let mode = submenuItemKind(forTitle: MenuBarPlayerAX.title(checked)) else { return nil }
        return MenuDrivenPlaybackModes(isShuffled: false, repeatMode: mode)
    }

    private static func setShuffledSync(_ shuffled: Bool) -> Bool {
        guard let current = readModesSync() else { return false }
        if current.isShuffled == shuffled { return true }
        guard let items = MenuBarPlayerAX.topLevelMenuItems(bundleIdentifier: bundleIdentifier),
              let shuffle = shuffleItem(in: items) else { return false }
        guard MenuBarPlayerAX.press(shuffle) else { return false }
        return MenuBarPlayerAX.waitFor(shuffled, polls: 12, interval: 0.1) {
            readModesSync()?.isShuffled
        }
    }

    private static func setRepeatModeSync(_ mode: RepeatMode) -> Bool {
        guard let current = readModesSync() else { return false }
        if !current.isShuffled && current.repeatMode == mode { return true }
        let targets: Set<String>
        switch mode {
        case .off: targets = repeatOffTitles
        case .one: targets = repeatOneTitles
        case .all: targets = repeatAllTitles
        }
        guard let items = MenuBarPlayerAX.topLevelMenuItems(bundleIdentifier: bundleIdentifier),
              let repeatItems = repeatItems(in: items),
              let target = repeatItems.first(where: { targets.contains(MenuBarPlayerAX.title($0)) }) else {
            return false
        }
        guard MenuBarPlayerAX.press(target) else { return false }
        return MenuBarPlayerAX.waitFor(true, polls: 12, interval: 0.1) {
            guard let fresh = readModesSync() else { return nil }
            return !fresh.isShuffled && fresh.repeatMode == mode
        }
    }
}

// MARK: - 菜单驱动的随机/循环读取

/// 菜单读取结果；TIDAL 的随机与循环分别查询，可能只拿到其中一项。
struct MenuDrivenPlaybackModesSnapshot {
    let isShuffled: Bool?
    let repeatMode: RepeatMode?
}

/// 把 TIDAL 与新接入的 QQ 音乐、网易云音乐统一成同一种模式来源。
enum MenuDrivenPlaybackModesReader {
    static func ownsPlaybackModes(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        switch bundleIdentifier {
        case TidalAccessibility.bundleIdentifier:
            return true
        case QQMusicController.bundleIdentifier:
            // 未授权辅助功能时回退到原有的 Media Remote 行为，允许其乐观状态生效。
            return QQMusicMenuControl.isAvailable
        case NetEaseCloudMusicController.bundleIdentifier:
            return NetEaseMenuControl.isAvailable
        default:
            return false
        }
    }

    static func read(for bundleIdentifier: String) async -> MenuDrivenPlaybackModesSnapshot? {
        switch bundleIdentifier {
        case TidalAccessibility.bundleIdentifier:
            guard TidalAccessibility.isAvailable else { return nil }
            let shuffled = await TidalAccessibility.isShuffled()
            let mode = await TidalAccessibility.repeatMode()
            guard shuffled != nil || mode != nil else { return nil }
            return MenuDrivenPlaybackModesSnapshot(isShuffled: shuffled, repeatMode: mode)
        case QQMusicController.bundleIdentifier:
            guard let modes = await QQMusicMenuControl.readModes() else { return nil }
            return MenuDrivenPlaybackModesSnapshot(
                isShuffled: modes.isShuffled,
                repeatMode: modes.repeatMode
            )
        case NetEaseCloudMusicController.bundleIdentifier:
            guard let modes = await NetEaseMenuControl.readModes() else { return nil }
            return MenuDrivenPlaybackModesSnapshot(
                isShuffled: modes.isShuffled,
                repeatMode: modes.repeatMode
            )
        default:
            return nil
        }
    }
}
