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

import Defaults
import SwiftUI

struct DynamicIslandHeader: View {
    @EnvironmentObject var vm: DynamicIslandViewModel
    @EnvironmentObject var webcamManager: WebcamManager
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = DynamicIslandViewCoordinator.shared
    @ObservedObject var doNotDisturbManager = DoNotDisturbManager.shared
    @ObservedObject var screenCleaningManager = ScreenCleaningManager.shared
    @ObservedObject var keyboardCleaningManager = KeyboardCleaningManager.shared
    @ObservedObject var caffeinateManager = CaffeinateManager.shared
    @State private var showPerAppVolumePopover = false
    @State private var showCaffeinatePopover = false
    @Default(.enablePerAppVolume) var enablePerAppVolume
    @Default(.showPerAppVolumeIcon) var showPerAppVolumeIcon
    @Default(.enableCaffeinate) var enableCaffeinate
    @Default(.showCaffeinateIcon) var showCaffeinateIcon
    @Default(.showScreenCleaningIcon) var showScreenCleaningIcon
    @Default(.showKeyboardCleaningIcon) var showKeyboardCleaningIcon
    @Default(.showBatteryIndicator) var showBatteryIndicator
    @Default(.showBatteryPercentInside) var showBatteryPercentInside
    @Default(.showMinimalisticBatteryIndicator) var showMinimalisticBatteryIndicator
    @Default(.enableMinimalisticUI) var enableMinimalisticUI
    @Default(.tabBarPosition) var tabBarPosition
    @Default(.showCalendar) var showCalendar
    @Default(.showActivityMonitor) var showActivityMonitor
    @Default(.showAgentActivity) var showAgentActivity
    @Default(.selectedHomeWidget) var selectedHomeWidget

    private var enabledHomeWidgets: [HomeWidget] {
        HomeWidget.allCases.filter { widget in
            switch widget {
            case .calendar: return showCalendar
            case .activityMonitor: return showActivityMonitor
            case .agentActivity: return showAgentActivity
            }
        }
    }
    
    /// Point size per symbol, so the row reads as one size.
    ///
    /// Equal point size is equal *cap height*, which is not equal optical size.
    /// Measured at 15pt medium: `gearshape` covers 289pt² of ink against
    /// `web.camera`'s 208 — 39% more. These sizes were solved so every glyph lands on
    /// 16pt of ink height, which is what actually makes a mixed row look even.
    private static let headerGlyphSizes: [String: CGFloat] = [
        "web.camera": 14.5,
        "gearshape": 14.2,
        // Not solved against measured ink the way the others were: the three
        // sliders stand slightly taller, so this trims to match.
        "slider.vertical.3": 13.8,
        // Unlike the sizes above, these two were not solved against measured
        // ink height -- they are the row default, nudged down because the cup
        // glyph carries a saucer and so reads a shade wider.
        "cup.and.saucer": 14.0,
        "cup.and.saucer.fill": 14.0
    ]

    /// One glyph in the header row, on a common centre.
    ///
    /// The 20pt box clears the largest frame any of these symbols asks for,
    /// so none of them is clipped.
    private func headerGlyph(_ name: String, color: Color = .white) -> some View {
        Image(systemName: name)
            .foregroundColor(color)
            .font(.system(size: Self.headerGlyphSizes[name] ?? 14.4, weight: .medium))
            .frame(width: 20, height: 20)
    }

    /// 首页同时启用多个组件时，在刘海头部提供切换按钮。
    private func homeWidgetSwitchButton(_ widget: HomeWidget) -> some View {
        let isActive = resolvedHomeWidget() == widget
        let glyphColor = isActive ? Color.white : Color.white.opacity(0.45)
        return Button(action: {
            withAnimation(.smooth(duration: 0.2)) {
                Defaults[.selectedHomeWidget] = widget
            }
            vm.syncNotchSizeAfterHomeWidgetChange()
        }) {
            Capsule()
                .fill(isActive ? Color.white.opacity(0.18) : Color.black)
                .frame(width: 30, height: 30)
                .overlay {
                    // 智能体按钮用神经网络图标，与设置侧边栏保持一致，不再用猫爪。
                    if widget == .agentActivity {
                        AgentNetworkIcon(size: 16, color: glyphColor)
                    } else {
                        headerGlyph(widget.icon, color: glyphColor)
                    }
                }
        }
        .buttonStyle(PlainButtonStyle())
        .help(Text(verbatim: widget.title))
        .accessibilityLabel(Text(verbatim: widget.title))
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                // With the tab bar on the left it is drawn beside the content
                // instead, so the header keeps only its trailing controls.
                if !enableMinimalisticUI && tabBarPosition == .top {
                    let shouldShowTabs = coordinator.alwaysShowTabs || vm.notchState == .open
                    if shouldShowTabs {
                        TabSelectionView()
                    }
                }

                if vm.notchState == .open && !enableMinimalisticUI {
                    // 除右上角设置按钮外，其余头部按钮统一靠左上角排列。
                    // 首页组件可同时启用，用这些按钮切换当前显示的组件。
                    if enabledHomeWidgets.count > 1 {
                        ForEach(enabledHomeWidgets) { widget in
                            homeWidgetSwitchButton(widget)
                        }
                    }

                    if Defaults[.showMirror] {
                        Button(action: {
                            vm.toggleCameraPreview()
                        }) {
                            Capsule()
                                .fill(.black)
                                .frame(width: 30, height: 30)
                                .overlay {
                                    headerGlyph("web.camera")
                                }
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                    
                    if enablePerAppVolume && showPerAppVolumeIcon {
                        Button(action: {
                            withAnimation(.smooth) {
                                showPerAppVolumePopover.toggle()
                            }
                        }) {
                            Capsule()
                                .fill(.black)
                                .frame(width: 30, height: 30)
                                .overlay {
                                    headerGlyph("slider.vertical.3")
                                }
                        }
                        .buttonStyle(PlainButtonStyle())
                        .popover(isPresented: $showPerAppVolumePopover, arrowEdge: .bottom) {
                            PerAppVolumePopover()
                        }
                        .onChange(of: showPerAppVolumePopover) { isActive in
                            vm.isPerAppVolumePopoverActive = isActive

                            if !isActive {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                    vm.shouldRecheckHover.toggle()
                                }
                            }
                        }
                    }

                    if enableCaffeinate && showCaffeinateIcon {
                        Button(action: {
                            withAnimation(.smooth) {
                                showCaffeinatePopover.toggle()
                            }
                        }) {
                            Capsule()
                                .fill(.black)
                                .frame(width: 30, height: 30)
                                .overlay {
                                    // Tinting the active state is the only
                                    // signal the closed row can give that the
                                    // Mac is being held awake, so it is not
                                    // just a filled-vs-hollow glyph swap.
                                    headerGlyph(
                                        caffeinateManager.isActive ? "cup.and.saucer.fill" : "cup.and.saucer",
                                        color: caffeinateManager.isActive ? .yellow : .white
                                    )
                                }
                        }
                        .buttonStyle(PlainButtonStyle())
                        .popover(isPresented: $showCaffeinatePopover, arrowEdge: .bottom) {
                            CaffeinatePopover()
                        }
                        .onChange(of: showCaffeinatePopover) { isActive in
                            vm.isCaffeinatePopoverActive = isActive

                            if !isActive {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                    vm.shouldRecheckHover.toggle()
                                }
                            }
                        }
                    }

                    // Cleaning quick toggles (opt-in)
                    if showScreenCleaningIcon {
                        QuickToggleButton(
                            isActive: screenCleaningManager.isActive,
                            help: "Clean screen",
                            action: { screenCleaningManager.toggle() }
                        ) {
                            headerGlyph(
                                "sparkles.tv.fill",
                                color: screenCleaningManager.isActive ? .accentColor : .white
                            )
                        }
                    }

                    if showKeyboardCleaningIcon {
                        QuickToggleButton(
                            isActive: keyboardCleaningManager.isActive,
                            help: "Clean keyboard",
                            action: { keyboardCleaningManager.toggle() }
                        ) {
                            headerGlyph(
                                "keyboard.badge.eye",
                                color: keyboardCleaningManager.isActive ? .accentColor : .white
                            )
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .animation(.smooth.delay(0.1), value: vm.notchState)
            .zIndex(2)

            if vm.notchState == .open {
                let spacerWidth = min(vm.closedNotchSize.width, 300)
                Rectangle()
                    .fill(enableMinimalisticUI ? .clear : (NSScreen.screen(named: coordinator.selectedScreen)?.safeAreaInsets.top ?? 0 > 0 ? .black : .clear))
                    .frame(width: spacerWidth)
                    .mask {
                        NotchShape()
                    }
            }

            // 30pt targets sitting 4pt apart read as one run of buttons rather
            // than as separate ones; 8 is the gap Apple leaves between controls
            // of this size.
            HStack(spacing: 8) {
                if vm.notchState == .open && !enableMinimalisticUI {
                    if Defaults[.settingsIconInNotch] {
                        Button(action: {
                            SettingsWindowController.shared.showWindow()
                        }) {
                            Capsule()
                                .fill(.black)
                                .frame(width: 30, height: 30)
                                .overlay {
                                    headerGlyph("gearshape")
                                }
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                    
                    // Screen Recording Indicator
                    if Defaults[.enableScreenRecordingDetection] && Defaults[.showRecordingIndicator] && !shouldSuppressStatusIndicators {
                        RecordingIndicator()
                            .frame(width: 30, height: 30) // Same size as other header elements
                    }

                    if Defaults[.enableDoNotDisturbDetection]
                        && Defaults[.showDoNotDisturbIndicator]
                        && doNotDisturbManager.isDoNotDisturbActive
                        && !shouldSuppressStatusIndicators {
                        FocusIndicator()
                            .frame(width: 30, height: 30)
                            .transition(.opacity)
                    }
                }

                if vm.notchState == .open && showBatteryIndicator {
                    if enableMinimalisticUI {
                        // In minimalistic notch mode, show the battery pill only when
                        // showMinimalisticBatteryIndicator is enabled (and not DI mode).
                        if !shouldUseDynamicIslandMode(for: vm.screen) && showMinimalisticBatteryIndicator {
                            MinimalisticBatteryView(
                                levelBattery: batteryModel.levelBattery,
                                isPluggedIn: batteryModel.isPluggedIn,
                                isCharging: batteryModel.isCharging,
                                isInLowPowerMode: batteryModel.isInLowPowerMode,
                                bodyWidth: 28,
                                bodyHeight: 14,
                                isForNotification: false,
                                showPercentInside: showBatteryPercentInside
                            )
                            .padding(.trailing, 4)
                            .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        }
                    } else {
                        DynamicIslandBatteryView(
                            batteryWidth: 30,
                            isCharging: batteryModel.isCharging,
                            isInLowPowerMode: batteryModel.isInLowPowerMode,
                            isPluggedIn: batteryModel.isPluggedIn,
                            levelBattery: batteryModel.levelBattery,
                            maxCapacity: batteryModel.maxCapacity,
                            timeToFullCharge: batteryModel.timeToFullCharge,
                            isForNotification: false
                        )
                    }
                }
            }
            .font(.system(.headline, design: .rounded))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .animation(.smooth.delay(0.1), value: vm.notchState)
            .zIndex(2)
        }
        .foregroundColor(.gray)
        .environmentObject(vm)
        .onChange(of: enablePerAppVolume) { _, newValue in
            if !newValue {
                showPerAppVolumePopover = false
                vm.isPerAppVolumePopoverActive = false
            }
        }
        .onChange(of: enableCaffeinate) { _, newValue in
            if !newValue {
                showCaffeinatePopover = false
                vm.isCaffeinatePopoverActive = false
            }
        }
    }
}

private extension DynamicIslandHeader {
    var shouldSuppressStatusIndicators: Bool {
        Defaults[.settingsIconInNotch]
    }
}

/// Quick toggle button in the notch: same capsule styling as the existing camera button,
/// just with an added "active" highlight state.
private struct QuickToggleButton<Glyph: View>: View {
    let isActive: Bool
    let help: LocalizedStringKey
    let action: () -> Void
    @ViewBuilder let glyph: Glyph

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(.black)
                .frame(width: 30, height: 30)
                .overlay { glyph }
        }
        .buttonStyle(PlainButtonStyle())
        .help(help)
        // The active state is conveyed only by icon color, which VoiceOver can't hear; add a
        // selected trait so it announces the toggle state.
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }
}

#Preview {
    DynamicIslandHeader()
        .environmentObject(DynamicIslandViewModel())
        .environmentObject(WebcamManager.shared)
}
