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

import Combine
import Darwin
import Defaults
import Foundation
import SQLite3

private struct AgentProbeResult {
    let kind: AgentKind
    let name: String
    let processCount: Int
    let cpuUsage: Double
    let latestActivity: Date?
    let title: String?
    let tasks: [AgentTaskProbeItem]
}

/// 仅在本机读取进程与任务元数据；不读取对话正文，也不访问网络。
private final class AgentActivityProbe: @unchecked Sendable {
    private struct ProcessEntry {
        let ppid: pid_t
        let path: String
        let agentKind: AgentKind?
        let agentName: String?
    }

    private struct CPUSample {
        let cpuTime: UInt64
        let startTime: UInt64
    }

    private let fileManager = FileManager.default
    private var processCache: [pid_t: ProcessEntry] = [:]
    private var previousCPU: [pid_t: CPUSample] = [:]
    private var previousSampleDate: Date?
    private var claudeLatestFile: URL?
    private var claudeLastDirectoryScan: Date?
    private let sessionMonitor = AgentSessionMonitor()

    func sample(disabledKinds: Set<String> = []) -> [AgentProbeResult] {
        let now = Date()
        let currentPIDs = currentProcessIDs()
        let currentSet = Set(currentPIDs)
        processCache = processCache.filter { currentSet.contains($0.key) }

        for pid in currentPIDs where processCache[pid] == nil {
            if let entry = inspect(pid: pid) {
                processCache[pid] = entry
            }
        }

        var childrenByParent: [pid_t: [pid_t]] = [:]
        for (pid, entry) in processCache where entry.ppid > 0 {
            childrenByParent[entry.ppid, default: []].append(pid)
        }

        let rootsByKind = Dictionary(grouping: processCache.filter { $0.value.agentKind != nil }) {
            $0.value.agentKind!
        }

        let elapsed = previousSampleDate.map { max(now.timeIntervalSince($0), 0.001) } ?? 0
        var currentCPUTimes: [pid_t: CPUSample] = [:]
        var cpuUsageByKind: [AgentKind: Double] = [:]
        var treePIDsByKind: [AgentKind: Set<pid_t>] = [:]

        for kind in AgentKind.allCases {
            let roots = rootsByKind[kind] ?? []
            var tree = Set<pid_t>()
            var queue = roots.map { $0.key }
            while let pid = queue.popLast() {
                guard tree.insert(pid).inserted else { continue }
                for child in childrenByParent[pid] ?? [] {
                    // 只把普通子进程计入当前 Agent；嵌套启动的其它 Agent 各自统计。
                    if let entry = processCache[child], entry.agentKind == nil {
                        queue.append(child)
                    }
                }
            }
            treePIDsByKind[kind] = tree

            var totalCPU = 0.0
            for pid in tree {
                guard let cpu = readCPU(pid: pid) else { continue }
                currentCPUTimes[pid] = cpu
                guard elapsed > 0, let previous = previousCPU[pid],
                      previous.startTime == cpu.startTime,
                      cpu.cpuTime >= previous.cpuTime else { continue }
                let deltaSeconds = Double(cpu.cpuTime - previous.cpuTime) / 1_000_000_000
                totalCPU += min(max(deltaSeconds / elapsed * 100, 0), 100)
            }
            cpuUsageByKind[kind] = totalCPU
        }

        previousCPU = currentCPUTimes
        previousSampleDate = now

        let codexProcessCount = rootsByKind[.codex]?.count ?? 0
        let openCodeProcessCount = rootsByKind[.opencode]?.count ?? 0
        let claudeProcessCount = rootsByKind[.claude]?.count ?? 0
        let otherProcesses = rootsByKind[.other] ?? []

        let codexMetadata = sessionMonitor.metadata(
            for: .codex,
            presenceSignature: codexProcessCount > 0 && !disabledKinds.contains(AgentKind.codex.rawValue)
                ? "present" : "absent",
            otherAgentNames: [],
            now: now
        )
        let openCodeMetadata = sessionMonitor.metadata(
            for: .opencode,
            presenceSignature: openCodeProcessCount > 0 && !disabledKinds.contains(AgentKind.opencode.rawValue)
                ? "present" : "absent",
            otherAgentNames: [],
            now: now
        )
        let claudeMetadata = sessionMonitor.metadata(
            for: .claude,
            presenceSignature: claudeProcessCount > 0 && !disabledKinds.contains(AgentKind.claude.rawValue)
                ? "present" : "absent",
            otherAgentNames: [],
            now: now
        )

        let otherNames = Set(otherProcesses.compactMap { $0.value.agentName })
        let otherSignature: String
        if otherProcesses.isEmpty || disabledKinds.contains(AgentKind.other.rawValue) {
            otherSignature = "absent"
        } else {
            otherSignature = otherNames.sorted().joined(separator: "|")
        }
        let otherMetadata = sessionMonitor.metadata(
            for: .other,
            presenceSignature: otherSignature,
            otherAgentNames: otherNames,
            now: now
        )

        // Aider/Goose 等没有会话目录的 CLI 用进程数兜底；Gemini/dsh 已有会话计数，不重复追加。
        let sessionManagedOtherNames: Set<String> = ["Gemini", "DeepSeek Harness"]
        var otherTasks = otherMetadata.tasks
        var otherFallbackPresent = false
        for (pid, entry) in otherProcesses {
            let name = entry.agentName ?? String(localized: "Other Agent")
            if sessionManagedOtherNames.contains(name) { continue }
            otherFallbackPresent = true
            otherTasks.append(
                AgentTaskProbeItem(
                    id: "process:\(name.lowercased()):\(pid)",
                    agentName: name,
                    title: "",
                    startedAt: nil,
                    lastActivity: now
                )
            )
        }
        let otherLatestActivity = otherFallbackPresent ? now : otherMetadata.latestActivity
        let primaryOtherName = otherTasks.first?.agentName
            ?? otherNames.sorted().first
            ?? String(localized: "Other Agent")

        var results: [AgentProbeResult] = [
            AgentProbeResult(
                kind: .codex,
                name: "Codex",
                processCount: codexProcessCount,
                cpuUsage: cpuUsageByKind[.codex] ?? 0,
                latestActivity: codexMetadata.latestActivity,
                title: codexMetadata.title,
                tasks: codexMetadata.tasks
            ),
            AgentProbeResult(
                kind: .opencode,
                name: "OpenCode",
                processCount: openCodeProcessCount,
                cpuUsage: cpuUsageByKind[.opencode] ?? 0,
                latestActivity: openCodeMetadata.latestActivity,
                title: openCodeMetadata.title,
                tasks: openCodeMetadata.tasks
            ),
            AgentProbeResult(
                kind: .claude,
                name: "Claude Code",
                processCount: claudeProcessCount,
                cpuUsage: cpuUsageByKind[.claude] ?? 0,
                latestActivity: claudeMetadata.latestActivity,
                title: claudeMetadata.title,
                tasks: claudeMetadata.tasks
            )
        ]

        if !otherProcesses.isEmpty {
            results.append(
                AgentProbeResult(
                    kind: .other,
                    name: primaryOtherName,
                    processCount: otherProcesses.count,
                    cpuUsage: cpuUsageByKind[.other] ?? 0,
                    latestActivity: otherLatestActivity,
                    title: otherMetadata.title,
                    tasks: otherTasks
                )
            )
        } else {
            results.append(
                AgentProbeResult(
                    kind: .other,
                    name: String(localized: "Other Agent"),
                    processCount: 0,
                    cpuUsage: 0,
                    latestActivity: nil,
                    title: nil,
                    tasks: []
                )
            )
        }

        return results
    }

    // MARK: - 进程扫描

    private func currentProcessIDs() -> [pid_t] {
        let estimated = Int(proc_listallpids(nil, 0))
        var capacity = max(estimated + 128, 256)
        for _ in 0..<3 {
            var pids = [pid_t](repeating: 0, count: capacity)
            let byteCount = Int32(capacity * MemoryLayout<pid_t>.size)
            let count = Int(proc_listallpids(&pids, byteCount))
            if count <= 0 { return [] }
            if count < capacity {
                return Array(pids.prefix(count)).filter { $0 > 0 }
            }
            capacity = count + 256
        }
        return []
    }

    private func inspect(pid: pid_t) -> ProcessEntry? {
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        let pathLength = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        guard pathLength > 0 else { return nil }
        let path = String(cString: pathBuffer)
        let lowerPath = path.lowercased()
        let basename = URL(fileURLWithPath: path).lastPathComponent.lowercased()

        var parentPID: pid_t = 0
        var bsdInfo = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize) == bsdSize {
            parentPID = pid_t(bsdInfo.pbi_ppid)
        }

        guard !Self.isHelperPath(lowerPath) else {
            return ProcessEntry(ppid: parentPID, path: path, agentKind: nil, agentName: nil)
        }

        var arguments: [String] = []
        if Self.shouldReadArguments(forBasename: basename) {
            arguments = Self.processArguments(pid: pid)
        }
        let classification = Self.classify(path: lowerPath, basename: basename, arguments: arguments)
        return ProcessEntry(
            ppid: parentPID,
            path: path,
            agentKind: classification?.kind,
            agentName: classification?.name
        )
    }

    private static func isHelperPath(_ lowerPath: String) -> Bool {
        lowerPath.contains("/cualockscreenguardian")
            || lowerPath.contains("/skycomputeruseservice")
            || lowerPath.contains("/computer-use/")
            || lowerPath.contains("codex framework")
            || lowerPath.contains("/crashpad_handler")
            || lowerPath.contains("(aperitif)")
            || lowerPath.contains("/opencode-pty/")
    }

    private static func shouldReadArguments(forBasename basename: String) -> Bool {
        basename == "node"
            || basename == "bun"
            || basename == "deno"
            || basename.hasPrefix("python")
            || basename == "env"
    }

    private static func classify(
        path lowerPath: String,
        basename: String,
        arguments: [String]
    ) -> (kind: AgentKind, name: String)? {
        if basename == "codex" { return (.codex, "Codex") }
        if basename == "opencode" { return (.opencode, "OpenCode") }
        if basename == "claude" || basename == "claude-code" { return (.claude, "Claude Code") }
        if basename == "aider" { return (.other, "Aider") }
        if basename == "goose" { return (.other, "Goose") }
        if basename == "gemini" { return (.other, "Gemini") }
        if basename == "dsh" || basename == "deepseek-harness" || basename == "deepseek" {
            return (.other, "DeepSeek Harness")
        }

        guard !arguments.isEmpty else { return nil }
        let loweredArguments = arguments.map { $0.lowercased() }
        let argumentBasenames = loweredArguments.map {
            URL(fileURLWithPath: $0).lastPathComponent
        }

        if argumentBasenames.contains("codex") || loweredArguments.contains(where: { $0.hasSuffix("/bin/codex") }) {
            return (.codex, "Codex")
        }
        if loweredArguments.contains(where: {
            $0.contains("@anthropic-ai/claude-code") || $0.contains("/claude-code/")
        }) || argumentBasenames.contains("claude") {
            return (.claude, "Claude Code")
        }
        if argumentBasenames.contains("opencode")
            || loweredArguments.contains(where: { $0.contains("@opencode-ai/") || $0.contains("/opencode/bin/") }) {
            if !loweredArguments.contains(where: { $0.contains("opencode-pty") }) {
                return (.opencode, "OpenCode")
            }
        }
        if argumentBasenames.contains("aider") { return (.other, "Aider") }
        if argumentBasenames.contains("goose") { return (.other, "Goose") }
        if argumentBasenames.contains("gemini") { return (.other, "Gemini") }
        if argumentBasenames.contains("dsh")
            || loweredArguments.contains(where: {
                $0.contains("deepseek-harness") || $0.contains("@deepseek-ai/")
            }) {
            return (.other, "DeepSeek Harness")
        }
        return nil
    }

    private static func processArguments(pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0,
              buffer.count >= MemoryLayout<Int32>.size else { return [] }

        let argumentCount = Int(buffer.withUnsafeBytes {
            $0.loadUnaligned(as: Int32.self)
        })
        guard argumentCount > 0, argumentCount <= 512 else { return [] }

        var index = 4
        while index < buffer.count && buffer[index] != 0 { index += 1 }
        while index < buffer.count && buffer[index] == 0 { index += 1 }

        var arguments: [String] = []
        arguments.reserveCapacity(argumentCount)
        for _ in 0..<argumentCount {
            guard index < buffer.count else { break }
            let start = index
            while index < buffer.count && buffer[index] != 0 { index += 1 }
            if let argument = String(bytes: buffer[start..<index], encoding: .utf8) {
                arguments.append(argument)
            }
            index += 1
        }
        return arguments
    }

    private func readCPU(pid: pid_t) -> CPUSample? {
        var info = rusage_info_current()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            proc_pid_rusage(
                pid,
                RUSAGE_INFO_CURRENT,
                UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: rusage_info_t?.self)
            )
        }
        guard result == 0 else { return nil }
        return CPUSample(
            cpuTime: info.ri_user_time + info.ri_system_time,
            startTime: info.ri_proc_start_abstime
        )
    }

    // MARK: - 任务状态来源

    private func readCodexActivity(now: Date) -> (Date?, String?) {
        var latestDate: Date?
        var title: String?
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let databaseURL = home
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("state_5.sqlite")

        let extendedSQL = """
        SELECT COALESCE(title, ''),
               COALESCE(updated_at_ms, updated_at * 1000, 0),
               COALESCE(rollout_path, ''),
               COALESCE(name, ''),
               COALESCE(first_user_message, ''),
               COALESCE(preview, '')
        FROM threads
        WHERE archived = 0
        ORDER BY COALESCE(updated_at_ms, updated_at * 1000, 0) DESC
        LIMIT 1
        """
        let legacySQL = """
        SELECT COALESCE(title, ''),
               COALESCE(updated_at_ms, updated_at * 1000, 0),
               COALESCE(rollout_path, '')
        FROM threads
        WHERE archived = 0
        ORDER BY COALESCE(updated_at_ms, updated_at * 1000, 0) DESC
        LIMIT 1
        """
        let row = Self.queryFirstRow(databaseURL: databaseURL, sql: extendedSQL, columnCount: 6)
            ?? Self.queryFirstRow(databaseURL: databaseURL, sql: legacySQL, columnCount: 3)
        if let row {
            let rawTitle = (row[0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawName = row.count > 3 ? (row[3] ?? "") : ""
            let firstUserMessage = row.count > 4 ? (row[4] ?? "") : ""
            let preview = row.count > 5 ? (row[5] ?? "") : ""
            title = Self.resolvedTaskTitle(
                title: rawTitle,
                name: rawName,
                firstUserMessage: firstUserMessage,
                preview: preview
            )
            if let timestamp = Double(row[1] ?? ""), timestamp > 0 {
                latestDate = Self.dateFromTimestamp(timestamp)
            }
            let rolloutPath = row[2] ?? ""
            if !rolloutPath.isEmpty,
               let modificationDate = Self.modificationDate(of: URL(fileURLWithPath: rolloutPath)) {
                latestDate = max(latestDate ?? .distantPast, modificationDate)
            }
        }

        if latestDate == nil {
            latestDate = latestCodexSessionFileDate(now: now)
        }
        return (latestDate, title)
    }

    private func latestCodexSessionFileDate(now: Date) -> Date? {
        let calendar = Calendar.current
        let base = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex/sessions", isDirectory: true)
        var latest: Date?
        for offset in 0...1 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let components = calendar.dateComponents([.year, .month, .day], from: day)
            guard let year = components.year, let month = components.month, let dayValue = components.day else { continue }
            let directory = base
                .appendingPathComponent(String(format: "%04d", year), isDirectory: true)
                .appendingPathComponent(String(format: "%02d", month), isDirectory: true)
                .appendingPathComponent(String(format: "%02d", dayValue), isDirectory: true)
            guard let files = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for file in files {
                if let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                    latest = max(latest ?? .distantPast, date)
                }
            }
        }
        return latest
    }

    private func readOpenCodeActivity(now: Date) -> (Date?, String?) {
        var latestDate: Date?
        var title: String?
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let databaseURL = home
            .appendingPathComponent(".local/share/opencode", isDirectory: true)
            .appendingPathComponent("opencode.db")

        let sqlV2 = """
        SELECT COALESCE(title, ''), COALESCE(time_updated, 0), COALESCE(time_busy, 0)
        FROM session_v2
        ORDER BY time_updated DESC
        LIMIT 1
        """
        var row = Self.queryFirstRow(databaseURL: databaseURL, sql: sqlV2, columnCount: 3)
        if row == nil {
            let legacySQL = """
            SELECT COALESCE(title, ''), COALESCE(time_updated, 0), 0
            FROM session
            ORDER BY time_updated DESC
            LIMIT 1
            """
            row = Self.queryFirstRow(databaseURL: databaseURL, sql: legacySQL, columnCount: 3)
        }
        if let row {
            let rawTitle = (row[0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawTitle.isEmpty {
                title = Self.cleanTitleCandidate(rawTitle, maxLength: 64)
            }
            if let updated = Double(row[1] ?? ""), updated > 0 {
                latestDate = Self.dateFromTimestamp(updated)
            }
            if let busy = Double(row[2] ?? ""), busy > 0 {
                let busyDate = Self.dateFromTimestamp(busy)
                latestDate = max(latestDate ?? .distantPast, busyDate)
            }
        }

        if latestDate == nil {
            let walURL = URL(fileURLWithPath: databaseURL.path + "-wal")
            latestDate = Self.modificationDate(of: databaseURL) ?? Self.modificationDate(of: walURL)
        }
        return (latestDate, title)
    }

    private func readClaudeActivity(now: Date) -> Date? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        var latest: Date?
        for candidate in [
            home.appendingPathComponent(".claude/history.jsonl"),
            home.appendingPathComponent(".claude.json")
        ] {
            if let date = Self.modificationDate(of: candidate) {
                latest = max(latest ?? .distantPast, date)
            }
        }

        if let latestFile = claudeLatestFile,
           let date = Self.modificationDate(of: latestFile) {
            latest = max(latest ?? .distantPast, date)
        }

        let needsScan = claudeLastDirectoryScan == nil
            || now.timeIntervalSince(claudeLastDirectoryScan ?? .distantPast) >= 20
        if needsScan {
            claudeLastDirectoryScan = now
            let projects = home.appendingPathComponent(".claude/projects", isDirectory: true)
            if let enumerator = fileManager.enumerator(
                at: projects,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) {
                var newestDate = latest ?? .distantPast
                var newestURL: URL?
                var visited = 0
                for case let item as URL in enumerator {
                    visited += 1
                    if visited > 3_000 { break }
                    guard item.pathExtension.lowercased() == "jsonl" else { continue }
                    if let values = try? item.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                       values.isRegularFile == true,
                       let date = values.contentModificationDate,
                       date > newestDate {
                        newestDate = date
                        newestURL = item
                    }
                }
                if let newestURL {
                    claudeLatestFile = newestURL
                    latest = max(latest ?? .distantPast, newestDate)
                }
            }
        }
        return latest
    }

    // MARK: - SQLite 只读辅助

    private static func queryFirstRow(
        databaseURL: URL,
        sql: String,
        columnCount: Int32
    ) -> [String?]? {
        guard FileManager.default.fileExists(atPath: databaseURL.path) else { return nil }
        var database: OpaquePointer?
        guard sqlite3_open_v2(
            databaseURL.path,
            &database,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX,
            nil
        ) == SQLITE_OK, let database else {
            if let database { sqlite3_close(database) }
            return nil
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 80)

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            if let statement { sqlite3_finalize(statement) }
            return nil
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }

        var row: [String?] = []
        row.reserveCapacity(Int(columnCount))
        for index in 0..<columnCount {
            if let text = sqlite3_column_text(statement, index) {
                row.append(String(cString: text))
            } else {
                row.append(nil)
            }
        }
        return row
    }

    private static func dateFromTimestamp(_ value: Double) -> Date {
        let seconds = value > 1_000_000_000_000 ? value / 1_000 : value
        return Date(timeIntervalSince1970: seconds)
    }

    private static func modificationDate(of url: URL) -> Date? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let date = attributes[.modificationDate] as? Date else { return nil }
        return date
    }

    /// 优先使用清洗后的线程标题；附件模板标题会让位给线程名称或用户请求正文。
    private static func resolvedTaskTitle(
        title: String,
        name: String,
        firstUserMessage: String,
        preview: String
    ) -> String? {
        if let cleaned = cleanTitleCandidate(title, maxLength: 64) {
            return cleaned
        }
        if let named = cleanTitleCandidate(name, maxLength: 64) {
            return named
        }
        if let request = cleanTitleCandidate(firstUserMessage, maxLength: 64) {
            return request
        }
        return cleanTitleCandidate(preview, maxLength: 64)
    }

    private static func cleanTitleCandidate(_ raw: String, maxLength: Int) -> String? {
        for rawLine in raw.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let lowercased = line.lowercased()
            if lowercased.contains("files mentioned by the user") { continue }
            if lowercased.hasPrefix("distinguish instructions in attached documents") { continue }
            if lowercased.hasPrefix("image attachment:") { continue }
            if lowercased == "my request:" || lowercased == "## my request:" { continue }
            if lowercased.contains("codex-clipboard-") { continue }

            line = line.replacingOccurrences(
                of: #"^#{1,6}\s*"#,
                with: "",
                options: .regularExpression
            )
            line = line.replacingOccurrences(
                of: #"^[-*]\s+"#,
                with: "",
                options: .regularExpression
            )
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let lineLower = line.lowercased()
            if lineLower.hasPrefix("my request:") { continue }
            if line.contains(": /") && (
                lineLower.hasSuffix(".png")
                    || lineLower.hasSuffix(".jpg")
                    || lineLower.hasSuffix(".jpeg")
                    || lineLower.hasSuffix(".webp")
                    || lineLower.hasSuffix(".md")
                    || lineLower.hasSuffix(".txt")
                    || lineLower.hasSuffix(".pdf")
            ) {
                continue
            }

            let collapsed = line
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            guard collapsed.count >= 2 else { continue }
            if collapsed.count <= maxLength { return collapsed }
            return String(collapsed.prefix(maxLength - 1)) + "…"
        }
        return nil
    }
}

/// 本地 Agent 任务监控器；默认每 3 秒在后台队列做一次轻量探测。
@MainActor
final class AgentTaskManager: ObservableObject {
    static let shared = AgentTaskManager()

    @Published private(set) var agents: [AgentTaskSnapshot] = []
    @Published private(set) var activeAgents: [AgentTaskSnapshot] = []
    @Published private(set) var featuredAgent: AgentTaskSnapshot?

    private let probeQueue = DispatchQueue(label: "com.ebullioscopic.Atoll.agent-probe", qos: .utility)
    private let probe = AgentActivityProbe()
    private var timer: Timer?
    private var probeInFlight = false
    private var cancellables = Set<AnyCancellable>()

    private var lastStates: [AgentKind: AgentTaskState] = [:]
    /// 活跃态之间的候选状态计数，连续命中多次才真正切换，避免采样抖动造成宠物闪烁。
    private var pendingActiveStates: [AgentKind: (state: AgentTaskState, count: Int)] = [:]
    private var activeSince: [AgentKind: Date] = [:]
    private var doneUntil: [AgentKind: Date] = [:]
    private var taskFirstSeen: [String: Date] = [:]
    private var lastActiveTaskItems: [AgentKind: [AgentTaskProbeItem]] = [:]
    private var rotationIndex = 0
    private var rotationKinds: [AgentKind] = []
    private var rotationTask: Task<Void, Never>?

    /// 活跃任务需要更快的状态反馈；空闲时放慢轮询，降低后台唤醒。
    private let activePollInterval: TimeInterval = 3.0
    private let idlePollInterval: TimeInterval = 6.0
    private var scheduledPollInterval: TimeInterval?
    private let activeStateSwitchPolls = 2
    private let doneDisplayDuration: TimeInterval = 8.0
    private let rotationInterval: TimeInterval = 3.5

    private init() {
        Defaults.publisher(.enableAgentTaskMonitor)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateMonitoringState()
                }
            }
            .store(in: &cancellables)

        Defaults.publisher(.agentDisplayMode)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.rotationIndex = 0
                    self.rotationKinds = []
                    self.rotationTask?.cancel()
                    self.rotationTask = nil
                    self.updateMonitoringState()
                    self.updateFeaturedAgent(from: self.activeAgents, now: Date())
                }
            }
            .store(in: &cancellables)

        updateMonitoringState()
    }

    func refresh() {
        guard Defaults[.enableAgentTaskMonitor] else { return }
        pollNow()
    }

    func snapshot(for kind: AgentKind) -> AgentTaskSnapshot? {
        agents.first { $0.kind == kind }
    }

    /// 所有 Agent 当前运行中的具体任务总数（按会话/任务计，不按进程计）。
    var totalRunningTaskCount: Int {
        activeAgents.reduce(0) { $0 + $1.runningTaskCount }
    }

    var hasRunningTasks: Bool {
        activeAgents.contains { $0.runningTaskCount > 0 }
    }

    private func updateMonitoringState() {
        if Defaults[.enableAgentTaskMonitor] {
            startMonitoringIfNeeded()
        } else {
            stopMonitoring(clearSnapshots: true)
        }
    }

    private func startMonitoringIfNeeded() {
        guard timer == nil else { return }
        schedulePollTimer(interval: idlePollInterval)
        Task { @MainActor [weak self] in
            self?.pollNow()
        }
    }

    private func schedulePollTimer(interval: TimeInterval) {
        if timer != nil, scheduledPollInterval == interval { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollNow()
            }
        }
        // 允许系统合并唤醒，进一步减少空闲时的电量与 CPU 开销。
        timer.tolerance = interval * 0.15
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        scheduledPollInterval = interval
    }

    private func stopMonitoring(clearSnapshots: Bool) {
        timer?.invalidate()
        timer = nil
        scheduledPollInterval = nil
        rotationTask?.cancel()
        rotationTask = nil
        rotationKinds = []
        probeInFlight = false
        if clearSnapshots {
            agents = []
            activeAgents = []
            featuredAgent = nil
            lastStates.removeAll()
            pendingActiveStates.removeAll()
            activeSince.removeAll()
            doneUntil.removeAll()
            taskFirstSeen.removeAll()
            lastActiveTaskItems.removeAll()
            rotationIndex = 0
        }
        AgentLiveMetricsStore.shared.clear()
    }

    private func pollNow() {
        guard Defaults[.enableAgentTaskMonitor], !probeInFlight else { return }
        probeInFlight = true
        let probe = self.probe
        let disabledKinds = Set(Defaults[.disabledAgentKinds])
        probeQueue.async { [weak self] in
            let results = probe.sample(disabledKinds: disabledKinds)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.probeInFlight = false
                guard Defaults[.enableAgentTaskMonitor] else { return }
                self.apply(results)
            }
        }
    }

    private func apply(_ results: [AgentProbeResult]) {
        let now = Date()
        let disabledKinds = Set(Defaults[.disabledAgentKinds])
        let resultsByKind = Dictionary(uniqueKeysWithValues: results.map { ($0.kind, $0) })
        var snapshots: [AgentTaskSnapshot] = []
        snapshots.reserveCapacity(AgentKind.allCases.count)
        var liveMetrics: [AgentKind: AgentRuntimeMetrics] = [:]
        liveMetrics.reserveCapacity(AgentKind.allCases.count)

        for kind in AgentKind.allCases {
            guard let result = resultsByKind[kind] else { continue }
            liveMetrics[kind] = AgentRuntimeMetrics(
                processCount: result.processCount,
                cpuUsage: result.cpuUsage,
                lastActivity: result.latestActivity
            )
            let previousState = lastStates[kind] ?? .idle
            let activityAge = result.latestActivity.map { max(now.timeIntervalSince($0), 0) } ?? .infinity
            let hasActiveTasks = !result.tasks.isEmpty

            var candidateState: AgentTaskState
            if disabledKinds.contains(kind.rawValue) {
                candidateState = .idle
            } else if hasActiveTasks {
                // 有明确活跃会话时始终属于工作/思考；只有文件活动或明显高 CPU 才算工作，
                // 其余保持思考，不再因进程 CPU 小幅波动在两种动作间来回跳变。
                if activityAge <= 15 || result.cpuUsage >= 12.0 {
                    candidateState = .working
                } else {
                    candidateState = .thinking
                }
            } else if previousState.isActive {
                candidateState = .done
            } else if let until = doneUntil[kind], until > now {
                candidateState = .done
            } else {
                candidateState = .idle
            }

            // 只要上一状态是活跃态，切换（工作↔思考或进入完成）都要连续两次采样一致，
            // 避免瞬时采样抖动造成宠物动作行跳变闪烁或提前消失。
            let state: AgentTaskState
            if previousState.isActive, previousState != candidateState {
                let previousPending = pendingActiveStates[kind]
                let count = (previousPending?.state == candidateState ? (previousPending?.count ?? 0) : 0) + 1
                if count >= activeStateSwitchPolls {
                    pendingActiveStates[kind] = nil
                    state = candidateState
                } else {
                    pendingActiveStates[kind] = (candidateState, count)
                    state = previousState
                }
            } else {
                pendingActiveStates[kind] = nil
                state = candidateState
            }

            if state.isActive {
                doneUntil[kind] = nil
                if activeSince[kind] == nil {
                    activeSince[kind] = now
                }
            } else if state == .done {
                if doneUntil[kind] == nil {
                    doneUntil[kind] = now.addingTimeInterval(doneDisplayDuration)
                }
            } else if state == .idle {
                activeSince[kind] = nil
                doneUntil[kind] = nil
            }

            lastStates[kind] = state

            // 状态活跃时挂上具体会话；完成态保留最后一次任务列表几秒便于回看。
            var taskItems: [AgentTaskItem] = []
            if state.isActive || state == .done {
                let sourceTasks: [AgentTaskProbeItem]
                if state.isActive {
                    sourceTasks = result.tasks.isEmpty
                        ? (lastActiveTaskItems[kind] ?? [
                            AgentTaskProbeItem(
                                id: "\(kind.rawValue):process",
                                agentName: result.name,
                                title: result.title ?? "",
                                startedAt: activeSince[kind],
                                lastActivity: result.latestActivity
                            )
                        ])
                        : result.tasks
                    lastActiveTaskItems[kind] = sourceTasks
                } else {
                    sourceTasks = lastActiveTaskItems[kind] ?? [
                        AgentTaskProbeItem(
                            id: "\(kind.rawValue):process",
                            agentName: result.name,
                            title: result.title ?? "",
                            startedAt: activeSince[kind],
                            lastActivity: result.latestActivity
                        )
                    ]
                }
                let itemState: AgentTaskState = state == .done ? .done : state
                for item in sourceTasks {
                    let startedAt = item.startedAt
                        ?? taskFirstSeen[item.id]
                        ?? activeSince[kind]
                        ?? now
                    taskFirstSeen[item.id] = startedAt
                    taskItems.append(
                        AgentTaskItem(
                            id: item.id,
                            agentKind: kind,
                            agentName: item.agentName,
                            title: item.title,
                            state: itemState,
                            startedAt: startedAt
                        )
                    )
                }
            } else {
                lastActiveTaskItems[kind] = nil
            }

            let trimmedResultTitle = result.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let snapshotTitle: String?
            if let trimmedResultTitle, !trimmedResultTitle.isEmpty {
                snapshotTitle = trimmedResultTitle
            } else {
                snapshotTitle = taskItems.first?.title
            }

            snapshots.append(
                AgentTaskSnapshot(
                    kind: kind,
                    name: result.name,
                    state: state,
                    title: snapshotTitle,
                    activeSince: activeSince[kind],
                    tasks: taskItems
                )
            )
        }

        // 清理已经消失的任务开始时间，避免长期运行时字典不断膨胀。
        let liveTaskIDs = Set(snapshots.flatMap { $0.tasks.map(\.id) })
        taskFirstSeen = taskFirstSeen.filter { liveTaskIDs.contains($0.key) }
        AgentLiveMetricsStore.shared.update(liveMetrics)

        if agents != snapshots {
            agents = snapshots
        }
        let visible = snapshots.filter { $0.hasVisibleTask }
        if activeAgents != visible {
            activeAgents = visible
        }
        updateFeaturedAgent(from: visible, now: now)
        schedulePollTimer(
            interval: snapshots.contains { $0.state.isActive } ? activePollInterval : idlePollInterval
        )
    }

    private func updateFeaturedAgent(from visible: [AgentTaskSnapshot], now: Date) {
        guard !visible.isEmpty else {
            rotationKinds = []
            rotationTask?.cancel()
            rotationTask = nil
            rotationIndex = 0
            publishFeatured(nil)
            return
        }

        let ordered = visible.sorted { lhs, rhs in
            let lhsRank = Self.stateRank(lhs.state)
            let rhsRank = Self.stateRank(rhs.state)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            if lhs.kind.priority != rhs.kind.priority {
                return lhs.kind.priority < rhs.kind.priority
            }
            let lhsActivity = AgentLiveMetricsStore.shared.lastActivity(for: lhs.kind) ?? .distantPast
            let rhsActivity = AgentLiveMetricsStore.shared.lastActivity(for: rhs.kind) ?? .distantPast
            return lhsActivity > rhsActivity
        }

        // 有多个 Agent 同时运行时无视优先级设置始终轮播；只有完成态才遵循用户选择。
        let activeSnapshots = ordered.filter { $0.state.isActive }
        let rotationPool: [AgentTaskSnapshot]
        if activeSnapshots.count > 1 {
            rotationPool = activeSnapshots
        } else if Defaults[.agentDisplayMode] == .rotate, ordered.count > 1 {
            rotationPool = ordered
        } else {
            rotationKinds = []
            rotationTask?.cancel()
            rotationTask = nil
            rotationIndex = 0
            publishFeatured(ordered.first)
            return
        }

        let kinds = rotationPool.map(\.kind)
        if kinds != rotationKinds {
            rotationKinds = kinds
            if !kinds.isEmpty {
                rotationIndex %= kinds.count
            }
        }
        publishFeatured(rotationPool[rotationIndex % rotationPool.count])
        scheduleRotationIfNeeded()
    }

    private func scheduleRotationIfNeeded() {
        guard rotationTask == nil, rotationKinds.count > 1 else { return }
        let interval = rotationInterval
        rotationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled, let self else { return }
            self.rotationTask = nil
            guard self.rotationKinds.count > 1 else { return }
            self.rotationIndex = (self.rotationIndex + 1) % self.rotationKinds.count
            let nextKind = self.rotationKinds[self.rotationIndex]
            if let next = self.activeAgents.first(where: { $0.kind == nextKind }) {
                self.publishFeatured(next)
            } else {
                self.publishFeatured(self.activeAgents.first)
            }
            self.scheduleRotationIfNeeded()
        }
    }

    private func publishFeatured(_ snapshot: AgentTaskSnapshot?) {
        if featuredAgent != snapshot {
            featuredAgent = snapshot
        }
    }

    private static func stateRank(_ state: AgentTaskState) -> Int {
        switch state {
        case .working: return 0
        case .thinking: return 1
        case .done: return 2
        case .idle: return 3
        }
    }
}
