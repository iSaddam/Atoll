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

/// 首页 Agent 活动组件；与播放器并排时使用紧凑版，独占首页时使用完整卡片。
struct AgentActivityHomeView: View {
    let isCompact: Bool

    @ObservedObject private var manager = AgentTaskManager.shared

    var body: some View {
        Group {
            if isCompact {
                CompactAgentActivityView(agent: manager.featuredAgent, activeCount: manager.activeAgents.count)
            } else {
                StandaloneAgentActivityView(
                    agent: manager.featuredAgent,
                    activeCount: manager.activeAgents.count
                )
            }
        }
    }
}

// MARK: - 完整卡片

private struct StandaloneAgentActivityView: View {
    let agent: AgentTaskSnapshot?
    let activeCount: Int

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

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    AgentIdentityBadge(agent: agent)
                    AgentStatusPill(state: agent.state, tint: tint)
                    if activeCount > 1 {
                        Text(verbatim: "+\(activeCount - 1)")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.72))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                    }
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
                            Color.white.opacity(0.14),
                            Color.white.opacity(0.04)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.6
                )
        )
        .shadow(color: tint.opacity(0.12), radius: 12, x: 0, y: 6)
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
    let activeCount: Int

    var body: some View {
        Group {
            if let agent {
                HStack(spacing: 8) {
                    AgentPetAvatarView(
                        kind: agent.kind,
                        state: agent.state.petState,
                        size: 34
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(agent.state.tint)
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
                    if activeCount > 1 {
                        Text(verbatim: "+\(activeCount - 1)")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.7))
                    }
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

// MARK: - 收起态 Live Activity

struct AgentPetLiveActivity: View {
    let isHovering: Bool

    @EnvironmentObject private var vm: DynamicIslandViewModel
    @ObservedObject private var manager = AgentTaskManager.shared

    var body: some View {
        if let agent = manager.featuredAgent {
            let closedHeight = vm.effectiveClosedNotchHeight
            let outerHeight = closedHeight + (isHovering ? 8 : 0)
            let contentHeight = max(18, closedHeight - (isHovering ? 4 : 10))
            let petSize = max(18, min(contentHeight, closedHeight - 6))
            let centerWidth = max(96, vm.closedNotchSize.width + (isHovering ? 8 : 0))
            // 左右翼等宽并围绕物理刘海中心对称；宠物靠左翼外侧对齐，
            // 其可见外缘与右翼文字外缘镜像，避免宠物视觉上偏向刘海中间。
            let wingWidth = max(72, petSize + 42)
            // 精灵图四周有透明留白，留出固定内边距让宠物图案外缘与右侧文字对齐。
            let petOuterInset: CGFloat = 10

            HStack(spacing: 0) {
                AgentPetAvatarView(
                    kind: agent.kind,
                    state: agent.state.petState,
                    size: petSize
                )
                .frame(width: petSize, height: contentHeight, alignment: .center)
                .padding(.leading, petOuterInset)
                .frame(width: wingWidth, height: contentHeight, alignment: .leading)

                Rectangle()
                    .fill(.black)
                    .frame(width: centerWidth, height: contentHeight)

                HStack(spacing: 4) {
                    Circle()
                        .fill(agent.state.tint)
                        .frame(width: 6, height: 6)
                    Text(agent.state.title)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)
                .frame(width: wingWidth, height: contentHeight, alignment: .center)
            }
            .frame(width: wingWidth * 2 + centerWidth, height: contentHeight)
            .frame(height: outerHeight, alignment: .center)
        }
    }
}
