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

/// 本地可检测的 Agent 类型。
enum AgentKind: String, CaseIterable, Codable, Identifiable, Hashable, Defaults.Serializable {
    case codex
    case opencode
    case claude
    case other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .opencode: return "OpenCode"
        case .claude: return "Claude Code"
        case .other: return String(localized: "Other Agent")
        }
    }

    var icon: String {
        switch self {
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .opencode: return "shippingbox.fill"
        case .claude: return "sparkles"
        case .other: return "cpu"
        }
    }

    /// 默认跟随 Codex 当前选中的宠物，不再生成内置占位形象。
    var defaultPetID: String {
        AgentPetSelection.followCodex
    }

    var priority: Int {
        switch self {
        case .codex: return 0
        case .opencode: return 1
        case .claude: return 2
        case .other: return 3
        }
    }

    /// 每个 Agent 的内置品牌强调色；用户可在设置中覆盖。
    var defaultAccentColor: Color {
        switch self {
        case .codex: return .cyan
        case .opencode: return .orange
        case .claude: return Color(red: 0.88, green: 0.43, blue: 0.24)
        case .other: return .purple
        }
    }

    /// 当前生效的强调色：优先读取设置里的自定义值，回退到内置品牌色。
    var accentColor: Color {
        if let hex = Defaults[.agentAccentColors][rawValue],
           let custom = Color(agentHex: hex) {
            return custom
        }
        return defaultAccentColor
    }
}

extension Color {
    /// 从 `#RRGGBB` / `#RRGGBBAA` 创建颜色，非法输入返回 nil。
    init?(agentHex rawHex: String) {
        let hex = rawHex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).uppercased()
        guard hex.count == 6 || hex.count == 8,
              let value = UInt64(hex, radix: 16) else { return nil }
        let red: Double
        let green: Double
        let blue: Double
        let alpha: Double
        if hex.count == 8 {
            red = Double((value >> 24) & 0xFF) / 255
            green = Double((value >> 16) & 0xFF) / 255
            blue = Double((value >> 8) & 0xFF) / 255
            alpha = Double(value & 0xFF) / 255
        } else {
            red = Double((value >> 16) & 0xFF) / 255
            green = Double((value >> 8) & 0xFF) / 255
            blue = Double(value & 0xFF) / 255
            alpha = 1
        }
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    /// 转成 sRGB 的 `#RRGGBB`，供 `Defaults` 持久化颜色选择器结果。
    var agentHexString: String? {
        guard let color = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let red = Int((min(max(color.redComponent, 0), 1) * 255).rounded())
        let green = Int((min(max(color.greenComponent, 0), 1) * 255).rounded())
        let blue = Int((min(max(color.blueComponent, 0), 1) * 255).rounded())
        return String(format: "#%02X%02X%02X", red, green, blue)
    }
}

/// 本机实际安装的 Agent 探测结果；用于设置页按实际安装情况展示列表。
struct AgentInstallationSnapshot: Equatable {
    var installedKinds: Set<AgentKind> = []
    var otherAgentNames: [String] = []
}

enum AgentInstallationDetector {
    private static let executableNames: [AgentKind: [String]] = [
        .codex: ["codex"],
        .opencode: ["opencode"],
        .claude: ["claude", "claude-code"]
    ]

    private static let extraRelativePaths: [AgentKind: [String]] = [
        .codex: [".local/bin/codex", ".codex/bin/codex"],
        .opencode: [".opencode/bin/opencode"],
        .claude: [".claude/local/claude", ".local/bin/claude"]
    ]

    private static let bundleIdentifiers: [AgentKind: [String]] = [
        .codex: ["com.openai.codex"],
        .opencode: ["ai.opencode.desktop", "com.opencode.app"],
        .claude: ["com.anthropic.claudefordesktop"]
    ]

    private static let otherExecutables: [(command: String, displayName: String)] = [
        ("aider", "Aider"),
        ("goose", "Goose"),
        ("gemini", "Gemini"),
        ("dsh", "DeepSeek Harness"),
        ("deepseek-harness", "DeepSeek Harness"),
        ("deepseek", "DeepSeek Harness")
    ]

    @MainActor
    static func detect() -> AgentInstallationSnapshot {
        let directories = executableDirectories()
        var snapshot = AgentInstallationSnapshot()

        for kind in [AgentKind.codex, .opencode, .claude] {
            let hasCommand = (executableNames[kind] ?? []).contains { name in
                directories.contains { directory in
                    FileManager.default.isExecutableFile(
                        atPath: directory.appendingPathComponent(name).path
                    )
                }
            }
            let hasExtraPath = (extraRelativePaths[kind] ?? []).contains { relative in
                FileManager.default.isExecutableFile(
                    atPath: homeDirectory.appendingPathComponent(relative).path
                )
            }
            let hasApp = (bundleIdentifiers[kind] ?? []).contains { bundleID in
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
            }
            if hasCommand || hasExtraPath || hasApp {
                snapshot.installedKinds.insert(kind)
            }
        }

        var otherNames: [String] = []
        for executable in otherExecutables {
            let found = directories.contains { directory in
                FileManager.default.isExecutableFile(
                    atPath: directory.appendingPathComponent(executable.command).path
                )
            } || FileManager.default.isExecutableFile(
                atPath: homeDirectory.appendingPathComponent(".local/bin/\(executable.command)").path
            )
            if found, !otherNames.contains(executable.displayName) {
                otherNames.append(executable.displayName)
            }
        }
        snapshot.otherAgentNames = otherNames.sorted()
        if !otherNames.isEmpty {
            snapshot.installedKinds.insert(.other)
        }
        return snapshot
    }

    private static var homeDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
    }

    private static func executableDirectories() -> [URL] {
        var paths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/opt/local/bin",
            "/usr/bin",
            "/bin"
        ]
        let home = homeDirectory
        paths.append(contentsOf: [
            ".local/bin",
            ".opencode/bin",
            ".bun/bin",
            ".npm-global/bin",
            ".volta/bin",
            ".asdf/shims",
            ".cargo/bin",
            "bin"
        ].map { home.appendingPathComponent($0).path })
        if let environmentPath = ProcessInfo.processInfo.environment["PATH"] {
            paths.append(contentsOf: environmentPath.split(separator: ":").map(String.init))
        }
        var seen = Set<String>()
        return paths.compactMap { path in
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard seen.insert(url.standardizedFileURL.path).inserted else { return nil }
            return url
        }
    }
}

/// 多个 Agent 同时活跃时的展示策略。
enum AgentDisplayMode: String, CaseIterable, Codable, Identifiable, Defaults.Serializable {
    case priority
    case rotate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .priority: return String(localized: "Priority order")
        case .rotate: return String(localized: "Rotate automatically")
        }
    }
}

/// Agent 任务状态；idle 不在灵动岛中展示。
enum AgentTaskState: String, CaseIterable, Equatable {
    case idle
    case working
    case thinking
    case done

    var title: String {
        switch self {
        case .idle: return String(localized: "Idle")
        case .working: return String(localized: "Running")
        case .thinking: return String(localized: "Thinking")
        case .done: return String(localized: "Completed")
        }
    }

    var petState: AgentPetState {
        switch self {
        case .idle: return .idle
        case .working: return .work
        case .thinking: return .think
        case .done: return .done
        }
    }

    var isActive: Bool {
        self == .working || self == .thinking
    }
}

/// 完成态打钩动画；全部用原生 SwiftUI 实现，避免额外资源和依赖。
enum AgentCompletionAnimation: String, CaseIterable, Codable, Identifiable, Defaults.Serializable {
    case flash
    case bounce
    case draw
    case sparkle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flash: return String(localized: "Flash")
        case .bounce: return String(localized: "Bounce")
        case .draw: return String(localized: "Draw")
        case .sparkle: return String(localized: "Sparkle")
        }
    }
}

/// Codex 精灵图使用的宠物动作状态。
enum AgentPetState: String, CaseIterable, Codable, Hashable {
    case idle
    case work
    case think
    case done
}

/// 一次本地 Agent 探测结果发布给界面的快照。
struct AgentTaskSnapshot: Identifiable, Equatable {
    let kind: AgentKind
    var name: String
    var state: AgentTaskState
    var title: String?
    var activeSince: Date?
    var tasks: [AgentTaskItem] = []

    var id: String { kind.rawValue }

    var displayTitle: String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? String(localized: "Local task") : trimmed
    }

    var hasVisibleTask: Bool {
        state.isActive || state == .done
    }

    func elapsed(at date: Date = Date()) -> TimeInterval {
        guard let activeSince else { return 0 }
        return max(0, date.timeIntervalSince(activeSince))
    }

    /// 当前真正在跑的任务/会话数；Codex 等多线程 Agent 不能按进程数计算。
    var runningTaskCount: Int {
        let activeTasks = tasks.filter { $0.state.isActive }.count
        if activeTasks > 0 { return activeTasks }
        return state.isActive ? 1 : 0
    }

    var activeTasks: [AgentTaskItem] {
        tasks.filter { $0.state.isActive }
    }
}

/// 单个正在运行或刚完成的会话/任务条目。
struct AgentTaskItem: Identifiable, Equatable {
    let id: String
    let agentKind: AgentKind
    let agentName: String
    var title: String
    var state: AgentTaskState
    var startedAt: Date?

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "Local task") : trimmed
    }

    func elapsed(at date: Date = Date()) -> TimeInterval {
        guard let startedAt else { return 0 }
        return max(0, date.timeIntervalSince(startedAt))
    }
}

/// 高频变化的运行指标与结构快照分离，避免 CPU/进程数刷新触发整棵刘海视图重建。
struct AgentRuntimeMetrics: Equatable {
    var processCount: Int = 0
    var cpuUsage: Double = 0
    var lastActivity: Date?
}

@MainActor
final class AgentLiveMetricsStore: ObservableObject {
    static let shared = AgentLiveMetricsStore()

    @Published private(set) var metricsByKind: [AgentKind: AgentRuntimeMetrics] = [:]

    private init() {}

    func update(_ next: [AgentKind: AgentRuntimeMetrics]) {
        guard next != metricsByKind else { return }
        metricsByKind = next
    }

    func metrics(for kind: AgentKind) -> AgentRuntimeMetrics {
        metricsByKind[kind] ?? AgentRuntimeMetrics()
    }

    func lastActivity(for kind: AgentKind) -> Date? {
        metricsByKind[kind]?.lastActivity
    }

    func clear() {
        guard !metricsByKind.isEmpty else { return }
        metricsByKind = [:]
    }
}

/// 宠物选择哨兵值；保留 `codex-builtin` 以兼容已有设置。
enum AgentPetSelection {
    static let followCodex = "codex-builtin"
}

/// Codex 官方内置宠物；精灵图按需从 Codex 静态资源下载并缓存。
struct CodexBuiltInPet: Identifiable, Hashable {
    let id: String
    let displayName: String
    let summary: String
    let spritesheetName: String

    var remoteSpritesheetURL: URL? {
        URL(string: "https://persistent.oaistatic.com/codex/pets/v1/\(spritesheetName)")
    }

    static let all: [CodexBuiltInPet] = [
        CodexBuiltInPet(
            id: "codex",
            displayName: "Codex",
            summary: "The original Codex companion",
            spritesheetName: "codex-spritesheet-v4.webp"
        ),
        CodexBuiltInPet(
            id: "dewey",
            displayName: "Dewey",
            summary: "A tidy duck for calm workspace days",
            spritesheetName: "dewey-spritesheet-v4.webp"
        ),
        CodexBuiltInPet(
            id: "fireball",
            displayName: "Fireball",
            summary: "Hot path energy for fast iteration",
            spritesheetName: "fireball-spritesheet-v4.webp"
        ),
        CodexBuiltInPet(
            id: "rocky",
            displayName: "Rocky",
            summary: "A steady rock when the diff gets large",
            spritesheetName: "rocky-spritesheet-v4.webp"
        ),
        CodexBuiltInPet(
            id: "seedy",
            displayName: "Seedy",
            summary: "Small green shoots for new ideas",
            spritesheetName: "seedy-spritesheet-v4.webp"
        ),
        CodexBuiltInPet(
            id: "stacky",
            displayName: "Stacky",
            summary: "A balanced stack for deep work",
            spritesheetName: "stacky-spritesheet-v4.webp"
        ),
        CodexBuiltInPet(
            id: "bsod",
            displayName: "BSOD",
            summary: "A tiny blue-screen gremlin",
            spritesheetName: "bsod-spritesheet-v4.webp"
        ),
        CodexBuiltInPet(
            id: "null-signal",
            displayName: "Null Signal",
            summary: "Quiet signal from the void",
            spritesheetName: "null-signal-spritesheet-v4.webp"
        )
    ]

    static func pet(for id: String) -> CodexBuiltInPet? {
        all.first { $0.id == id }
    }
}

/// codex-pets.net 市场排序方式。
enum CodexMarketSort: String, CaseIterable, Identifiable {
    case newest
    case popular

    var id: String { rawValue }

    var apiValue: String {
        switch self {
        case .newest: return "new"
        case .popular: return "popular"
        }
    }

    var title: String {
        switch self {
        case .newest: return String(localized: "Newest")
        case .popular: return String(localized: "Popular")
        }
    }
}

/// codex-pets.net 返回的可安装宠物条目。
struct CodexMarketPet: Identifiable, Equatable, Hashable, Decodable {
    let id: String
    let displayName: String
    let summary: String
    let ownerName: String
    let tags: [String]
    let previewPath: String?
    let downloadPath: String
    let downloadCount: Int

    private static let siteBaseURL = URL(string: "https://codex-pets.net")!

    var previewURL: URL? {
        Self.resolvedURL(previewPath)
    }

    var downloadURL: URL? {
        Self.resolvedURL(downloadPath)
    }

    private static func resolvedURL(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if let url = URL(string: path), url.scheme != nil {
            return url
        }
        return URL(string: path, relativeTo: siteBaseURL)?.absoluteURL
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case displayName
        case description
        case ownerName
        case ownerHandle
        case tags
        case previewUrl
        case posterUrl
        case spritesheetUrl
        case downloadUrl
        case downloadCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? id
        summary = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        ownerName = try container.decodeIfPresent(String.self, forKey: .ownerName)
            ?? container.decodeIfPresent(String.self, forKey: .ownerHandle)
            ?? ""
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        // poster 是适合缩略图的正方形海报；旧数据没有 poster 时再回退到 preview 帧条。
        previewPath = try container.decodeIfPresent(String.self, forKey: .posterUrl)
            ?? container.decodeIfPresent(String.self, forKey: .previewUrl)
            ?? container.decodeIfPresent(String.self, forKey: .spritesheetUrl)
        downloadPath = try container.decodeIfPresent(String.self, forKey: .downloadUrl) ?? ""
        downloadCount = try container.decodeIfPresent(Int.self, forKey: .downloadCount) ?? 0
    }

    init(
        id: String,
        displayName: String,
        summary: String,
        ownerName: String,
        tags: [String],
        previewPath: String?,
        downloadPath: String,
        downloadCount: Int
    ) {
        self.id = id
        self.displayName = displayName
        self.summary = summary
        self.ownerName = ownerName
        self.tags = tags
        self.previewPath = previewPath
        self.downloadPath = downloadPath
        self.downloadCount = downloadCount
    }
}
