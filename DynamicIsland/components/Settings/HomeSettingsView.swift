//
//  HomeSettingsView.swift
//  DynamicIsland
//
//  Split from SettingsView.swift for maintainability.
//
import Defaults
import SwiftUI

/// 首页设置：管理首页可共存的组件（日历 / 活动监视器）及其展示选项。
struct HomeSettings: View {
    @Default(.showCalendar) private var showCalendar
    @Default(.showActivityMonitor) private var showActivityMonitor
    @Default(.showAgentActivity) private var showAgentActivity
    @Default(.selectedHomeWidget) private var selectedHomeWidget
    @Default(.showCalendarBesideMusicPlayer) private var showCalendarBesideMusicPlayer
    @Default(.showActivityMonitorCPU) private var showActivityMonitorCPU
    @Default(.showActivityMonitorMemory) private var showActivityMonitorMemory
    @Default(.showActivityMonitorNetwork) private var showActivityMonitorNetwork
    @Default(.showActivityMonitorDisk) private var showActivityMonitorDisk
    @Default(.showActivityMonitorGPU) private var showActivityMonitorGPU
    @Default(.showActivityMonitorFan) private var showActivityMonitorFan
    @Default(.showActivityMonitorTemperature) private var showActivityMonitorTemperature
    @Default(.activityMonitorTemperatureUnit) private var temperatureUnit
    @Default(.activityMonitorFanUnit) private var fanUnit
    @Default(.showActivityMonitorHistory) private var showHistory
    @Default(.activityMonitorHistoryWindow) private var historyWindow
    @Default(.activityMonitorRefreshInterval) private var refreshInterval
    @ObservedObject private var monitorManager = ActivityMonitorManager.shared

    private var enabledWidgets: [HomeWidget] {
        HomeWidget.allCases.filter { widget in
            switch widget {
            case .calendar: return showCalendar
            case .activityMonitor: return showActivityMonitor
            case .agentActivity: return showAgentActivity
            }
        }
    }

    private var activeWidgetBinding: Binding<HomeWidget> {
        Binding(
            get: {
                if enabledWidgets.contains(selectedHomeWidget) {
                    return selectedHomeWidget
                }
                return enabledWidgets.first ?? .calendar
            },
            set: { selectedHomeWidget = $0 }
        )
    }

    private func highlightID(_ title: String) -> String {
        SettingsTab.home.highlightID(for: title)
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showCalendar) {
                    Text("Calendar")
                }
                .settingsHighlight(id: highlightID("Calendar"))
                Defaults.Toggle(key: .showActivityMonitor) {
                    Text("Activity Monitor")
                }
                .settingsHighlight(id: highlightID("Activity Monitor"))
                Defaults.Toggle(key: .showAgentActivity) {
                    Text("Agent Activity")
                }
                .settingsHighlight(id: highlightID("Agent Activity"))

                Text("Enable one or more widgets for the Home tab. When more than one is enabled, switch between them with the buttons in the notch header.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if enabledWidgets.count > 1 {
                    Picker("Active widget", selection: activeWidgetBinding) {
                        ForEach(enabledWidgets) { widget in
                            Text(widget.title).tag(widget)
                        }
                    }
                    .pickerStyle(.segmented)
                    .settingsHighlight(id: highlightID("Active widget"))
                }

                Defaults.Toggle(key: .showCalendarBesideMusicPlayer) {
                    Text("Show beside media player")
                }
                .disabled(enabledWidgets.isEmpty)
                .settingsHighlight(id: highlightID("Show beside media player"))

                Text("Turn this off to give the media player the whole Home tab. Enabled widgets still appear there when the player is hidden.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Home widgets")
            }

            if showActivityMonitor {
                Section {
                    Defaults.Toggle(key: .showActivityMonitorCPU) {
                        Text("CPU")
                    }
                    .settingsHighlight(id: highlightID("CPU"))
                    Defaults.Toggle(key: .showActivityMonitorMemory) {
                        Text("Memory")
                    }
                    .settingsHighlight(id: highlightID("Memory"))
                    Defaults.Toggle(key: .showActivityMonitorNetwork) {
                        Text("Network")
                    }
                    .settingsHighlight(id: highlightID("Network"))
                    Defaults.Toggle(key: .showActivityMonitorDisk) {
                        Text("Disk")
                    }
                    .settingsHighlight(id: highlightID("Disk"))
                    if monitorManager.capabilities.supportsGPU {
                        Defaults.Toggle(key: .showActivityMonitorGPU) {
                            Text("GPU")
                        }
                        .settingsHighlight(id: highlightID("GPU"))
                    }
                    if monitorManager.capabilities.supportsFan {
                        Defaults.Toggle(key: .showActivityMonitorFan) {
                            Text("Fan")
                        }
                        .settingsHighlight(id: highlightID("Fan"))
                    }
                    if monitorManager.capabilities.supportsTemperature,
                       monitorManager.capabilities.supportsGPU || monitorManager.capabilities.supportsFan {
                        Defaults.Toggle(key: .showActivityMonitorTemperature) {
                            Text("Temperature")
                        }
                        .settingsHighlight(id: highlightID("Temperature"))
                    }

                    Picker("Refresh interval", selection: $refreshInterval) {
                        Text(verbatim: "1s").tag(1.0)
                        Text(verbatim: "2s").tag(2.0)
                        Text(verbatim: "5s").tag(5.0)
                    }
                    .settingsHighlight(id: highlightID("Refresh interval"))

                    if monitorManager.capabilities.supportsFan {
                        Picker("Fan unit", selection: $fanUnit) {
                            ForEach(ActivityFanUnit.allCases) { unit in
                                Text(unit.title).tag(unit)
                            }
                        }
                        .settingsHighlight(id: highlightID("Fan unit"))
                    }

                    if monitorManager.capabilities.supportsTemperature {
                        Picker("Temperature unit", selection: $temperatureUnit) {
                            ForEach(ActivityTemperatureUnit.allCases) { unit in
                                Text(unit.title).tag(unit)
                            }
                        }
                        .settingsHighlight(id: highlightID("Temperature unit"))
                    }

                    Defaults.Toggle(key: .showActivityMonitorHistory) {
                        Text("Show history graphs")
                    }
                    .settingsHighlight(id: highlightID("Show history graphs"))

                    if showHistory {
                        Picker("History window", selection: $historyWindow) {
                            Text(verbatim: "30s").tag(30.0)
                            Text(verbatim: "60s").tag(60.0)
                            Text("5 min").tag(300.0)
                        }
                        .settingsHighlight(id: highlightID("History window"))
                    }

                    Text("Activity Monitor samples only while its view is on screen and only for enabled cards. Unsupported GPU, fan or temperature sensors are hidden automatically. Click the CPU or Memory card to see the busiest processes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    Text("Activity Monitor")
                }
            }
        }
        .navigationTitle("Home")
        .onAppear {
            if showActivityMonitor {
                monitorManager.refreshSensorCapabilities()
            }
        }
        .onChange(of: showActivityMonitor) { _, isEnabled in
            if isEnabled {
                monitorManager.refreshSensorCapabilities()
                // 所有模块都被删除后重新打开活动监视器时，恢复 CPU 与内存两个基础模块。
                let hasAnyMetric = showActivityMonitorCPU
                    || showActivityMonitorMemory
                    || showActivityMonitorNetwork
                    || showActivityMonitorDisk
                    || showActivityMonitorGPU
                    || showActivityMonitorFan
                if !hasAnyMetric {
                    showActivityMonitorCPU = true
                    showActivityMonitorMemory = true
                }
            }
        }
    }
}
