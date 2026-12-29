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
import SwiftUI

/// 进程弹窗的排序维度。
enum ActivityProcessSort: String, Identifiable {
    case cpu
    case memory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return String(localized: "CPU")
        case .memory: return String(localized: "Memory")
        }
    }
}

// MARK: - 首页完整视图

/// 独占首页时显示的 2×2 指标卡片；点击 CPU / 内存卡片打开进程排行。
struct ActivityMonitorHomeView: View {
    @ObservedObject private var manager = ActivityMonitorManager.shared
    @EnvironmentObject private var vm: DynamicIslandViewModel
    @Default(.showActivityMonitorCPU) private var showCPU
    @Default(.showActivityMonitorMemory) private var showMemory
    @Default(.showActivityMonitorNetwork) private var showNetwork
    @Default(.showActivityMonitorDisk) private var showDisk
    @Default(.showActivityMonitorGPU) private var showGPU
    @Default(.showActivityMonitorFan) private var showFan
    @Default(.showActivityMonitorTemperature) private var showTemperature
    @Default(.showActivityMonitorHistory) private var showHistory
    @Default(.activityMonitorTemperatureUnit) private var temperatureUnit
    @Default(.activityMonitorFanUnit) private var fanUnit
    @State private var activeProcessSort: ActivityProcessSort?
    @State private var popoverToken = UUID()
    @State private var samplingToken = UUID()

    private var showsGPU: Bool {
        showGPU && manager.capabilities.supportsGPU
    }

    private var showsFan: Bool {
        showFan && manager.capabilities.supportsFan
    }

    private var visibleMetricCount: Int {
        [
            showCPU,
            showMemory,
            showNetwork,
            showDisk,
            showsGPU,
            showsFan
        ].filter { $0 }.count
    }

    private var hasVisibleMetric: Bool {
        visibleMetricCount > 0
    }

    private var gridColumns: [GridItem] {
        let count = visibleMetricCount >= 3 ? 3 : max(1, visibleMetricCount)
        return Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if hasVisibleMetric {
                LazyVGrid(
                    columns: gridColumns,
                    spacing: 8
                ) {
                    if showCPU { cpuCard }
                    if showMemory { memoryCard }
                    if showNetwork { networkCard }
                    if showDisk { diskCard }
                    if showsGPU { gpuCard }
                    if showsFan { fanCard }
                }
            } else {
                Text("No metrics selected")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .popover(item: $activeProcessSort, arrowEdge: .bottom) { sort in
            ActivityProcessPopoverView(initialSort: sort)
        }
        .onAppear {
            manager.refreshSensorCapabilities()
            manager.startSampling(token: samplingToken)
        }
        .onChange(of: activeProcessSort) { _, newValue in
            // 弹窗是独立窗口，不阻止自动收起的话，指针移入弹窗就会把刘海关掉。
            vm.setAutoCloseSuppression(newValue != nil, token: popoverToken)
            if newValue == nil {
                manager.stopProcessRefresh()
            }
        }
        .onDisappear {
            manager.stopSampling(token: samplingToken)
            vm.setAutoCloseSuppression(false, token: popoverToken)
        }
    }

    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.cyan)
            Text("Activity Monitor")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.82))
            Spacer(minLength: 0)
        }
        .frame(height: 14)
    }

    private var cpuCard: some View {
        let snapshot = manager.snapshot
        let subtitle = "\(String(localized: "User")) \(ActivityMonitorFormat.percent(snapshot.cpuUser, fractionDigits: 0)) · \(String(localized: "System")) \(ActivityMonitorFormat.percent(snapshot.cpuSystem, fractionDigits: 0))"
        return ActivityMetricCard(
            title: String(localized: "CPU"),
            icon: "cpu",
            tint: .blue,
            value: ActivityMonitorFormat.percent(snapshot.cpuUsage),
            subtitle: subtitle,
            showsGraph: showHistory,
            action: { activeProcessSort = .cpu }
        ) {
            ActivitySparkline(values: snapshot.cpuHistory, color: .blue, upperBound: 100)
        }
    }

    private var memoryCard: some View {
        let snapshot = manager.snapshot
        let usage = "\(ActivityMonitorFormat.bytes(snapshot.memoryUsedBytes)) / \(ActivityMonitorFormat.bytes(snapshot.memoryTotalBytes))"
        let subtitle: String
        switch snapshot.memoryPressure {
        case .normal:
            subtitle = usage
        case .warning:
            subtitle = usage + " · " + String(localized: "Memory pressure: Warning")
        case .critical:
            subtitle = usage + " · " + String(localized: "Memory pressure: Critical")
        }
        return ActivityMetricCard(
            title: String(localized: "Memory"),
            icon: "memorychip",
            tint: .green,
            value: ActivityMonitorFormat.percent(snapshot.memoryUsage),
            subtitle: subtitle,
            showsGraph: showHistory,
            action: { activeProcessSort = .memory }
        ) {
            ActivitySparkline(values: snapshot.memoryHistory, color: .green, upperBound: 100)
        }
    }

    private var networkCard: some View {
        let snapshot = manager.snapshot
        return ActivityMetricCard(
            title: String(localized: "Network"),
            icon: "network",
            tint: .orange,
            value: "↓ " + ActivityMonitorFormat.throughput(snapshot.networkDownload),
            subtitle: "↑ " + ActivityMonitorFormat.throughput(snapshot.networkUpload),
            valueFontSize: 11.5,
            showsGraph: showHistory
        ) {
            ActivityDualSparkline(
                primary: snapshot.networkDownloadHistory,
                secondary: snapshot.networkUploadHistory,
                primaryColor: .orange,
                secondaryColor: .red
            )
        }
    }

    private var diskCard: some View {
        let snapshot = manager.snapshot
        return ActivityMetricCard(
            title: String(localized: "Disk"),
            icon: "internaldrive",
            tint: .cyan,
            value: String(localized: "Read") + " " + ActivityMonitorFormat.throughput(snapshot.diskRead),
            subtitle: String(localized: "Write") + " " + ActivityMonitorFormat.throughput(snapshot.diskWrite),
            valueFontSize: 11.5,
            showsGraph: showHistory
        ) {
            ActivityDualSparkline(
                primary: snapshot.diskReadHistory,
                secondary: snapshot.diskWriteHistory,
                primaryColor: .cyan,
                secondaryColor: .yellow
            )
        }
    }

    private var gpuCard: some View {
        let snapshot = manager.snapshot
        var subtitleParts: [String] = []
        if snapshot.gpuMemoryUsedBytes > 0 {
            subtitleParts.append(
                String(localized: "VRAM") + " " + ActivityMonitorFormat.bytes(snapshot.gpuMemoryUsedBytes)
            )
        }
        if showTemperature, let temperature = snapshot.gpuTemperatureCelsius {
            subtitleParts.append(ActivityMonitorFormat.temperature(temperature, unit: temperatureUnit))
        }
        return ActivityMetricCard(
            title: String(localized: "GPU"),
            icon: "memorychip.fill",
            tint: .teal,
            value: ActivityMonitorFormat.percent(snapshot.gpuUsage, fractionDigits: 0),
            subtitle: subtitleParts.joined(separator: " · "),
            showsGraph: showHistory
        ) {
            ActivitySparkline(values: snapshot.gpuHistory, color: .teal, upperBound: 100)
        }
    }

    private var fanCard: some View {
        let snapshot = manager.snapshot
        let value: String
        if fanUnit == .percent, let percent = snapshot.fanPercent {
            value = ActivityMonitorFormat.percent(percent, fractionDigits: 0)
        } else if let rpm = snapshot.fanRPM {
            value = ActivityMonitorFormat.fan(rpm)
        } else {
            value = "—"
        }
        var subtitleParts: [String] = []
        if showTemperature {
            if let cpu = snapshot.cpuTemperatureCelsius {
                subtitleParts.append(
                    "CPU " + ActivityMonitorFormat.temperature(cpu, unit: temperatureUnit)
                )
            }
            if let gpu = snapshot.gpuTemperatureCelsius {
                subtitleParts.append(
                    "GPU " + ActivityMonitorFormat.temperature(gpu, unit: temperatureUnit)
                )
            }
        }
        let historyUpperBound: Double? = fanUnit == .percent ? 100 : nil
        return ActivityMetricCard(
            title: String(localized: "Fan"),
            icon: "fanblades.fill",
            tint: .yellow,
            value: value,
            subtitle: subtitleParts.joined(separator: " · "),
            valueFontSize: 13.5,
            showsGraph: showHistory
        ) {
            ActivitySparkline(
                values: snapshot.fanHistory,
                color: .yellow,
                upperBound: historyUpperBound
            )
        }
    }
}

// MARK: - 播放器旁的紧凑视图

/// 与媒体播放器并排时的紧凑四行视图。
struct CompactActivityMonitorView: View {
    @ObservedObject private var manager = ActivityMonitorManager.shared
    @EnvironmentObject private var vm: DynamicIslandViewModel
    @Default(.showActivityMonitorCPU) private var showCPU
    @Default(.showActivityMonitorMemory) private var showMemory
    @Default(.showActivityMonitorNetwork) private var showNetwork
    @Default(.showActivityMonitorDisk) private var showDisk
    @Default(.showActivityMonitorGPU) private var showGPU
    @Default(.showActivityMonitorFan) private var showFan
    @Default(.showActivityMonitorHistory) private var showHistory
    @Default(.activityMonitorFanUnit) private var fanUnit
    @State private var activeProcessSort: ActivityProcessSort?
    @State private var popoverToken = UUID()
    @State private var samplingToken = UUID()

    private var showsGPU: Bool {
        showGPU && manager.capabilities.supportsGPU
    }

    private var showsFan: Bool {
        showFan && manager.capabilities.supportsFan
    }

    private var visibleMetricCount: Int {
        [showCPU, showMemory, showNetwork, showDisk, showsGPU, showsFan].filter { $0 }.count
    }

    var body: some View {
        VStack(spacing: 2) {
            if showCPU {
                let snapshot = manager.snapshot
                ActivityCompactRow(
                    title: String(localized: "CPU"),
                    icon: "cpu",
                    tint: .blue,
                    value: ActivityMonitorFormat.percent(snapshot.cpuUsage, fractionDigits: 0),
                    showsGraph: showHistory,
                    action: { activeProcessSort = .cpu }
                ) {
                    ActivitySparkline(values: snapshot.cpuHistory, color: .blue, upperBound: 100)
                }
            }
            if showMemory {
                let snapshot = manager.snapshot
                ActivityCompactRow(
                    title: String(localized: "Memory"),
                    icon: "memorychip",
                    tint: .green,
                    value: ActivityMonitorFormat.percent(snapshot.memoryUsage, fractionDigits: 0),
                    showsGraph: showHistory,
                    action: { activeProcessSort = .memory }
                ) {
                    ActivitySparkline(values: snapshot.memoryHistory, color: .green, upperBound: 100)
                }
            }
            if showNetwork {
                let snapshot = manager.snapshot
                ActivityCompactRow(
                    title: String(localized: "Network"),
                    icon: "network",
                    tint: .orange,
                    value: "↓\(ActivityMonitorFormat.compactThroughput(snapshot.networkDownload)) ↑\(ActivityMonitorFormat.compactThroughput(snapshot.networkUpload))",
                    showsGraph: showHistory
                ) {
                    ActivityDualSparkline(
                        primary: snapshot.networkDownloadHistory,
                        secondary: snapshot.networkUploadHistory,
                        primaryColor: .orange,
                        secondaryColor: .red
                    )
                }
            }
            if showDisk {
                let snapshot = manager.snapshot
                ActivityCompactRow(
                    title: String(localized: "Disk"),
                    icon: "internaldrive",
                    tint: .cyan,
                    value: "↓\(ActivityMonitorFormat.compactThroughput(snapshot.diskRead)) ↑\(ActivityMonitorFormat.compactThroughput(snapshot.diskWrite))",
                    showsGraph: showHistory
                ) {
                    ActivityDualSparkline(
                        primary: snapshot.diskReadHistory,
                        secondary: snapshot.diskWriteHistory,
                        primaryColor: .cyan,
                        secondaryColor: .yellow
                    )
                }
            }
            if showsGPU {
                let snapshot = manager.snapshot
                ActivityCompactRow(
                    title: String(localized: "GPU"),
                    icon: "memorychip.fill",
                    tint: .teal,
                    value: ActivityMonitorFormat.percent(snapshot.gpuUsage, fractionDigits: 0),
                    showsGraph: showHistory
                ) {
                    ActivitySparkline(values: snapshot.gpuHistory, color: .teal, upperBound: 100)
                }
            }
            if showsFan {
                let snapshot = manager.snapshot
                ActivityCompactRow(
                    title: String(localized: "Fan"),
                    icon: "fanblades.fill",
                    tint: .yellow,
                    value: fanValueText(for: snapshot),
                    showsGraph: showHistory
                ) {
                    ActivitySparkline(
                        values: snapshot.fanHistory,
                        color: .yellow,
                        upperBound: fanUnit == .percent ? 100 : nil
                    )
                }
            }
        }
        .frame(height: max(18, min(120, CGFloat(visibleMetricCount) * 20 - 2)), alignment: .top)
        .popover(item: $activeProcessSort, arrowEdge: .bottom) { sort in
            ActivityProcessPopoverView(initialSort: sort)
        }
        .onAppear {
            manager.refreshSensorCapabilities()
            manager.startSampling(token: samplingToken)
        }
        .onChange(of: activeProcessSort) { _, newValue in
            vm.setAutoCloseSuppression(newValue != nil, token: popoverToken)
            if newValue == nil {
                manager.stopProcessRefresh()
            }
        }
        .onDisappear {
            manager.stopSampling(token: samplingToken)
            vm.setAutoCloseSuppression(false, token: popoverToken)
        }
    }

    private func fanValueText(for snapshot: ActivitySnapshot) -> String {
        if fanUnit == .percent, let percent = snapshot.fanPercent {
            return ActivityMonitorFormat.percent(percent, fractionDigits: 0)
        }
        if let rpm = snapshot.fanRPM {
            return ActivityMonitorFormat.fan(rpm)
        }
        return "—"
    }
}

// MARK: - 卡片与迷你图表

private struct ActivityMetricCard<Graph: View>: View {
    let title: String
    let icon: String
    let tint: Color
    let value: String
    let subtitle: String
    let valueFontSize: CGFloat
    let showsGraph: Bool
    let action: (() -> Void)?
    let graph: () -> Graph

    init(
        title: String,
        icon: String,
        tint: Color,
        value: String,
        subtitle: String,
        valueFontSize: CGFloat = 15,
        showsGraph: Bool = true,
        action: (() -> Void)? = nil,
        @ViewBuilder graph: @escaping () -> Graph
    ) {
        self.title = title
        self.icon = icon
        self.tint = tint
        self.value = value
        self.subtitle = subtitle
        self.valueFontSize = valueFontSize
        self.showsGraph = showsGraph
        self.action = action
        self.graph = graph
    }

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(verbatim: title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
                Spacer(minLength: 4)
                Text(verbatim: value)
                    .font(.system(size: valueFontSize, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(height: 16)
            if showsGraph {
                graph()
                    .frame(height: 22)
            } else {
                Color.clear
                    .frame(height: 22)
            }
            Text(verbatim: subtitle)
                .font(.system(size: 9, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(height: 11, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(action == nil ? 0.055 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.5)
        )

        if let action {
            Button(action: action) { content }
                .buttonStyle(.plain)
        } else {
            content
        }
    }
}

private struct ActivityCompactRow<Graph: View>: View {
    let title: String
    let icon: String
    let tint: Color
    let value: String
    let showsGraph: Bool
    let action: (() -> Void)?
    let graph: () -> Graph

    init(
        title: String,
        icon: String,
        tint: Color,
        value: String,
        showsGraph: Bool = true,
        action: (() -> Void)? = nil,
        @ViewBuilder graph: @escaping () -> Graph
    ) {
        self.title = title
        self.icon = icon
        self.tint = tint
        self.value = value
        self.showsGraph = showsGraph
        self.action = action
        self.graph = graph
    }

    var body: some View {
        let content = HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 10)
            Text(verbatim: title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 38, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if showsGraph {
                graph()
                    .frame(height: 10)
                    .frame(maxWidth: .infinity)
                    .layoutPriority(1)
            } else {
                Spacer(minLength: 0)
            }
            Text(verbatim: value)
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minWidth: 40, alignment: .trailing)
        }
        .frame(height: 18)
        .contentShape(Rectangle())

        if let action {
            Button(action: action) { content }
                .buttonStyle(.plain)
        } else {
            content
        }
    }
}

private struct ActivitySparkline: View {
    let values: [Double]
    let color: Color
    var upperBound: Double? = nil

    var body: some View {
        GeometryReader { geometry in
            let points = normalizedPoints(in: geometry.size)
            ZStack {
                Capsule()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 1)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                if points.count > 1 {
                    filledPath(points: points, size: geometry.size)
                        .fill(
                            LinearGradient(
                                colors: [color.opacity(0.26), color.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    linePath(points: points)
                        .stroke(color, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        guard !values.isEmpty, size.width > 0, size.height > 0 else { return [] }
        let scale = max(upperBound ?? max(values.max() ?? 0, 0.001), 0.001)
        let step = values.count > 1 ? size.width / CGFloat(values.count - 1) : 0
        return values.enumerated().map { index, value in
            let clamped = min(max(value / scale, 0), 1)
            return CGPoint(x: CGFloat(index) * step, y: size.height * (1 - CGFloat(clamped)))
        }
    }

    private func linePath(points: [CGPoint]) -> Path {
        Path { path in
            path.move(to: points[0])
            for point in points.dropFirst() {
                path.addLine(to: point)
            }
        }
    }

    private func filledPath(points: [CGPoint], size: CGSize) -> Path {
        Path { path in
            path.move(to: CGPoint(x: points[0].x, y: size.height))
            for point in points {
                path.addLine(to: point)
            }
            path.addLine(to: CGPoint(x: points[points.count - 1].x, y: size.height))
            path.closeSubpath()
        }
    }
}

private struct ActivityDualSparkline: View {
    let primary: [Double]
    let secondary: [Double]
    let primaryColor: Color
    let secondaryColor: Color

    var body: some View {
        GeometryReader { geometry in
            let scale = max(primary.max() ?? 0, secondary.max() ?? 0, 0.001)
            let primaryPoints = points(primary, scale: scale, size: geometry.size)
            let secondaryPoints = points(secondary, scale: scale, size: geometry.size)
            ZStack {
                Capsule()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 1)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                if primaryPoints.count > 1 {
                    linePath(primaryPoints)
                        .stroke(primaryColor, style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                }
                if secondaryPoints.count > 1 {
                    linePath(secondaryPoints)
                        .stroke(secondaryColor, style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    private func points(_ values: [Double], scale: Double, size: CGSize) -> [CGPoint] {
        guard !values.isEmpty, size.width > 0, size.height > 0 else { return [] }
        let step = values.count > 1 ? size.width / CGFloat(values.count - 1) : 0
        return values.enumerated().map { index, value in
            let clamped = min(max(value / scale, 0), 1)
            return CGPoint(x: CGFloat(index) * step, y: size.height * (1 - CGFloat(clamped)))
        }
    }

    private func linePath(_ points: [CGPoint]) -> Path {
        Path { path in
            path.move(to: points[0])
            for point in points.dropFirst() {
                path.addLine(to: point)
            }
        }
    }
}

// MARK: - 进程排行弹窗

private struct ActivityProcessPopoverView: View {
    @ObservedObject private var manager = ActivityMonitorManager.shared
    @State private var sort: ActivityProcessSort
    @State private var refreshToken = UUID()

    init(initialSort: ActivityProcessSort) {
        _sort = State(initialValue: initialSort)
    }

    private var processes: [ActivityProcess] {
        sort == .cpu ? manager.topCPUProcesses : manager.topMemoryProcesses
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Top Processes")
                    .font(.headline)
                Spacer(minLength: 4)
                Picker("Sort processes", selection: $sort) {
                    Text("CPU").tag(ActivityProcessSort.cpu)
                    Text("Memory").tag(ActivityProcessSort.memory)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 132)
            }

            if processes.isEmpty {
                VStack(spacing: 6) {
                    if manager.isRefreshingProcesses {
                        ProgressView()
                            .controlSize(.small)
                        Text("Sampling…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No processes")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(processes) { process in
                            processRow(process)
                        }
                    }
                }
                .frame(height: 280)
            }
        }
        .padding(12)
        .frame(width: 304)
        .onAppear {
            manager.startProcessRefresh(token: refreshToken)
        }
        .onDisappear {
            manager.stopProcessRefresh(token: refreshToken)
        }
    }

    private func processRow(_ process: ActivityProcess) -> some View {
        HStack(spacing: 8) {
            ProcessIconView(pid: process.pid)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: process.name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: "PID \(process.pid)")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text(verbatim: ActivityMonitorFormat.percent(process.cpuUsage))
                    .font(.system(size: 11, weight: sort == .cpu ? .semibold : .regular, design: .rounded))
                    .monospacedDigit()
                Text(verbatim: ActivityMonitorFormat.bytes(process.memoryBytes))
                    .font(.system(size: 9, weight: sort == .memory ? .semibold : .regular))
                    .foregroundStyle(sort == .memory ? Color.primary : Color.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }
}

private struct ProcessIconView: View {
    let pid: Int32
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 16, height: 16)
        .task(id: pid) {
            // 每个进程只在首次显示时取一次图标，避免随 2 秒刷新反复查询 LaunchServices。
            icon = NSRunningApplication(processIdentifier: pid)?.icon
        }
    }
}
