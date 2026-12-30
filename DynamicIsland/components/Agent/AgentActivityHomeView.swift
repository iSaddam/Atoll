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

private extension AgentTaskState {
    var tint: Color {
        switch self {
        case .idle: return .white.opacity(0.45)
        case .working: return Color(red: 0.25, green: 0.86, blue: 0.62)
        case .thinking: return Color(red: 0.98, green: 0.72, blue: 0.28)
        case .done: return Color(red: 0.36, green: 0.78, blue: 0.98)
        }
    }
}

private enum AgentTaskFormat {
    static func elapsed(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    static func cpu(_ value: Double) -> String {
        let safe = value.isFinite ? max(0, value) : 0
        return String(format: "%.1f%%", safe)
    }
}

/// 2-3-2 分层节点与连线组成的神经网络图标；设置侧边栏与刘海头部按钮共用。
struct AgentNetworkIcon: View {
    var size: CGFloat = 17
    var color: Color = .white
    var lineOpacity: Double = 0.62

    private let columns: [[CGPoint]] = [
        [CGPoint(x: 0.24, y: 0.32), CGPoint(x: 0.24, y: 0.68)],
        [CGPoint(x: 0.50, y: 0.20), CGPoint(x: 0.50, y: 0.50), CGPoint(x: 0.50, y: 0.80)],
        [CGPoint(x: 0.76, y: 0.32), CGPoint(x: 0.76, y: 0.68)]
    ]

    var body: some View {
        Canvas { context, canvasSize in
            let layers = columns.map { column in
                column.map { point in
                    CGPoint(x: point.x * canvasSize.width, y: point.y * canvasSize.height)
                }
            }

            for layerIndex in 0..<(layers.count - 1) {
                for start in layers[layerIndex] {
                    for end in layers[layerIndex + 1] {
                        var line = Path()
                        line.move(to: start)
                        line.addLine(to: end)
                        context.stroke(
                            line,
                            with: .color(color.opacity(lineOpacity)),
                            lineWidth: max(0.75, size * 0.045)
                        )
                    }
                }
            }

            let radius = max(1.4, size * 0.098)
            for layer in layers {
                for point in layer {
                    let rect = CGRect(
                        x: point.x - radius,
                        y: point.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )
                    context.fill(Path(ellipseIn: rect), with: .color(color))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 各 Agent 的品牌标识；Codex 直接使用本机应用的官方图标，其余保持轻量矢量标识。
struct AgentBrandLogo: View {
    let kind: AgentKind
    var size: CGFloat = 12
    var color: Color = .white

    var body: some View {
        Group {
            if let appIcon = installedAppIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                switch kind {
                case .codex:
                    codexFallbackMark
                case .opencode:
                    openCodeMark
                case .claude:
                    claudeMark
                case .other:
                    AgentNetworkIcon(size: size, color: color)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// 已安装桌面应用时直接使用其 App 图标；纯 CLI 或未安装应用时回退到品牌矢量标识。
    private var installedAppIcon: NSImage? {
        let bundleIDs: [String]
        switch kind {
        case .codex:
            bundleIDs = ["com.openai.codex"]
        case .opencode:
            bundleIDs = ["ai.opencode.desktop", "com.opencode.app"]
        case .claude:
            bundleIDs = ["com.anthropic.claudefordesktop"]
        case .other:
            bundleIDs = []
        }
        for bundleID in bundleIDs {
            if let icon = AppIconAsNSImage(for: bundleID) {
                return icon
            }
        }
        return nil
    }

    /// 未安装 Codex 桌面应用时的矢量兜底图标。
    private var codexFallbackMark: some View {
        Canvas { context, canvasSize in
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            let petalWidth = canvasSize.width * 0.42
            let petalHeight = canvasSize.height * 0.24
            let orbit = canvasSize.width * 0.22
            let lineWidth = max(1, canvasSize.width * 0.085)
            for index in 0..<6 {
                let angle = CGFloat(index) * .pi / 3
                let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: angle)
                let rect = CGRect(
                    x: orbit - petalWidth / 2,
                    y: -petalHeight / 2,
                    width: petalWidth,
                    height: petalHeight
                )
                let path = Path(roundedRect: rect, cornerRadius: petalHeight / 2)
                    .applying(transform)
                context.stroke(path, with: .color(color), lineWidth: lineWidth)
            }
        }
    }

    /// OpenCode 风格的圆角方框图标。
    private var openCodeMark: some View {
        Canvas { context, canvasSize in
            let inset = canvasSize.width * 0.14
            let outer = CGRect(
                x: inset,
                y: inset,
                width: canvasSize.width - inset * 2,
                height: canvasSize.height - inset * 2
            )
            context.stroke(
                Path(roundedRect: outer, cornerRadius: canvasSize.width * 0.22),
                with: .color(color),
                lineWidth: max(1, canvasSize.width * 0.12)
            )
            let innerSide = canvasSize.width * 0.30
            let inner = CGRect(
                x: (canvasSize.width - innerSide) / 2,
                y: (canvasSize.height - innerSide) / 2,
                width: innerSide,
                height: innerSide
            )
            context.fill(
                Path(roundedRect: inner, cornerRadius: canvasSize.width * 0.05),
                with: .color(color)
            )
        }
    }

    /// Claude Code 风格的放射星芒。
    private var claudeMark: some View {
        Canvas { context, canvasSize in
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            let lineWidth = max(1, canvasSize.width * 0.11)
            for index in 0..<8 {
                let angle = CGFloat(index) * .pi / 4 + .pi / 8
                let length = canvasSize.width * (index.isMultiple(of: 2) ? 0.42 : 0.33)
                var path = Path()
                path.move(to: center)
                path.addLine(to: CGPoint(
                    x: center.x + cos(angle) * length,
                    y: center.y + sin(angle) * length
                ))
                context.stroke(
                    path,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
            }
            let dot = canvasSize.width * 0.09
            context.fill(
                Path(ellipseIn: CGRect(
                    x: center.x - dot,
                    y: center.y - dot,
                    width: dot * 2,
                    height: dot * 2
                )),
                with: .color(color)
            )
        }
    }
}

/// 收起态宠物悬浮列表的共用尺寸，ContentView 也用它扩大悬停命中区域。
enum AgentPetLiveMetrics {
    static let taskListVisibleRows = 3
    /// 悬浮任务框缩放比例，限制在 0.8–1.4 之间保证可读且不溢出。
    static var hoverPanelScale: CGFloat {
        CGFloat(min(max(Defaults[.agentHoverPanelScale], 0.8), 1.4))
    }
    static var taskListRowHeight: CGFloat { 26 * hoverPanelScale }
    static var taskListRowSpacing: CGFloat { max(1, 2 * hoverPanelScale) }
    static var taskListPadding: CGFloat { 6 * hoverPanelScale }
    static var taskListGap: CGFloat { max(3, 4 * hoverPanelScale) }
    static let taskListBottomInset: CGFloat = closedNotchTaskListBottomGap

    static var taskListHeight: CGFloat {
        CGFloat(taskListVisibleRows) * taskListRowHeight
            + CGFloat(taskListVisibleRows - 1) * taskListRowSpacing
            + taskListPadding * 2
    }

    struct Metrics {
        let outerHeight: CGFloat
        let contentHeight: CGFloat
        let petSize: CGFloat
        let statusFontSize: CGFloat
        let statusDotSize: CGFloat
        let centerWidth: CGFloat
        let wingWidth: CGFloat
        let panelWidth: CGFloat
    }

    static func metrics(
        closedNotchSize: CGSize,
        effectiveClosedNotchHeight: CGFloat,
        isHovering: Bool,
        statusTitle: String = ""
    ) -> Metrics {
        let outerHeight = effectiveClosedNotchHeight + (isHovering ? 8 : 0)
        // 宠物基准尺寸保留上下 2pt 安全边距，用户比例限制在 0.55–1.0，避免越界或过小。
        let contentHeight = max(18, outerHeight - 4)
        let petScale = CGFloat(min(max(Defaults[.agentClosedNotchPetScale], 0.55), 1.0))
        let petSize = max(12, min(contentHeight, contentHeight * petScale))
        let statusFontSize = CGFloat(min(max(Defaults[.agentClosedNotchTextSize], 8), 14))
        let statusDotSize = max(4, statusFontSize * 0.6)
        let maxTextWidth = AgentTaskState.allCases
            .map { statusTextWidth($0.title, fontSize: statusFontSize) }
            .max() ?? 48
        let currentTextWidth = statusTitle.isEmpty
            ? maxTextWidth
            : statusTextWidth(statusTitle, fontSize: statusFontSize)
        let statusWingWidth = ceil(currentTextWidth + statusDotSize + 4 + 16)
        let centerWidth = max(96, closedNotchSize.width + (isHovering ? 8 : 0))
        // 左右翼等宽并围绕物理刘海中心对称；给宠物和 xN 角标留出空间。
        let wingWidth = max(72, petSize + 40, statusWingWidth)
        return Metrics(
            outerHeight: outerHeight,
            contentHeight: contentHeight,
            petSize: petSize,
            statusFontSize: statusFontSize,
            statusDotSize: statusDotSize,
            centerWidth: centerWidth,
            wingWidth: wingWidth,
            panelWidth: wingWidth * 2 + centerWidth
        )
    }

    private static func statusTextWidth(_ title: String, fontSize: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        return ceil((title as NSString).size(withAttributes: [.font: font]).width)
    }
}

private func taskStateOrder(_ state: AgentTaskState) -> Int {
    switch state {
    case .working: return 0
    case .thinking: return 1
    case .done: return 2
    case .idle: return 3
    }
}

/// 汇总所有正在运行的智能体的具体任务，按状态、Agent 优先级和最近活动排序。
@MainActor
private func orderedRunningTaskItems(from agents: [AgentTaskSnapshot]) -> [AgentTaskItem] {
    agents
        .filter { $0.state.isActive }
        .sorted { lhs, rhs in
            let lhsOrder = taskStateOrder(lhs.state)
            let rhsOrder = taskStateOrder(rhs.state)
            if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
            if lhs.kind.priority != rhs.kind.priority {
                return lhs.kind.priority < rhs.kind.priority
            }
            let lhsActivity = AgentLiveMetricsStore.shared.lastActivity(for: lhs.kind) ?? .distantPast
            let rhsActivity = AgentLiveMetricsStore.shared.lastActivity(for: rhs.kind) ?? .distantPast
            return lhsActivity > rhsActivity
        }
        .flatMap { snapshot in
            snapshot.tasks
                .filter { $0.state.isActive }
                .sorted { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }
        }
}

/// 独立智能体卡片里的单个 Agent 分组；不同 Agent 用各自强调色的独立框展示。
struct AgentCardTaskGroup: Identifiable {
    let kind: AgentKind
    let name: String
    let state: AgentTaskState
    let activeSince: Date?
    let tasks: [AgentTaskItem]

    var id: String { kind.rawValue }
}

@MainActor
func orderedAgentTaskGroups(from agents: [AgentTaskSnapshot]) -> [AgentCardTaskGroup] {
    agents
        .filter { $0.state.isActive }
        .sorted { lhs, rhs in
            let lhsOrder = taskStateOrder(lhs.state)
            let rhsOrder = taskStateOrder(rhs.state)
            if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
            if lhs.kind.priority != rhs.kind.priority {
                return lhs.kind.priority < rhs.kind.priority
            }
            let lhsActivity = AgentLiveMetricsStore.shared.lastActivity(for: lhs.kind) ?? .distantPast
            let rhsActivity = AgentLiveMetricsStore.shared.lastActivity(for: rhs.kind) ?? .distantPast
            return lhsActivity > rhsActivity
        }
        .compactMap { snapshot in
            let tasks = snapshot.tasks
                .filter { $0.state.isActive }
                .sorted { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }
            guard !tasks.isEmpty else { return nil }
            return AgentCardTaskGroup(
                kind: snapshot.kind,
                name: snapshot.name,
                state: snapshot.state,
                activeSince: snapshot.activeSince,
                tasks: tasks
            )
        }
}

/// 首页 Agent 活动组件；与播放器并排时使用紧凑版，独占首页时使用完整卡片。
struct AgentActivityHomeView: View {
    let isCompact: Bool

    @ObservedObject private var manager = AgentTaskManager.shared

    var body: some View {
        Group {
            if isCompact {
                CompactAgentActivityView(agent: manager.featuredAgent)
            } else {
                StandaloneAgentActivityView(
                    agent: manager.featuredAgent,
                    taskGroups: orderedAgentTaskGroups(from: manager.activeAgents)
                )
            }
        }
    }
}

// MARK: - 完整卡片

private struct StandaloneAgentActivityView: View {
    let agent: AgentTaskSnapshot?
    let taskGroups: [AgentCardTaskGroup]
    @Default(.agentCardVisibleRows) private var visibleRows
    @ObservedObject private var liveMetrics = AgentLiveMetricsStore.shared

    var body: some View {
        Group {
            if let agent {
                standaloneContent(for: agent)
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func standaloneContent(for agent: AgentTaskSnapshot) -> some View {
        let configuredRows = normalizedAgentCardVisibleRows(visibleRows)
        let totalTaskCount = taskGroups.reduce(0) { $0 + $1.tasks.count }
        let showsTaskList = totalTaskCount > 1
        let totalProcesses = showsTaskList
            ? taskGroups.reduce(0) { $0 + liveMetrics.metrics(for: $1.kind).processCount }
            : liveMetrics.metrics(for: agent.kind).processCount
        let totalCPU = showsTaskList
            ? taskGroups.reduce(0.0) { $0 + liveMetrics.metrics(for: $1.kind).cpuUsage }
            : liveMetrics.metrics(for: agent.kind).cpuUsage
        let viewHeight = agentCardHeight(forGroups: taskGroups, configuredRows: configuredRows)
        return VStack(alignment: .leading, spacing: 0) {
            if showsTaskList {
                AgentCardTaskGroupGrid(
                    groups: taskGroups,
                    configuredRows: configuredRows
                )
            } else {
                AgentSingleTaskBox(agent: agent)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 7.5, weight: .semibold))
                    Text("Local only")
                        .font(.system(size: 9.5, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.4))

                Spacer(minLength: 6)

                if totalProcesses > 0 {
                    AgentMetricPill(
                        icon: "gearshape.2.fill",
                        text: "\(totalProcesses) \(String(localized: "processes"))"
                    )
                }
                AgentMetricPill(
                    icon: "cpu",
                    text: "CPU \(AgentTaskFormat.cpu(totalCPU))"
                )
            }
            .frame(height: 20)
            .padding(.top, 8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(
            maxWidth: .infinity,
            maxHeight: viewHeight,
            alignment: .topLeading
        )
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            AgentNetworkIcon(size: 26, color: .white.opacity(0.32))
            Text("No active agent tasks")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
            Text("When Codex, OpenCode or Claude Code is working, its tasks appear here.")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.42))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 28)
    }

}

private struct AgentStatusPill: View {
    let state: AgentTaskState
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            AgentActivityGlyph(state: state, tint: tint)
            Text(state.title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint.opacity(0.96))
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(tint.opacity(0.12)))
        .overlay(
            Capsule()
                .strokeBorder(tint.opacity(0.18), lineWidth: 0.5)
        )
    }
}

private struct AgentActivityGlyph: View {
    let state: AgentTaskState
    let tint: Color

    var body: some View {
        Group {
            switch state {
            case .working:
                AgentWorkingBars(tint: tint)
            case .thinking:
                Image(systemName: "ellipsis")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(tint)
            case .done:
                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(tint)
            case .idle:
                Image(systemName: "pause.fill")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: 10, height: 10)
    }
}

private struct AgentWorkingBars: View {
    let tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animating = false

    private let dimmedScales: [CGFloat] = [0.48, 1.0, 0.68]
    private let raisedScales: [CGFloat] = [1.0, 0.48, 0.78]

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(tint)
                    .frame(width: 2.2, height: 9)
                    .scaleEffect(
                        y: reduceMotion ? dimmedScales[index] : (animating ? raisedScales[index] : dimmedScales[index]),
                        anchor: .center
                    )
                    .animation(
                        reduceMotion
                            ? nil
                            : .easeInOut(duration: 0.52)
                                .repeatForever(autoreverses: true)
                                .delay(Double(index) * 0.12),
                        value: animating
                    )
            }
        }
        .frame(width: 10, height: 10)
        .onAppear { animating = !reduceMotion }
        .onChange(of: reduceMotion) { _, reduced in
            animating = !reduced
        }
    }
}

private struct AgentMetricPill: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 8, weight: .semibold))
            Text(verbatim: text)
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.55))
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(Color.white.opacity(0.05)))
    }
}

// MARK: - 播放器旁紧凑版

private struct CompactAgentActivityView: View {
    let agent: AgentTaskSnapshot?
    @Default(.agentAccentColors) private var agentAccentColors

    var body: some View {
        Group {
            if let agent {
                HStack(spacing: 8) {
                    AgentPetAvatarView(
                        kind: agent.kind,
                        state: agent.state.petState,
                        size: 34
                    )
                    .overlay(alignment: .topTrailing) {
                        if agent.runningTaskCount >= 2 {
                            AgentTaskCountBadge(
                                count: agent.runningTaskCount,
                                accent: agent.kind.accentColor
                            )
                            .offset(x: 4, y: -3)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(agent.kind.accentColor)
                                .frame(width: 5, height: 5)
                            Text(verbatim: "\(agent.name) · \(agent.state.title)")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.8))
                                .lineLimit(1)
                        }
                        Text(agent.displayTitle)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.56))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.065))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.5)
                )
            } else {
                HStack(spacing: 7) {
                    AgentNetworkIcon(size: 16, color: .white.opacity(0.32))
                    Text("No active agent tasks")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.045))
                )
            }
        }
    }
}

private struct AgentTaskCountBadge: View {
    let count: Int
    let accent: Color

    var body: some View {
        Text(verbatim: "x\(count)")
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(accent.opacity(0.88)))
            .overlay(
                Capsule()
                    .strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5)
            )
            .shadow(color: accent.opacity(0.35), radius: 3)
    }
}

private struct AgentCardBoxStyle: ViewModifier {
    let accent: Color

    func body(content: Content) -> some View {
        content
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(accent.opacity(0.075))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(accent.opacity(0.34), lineWidth: 0.8)
            )
    }
}

/// 每个 Agent 卡片顶部的品牌 Logo、名称、状态、任务数和耗时。
private struct AgentCardGroupHeader: View {
    let kind: AgentKind
    let name: String
    let state: AgentTaskState
    let taskCount: Int
    let activeSince: Date?
    @Default(.agentAccentColors) private var agentAccentColors

    var body: some View {
        let accent = kind.accentColor
        HStack(spacing: 5) {
            AgentBrandLogo(kind: kind, size: 12, color: accent)
            Text(verbatim: name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
                .lineLimit(1)
            AgentStatusPill(state: state, tint: state.tint)
            Text(verbatim: "\(max(taskCount, 1)) \(String(localized: "tasks"))")
                .font(.system(size: 9, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: 3) {
                Image(systemName: "clock")
                    .font(.system(size: 8.5, weight: .semibold))
                if let activeSince {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        Text(verbatim: AgentTaskFormat.elapsed(
                            timeline.date.timeIntervalSince(activeSince)
                        ))
                        .monospacedDigit()
                    }
                } else {
                    Text(verbatim: "00:00").monospacedDigit()
                }
            }
            .font(.system(size: 9, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(0.5))
            .lineLimit(1)
        }
        .frame(height: 20)
    }
}

/// 整个卡片只有一个任务时，该 Agent 的独立框内直接展示大标题。
private struct AgentSingleTaskBox: View {
    let agent: AgentTaskSnapshot
    @Default(.agentAccentColors) private var agentAccentColors

    var body: some View {
        let accent = agent.kind.accentColor
        VStack(alignment: .leading, spacing: 6) {
            AgentCardGroupHeader(
                kind: agent.kind,
                name: agent.name,
                state: agent.state,
                taskCount: 1,
                activeSince: agent.activeSince
            )
            Text(agent.displayTitle)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white.opacity(0.96))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .frame(maxWidth: .infinity, minHeight: 22, maxHeight: 22, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .modifier(AgentCardBoxStyle(accent: accent))
    }
}

/// 智能体卡片的分组网格：每个 Agent 独立成框，最多两列排布。
private struct AgentCardTaskGroupGrid: View {
    let groups: [AgentCardTaskGroup]
    let configuredRows: Int

    private var rows: [[AgentCardTaskGroup]] {
        stride(from: 0, to: groups.count, by: 2).map { start in
            Array(groups[start..<min(start + 2, groups.count)])
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, pair in
                let rowHeight = pair.map { group in
                    agentCardGroupBoxHeight(
                        visibleRows: agentCardGroupVisibleRows(
                            configured: configuredRows,
                            taskCount: group.tasks.count
                        )
                    )
                }.max() ?? 0
                HStack(alignment: .top, spacing: 6) {
                    ForEach(pair) { group in
                        AgentCardTaskGroupBox(
                            group: group,
                            configuredRows: configuredRows,
                            minHeight: rowHeight
                        )
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    if groups.count > 1 && pair.count == 1 {
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

private struct AgentCardTaskGroupBox: View {
    let group: AgentCardTaskGroup
    let configuredRows: Int
    let minHeight: CGFloat
    @Default(.agentAccentColors) private var agentAccentColors

    var body: some View {
        let accent = group.kind.accentColor
        let visibleRows = agentCardGroupVisibleRows(
            configured: configuredRows,
            taskCount: group.tasks.count
        )
        VStack(alignment: .leading, spacing: 4) {
            AgentCardGroupHeader(
                kind: group.kind,
                name: group.name,
                state: group.state,
                taskCount: group.tasks.count,
                activeSince: group.activeSince
            )
            AgentCardGroupTaskList(tasks: group.tasks, visibleRows: visibleRows)
            Spacer(minLength: 0)
        }
        // minHeight 已包含 AgentCardBoxStyle 的上下 12pt 内边距，避免重复计算导致高度低估。
        .frame(maxWidth: .infinity, minHeight: max(0, minHeight - 12), alignment: .topLeading)
        .modifier(AgentCardBoxStyle(accent: accent))
    }
}

private struct AgentCardGroupTaskList: View {
    let tasks: [AgentTaskItem]
    let visibleRows: Int

    var body: some View {
        Group {
            if tasks.count <= visibleRows {
                rows(tasks)
            } else {
                TimelineView(.periodic(from: .now, by: 3.5)) { timeline in
                    let tick = Int(timeline.date.timeIntervalSinceReferenceDate / 3.5)
                    let start = tick % tasks.count
                    let visible = (0..<visibleRows).map { offset in
                        tasks[(start + offset) % tasks.count]
                    }
                    rows(visible)
                        .animation(.easeInOut(duration: 0.32), value: start)
                }
            }
        }
    }

    private func rows(_ items: [AgentTaskItem]) -> some View {
        VStack(spacing: 4) {
            ForEach(items) { task in
                AgentCardGroupTaskRow(task: task)
            }
        }
    }
}

private struct AgentCardGroupTaskRow: View {
    let task: AgentTaskItem
    @Default(.agentAccentColors) private var agentAccentColors

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: task.displayTitle)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            AgentActivityGlyph(state: task.state, tint: task.state.tint)
                .scaleEffect(0.9)
                .frame(width: 10, height: 10)

            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Text(verbatim: AgentTaskFormat.elapsed(
                    timeline.date.timeIntervalSince(task.startedAt ?? timeline.date)
                ))
                .font(.system(size: 8.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.48))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: agentCardGroupRowHeight)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(task.agentKind.accentColor.opacity(0.18), lineWidth: 0.5)
        )
    }
}

/// 悬浮任务列表：行数超过可见行时每 3.5 秒自动向前滚动一条。
private struct AgentTaskScrollList: View {
    let tasks: [AgentTaskItem]
    let visibleRows: Int
    let rowHeight: CGFloat
    let rowSpacing: CGFloat
    let scale: CGFloat

    var body: some View {
        Group {
            if tasks.count <= visibleRows {
                rows(tasks)
            } else {
                TimelineView(.periodic(from: .now, by: 3.5)) { timeline in
                    let tick = Int(timeline.date.timeIntervalSinceReferenceDate / 3.5)
                    let start = tick % tasks.count
                    let visible = (0..<visibleRows).map { offset in
                        tasks[(start + offset) % tasks.count]
                    }
                    rows(visible)
                        .animation(.easeInOut(duration: 0.32), value: start)
                }
            }
        }
    }

    private func rows(_ items: [AgentTaskItem]) -> some View {
        VStack(spacing: rowSpacing) {
            ForEach(items) { task in
                AgentTaskRow(task: task, rowHeight: rowHeight, scale: scale)
            }
        }
    }
}

private struct AgentTaskRow: View {
    let task: AgentTaskItem
    let rowHeight: CGFloat
    let scale: CGFloat
    @Default(.agentAccentColors) private var agentAccentColors

    var body: some View {
        HStack(spacing: 6 * scale) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(task.agentKind.accentColor)
                .frame(width: 3, height: max(8, rowHeight - 10))

            Text(verbatim: task.agentName)
                .font(.system(size: 9.5 * scale, weight: .semibold))
                .foregroundStyle(task.agentKind.accentColor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Text(verbatim: task.displayTitle)
                .font(.system(size: 10 * scale, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            AgentActivityGlyph(state: task.state, tint: task.state.tint)
                .scaleEffect(0.82 * min(max(scale, 0.85), 1.2))
                .frame(width: 10, height: 10)

            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Text(verbatim: AgentTaskFormat.elapsed(
                    timeline.date.timeIntervalSince(task.startedAt ?? timeline.date)
                ))
                .font(.system(size: 8.5 * scale, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.48))
            }
        }
        .padding(.horizontal, 7 * scale)
        .frame(height: rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 7 * min(max(scale, 0.85), 1.2), style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7 * min(max(scale, 0.85), 1.2), style: .continuous)
                .strokeBorder(task.agentKind.accentColor.opacity(0.22), lineWidth: 0.6)
        )
    }
}

private struct AgentTaskListPanel: View {
    let tasks: [AgentTaskItem]
    let width: CGFloat

    var body: some View {
        AgentTaskScrollList(
            tasks: tasks,
            visibleRows: AgentPetLiveMetrics.taskListVisibleRows,
            rowHeight: AgentPetLiveMetrics.taskListRowHeight,
            rowSpacing: AgentPetLiveMetrics.taskListRowSpacing,
            scale: AgentPetLiveMetrics.hoverPanelScale
        )
        .padding(AgentPetLiveMetrics.taskListPadding)
        .frame(width: width)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6)
        )
    }
}

/// 设置页中的收起态与悬浮任务框实时预览，随三个尺寸滑杆即时变化。
struct AgentClosedNotchAppearancePreview: View {
    let kind: AgentKind

    @Default(.agentClosedNotchPetScale) private var petScale
    @Default(.agentClosedNotchTextSize) private var textSize
    @Default(.agentHoverPanelScale) private var panelScale
    @Default(.agentAccentColors) private var accentColors

    private let sampleNotchWidth: CGFloat = 160
    private let sampleNotchHeight: CGFloat = 32

    var body: some View {
        let previewState = AgentTaskState.working
        let metrics = AgentPetLiveMetrics.metrics(
            closedNotchSize: CGSize(width: sampleNotchWidth, height: 0),
            effectiveClosedNotchHeight: sampleNotchHeight,
            isHovering: false,
            statusTitle: previewState.title
        )
        let accent = kind.accentColor
        let panelWidth = min(320, max(220, metrics.panelWidth - 16))

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Live Preview")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer(minLength: 4)
                Text(verbatim: kind.displayName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
            }

            // 模拟收起态刘海：左侧宠物 + x3 角标，右侧状态点与状态文字。
            HStack(spacing: 0) {
                HStack(spacing: 3) {
                    AgentPetAvatarView(
                        kind: kind,
                        state: previewState.petState,
                        size: metrics.petSize,
                        fillsBox: true
                    )
                    .frame(width: metrics.petSize, height: metrics.petSize)

                    AgentTaskCountBadge(count: 3, accent: accent)
                }
                .frame(width: metrics.wingWidth, height: metrics.contentHeight, alignment: .leading)
                .padding(.leading, 8)

                Rectangle()
                    .fill(Color.black)
                    .frame(width: metrics.centerWidth, height: metrics.contentHeight)

                HStack(spacing: 4) {
                    Circle()
                        .fill(accent)
                        .frame(width: metrics.statusDotSize, height: metrics.statusDotSize)
                    Text(previewState.title)
                        .font(.system(size: metrics.statusFontSize, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .frame(width: metrics.wingWidth, height: metrics.contentHeight, alignment: .center)
            }
            .frame(width: metrics.panelWidth, height: metrics.outerHeight, alignment: .center)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.6)
            )
            .frame(maxWidth: .infinity, alignment: .center)

            // 悬浮任务框始终展开在预览中，缩放时行高、字号和内边距同步变化。
            AgentTaskListPanel(tasks: previewTasks, width: panelWidth)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6)
        )
    }

    private var previewTasks: [AgentTaskItem] {
        let now = Date()
        let states: [AgentTaskState] = [.working, .thinking, .working]
        return (0..<3).map { index in
            AgentTaskItem(
                id: "preview-\(kind.rawValue)-\(index)",
                agentKind: kind,
                agentName: kind.displayName,
                title: "\(String(localized: "Preview task")) \(index + 1)",
                state: states[index],
                startedAt: now.addingTimeInterval(-Double((index + 1) * 74))
            )
        }
    }
}

// MARK: - 收起态 Live Activity

struct AgentPetLiveActivity: View {
    let isHovering: Bool

    @EnvironmentObject private var vm: DynamicIslandViewModel
    @ObservedObject private var manager = AgentTaskManager.shared
    @Default(.agentAccentColors) private var agentAccentColors
    @Default(.agentClosedNotchPetScale) private var closedNotchPetScale
    @Default(.agentClosedNotchTextSize) private var closedNotchTextSize
    @Default(.agentHoverPanelScale) private var hoverPanelScale
    @Default(.agentCompletionCheckScale) private var completionCheckScale
    @Default(.agentCompletionAnimation) private var completionAnimation

    var body: some View {
        if let agent = manager.featuredAgent {
            let metrics = AgentPetLiveMetrics.metrics(
                closedNotchSize: vm.closedNotchSize,
                effectiveClosedNotchHeight: vm.effectiveClosedNotchHeight,
                isHovering: isHovering,
                statusTitle: agent.state.title
            )
            let runningTasks = orderedRunningTaskItems(from: manager.activeAgents)
            let showTaskPanel = isHovering && !runningTasks.isEmpty
            let accent = agent.kind.accentColor
            let clampedCheckScale = CGFloat(min(max(completionCheckScale, 0.4), 1.0))
            let completionSize = max(10, min(metrics.contentHeight, metrics.contentHeight * clampedCheckScale))
            // 精灵图四周有透明留白，留出固定内边距让宠物图案外缘与右侧文字对齐。
            let petOuterInset: CGFloat = 8

            VStack(spacing: AgentPetLiveMetrics.taskListGap) {
                HStack(spacing: 0) {
                    HStack(spacing: 3) {
                        // 宠物本身不加底板和描边，避免在刘海里出现方形边框；
                        // 多智能体改由状态点与 xN 角标的强调色区分。
                        if agent.state == .done {
                            AgentCompletionCheckView(
                                color: accent,
                                size: completionSize,
                                animation: completionAnimation,
                                replayID: agent.kind.rawValue
                            )
                                .frame(width: metrics.petSize, height: metrics.petSize)
                                .id("\(agent.kind.rawValue)-\(completionAnimation.rawValue)")
                        } else {
                            AgentPetAvatarView(
                                kind: agent.kind,
                                state: agent.state.petState,
                                size: metrics.petSize,
                                fillsBox: true
                            )
                            .frame(width: metrics.petSize, height: metrics.petSize)
                        }

                        if agent.state != .done && agent.runningTaskCount >= 2 {
                            AgentTaskCountBadge(
                                count: agent.runningTaskCount,
                                accent: accent
                            )
                        }
                    }
                    .frame(height: metrics.contentHeight, alignment: .center)
                    .padding(.leading, petOuterInset)
                    .frame(
                        width: metrics.wingWidth,
                        height: metrics.contentHeight,
                        alignment: .leading
                    )

                    Rectangle()
                        .fill(.black)
                        .frame(width: metrics.centerWidth, height: metrics.contentHeight)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(accent)
                            .frame(width: metrics.statusDotSize, height: metrics.statusDotSize)
                        Text(agent.state.title)
                            .font(.system(size: metrics.statusFontSize, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 8)
                    .frame(
                        width: metrics.wingWidth,
                        height: metrics.contentHeight,
                        alignment: .center
                    )
                }
                .frame(width: metrics.panelWidth, height: metrics.contentHeight)
                .frame(height: metrics.outerHeight, alignment: .center)

                if showTaskPanel {
                    AgentTaskListPanel(
                        tasks: runningTasks,
                        width: max(210, metrics.panelWidth - 20)
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .frame(width: metrics.panelWidth)
            .padding(.bottom, showTaskPanel ? AgentPetLiveMetrics.taskListBottomInset : 0)
            .animation(.easeInOut(duration: 0.2), value: showTaskPanel)
        }
    }
}

/// 完成态打钩：只保留简洁勾形，提供多种原生动画。
private struct AgentCheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let width = rect.width
        let height = rect.height
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + width * 0.10, y: rect.minY + height * 0.52))
        path.addLine(to: CGPoint(x: rect.minX + width * 0.38, y: rect.minY + height * 0.78))
        path.addLine(to: CGPoint(x: rect.minX + width * 0.90, y: rect.minY + height * 0.22))
        return path
    }
}

struct AgentCompletionCheckView: View {
    let color: Color
    let size: CGFloat
    var animation: AgentCompletionAnimation = .flash
    var replayID: String = ""

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var checkProgress: CGFloat = 0
    @State private var isFlashing = false
    @State private var isVisible = false
    @State private var checkScale: CGFloat = 0.82
    @State private var sparkleProgress: CGFloat = 0

    var body: some View {
        let strokeWidth = max(2.4, size * 0.16)
        ZStack {
            if animation == .sparkle, !reduceMotion {
                sparkles
            }

            AgentCheckmarkShape()
                .trim(from: 0, to: checkProgress)
                .stroke(
                    color,
                    style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
                )
                .shadow(
                    color: color.opacity(isFlashing ? 0.92 : 0.24),
                    radius: isFlashing ? max(3, size * 0.20) : max(1, size * 0.05)
                )

            // 叠加一层白色高光，闪动模式下循环明暗变化，不改动勾形轮廓。
            AgentCheckmarkShape()
                .trim(from: 0, to: checkProgress)
                .stroke(
                    Color.white.opacity(isFlashing ? 0.72 : (animation == .draw ? 0.26 : 0.10)),
                    style: StrokeStyle(
                        lineWidth: strokeWidth * 0.34,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
        }
        .frame(width: size, height: size)
        .opacity(isVisible ? (isFlashing ? 1.0 : 0.86) : 0)
        .scaleEffect(checkScale)
        .onAppear { startAnimation() }
        .onChange(of: animation) { _, _ in startAnimation() }
        .onChange(of: replayID) { _, _ in startAnimation() }
    }

    private var sparkles: some View {
        ForEach(0..<6, id: \.self) { index in
            let angle = Double(index) * .pi / 3 + .pi / 6
            let distance = size * (0.28 + 0.24 * sparkleProgress)
            Image(systemName: "sparkle")
                .font(.system(size: max(4, size * 0.17), weight: .bold))
                .foregroundStyle(color)
                .offset(
                    x: CGFloat(cos(angle)) * distance,
                    y: CGFloat(sin(angle)) * distance
                )
                .scaleEffect(0.45 + 0.55 * sparkleProgress)
                .opacity(max(0, 1 - sparkleProgress))
        }
    }

    private func startAnimation() {
        if reduceMotion {
            checkProgress = 1
            isVisible = true
            isFlashing = false
            checkScale = 1
            sparkleProgress = 1
            return
        }

        checkProgress = 0
        isVisible = false
        isFlashing = false
        sparkleProgress = 0
        checkScale = animation == .bounce ? 0.42 : 0.82

        switch animation {
        case .flash:
            withAnimation(.spring(response: 0.38, dampingFraction: 0.58)) {
                checkProgress = 1
                isVisible = true
                checkScale = 1
            }
            withAnimation(.easeInOut(duration: 0.62).repeatForever(autoreverses: true).delay(0.22)) {
                isFlashing = true
            }
        case .bounce:
            checkProgress = 1
            withAnimation(.spring(response: 0.52, dampingFraction: 0.38)) {
                isVisible = true
                checkScale = 1
            }
        case .draw:
            withAnimation(.easeOut(duration: 0.16)) {
                isVisible = true
                checkScale = 1
            }
            withAnimation(.easeInOut(duration: 0.52)) {
                checkProgress = 1
            }
        case .sparkle:
            withAnimation(.spring(response: 0.4, dampingFraction: 0.56)) {
                checkProgress = 1
                isVisible = true
                checkScale = 1
            }
            withAnimation(.easeOut(duration: 0.85).delay(0.08)) {
                sparkleProgress = 1
            }
        }
    }
}

/// 设置页完成动画预览；只渲染当前选中的样式，点击按钮可重播。
struct AgentCompletionAnimationPreview: View {
    let kind: AgentKind

    @Default(.agentCompletionCheckScale) private var checkScale
    @Default(.agentCompletionAnimation) private var animation
    @State private var replayToken = 0

    var body: some View {
        let accent = kind.accentColor
        let previewSize = max(12, 44 * CGFloat(min(max(checkScale, 0.4), 1.0)))
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black)
                AgentCompletionCheckView(
                    color: accent,
                    size: previewSize,
                    animation: animation,
                    replayID: "preview-\(replayToken)"
                )
            }
            .frame(width: 58, height: 58)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.6)
            )

            VStack(alignment: .leading, spacing: 2) {
                Text("Completion check preview")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(animation.title)
                    .font(.caption)
                    .foregroundStyle(accent)
            }
            Spacer(minLength: 8)
            Button("Replay") {
                replayToken &+= 1
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}
