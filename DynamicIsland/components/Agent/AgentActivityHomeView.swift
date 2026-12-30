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

/// 收起态宠物悬浮列表的共用尺寸，ContentView 也用它扩大悬停命中区域。
enum AgentPetLiveMetrics {
    static let taskListVisibleRows = 3
    static let taskListRowHeight: CGFloat = 26
    static let taskListRowSpacing: CGFloat = 2
    static let taskListPadding: CGFloat = 6
    static let taskListGap: CGFloat = 4

    static var taskListHeight: CGFloat {
        CGFloat(taskListVisibleRows) * taskListRowHeight
            + CGFloat(taskListVisibleRows - 1) * taskListRowSpacing
            + taskListPadding * 2
    }

    struct Metrics {
        let outerHeight: CGFloat
        let contentHeight: CGFloat
        let petSize: CGFloat
        let centerWidth: CGFloat
        let wingWidth: CGFloat
        let panelWidth: CGFloat
    }

    static func metrics(
        closedNotchSize: CGSize,
        effectiveClosedNotchHeight: CGFloat,
        isHovering: Bool
    ) -> Metrics {
        let outerHeight = effectiveClosedNotchHeight + (isHovering ? 8 : 0)
        let contentHeight = max(18, effectiveClosedNotchHeight - (isHovering ? 4 : 10))
        let petSize = max(18, min(contentHeight, effectiveClosedNotchHeight - 6))
        let centerWidth = max(96, closedNotchSize.width + (isHovering ? 8 : 0))
        // 左右翼等宽并围绕物理刘海中心对称；给宠物和 xN 角标留出空间。
        let wingWidth = max(72, petSize + 42)
        return Metrics(
            outerHeight: outerHeight,
            contentHeight: contentHeight,
            petSize: petSize,
            centerWidth: centerWidth,
            wingWidth: wingWidth,
            panelWidth: wingWidth * 2 + centerWidth
        )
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
            return (lhs.lastActivity ?? .distantPast) > (rhs.lastActivity ?? .distantPast)
        }
        .flatMap { snapshot in
            snapshot.tasks
                .filter { $0.state.isActive }
                .sorted { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }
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
                StandaloneAgentActivityView(agent: manager.featuredAgent)
            }
        }
    }
}

// MARK: - 完整卡片

private struct StandaloneAgentActivityView: View {
    let agent: AgentTaskSnapshot?
    @State private var showTaskPopover = false
    @State private var isStageHovered = false
    @State private var isPopoverHovered = false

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
        let tint = agent.state.tint
        return HStack(alignment: .center, spacing: 14) {
            AgentPetStageView(agent: agent)
                .overlay(alignment: .bottomTrailing) {
                    if agent.runningTaskCount >= 2 {
                        AgentTaskCountBadge(
                            count: agent.runningTaskCount,
                            accent: agent.kind.accentColor
                        )
                        .offset(x: 5, y: -5)
                    }
                }
                .onHover { hovering in
                    updatePopoverHover(hovering, fromPopover: false)
                }
                .popover(isPresented: $showTaskPopover, arrowEdge: .bottom) {
                    AgentTaskPopoverView(isHovered: $isPopoverHovered)
                }
                .onChange(of: isPopoverHovered) { _, hovering in
                    updatePopoverHover(hovering, fromPopover: true)
                }

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    AgentIdentityBadge(agent: agent)
                    AgentStatusPill(state: agent.state, tint: tint)
                    Spacer(minLength: 8)
                    AgentElapsedPill(startedAt: agent.activeSince)
                }
                .frame(height: 22)

                Text(agent.displayTitle)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.96))
                    .lineLimit(2)
                    .lineSpacing(2)
                    .minimumScaleFactor(0.82)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 7)

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 7.5, weight: .semibold))
                        Text("Local only")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.4))

                    Spacer(minLength: 6)

                    if agent.processCount > 0 {
                        AgentMetricPill(
                            icon: "gearshape.2.fill",
                            text: "\(agent.processCount) \(String(localized: "processes"))"
                        )
                    }
                    AgentMetricPill(
                        icon: "cpu",
                        text: "CPU \(AgentTaskFormat.cpu(agent.cpuUsage))"
                    )
                }
                .frame(height: 20)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 104, alignment: .topLeading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 144, maxHeight: 158, alignment: .leading)
        .background(cardBackground(tint: tint))
    }

    private func updatePopoverHover(_ hovering: Bool, fromPopover: Bool) {
        if fromPopover {
            isPopoverHovered = hovering
        } else {
            isStageHovered = hovering
        }
        if hovering {
            showTaskPopover = true
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            if !isStageHovered && !isPopoverHovered {
                showTaskPopover = false
            }
        }
    }

    private func cardBackground(tint: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.045))
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.055),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    RadialGradient(
                        colors: [
                            tint.opacity(0.12),
                            Color.clear
                        ],
                        center: .leading,
                        startRadius: 0,
                        endRadius: 220
                    )
                )
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.13),
                            Color.white.opacity(0.04)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.6
                )
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "pawprint.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.32))
            Text("No active agent tasks")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
            Text("When Codex, OpenCode or Claude Code is working, its pet appears here.")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.42))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 28)
    }

}

private struct AgentPetStageView: View {
    let agent: AgentTaskSnapshot

    var body: some View {
        let tint = agent.state.tint
        let accent = agent.kind.accentColor
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            tint.opacity(0.16),
                            tint.opacity(0.03),
                            Color.white.opacity(0.02)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Circle()
                .fill(
                    RadialGradient(
                        colors: [tint.opacity(0.22), Color.clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: 38
                    )
                )
                .frame(width: 76, height: 76)
            AgentPetAvatarView(
                kind: agent.kind,
                state: agent.state.petState,
                size: 76
            )
            .offset(y: -1)
        }
        .frame(width: 92, height: 104)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            accent.opacity(0.85),
                            accent.opacity(0.28)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
        )
        .shadow(color: accent.opacity(0.22), radius: 12, x: 0, y: 6)
    }
}

private struct AgentIdentityBadge: View {
    let agent: AgentTaskSnapshot

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(agent.state.tint.opacity(0.14))
                Image(systemName: agent.kind.icon)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(agent.state.tint)
            }
            .frame(width: 20, height: 20)

            Text(verbatim: agent.name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
        }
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch state {
            case .working:
                if reduceMotion {
                    bars(phase: 0)
                } else {
                    TimelineView(.periodic(from: .now, by: 0.2)) { timeline in
                        let phase = Int(timeline.date.timeIntervalSinceReferenceDate * 5) % 3
                        bars(phase: phase)
                    }
                }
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

    private func bars(phase: Int) -> some View {
        let heights: [[CGFloat]] = [
            [4, 9, 6],
            [7, 4, 9],
            [9, 6, 4]
        ]
        return HStack(alignment: .center, spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(tint)
                    .frame(width: 2.2, height: heights[phase][index])
            }
        }
    }
}

private struct AgentElapsedPill: View {
    let startedAt: Date?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "clock")
                .font(.system(size: 8.5, weight: .semibold))
            if let startedAt {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    Text(verbatim: AgentTaskFormat.elapsed(timeline.date.timeIntervalSince(startedAt)))
                        .monospacedDigit()
                }
            } else {
                Text(verbatim: "00:00")
                    .monospacedDigit()
            }
        }
        .font(.system(size: 10, weight: .medium, design: .rounded))
        .foregroundStyle(.white.opacity(0.6))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.white.opacity(0.055)))
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
        )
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
                    Image(systemName: "pawprint.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.32))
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

/// 悬浮任务列表：行数超过可见行时每 3.5 秒自动向前滚动一条。
private struct AgentTaskScrollList: View {
    let tasks: [AgentTaskItem]
    let visibleRows: Int
    let rowHeight: CGFloat
    let rowSpacing: CGFloat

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
                AgentTaskRow(task: task, rowHeight: rowHeight)
            }
        }
    }
}

private struct AgentTaskRow: View {
    let task: AgentTaskItem
    let rowHeight: CGFloat

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(task.agentKind.accentColor)
                .frame(width: 3, height: max(8, rowHeight - 10))

            Text(verbatim: task.agentName)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(task.agentKind.accentColor)
                .lineLimit(1)
                .frame(maxWidth: 74, alignment: .leading)

            Text(verbatim: task.displayTitle)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            AgentActivityGlyph(state: task.state, tint: task.state.tint)
                .scaleEffect(0.82)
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
        .padding(.horizontal, 7)
        .frame(height: rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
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
            rowSpacing: AgentPetLiveMetrics.taskListRowSpacing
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

struct AgentTaskPopoverView: View {
    @ObservedObject private var manager = AgentTaskManager.shared
    @Binding var isHovered: Bool

    var body: some View {
        let tasks = orderedRunningTaskItems(from: manager.activeAgents)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.white.opacity(0.65))
                    .frame(width: 6, height: 6)
                Text("Running")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer(minLength: 8)
                if tasks.count > 1 {
                    Text(verbatim: "x\(tasks.count)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.62))
                }
            }

            if tasks.isEmpty {
                Text("No active agent tasks")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
            } else {
                AgentTaskScrollList(
                    tasks: tasks,
                    visibleRows: 4,
                    rowHeight: 28,
                    rowSpacing: 2
                )
            }
        }
        .padding(12)
        .frame(width: 320)
        .onHover { isHovered = $0 }
        .preferredColorScheme(.dark)
    }
}

// MARK: - 收起态 Live Activity

struct AgentPetLiveActivity: View {
    let isHovering: Bool

    @EnvironmentObject private var vm: DynamicIslandViewModel
    @ObservedObject private var manager = AgentTaskManager.shared

    var body: some View {
        if let agent = manager.featuredAgent {
            let metrics = AgentPetLiveMetrics.metrics(
                closedNotchSize: vm.closedNotchSize,
                effectiveClosedNotchHeight: vm.effectiveClosedNotchHeight,
                isHovering: isHovering
            )
            let runningTasks = orderedRunningTaskItems(from: manager.activeAgents)
            let showTaskPanel = isHovering && !runningTasks.isEmpty
            let accent = agent.kind.accentColor
            // 精灵图四周有透明留白，留出固定内边距让宠物图案外缘与右侧文字对齐。
            let petOuterInset: CGFloat = 10

            VStack(spacing: AgentPetLiveMetrics.taskListGap) {
                HStack(spacing: 0) {
                    HStack(spacing: 3) {
                        // 宠物本身不加底板和描边，避免在刘海里出现方形边框；
                        // 多智能体改由状态点与 xN 角标的强调色区分。
                        AgentPetAvatarView(
                            kind: agent.kind,
                            state: agent.state.petState,
                            size: metrics.petSize
                        )
                        .frame(width: metrics.petSize, height: metrics.petSize)

                        if agent.runningTaskCount >= 2 {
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
                            .frame(width: 6, height: 6)
                        Text(agent.state.title)
                            .font(.system(size: 10, weight: .semibold))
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
            .animation(.easeInOut(duration: 0.2), value: showTaskPanel)
        }
    }
}
