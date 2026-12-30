/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * Originally from boring.notch project
 * Modified and adapted for Atoll (DynamicIsland)
 * See NOTICE for details.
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

import Defaults
import Foundation
import SwiftUI

let downloadSneakSize: CGSize = .init(width: 65, height: 1)
let batterySneakSize: CGSize = .init(width: 160, height: 1)

/// Layout budgets applied to the home view only while the side lyrics panel is active
enum SideLyricsLayout {
    /// Room the standard player needs for its album art and five-button control row
    static let minimumPlayerWidth: CGFloat = 380

    /// Room the webcam mirror needs to stay usable next to the player
    static let minimumMirrorWidth: CGFloat = 220

    /// Spacing between the player, mirror, and lyrics panel columns
    static let hStackSpacing: CGFloat = 20

    /// Combined home-view and notch content insets surrounding those columns
    static let combinedInset: CGFloat = 40
}

/// 首页是否至少启用了一个组件（日历、活动监视器或 Agent 活动）。
func homeWidgetsEnabled() -> Bool {
    Defaults[.showCalendar]
        || Defaults[.showActivityMonitor]
        || Defaults[.showAgentActivity]
}

/// 当前实际显示的首页组件：选中的组件被关闭时自动回退到另一个已启用的组件。
func resolvedHomeWidget() -> HomeWidget? {
    let enabled = HomeWidget.allCases.filter { widget in
        switch widget {
        case .calendar: return Defaults[.showCalendar]
        case .activityMonitor: return Defaults[.showActivityMonitor]
        case .agentActivity: return Defaults[.showAgentActivity]
        }
    }

    let selected = Defaults[.selectedHomeWidget]
    if enabled.contains(selected) { return selected }
    return enabled.first
}

/// Whether the home view puts its selected content (calendar, activity monitor…)
/// beside the music player while the player is on screen (#920).
func homeWidgetShownBesidePlayer() -> Bool {
    homeWidgetsEnabled() && Defaults[.showCalendarBesideMusicPlayer]
}

func sideLyricsRequiredNotchWidth() -> CGFloat {
    guard Defaults[.enableLyrics],
          !homeWidgetShownBesidePlayer(),
          !Defaults[.enableMinimalisticUI],
          Defaults[.showStandardMediaControls],
          (!Defaults[.autoHideInactiveNotchMediaPlayer] || MusicManager.shared.hasActiveSession)
    else { return 0 }

    let panelWidth = max(0, Defaults[.lyricsPanelWidth])
    let offsetDistance = abs(Defaults[.lyricsPanelOffset])
    let mirrorWidth = Defaults[.showMirror] && WebcamManager.shared.cameraAvailable
        ? SideLyricsLayout.minimumMirrorWidth + SideLyricsLayout.hStackSpacing
        : 0

    // Include the home-view and notch content insets so the player receives
    // the same usable width it had before the panel was added.
    return SideLyricsLayout.minimumPlayerWidth
        + panelWidth
        + SideLyricsLayout.hStackSpacing
        + offsetDistance
        + mirrorWidth
        + SideLyricsLayout.combinedInset
}

/// Columns the home view gives the calendar and the mirror when both sit
/// beside the standard music player, so neither squeezes the player (#447, #800).
enum HomeWidgetsLayout {
    /// Width the compact calendar keeps beside the player and the mirror
    static let calendarWidth: CGFloat = 215

    /// Width of the square mirror preview beside the player and the calendar
    static let mirrorWidth: CGFloat = 130
}

/// Whether the music player, the compact calendar and the mirror are all on the home view.
/// Mirrors the conditions ``NotchHomeView`` lays them out under.
func homeWidgetsShareHomeView() -> Bool {
    homeWidgetShownBesidePlayer()
        && Defaults[.showMirror]
        && WebcamManager.shared.cameraAvailable
        && !Defaults[.enableMinimalisticUI]
        && Defaults[.showStandardMediaControls]
        && (!Defaults[.autoHideInactiveNotchMediaPlayer] || MusicManager.shared.hasActiveSession)
}

/// Width the open notch needs for the home view's columns, or 0 when the
/// configured width always suffices.
func homeContentRequiredNotchWidth() -> CGFloat {
    let widgetsWidth = homeWidgetsShareHomeView()
        ? SideLyricsLayout.minimumPlayerWidth
            + HomeWidgetsLayout.calendarWidth
            + HomeWidgetsLayout.mirrorWidth
            + SideLyricsLayout.hStackSpacing * 2
            + SideLyricsLayout.combinedInset
        : 0
    return max(sideLyricsRequiredNotchWidth(), widgetsWidth)
}

var openNotchSize: CGSize {
    let storedWidth = Defaults[.openNotchWidth]
    let minWidth = currentRecommendedMinimumNotchWidth()
    let maxWidth = maxAllowedNotchWidth()
    let width = min(max(storedWidth, minWidth, homeContentRequiredNotchWidth()), maxWidth)
    return .init(width: width, height: 200)
}

/// Maximum notch width based on the current screen's point width.
/// Prevents the notch from extending beyond the screen on scaled displays.
func maxAllowedNotchWidth(for screenName: String? = nil) -> CGFloat {
    let screen: NSScreen?
    if let screenName {
        screen = NSScreen.screen(named: screenName)
    } else {
        screen = NSScreen.main
    }
    guard let screenWidth = screen?.frame.width, screenWidth > 0 else {
        return 900
    }
    return max(screenWidth - 60, 400)
}

/// Convenience for the main screen.
func maxAllowedNotchWidth() -> CGFloat {
    maxAllowedNotchWidth(for: nil)
}

// MARK: - Tab-Based Notch Width

/// Counts the number of currently enabled standard notch tabs.
/// Mirrors the tab-building logic in ``TabSelectionView``.
func enabledStandardTabCount() -> Int {
    var count = 0

    // Home tab
    if Defaults[.showStandardMediaControls] || homeWidgetsEnabled() || Defaults[.showMirror] {
        count += 1
    }

    return count
}

/// Width the leading tab rail occupies: the icons plus the gap to the content.
let tabRailWidth: CGFloat = 42

/// Whether the open notch draws its tabs as a leading rail. Minimalistic mode
/// has no tab bar at all, so the rail never shows there.
func isLeadingTabRailActive() -> Bool {
    // 首页是唯一固定视图，标签栏不渲染，前导栏也不再占用内容宽度。
    false
}

/// Returns the recommended minimum notch width for the given tab count.
func recommendedMinimumNotchWidth(forTabCount count: Int) -> CGFloat {
    // A rail spends height per tab rather than width, so the tab count stops
    // driving the width. What the leading position still needs is the 640pt of
    // content a header of up to four tabs leaves, plus the width the rail takes
    // out of it — a constant 682pt, under the 690 and 770 a header row asks for
    // at five and six tabs.
    if isLeadingTabRailActive() { return 640 + tabRailWidth }
    if count >= 6 { return 770 }
    if count >= 5 { return 690 }
    return 640
}

/// Returns the recommended minimum notch width for the current tab configuration.
func currentRecommendedMinimumNotchWidth() -> CGFloat {
    recommendedMinimumNotchWidth(forTabCount: enabledStandardTabCount())
}

/// Enforces the minimum notch width based on current tab count.
/// Also clamps to screen width so the notch never exceeds the display.
/// Only adjusts when not in minimalistic mode.
func enforceMinimumNotchWidth() {
    guard !Defaults[.enableMinimalisticUI] else { return }
    let minWidth = currentRecommendedMinimumNotchWidth()
    let maxWidth = maxAllowedNotchWidth()
    var width = Defaults[.openNotchWidth]
    if width < minWidth { width = minWidth }
    if width > maxWidth { width = maxWidth }
    if Defaults[.openNotchWidth] != width {
        Defaults[.openNotchWidth] = width
    }
}
private let minimalisticBaseOpenNotchSize: CGSize = .init(width: 420, height: 180)
// 10pt top padding + 40pt lyrics content; keep in sync with MinimalisticMusicPlayerView.calculateDynamicHeight
private let minimalisticLyricsExtraHeight: CGFloat = 50
/// Height the month calendar needs to show every week row at a readable size.
/// 首页独立组件与打开态卡片统一保留的底部视觉留白。
let homeContentBottomGap: CGFloat = 20
/// 收起态悬浮任务框额外位于刘海形体外侧的留白；打开态组件已内置底部间距，不能重复套用 20pt。
let closedNotchTaskListBottomGap: CGFloat = 10

/// 6 rows at ~27pt plus the title row, weekday row and the notch's own chrome.
let calendarFullMonthNotchHeight: CGFloat = 311
/// 单张活动监视器卡片的固定高度：标题 16 + 图表 22 + 副标题 11 + 间距与内边距。
let activityMetricCardHeight: CGFloat = 67
let activityMonitorGridSpacing: CGFloat = 8
/// 首页活动监视器除卡片网格外的固定占用（顶栏、标题行、内边距；按原两行 222pt 标定）。
private let activityMonitorChromeHeight: CGFloat = 60

/// 规范化后的活动监视器模块顺序，自动补齐旧版本缺少的模块。
@MainActor
func normalizedActivityMetricOrder() -> [ActivityMetricKind] {
    var ordered: [ActivityMetricKind] = []
    var seen = Set<ActivityMetricKind>()
    for raw in Defaults[.activityMonitorMetricOrder] {
        guard let kind = ActivityMetricKind(rawValue: raw), seen.insert(kind).inserted else { continue }
        ordered.append(kind)
    }
    for kind in ActivityMetricKind.allCases where seen.insert(kind).inserted {
        ordered.append(kind)
    }
    return ordered
}

/// 某个模块当前是否启用且受本机传感器支持。
@MainActor
func isActivityMetricEnabled(_ kind: ActivityMetricKind) -> Bool {
    let enabled: Bool
    switch kind {
    case .cpu: enabled = Defaults[.showActivityMonitorCPU]
    case .memory: enabled = Defaults[.showActivityMonitorMemory]
    case .network: enabled = Defaults[.showActivityMonitorNetwork]
    case .disk: enabled = Defaults[.showActivityMonitorDisk]
    case .gpu: enabled = Defaults[.showActivityMonitorGPU]
    case .fan: enabled = Defaults[.showActivityMonitorFan]
    }
    guard enabled else { return false }
    let capabilities = ActivityMonitorManager.shared.capabilities
    switch kind {
    case .gpu: return capabilities.supportsGPU
    case .fan: return capabilities.supportsFan
    default: return true
    }
}

/// 当前实际展示的活动监视器模块（按用户排序）。
@MainActor
func orderedActivityMetricKinds() -> [ActivityMetricKind] {
    normalizedActivityMetricOrder().filter { isActivityMetricEnabled($0) }
}

/// 卡片网格列数：4 个模块用 2×2，其余 3 个以内按数量铺满，5/6 个用 3 列。
func activityMonitorGridColumnCount(for metricCount: Int) -> Int {
    switch metricCount {
    case 0: return 1
    case 1, 2: return metricCount
    case 4: return 2
    default: return min(3, metricCount)
    }
}

func activityMonitorGridRowCount(for metricCount: Int) -> Int {
    guard metricCount > 0 else { return 0 }
    let columns = activityMonitorGridColumnCount(for: metricCount)
    return (metricCount + columns - 1) / columns
}

/// 首页活动监视器高度随可见模块数量与网格行数自适应。
@MainActor
var activityMonitorNotchHeight: CGFloat {
    let metricCount = orderedActivityMetricKinds().count
    guard metricCount > 0 else { return 200 }
    let rows = activityMonitorGridRowCount(for: metricCount)
    let gridHeight = CGFloat(rows) * activityMetricCardHeight
        + CGFloat(max(0, rows - 1)) * activityMonitorGridSpacing
    return activityMonitorChromeHeight + gridHeight + homeContentBottomGap
}

/// 智能体卡片任务列表可选显示行数范围。
let agentCardRowRange = 1...5

func normalizedAgentCardVisibleRows(_ rows: Int) -> Int {
    min(max(rows, agentCardRowRange.lowerBound), agentCardRowRange.upperBound)
}

let agentCardGroupRowHeight: CGFloat = 30

/// 每个 Agent 分组内最多显示的任务行数；实际任务少于设置值时按任务数收紧。
func agentCardGroupVisibleRows(configured: Int, taskCount: Int) -> Int {
    let maxRows = normalizedAgentCardVisibleRows(configured)
    return max(1, min(maxRows, max(taskCount, 1)))
}

/// 单个 Agent 卡片高度：上下内边距 12 + 卡片头 20 + 间距 4 + 行内容 + 行距 4。
func agentCardGroupBoxHeight(visibleRows: Int) -> CGFloat {
    let rows = max(1, visibleRows)
    return 12 + 20 + 4 + CGFloat(rows) * agentCardGroupRowHeight + CGFloat(rows - 1) * 4
}

/// 多 Agent 按两列分组排列；卡片高度取每行最高分组框之和，并在任务不足时收紧。
func agentCardHeight(forGroups groups: [AgentCardTaskGroup], configuredRows: Int) -> CGFloat {
    let totalTasks = groups.reduce(0) { $0 + $1.tasks.count }
    // 单任务框：标题区 20 + 间距 6 + 单行标题 22 + 卡片内边距 12 = 60pt。
    guard totalTasks > 1 else { return 60 + 8 + 20 + 24 }

    let boxes = groups.map {
        agentCardGroupBoxHeight(
            visibleRows: agentCardGroupVisibleRows(configured: configuredRows, taskCount: $0.tasks.count)
        )
    }
    let bodyHeight: CGFloat
    if boxes.count == 1 {
        bodyHeight = boxes[0]
    } else {
        var total: CGFloat = 0
        var index = 0
        while index < boxes.count {
            let next = index + 1 < boxes.count ? boxes[index + 1] : 0
            total += max(boxes[index], next)
            index += 2
            if index < boxes.count { total += 6 }
        }
        bodyHeight = total
    }
    // 上下内边距 24 + 底部一行（间距 8 + 高度 20）。
    return bodyHeight + 8 + 20 + 24
}

@MainActor
var agentActivityNotchHeight: CGFloat {
    let groups = orderedAgentTaskGroups(from: AgentTaskManager.shared.activeAgents)
    guard !groups.isEmpty else { return 200 }
    // 卡片本身含 12pt 底部内边距，外层布局和标题区域固定占用 30pt；再补统一底部留白。
    return agentCardHeight(forGroups: groups, configuredRows: Defaults[.agentCardVisibleRows])
        + 30
        + homeContentBottomGap
}

let notchShadowPaddingStandard: CGFloat = 18
let notchShadowPaddingMinimalistic: CGFloat = 12

@MainActor
func minimalisticOpenNotchSize(isDynamicIslandMode: Bool) -> CGSize {
    var size = minimalisticBaseOpenNotchSize

    if isDynamicIslandMode {
        size.width = 340 // Reduced from 420 for a narrower pill
        size.height = 144 // Exact height of the minimalistic music player view
    }

    if Defaults[.enableLyrics] && !MusicManager.shared.isAdvertisement {
        size.height += minimalisticLyricsExtraHeight
    }
    
    let reminderCount = ReminderLiveActivityManager.shared.activeWindowReminders.count
    if reminderCount > 0 {
        let reminderHeight = ReminderLiveActivityManager.additionalHeight(forRowCount: reminderCount)
        size.height += reminderHeight
    }

    return size
}
let cornerRadiusInsets: (opened: (top: CGFloat, bottom: CGFloat), closed: (top: CGFloat, bottom: CGFloat)) = (opened: (top: 19, bottom: 24), closed: (top: 6, bottom: 14))
let minimalisticCornerRadiusInsets: (opened: (top: CGFloat, bottom: CGFloat), closed: (top: CGFloat, bottom: CGFloat)) = (opened: (top: 35, bottom: 35), closed: cornerRadiusInsets.closed)

/// Height of the inline lyrics line shown under the artist name on the home tab.
///
/// The player column is laid out inside a greedy `GeometryReader`, so the lyrics
/// line takes its space out of the gap above the transport controls instead of
/// growing the notch. Handing that height back keeps the controls from being
/// crowded when lyrics are on.
let inlineLyricsLineHeight: CGFloat = 18

/// Grows the open notch by one lyrics line when the home tab renders inline lyrics.
///
/// The extra height is applied whenever inline lyrics are enabled rather than only
/// while a line is on screen, so the notch keeps a stable height between lyric lines.
///
/// Minimalistic UI is excluded: its player draws lyrics whenever they are enabled,
/// regardless of the calendar, and sizes itself for them through its own resize
/// publisher. Adding this line there would reserve room for a line the standard
/// player is not drawing.
/// Whether the home tab shows the full-width calendar (``StandaloneCalendarView``)
/// rather than the narrow ``CalendarView`` beside the music player. Only the
/// standalone variant shows the month grid and can spend extra height.
///
/// Mirrors ``NotchHomeView.shouldShowMusicPlayer``, which stays the layout's own
/// source of truth because SwiftUI tracks its `@Default` reads for invalidation.
func standaloneCalendarActive() -> Bool {
    guard resolvedHomeWidget() == .calendar,
          !Defaults[.enableMinimalisticUI]
    else {
        return false
    }

    let playerVisible = Defaults[.showStandardMediaControls]
        && (!Defaults[.autoHideInactiveNotchMediaPlayer] || MusicManager.shared.hasActiveSession)
    return !playerVisible
}

/// 首页活动监视器是否独占整行并需要更高的刘海。
func standaloneActivityMonitorActive() -> Bool {
    guard resolvedHomeWidget() == .activityMonitor,
          !Defaults[.enableMinimalisticUI]
    else {
        return false
    }

    let playerVisible = Defaults[.showStandardMediaControls]
        && (!Defaults[.autoHideInactiveNotchMediaPlayer] || MusicManager.shared.hasActiveSession)
    return !playerVisible
}

/// 首页 Agent 活动是否独占整行并需要更高的刘海。
func standaloneAgentActivityActive() -> Bool {
    guard resolvedHomeWidget() == .agentActivity,
          !Defaults[.enableMinimalisticUI]
    else {
        return false
    }

    let playerVisible = Defaults[.showStandardMediaControls]
        && (!Defaults[.autoHideInactiveNotchMediaPlayer] || MusicManager.shared.hasActiveSession)
    return !playerVisible
}

func inlineLyricsAdjustedNotchSize(
    from baseSize: CGSize,
    isHomeTabActive: Bool
) -> CGSize {
    // The same conditions `sideLyricsRequiredNotchWidth` tests, for the same
    // reason: the extra line belongs to the standard player, so it is only
    // owed when that player is on screen to draw it. Without the last two the
    // notch grew for a line nobody could see whenever the player was switched
    // off, or hidden by auto-hide with nothing playing.
    guard isHomeTabActive,
          !Defaults[.enableMinimalisticUI],
          Defaults[.enableLyrics],
          homeWidgetShownBesidePlayer(),
          Defaults[.showStandardMediaControls],
          (!Defaults[.autoHideInactiveNotchMediaPlayer] || MusicManager.shared.hasActiveSession)
    else {
        return baseSize
    }

    var adjustedSize = baseSize
    adjustedSize.height += inlineLyricsLineHeight
    return adjustedSize
}

/// Header height the 200pt open notch was laid out for. The open header is as
/// tall as the closed notch, so a taller one -- a scaled ("More Space")
/// resolution, a taller menu bar, or a custom notch height -- takes its extra
/// height straight out of the music player below it.
let openNotchHeaderBaselineHeight: CGFloat = 32

/// Grows the open home tab by however much its header is taller than the
/// baseline, so the player keeps the room its controls and time labels need
/// instead of drawing one over the other. Minimalistic UI sizes its own player.
func headerAdjustedNotchSize(
    from baseSize: CGSize,
    isHomeTabActive: Bool,
    closedNotchHeight: CGFloat,
    isMinimalistic: Bool
) -> CGSize {
    guard isHomeTabActive, !isMinimalistic else { return baseSize }
    var adjustedSize = baseSize
    adjustedSize.height += max(0, closedNotchHeight - openNotchHeaderBaselineHeight)
    return adjustedSize
}

func notchShadowPaddingValue(isMinimalistic: Bool) -> CGFloat {
    isMinimalistic ? notchShadowPaddingMinimalistic : notchShadowPaddingStandard
}

/// Room the window must leave around a closed HUD surface (battery, recording)
/// beyond the surface itself: the notch's side insets, which are the closed
/// bottom corner radius on each side, plus the 8pt the surface grows on hover.
/// A window narrower than its content used to be widened by AppKit from its
/// left edge, pushing the notch off-centre.
let closedHUDWindowAllowance = CGSize(width: cornerRadiusInsets.closed.bottom * 2 + 8, height: 8)

func addShadowPadding(to size: CGSize, isMinimalistic: Bool) -> CGSize {
    CGSize(width: size.width, height: size.height + notchShadowPaddingValue(isMinimalistic: isMinimalistic))
}

/// Determines whether a specific screen should render the Dynamic Island pill
/// shape instead of the standard notch shape.
///
/// Returns `true` only when ALL of these conditions are met:
/// 1. The user has selected `.dynamicIsland` in `externalDisplayStyle`
/// 2. The screen does NOT have a physical notch (safeAreaInsets.top == 0)
///
/// Screens with a physical notch always use the standard notch shape.
func shouldUseDynamicIslandMode(for screenName: String?) -> Bool {
    guard Defaults[.externalDisplayStyle] == .dynamicIsland else {
        return false
    }

    var selectedScreen: NSScreen? = NSScreen.main
    if let screenName {
        selectedScreen = NSScreen.screen(named: screenName)
    }

    guard let screen = selectedScreen else {
        // No screen found — fallback to standard notch
        return false
    }

    // Physical notch screens always use standard notch shape
    return screen.safeAreaInsets.top <= 0
}

/// Corner radius insets for the Dynamic Island pill shape.
/// - closed: half the closed notch height for a true capsule look
/// - opened: generous radius for smooth expanded pill
let dynamicIslandPillCornerRadiusInsets: (opened: CGFloat, closed: (standard: CGFloat, minimalistic: CGFloat)) = (
    opened: 24,
    closed: (standard: 16, minimalistic: 16)
)

/// Extra window height past `screen.maxY` on physical-notch displays.
let notchTopScreenBleedAmount: CGFloat = 4

func notchTopScreenBleed(for screenName: String?) -> CGFloat {
    shouldUseDynamicIslandMode(for: screenName) ? 0 : notchTopScreenBleedAmount
}

/// Vertical offset from the top screen edge for the Dynamic Island pill.
/// Creates a visual gap so the pill floats below the menu bar, mimicking
/// the iPhone's Dynamic Island detachment from the physical screen edge.
/// Adjustable in General settings ("Island top margin"); 6 pt by default.
var dynamicIslandTopOffset: CGFloat {
    max(0, Defaults[.dynamicIslandTopMargin])
}

/// Extra horizontal padding applied OUTSIDE the pill clip shape in Dynamic
/// Island mode so the drop shadow has room to render without being clipped
/// by the outer frame constraint.
let dynamicIslandShadowInset: CGFloat = 14

enum MusicPlayerImageSizes {
    static let cornerRadiusInset: (opened: CGFloat, closed: CGFloat) = (opened: 13.0, closed: 4.0)
    static let size = (opened: CGSize(width: 90, height: 90), closed: CGSize(width: 20, height: 20))
}

func getScreenFrame(_ screen: String? = nil) -> CGRect? {
    var selectedScreen = NSScreen.main

    if let customScreen = screen {
        selectedScreen = NSScreen.screen(named: customScreen)
    }
    
    if let screen = selectedScreen {
        return screen.frame
    }
    
    return nil
}

func getClosedNotchSize(screen: String? = nil) -> CGSize {
    // Default notch size, to avoid using optionals
    var notchHeight: CGFloat = Defaults[.nonNotchHeight]
    var notchWidth: CGFloat = Defaults[.closedNotchWidth]

    var selectedScreen = NSScreen.main

    if let customScreen = screen {
        selectedScreen = NSScreen.screen(named: customScreen)
    }

    // Check if the screen is available
    if let screen = selectedScreen {
        // Calculate and set the exact width of the notch
        if let topLeftNotchpadding: CGFloat = screen.auxiliaryTopLeftArea?.width,
           let topRightNotchpadding: CGFloat = screen.auxiliaryTopRightArea?.width
        {
            notchWidth = screen.frame.width - topLeftNotchpadding - topRightNotchpadding + 4
            
            if Defaults[.customizePhysicalNotchWidth] {
                notchWidth = Defaults[.closedNotchWidth]
            }
        }

        // Check if the Mac has a notch
        if screen.safeAreaInsets.top > 0 {
            // This is a display WITH a notch - use notch height settings
            notchHeight = Defaults[.notchHeight]
            if Defaults[.notchHeightMode] == .matchRealNotchSize {
                notchHeight = screen.safeAreaInsets.top
            } else if Defaults[.notchHeightMode] == .matchMenuBar {
                notchHeight = screen.frame.maxY - screen.visibleFrame.maxY
            }
        } else {
            // This is a display WITHOUT a notch - use non-notch height settings
            notchHeight = Defaults[.nonNotchHeight]
            if Defaults[.nonNotchHeightMode] == .matchMenuBar {
                notchHeight = screen.frame.maxY - screen.visibleFrame.maxY
            }
        }
    }

    return .init(width: notchWidth, height: notchHeight)
}
