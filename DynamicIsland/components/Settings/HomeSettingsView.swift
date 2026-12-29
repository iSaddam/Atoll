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
    @Default(.selectedHomeWidget) private var selectedHomeWidget
    @Default(.showCalendarBesideMusicPlayer) private var showCalendarBesideMusicPlayer
    @Default(.showActivityMonitorCPU) private var showActivityMonitorCPU
    @Default(.showActivityMonitorMemory) private var showActivityMonitorMemory
    @Default(.showActivityMonitorNetwork) private var showActivityMonitorNetwork
    @Default(.showActivityMonitorDisk) private var showActivityMonitorDisk
    @Default(.activityMonitorRefreshInterval) private var refreshInterval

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

                Text("Enable one or more widgets for the Home tab. When both are enabled, switch between them with the buttons in the notch header.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if showCalendar && showActivityMonitor {
                    Picker("Active widget", selection: $selectedHomeWidget) {
                        ForEach(HomeWidget.allCases) { widget in
                            Text(widget.title).tag(widget)
                        }
                    }
                    .pickerStyle(.segmented)
                    .settingsHighlight(id: highlightID("Active widget"))
                }

                Defaults.Toggle(key: .showCalendarBesideMusicPlayer) {
                    Text("Show beside media player")
                }
                .disabled(!showCalendar && !showActivityMonitor)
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

                    Picker("Refresh interval", selection: $refreshInterval) {
                        Text(verbatim: "1s").tag(1.0)
                        Text(verbatim: "2s").tag(2.0)
                        Text(verbatim: "5s").tag(5.0)
                    }
                    .settingsHighlight(id: highlightID("Refresh interval"))

                    Text("Activity Monitor samples only while its view is on screen; closing the notch stops all timers. Click the CPU or Memory card to see the busiest processes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    Text("Activity Monitor")
                }
            }
        }
        .navigationTitle("Home")
    }
}
