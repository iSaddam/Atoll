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
import Defaults
import Foundation
import SwiftUI

/// The size the open notch's content wants for a given tab.
///
/// Three places need this number and used to work it out separately: the
/// SwiftUI content frame in ``ContentView``, the `NSWindow` in
/// ``AppDelegate``, and ``DynamicIslandViewModel/notchSize``, which
/// the content views measure their own content against.
///
/// They agreed only for as long as every tab wanted the same height. Each tab
/// that asked for its own was taught to them one at a time.
///
/// Resolving the height here means a new tab height is added once rather than
/// three times, and cannot be added to two places out of three.
///
/// Scope: this answers for the *open* notch's tab content only. Each caller
/// keeps its own handling of the closed-notch surfaces -- sneak peek, the
/// recording HUD, the battery HUD -- because those differ per caller by
/// design, and its own outer padding.
@MainActor
func notchTabContentSize(
    from baseSize: CGSize,
    view: NotchViews,
    isNotchOpen: Bool,
    closedNotchHeight: CGFloat = 0
) -> CGSize {
    var size = baseSize

    switch view {
    case .home:
        if isNotchOpen {
            if standaloneCalendarActive(), Defaults[.showCalendarDatePicker] {
                // Gated on the open state for the SwiftUI content frame: a closed
                // notch draws nothing that needs the month's height. The window
                // asks as if open, so it does not resize as the notch opens or
                // closes (#956). Opening does not depend on this -- the view model
                // computes the expanded target and applies it before it sets
                // `notchState`.
                size.height = max(size.height, Defaults[.calendarViewMode].notchHeight)
            } else if standaloneActivityMonitorActive() {
                // 活动监视器高度随可见模块数量自适应，模块少时也收紧底部留白。
                size.height = activityMonitorNotchHeight
            } else if standaloneAgentActivityActive() {
                // 智能体卡片高度会随任务数变化，可能低于默认 200pt；直接采用计算值以收紧底部空白。
                size.height = agentActivityNotchHeight
            }
        }
    }

    // The rail takes its width out of the content. The tab-count minimum in
    // `recommendedMinimumNotchWidth` already allows for it; the side lyrics
    // panel asks for an exact content width, so the rail goes on top of that.
    if view == .home, isNotchOpen, isLeadingTabRailActive() {
        let requiredWidth = homeContentRequiredNotchWidth()
        if requiredWidth > 0 {
            size.width = min(max(size.width, requiredWidth + tabRailWidth), maxAllowedNotchWidth())
        }
    }

    // Both of these no-op unless their own tab is the active one, so applying
    // them to every tab is the same as the per-tab returns they replaced.
    size = inlineLyricsAdjustedNotchSize(
        from: size,
        isHomeTabActive: view == .home && isNotchOpen
    )
    size = headerAdjustedNotchSize(
        from: size,
        isHomeTabActive: view == .home && isNotchOpen,
        closedNotchHeight: closedNotchHeight,
        isMinimalistic: Defaults[.enableMinimalisticUI]
    )

    return size
}
