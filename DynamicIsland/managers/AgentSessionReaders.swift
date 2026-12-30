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

import Foundation
import SQLite3

/// 单个 Agent 会话的探测条目；一个 Agent 可以同时返回多条任务。
struct AgentTaskProbeItem {
    let id: String
    let agentName: String
    let title: String
    let startedAt: Date?
    let lastActivity: Date?
}

/// 一次元数据刷新得到的会话列表；空闲时任务列表为空。
struct AgentMetadata {
    var tasks: [AgentTaskProbeItem] = []
    var latestActivity: Date?
    var title: String?
}

/// 读取本机 Agent 会话元数据；只读取标题、时间与任务边界，不读取对话正文上传。
///
/// 参考 Magpie 的会话活跃判定：
/// - Codex 以 rollout 日志里最后一个 `task_started` / `task_complete` 为准；
/// - OpenCode 以 `session_v2.time_busy > time_idle` 为准；
/// - Claude Code、Gemini CLI、DeepSeek Harness 以会话文件一分钟内被写入作为活跃窗口。
/// 元数据刷新本身按 10 秒节流，文件解析结果按 mtime/size 缓存。
final class AgentSessionMonitor {
    private struct CodexEvent {
        let started: Bool
        let timestamp: Date?
    }

    private struct CodexRolloutCacheEntry {
        var scannedSize: UInt64
        var lastStarted: Bool?
        var lastStartedAt: Date?
        var lastEventAt: Date?
    }

    private struct ParsedFileTitle {
        var title: String
        var startedAt: Date?
    }

    private struct FileTitleCacheEntry {
        var size: UInt64
        var modificationDate: Date
        var value: ParsedFileTitle
        var lastAccess: Date
    }

    private struct SQLiteFileSignature: Equatable {
        let mainSize: UInt64
        let mainModified: TimeInterval
        let walSize: UInt64
        let walModified: TimeInterval
    }

    private struct SQLiteQueryCacheEntry {
        let signature: SQLiteFileSignature
        let rows: [[String?]]
    }

    private let fileManager = FileManager.default
    private let refreshInterval: TimeInterval = 10
    // Codex/OpenCode 只查 SQLite 且增量读取；任务往往只有几秒，10 秒缓存容易直接漏掉。
    private let activeFastSessionRefreshInterval: TimeInterval = 2.5
    private let idleFastSessionRefreshInterval: TimeInterval = 4.5
    private let activeWindow: TimeInterval = 60
    /// 已开始的 Codex 任务在长时间思考（rollout 暂未追加）时保持活跃；进程退出或 task_complete 仍会立即结束。
    private let codexStartedStaleWindow: TimeInterval = 600
    private let maxCodexScanBytes: UInt64 = 2_000_000

    private var metadataCache: [AgentKind: AgentMetadata] = [:]
    private var lastRefresh: [AgentKind: Date] = [:]
    private var lastPresenceSignature: [AgentKind: String] = [:]
    private var codexRolloutCache: [String: CodexRolloutCacheEntry] = [:]
    private var fileTitleCache: [String: FileTitleCacheEntry] = [:]
    private var sqliteQueryCache: [String: SQLiteQueryCacheEntry] = [:]

    private static let codexEventPatterns: [(started: Bool, data: Data)] = [
        (true, Data("\"type\":\"event_msg\",\"payload\":{\"type\":\"task_started\"".utf8)),
        (false, Data("\"type\":\"event_msg\",\"payload\":{\"type\":\"task_complete\"".utf8)),
        (false, Data("\"type\":\"event_msg\",\"payload\":{\"type\":\"turn_aborted\"".utf8))
    ]

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plainISOFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    func metadata(
        for kind: AgentKind,
        presenceSignature: String,
        otherAgentNames: Set<String>,
        now: Date
    ) -> AgentMetadata {
        let signatureChanged = lastPresenceSignature[kind] != presenceSignature
        lastPresenceSignature[kind] = presenceSignature

        // 进程不存在时直接返回空结果，不扫描任何会话目录。
        if presenceSignature == "absent" {
            metadataCache[kind] = AgentMetadata()
            lastRefresh[kind] = now
            return AgentMetadata()
        }

        let interval: TimeInterval
        switch kind {
        case .codex, .opencode:
            let hasActiveSession = !(metadataCache[kind]?.tasks.isEmpty ?? true)
            interval = hasActiveSession
                ? activeFastSessionRefreshInterval
                : idleFastSessionRefreshInterval
        case .claude, .other:
            interval = refreshInterval
        }
        if !signatureChanged,
           let last = lastRefresh[kind],
           now.timeIntervalSince(last) < interval,
           let cached = metadataCache[kind] {
            return cached
        }

        lastRefresh[kind] = now
        let metadata: AgentMetadata
        switch kind {
        case .codex:
            metadata = readCodexTasks(now: now)
        case .opencode:
            metadata = readOpenCodeTasks(now: now)
        case .claude:
            metadata = readClaudeTasks(now: now)
        case .other:
            metadata = readOtherSessionTasks(
                names: otherAgentNames,
                now: now
            )
        }
        metadataCache[kind] = metadata
        pruneFileTitleCache(now: now)
        return metadata
    }

    // MARK: - Codex

    private func readCodexTasks(now: Date) -> AgentMetadata {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let databaseURL = home
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("state_5.sqlite")

        let extendedSQL = """
        SELECT id,
               COALESCE(rollout_path, ''),
               COALESCE(title, ''),
               COALESCE(name, ''),
               COALESCE(first_user_message, ''),
               COALESCE(preview, ''),
               COALESCE(updated_at_ms, COALESCE(updated_at, 0) * 1000, 0),
               COALESCE(created_at_ms, COALESCE(created_at, 0) * 1000, 0)
        FROM threads
        WHERE archived = 0
          AND COALESCE(source, '') NOT LIKE '%subagent%'
          AND COALESCE(attached_thread_parent_id, '') = ''
        ORDER BY COALESCE(updated_at_ms, COALESCE(updated_at, 0) * 1000, 0) DESC
        LIMIT 80
        """
        let legacySQL = """
        SELECT id,
               COALESCE(rollout_path, ''),
               COALESCE(title, ''),
               '',
               '',
               '',
               COALESCE(updated_at_ms, COALESCE(updated_at, 0) * 1000, 0),
               0
        FROM threads
        WHERE archived = 0
        ORDER BY COALESCE(updated_at_ms, COALESCE(updated_at, 0) * 1000, 0) DESC
        LIMIT 80
        """

        guard let rows = queryRows(databaseURL: databaseURL, sql: extendedSQL, columnCount: 8)
            ?? queryRows(databaseURL: databaseURL, sql: legacySQL, columnCount: 8)
        else {
            return AgentMetadata()
        }

        var tasks: [AgentTaskProbeItem] = []
        var validPaths = Set<String>()
        for row in rows {
            guard row.count >= 8,
                  let id = row[0], !id.isEmpty,
                  let path = row[1], !path.isEmpty else { continue }

            validPaths.insert(path)
            let attributes = try? fileManager.attributesOfItem(atPath: path)
            guard let modificationDate = attributes?[.modificationDate] as? Date else { continue }
            let fileSize = (attributes?[.size] as? NSNumber)?.uint64Value ?? 0
            let updatedAt = Self.dateFromTimestamp(Double(row[6] ?? "") ?? 0)
            let createdAt = Self.dateFromTimestamp(Double(row[7] ?? "") ?? 0)

            // 很久未更新的线程不解析 rollout，避免每次刷新读取历史大文件。
            if now.timeIntervalSince(modificationDate) > codexStartedStaleWindow,
               now.timeIntervalSince(updatedAt) > codexStartedStaleWindow {
                continue
            }

            let rollout = updateCodexRolloutCache(
                path: path,
                fileSize: fileSize,
                modificationDate: modificationDate
            )

            let isActive: Bool
            if let lastStarted = rollout.lastStarted {
                isActive = lastStarted
                    && now.timeIntervalSince(modificationDate) <= codexStartedStaleWindow
            } else {
                // 没有任务边界事件时退回 Magpie 的一分钟活跃窗口。
                let newest = max(modificationDate, updatedAt)
                isActive = now.timeIntervalSince(newest) <= activeWindow
            }
            guard isActive else { continue }

            let rawTitle = row[2] ?? ""
            let rawName = row[3] ?? ""
            let firstUserMessage = row[4] ?? ""
            let preview = row[5] ?? ""
            let title = Self.resolvedTaskTitle(
                title: rawTitle,
                name: rawName,
                firstUserMessage: firstUserMessage,
                preview: preview
            ) ?? ""
            let startedAt = rollout.lastStartedAt
                ?? (createdAt.timeIntervalSince1970 > 0 ? createdAt : nil)
            tasks.append(
                AgentTaskProbeItem(
                    id: "codex:\(id)",
                    agentName: "Codex",
                    title: title,
                    startedAt: startedAt,
                    lastActivity: modificationDate
                )
            )
        }

        codexRolloutCache = codexRolloutCache.filter { validPaths.contains($0.key) }
        tasks.sort { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }
        return metadata(from: tasks)
    }

    private func updateCodexRolloutCache(
        path: String,
        fileSize: UInt64,
        modificationDate: Date
    ) -> CodexRolloutCacheEntry {
        if var cached = codexRolloutCache[path] {
            if fileSize == cached.scannedSize {
                return cached
            }
            if fileSize > cached.scannedSize {
                let start = max(
                    cached.scannedSize,
                    fileSize > maxCodexScanBytes ? fileSize - maxCodexScanBytes : 0
                )
                if let event = scanLatestCodexEvent(path: path, from: start, to: fileSize) {
                    cached.lastStarted = event.started
                    cached.lastStartedAt = event.started ? (event.timestamp ?? cached.lastStartedAt) : nil
                    cached.lastEventAt = event.timestamp
                }
                cached.scannedSize = fileSize
                codexRolloutCache[path] = cached
                return cached
            }
        }

        let start = fileSize > maxCodexScanBytes ? fileSize - maxCodexScanBytes : 0
        var entry = CodexRolloutCacheEntry(
            scannedSize: fileSize,
            lastStarted: nil,
            lastStartedAt: nil,
            lastEventAt: nil
        )
        if let event = scanLatestCodexEvent(path: path, from: start, to: fileSize) {
            entry.lastStarted = event.started
            entry.lastStartedAt = event.started ? event.timestamp : nil
            entry.lastEventAt = event.timestamp
        }
        codexRolloutCache[path] = entry
        return entry
    }

    private func scanLatestCodexEvent(
        path: String,
        from startOffset: UInt64,
        to endOffset: UInt64
    ) -> CodexEvent? {
        guard endOffset > startOffset,
              let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else {
            return nil
        }
        defer { try? handle.close() }

        do {
            try handle.seek(toOffset: startOffset)
            guard let data = try handle.read(upToCount: Int(endOffset - startOffset)),
                  !data.isEmpty else {
                return nil
            }

            var latest: (started: Bool, range: Range<Data.Index>)?
            for pattern in Self.codexEventPatterns {
                if let range = data.range(of: pattern.data, options: .backwards) {
                    if latest == nil || range.upperBound > latest!.range.upperBound {
                        latest = (pattern.started, range)
                    }
                }
            }
            guard let latest else { return nil }

            let lineStart = data[data.startIndex..<latest.range.lowerBound].lastIndex(of: 0x0A)
                .map { data.index(after: $0) } ?? data.startIndex
            let prefixEnd = data.index(
                latest.range.lowerBound,
                offsetBy: min(180, data.distance(from: latest.range.lowerBound, to: data.endIndex))
            )
            let prefix = String(decoding: data[lineStart..<prefixEnd], as: UTF8.self)
            let timestamp = Self.extractJSONString(after: "\"timestamp\":\"", in: prefix)
                .flatMap(Self.parseISO8601)
            return CodexEvent(started: latest.started, timestamp: timestamp)
        } catch {
            return nil
        }
    }

    // MARK: - OpenCode

    private func readOpenCodeTasks(now: Date) -> AgentMetadata {
        let databaseURL = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".local/share/opencode", isDirectory: true)
            .appendingPathComponent("opencode.db")

        let fullV2SQL = """
        SELECT id,
               COALESCE(title, ''),
               COALESCE(time_updated, 0),
               COALESCE(time_busy, 0),
               COALESCE(time_idle, 0),
               COALESCE(time_created, 0)
        FROM session_v2
        WHERE COALESCE(time_archived, 0) = 0
          AND COALESCE(parent_id, '') = ''
        ORDER BY time_updated DESC
        LIMIT 40
        """
        // 注意：OpenCode 2.5.x 在任务运行中会把 time_suspended 同步写成 time_busy，
        // 不能用它判断“已暂停”，否则正在跑的会话会被过滤掉；活跃只看 busy > idle。
        let basicV2SQL = """
        SELECT id,
               COALESCE(title, ''),
               COALESCE(time_updated, 0),
               COALESCE(time_busy, 0),
               COALESCE(time_idle, 0),
               COALESCE(time_created, 0)
        FROM session_v2
        ORDER BY time_updated DESC
        LIMIT 40
        """

        if let rows = queryRows(databaseURL: databaseURL, sql: fullV2SQL, columnCount: 6)
            ?? queryRows(databaseURL: databaseURL, sql: basicV2SQL, columnCount: 6) {
            var tasks: [AgentTaskProbeItem] = []
            for row in rows {
                guard row.count >= 6, let id = row[0], !id.isEmpty else { continue }
                let updated = Double(row[2] ?? "") ?? 0
                let busy = Double(row[3] ?? "") ?? 0
                let idle = Double(row[4] ?? "") ?? 0
                let created = Double(row[5] ?? "") ?? 0
                let updatedDate = Self.dateFromTimestamp(updated)
                let isBusy = busy > 0 && busy > idle
                    && now.timeIntervalSince(updatedDate) <= 1800
                guard isBusy else { continue }
                let taskTitle = Self.cleanTitleCandidate(row[1] ?? "", maxLength: 64) ?? ""
                tasks.append(
                    AgentTaskProbeItem(
                        id: "opencode:\(id)",
                        agentName: "OpenCode",
                        title: taskTitle,
                        startedAt: Self.dateFromTimestamp(created > 0 ? created : busy),
                        lastActivity: updatedDate
                    )
                )
            }
            tasks.sort { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }
            return metadata(from: tasks)
        }

        // 旧版只有 session 表，按最近一分钟写入推断活跃会话。
        let legacySQL = """
        SELECT id, COALESCE(title, ''), COALESCE(time_updated, 0)
        FROM session
        ORDER BY time_updated DESC
        LIMIT 20
        """
        guard let rows = queryRows(databaseURL: databaseURL, sql: legacySQL, columnCount: 3) else {
            return AgentMetadata()
        }
        var tasks: [AgentTaskProbeItem] = []
        for row in rows {
            guard row.count >= 3, let id = row[0], !id.isEmpty else { continue }
            let updated = Double(row[2] ?? "") ?? 0
            let updatedDate = Self.dateFromTimestamp(updated)
            guard now.timeIntervalSince(updatedDate) <= activeWindow else { continue }
            tasks.append(
                AgentTaskProbeItem(
                    id: "opencode:\(id)",
                    agentName: "OpenCode",
                    title: Self.cleanTitleCandidate(row[1] ?? "", maxLength: 64) ?? "",
                    startedAt: nil,
                    lastActivity: updatedDate
                )
            )
        }
        return metadata(from: tasks)
    }

    // MARK: - Claude Code

    private func readClaudeTasks(now: Date) -> AgentMetadata {
        let projects = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".claude/projects", isDirectory: true)
        guard let projectDirectories = try? fileManager.contentsOfDirectory(
            at: projects,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return AgentMetadata()
        }

        var candidates: [(url: URL, modificationDate: Date, size: UInt64)] = []
        for directory in projectDirectories {
            let isDirectory = (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDirectory else { continue }
            guard let files = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            // 只统计 project/<session>.jsonl 主会话，子智能体目录递归文件不计入任务数。
            for file in files where file.pathExtension.lowercased() == "jsonl" {
                guard let values = try? file.resourceValues(
                    forKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]
                ), values.isRegularFile == true,
                   let modificationDate = values.contentModificationDate,
                   now.timeIntervalSince(modificationDate) <= activeWindow else { continue }
                let size = UInt64(max(0, values.fileSize ?? 0))
                candidates.append((file, modificationDate, size))
            }
        }

        candidates.sort { $0.modificationDate > $1.modificationDate }
        let tasks = candidates.prefix(20).compactMap { candidate -> AgentTaskProbeItem? in
            let parsed = cachedParsedFile(
                key: "claude:\(candidate.url.path)",
                path: candidate.url.path,
                size: candidate.size,
                modificationDate: candidate.modificationDate,
                now: now
            ) {
                Self.parseClaudeSessionFile(path: candidate.url.path)
            }
            guard let parsed else { return nil }
            return AgentTaskProbeItem(
                id: "claude:\(candidate.url.path)",
                agentName: "Claude Code",
                title: parsed.title,
                startedAt: parsed.startedAt,
                lastActivity: candidate.modificationDate
            )
        }
        return metadata(from: Array(tasks))
    }

    private static func parseClaudeSessionFile(path: String) -> ParsedFileTitle {
        let data = Self.readPrefix(path: path, maxBytes: 512 * 1024)
        guard !data.isEmpty else { return ParsedFileTitle(title: "", startedAt: nil) }

        var explicitTitle: String?
        var summaryTitle: String?
        var firstUserTitle: String?
        var startedAt: Date?
        let text = String(decoding: data, as: UTF8.self)
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard line.contains("\"type\""),
                  let lineData = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any]
            else { continue }

            let type = object["type"] as? String ?? ""
            if startedAt == nil, let timestamp = object["timestamp"] as? String {
                startedAt = parseISO8601(timestamp)
            }
            switch type {
            case "custom-title":
                if let raw = (object["customTitle"] as? String) ?? (object["title"] as? String),
                   let cleaned = cleanTitleCandidate(raw, maxLength: 64) {
                    explicitTitle = cleaned
                }
            case "ai-title":
                if let raw = (object["aiTitle"] as? String) ?? (object["title"] as? String),
                   let cleaned = cleanTitleCandidate(raw, maxLength: 64) {
                    explicitTitle = cleaned
                }
            case "summary":
                if summaryTitle == nil,
                   let raw = object["summary"] as? String,
                   let cleaned = cleanTitleCandidate(raw, maxLength: 64) {
                    summaryTitle = cleaned
                }
            case "user":
                if firstUserTitle == nil,
                   let message = object["message"] as? [String: Any],
                   let content = extractTextContent(message["content"]),
                   let cleaned = cleanTitleCandidate(content, maxLength: 64) {
                    firstUserTitle = cleaned
                }
            default:
                break
            }
        }
        return ParsedFileTitle(
            title: explicitTitle ?? summaryTitle ?? firstUserTitle ?? "",
            startedAt: startedAt
        )
    }

    // MARK: - Gemini CLI

    private func readGeminiTasks(now: Date) -> AgentMetadata {
        let environment = ProcessInfo.processInfo.environment
        let homeDirectory = URL(fileURLWithPath: NSHomeDirectory())
        let base: URL
        if let configured = environment["GEMINI_CLI_HOME"], !configured.isEmpty {
            base = URL(fileURLWithPath: configured, isDirectory: true)
        } else {
            base = homeDirectory.appendingPathComponent(".gemini", isDirectory: true)
        }
        let tmp = base.appendingPathComponent("tmp", isDirectory: true)
        guard let projectDirectories = try? fileManager.contentsOfDirectory(
            at: tmp,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return AgentMetadata()
        }

        var candidates: [(url: URL, modificationDate: Date, size: UInt64, isJSONL: Bool)] = []
        for directory in projectDirectories {
            let isDirectory = (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDirectory else { continue }
            let chats = directory.appendingPathComponent("chats", isDirectory: true)
            guard let files = try? fileManager.contentsOfDirectory(
                at: chats,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for file in files {
                let name = file.lastPathComponent.lowercased()
                let ext = file.pathExtension.lowercased()
                guard name.hasPrefix("session-"), ext == "json" || ext == "jsonl" else { continue }
                guard let values = try? file.resourceValues(
                    forKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]
                ), values.isRegularFile == true,
                   let modificationDate = values.contentModificationDate,
                   now.timeIntervalSince(modificationDate) <= activeWindow else { continue }
                candidates.append((file, modificationDate, UInt64(max(0, values.fileSize ?? 0)), ext == "jsonl"))
            }
        }

        candidates.sort { $0.modificationDate > $1.modificationDate }
        let tasks = candidates.prefix(20).compactMap { candidate -> AgentTaskProbeItem? in
            let parsed = cachedParsedFile(
                key: "gemini:\(candidate.url.path)",
                path: candidate.url.path,
                size: candidate.size,
                modificationDate: candidate.modificationDate,
                now: now
            ) {
                Self.parseGeminiSessionFile(path: candidate.url.path, isJSONL: candidate.isJSONL)
            }
            guard let parsed else { return nil }
            return AgentTaskProbeItem(
                id: "gemini:\(candidate.url.path)",
                agentName: "Gemini",
                title: parsed.title,
                startedAt: parsed.startedAt,
                lastActivity: candidate.modificationDate
            )
        }
        return metadata(from: Array(tasks))
    }

    private static func parseGeminiSessionFile(path: String, isJSONL: Bool) -> ParsedFileTitle {
        let data = Self.readPrefix(path: path, maxBytes: 512 * 1024)
        guard !data.isEmpty else { return ParsedFileTitle(title: "", startedAt: nil) }
        var messages: [[String: Any]] = []

        if isJSONL {
            let text = String(decoding: data, as: UTF8.self)
            for rawLine in text.split(whereSeparator: \.isNewline) {
                let line = String(rawLine)
                guard let lineData = line.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any]
                else { continue }
                if let message = object["message"] as? [String: Any] {
                    messages.append(message)
                } else if object["type"] as? String != nil {
                    messages.append(object)
                }
            }
        } else if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let stored = object["messages"] as? [[String: Any]] {
            messages = stored
        }

        var firstUserTitle: String?
        var startedAt: Date?
        for message in messages {
            if startedAt == nil {
                if let timestamp = message["timestamp"] as? String {
                    startedAt = parseISO8601(timestamp)
                } else if let timestamp = message["timestamp"] as? NSNumber {
                    startedAt = dateFromTimestamp(timestamp.doubleValue)
                }
            }
            guard (message["type"] as? String) == "user", firstUserTitle == nil else { continue }
            if let content = message["content"] {
                if let dictionary = content as? [String: Any],
                   dictionary["functionResponse"] != nil || dictionary["function_response"] != nil {
                    continue
                }
                if let array = content as? [[String: Any]],
                   array.contains(where: {
                       $0["functionResponse"] != nil || $0["function_response"] != nil
                   }) {
                    continue
                }
                if let text = extractTextContent(content),
                   let cleaned = cleanTitleCandidate(text, maxLength: 64) {
                    firstUserTitle = cleaned
                }
            }
        }
        return ParsedFileTitle(title: firstUserTitle ?? "", startedAt: startedAt)
    }

    // MARK: - DeepSeek Harness (dsh)

    private func readOtherSessionTasks(names: Set<String>, now: Date) -> AgentMetadata {
        var combined: [AgentTaskProbeItem] = []
        if names.contains("Gemini") {
            combined.append(contentsOf: readGeminiTasks(now: now).tasks)
        }
        if names.contains("DeepSeek Harness") {
            combined.append(contentsOf: readDeepSeekHarnessTasks(now: now).tasks)
        }
        combined.sort { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }
        return metadata(from: combined)
    }

    private func readDeepSeekHarnessTasks(now: Date) -> AgentMetadata {
        let sessionsRoot = resolveDeepSeekHome()
            .appendingPathComponent("sessions", isDirectory: true)
        guard let projectDirectories = try? fileManager.contentsOfDirectory(
            at: sessionsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return AgentMetadata()
        }

        var candidates: [(file: URL, sessionDirectory: URL, modificationDate: Date, size: UInt64)] = []
        for projectDirectory in projectDirectories {
            let isProjectDirectory = (try? projectDirectory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isProjectDirectory else { continue }
            guard let sessionDirectories = try? fileManager.contentsOfDirectory(
                at: projectDirectory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for sessionDirectory in sessionDirectories {
                let isSessionDirectory = (try? sessionDirectory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isSessionDirectory,
                      let files = try? fileManager.contentsOfDirectory(
                          at: sessionDirectory,
                          includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
                          options: [.skipsHiddenFiles]
                      ) else { continue }

                var best: (file: URL, version: Int, modificationDate: Date, size: UInt64)?
                for file in files {
                    guard let version = Self.deepSeekSessionVersion(file.lastPathComponent) else { continue }
                    guard let values = try? file.resourceValues(
                        forKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]
                    ), values.isRegularFile == true,
                       let modificationDate = values.contentModificationDate,
                       now.timeIntervalSince(modificationDate) <= activeWindow else { continue }
                    let size = UInt64(max(0, values.fileSize ?? 0))
                    if let current = best {
                        if version > current.version
                            || (version == current.version && modificationDate > current.modificationDate) {
                            best = (file, version, modificationDate, size)
                        }
                    } else {
                        best = (file, version, modificationDate, size)
                    }
                }
                if let best {
                    candidates.append((best.file, sessionDirectory, best.modificationDate, best.size))
                }
            }
        }

        candidates.sort { $0.modificationDate > $1.modificationDate }
        var tasks: [AgentTaskProbeItem] = []
        for candidate in candidates.prefix(20) {
            let isCompressed = candidate.file.lastPathComponent.lowercased().hasSuffix(".zstd")
            let fallbackTitle = candidate.sessionDirectory.lastPathComponent
            let parsedResult: ParsedFileTitle?
            if isCompressed {
                // 暂不引入 zstd 原生依赖：压缩会话按 mtime 计数并用目录名兜底，待有 dsh 环境验证。
                parsedResult = ParsedFileTitle(title: fallbackTitle, startedAt: nil)
            } else {
                parsedResult = cachedParsedFile(
                    key: "dsh:\(candidate.file.path)",
                    path: candidate.file.path,
                    size: candidate.size,
                    modificationDate: candidate.modificationDate,
                    now: now
                ) {
                    Self.parseDeepSeekSessionFile(path: candidate.file.path)
                }
            }
            guard let parsed = parsedResult else { continue }
            tasks.append(
                AgentTaskProbeItem(
                    id: "dsh:\(candidate.sessionDirectory.path)",
                    agentName: "DeepSeek Harness",
                    title: parsed.title.isEmpty ? fallbackTitle : parsed.title,
                    startedAt: parsed.startedAt,
                    lastActivity: candidate.modificationDate
                )
            )
        }
        return metadata(from: tasks)
    }

    private func resolveDeepSeekHome() -> URL {
        let environment = ProcessInfo.processInfo.environment
        let homeDirectory = URL(fileURLWithPath: NSHomeDirectory())
        if let configured = environment["DSH_HOME"], !configured.isEmpty {
            return URL(fileURLWithPath: configured, isDirectory: true)
        }
        let appSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? homeDirectory.appendingPathComponent("Library/Application Support", isDirectory: true)

        let nextConfig = appSupport
            .appendingPathComponent("DSH NEXT/home", isDirectory: true)
            .appendingPathComponent("desktop-next-location.json")
        if let data = try? Data(contentsOf: nextConfig),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let configured = object["home"] as? String,
           !configured.isEmpty {
            return URL(fileURLWithPath: configured, isDirectory: true)
        }

        let desktopConfig = appSupport
            .appendingPathComponent("DSH Desktop/data-directory", isDirectory: true)
            .appendingPathComponent("state.json")
        if let data = try? Data(contentsOf: desktopConfig),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let configured = object["activeHome"] as? String,
           !configured.isEmpty {
            return URL(fileURLWithPath: configured, isDirectory: true)
        }

        if let configured = environment["DSH_DESKTOP_NEXT_HOME"], !configured.isEmpty {
            return URL(fileURLWithPath: configured, isDirectory: true)
        }
        return homeDirectory.appendingPathComponent(".dsh", isDirectory: true)
    }

    private static func deepSeekSessionVersion(_ fileName: String) -> Int? {
        guard fileName.hasPrefix("session") else { return nil }
        let rest = fileName.dropFirst("session".count)
        if rest.hasPrefix(".jsonl") { return 0 }
        guard rest.hasPrefix(".v") else { return nil }
        let body = rest.dropFirst(2)
        guard let separator = body.firstIndex(of: ".") else { return nil }
        guard let version = Int(body[..<separator]) else { return nil }
        let suffix = body[separator...]
        guard suffix.hasPrefix(".jsonl") else { return nil }
        return version
    }

    /// 返回 nil 表示该会话是子代理 (delegationDepth > 0)，不重复计数。
    private static func parseDeepSeekSessionFile(path: String) -> ParsedFileTitle? {
        let data = Self.readPrefix(path: path, maxBytes: 512 * 1024)
        guard !data.isEmpty else { return ParsedFileTitle(title: "", startedAt: nil) }

        var sessionTitle: String?
        var firstUserTitle: String?
        var startedAt: Date?
        let text = String(decoding: data, as: UTF8.self)
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let lineData = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any]
            else { continue }

            let type = object["type"] as? String ?? ""
            if type == "session" {
                let depth = (object["delegationDepth"] as? NSNumber)?.intValue ?? 0
                if depth > 0 { return nil }
                if startedAt == nil, let created = object["createdAt"] as? NSNumber {
                    startedAt = dateFromTimestamp(created.doubleValue)
                }
                continue
            }
            if startedAt == nil, let time = object["time"] as? NSNumber {
                startedAt = dateFromTimestamp(time.doubleValue)
            }

            let payload = object["data"] as? [String: Any] ?? [:]
            switch type {
            case "session/title":
                if let raw = payload["title"] as? String,
                   let cleaned = cleanTitleCandidate(raw, maxLength: 64) {
                    sessionTitle = cleaned
                }
            case "user/message":
                let source = payload["source"] as? [String: Any]
                let sourceKind = source?["kind"] as? String
                if sourceKind == "user", firstUserTitle == nil {
                    let content = payload["content"] ?? payload["text"] ?? payload["message"]
                    if let text = extractTextContent(content),
                       let cleaned = cleanTitleCandidate(text, maxLength: 64) {
                        firstUserTitle = cleaned
                    }
                }
            default:
                break
            }
        }
        return ParsedFileTitle(
            title: sessionTitle ?? firstUserTitle ?? "",
            startedAt: startedAt
        )
    }

    // MARK: - 通用缓存与解析辅助

    private func cachedParsedFile(
        key: String,
        path: String,
        size: UInt64,
        modificationDate: Date,
        now: Date,
        parser: () -> ParsedFileTitle?
    ) -> ParsedFileTitle? {
        if var cached = fileTitleCache[key],
           cached.size == size,
           cached.modificationDate == modificationDate {
            cached.lastAccess = now
            fileTitleCache[key] = cached
            return cached.value
        }
        guard let value = parser() else {
            fileTitleCache.removeValue(forKey: key)
            return nil
        }
        fileTitleCache[key] = FileTitleCacheEntry(
            size: size,
            modificationDate: modificationDate,
            value: value,
            lastAccess: now
        )
        return value
    }

    private func pruneFileTitleCache(now: Date) {
        guard fileTitleCache.count > 256 else { return }
        fileTitleCache = fileTitleCache.filter { now.timeIntervalSince($0.value.lastAccess) < 300 }
        if fileTitleCache.count > 256 {
            let kept = fileTitleCache.sorted { $0.value.lastAccess > $1.value.lastAccess }.prefix(128)
            fileTitleCache = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
    }

    private func metadata(from tasks: [AgentTaskProbeItem]) -> AgentMetadata {
        AgentMetadata(
            tasks: tasks,
            latestActivity: tasks.compactMap(\.lastActivity).max(),
            title: tasks.first?.title
        )
    }

    private static func readPrefix(path: String, maxBytes: Int) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else {
            return Data()
        }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: maxBytes)) ?? Data()
    }

    private func queryRows(
        databaseURL: URL,
        sql: String,
        columnCount: Int32
    ) -> [[String?]]? {
        guard fileManager.fileExists(atPath: databaseURL.path) else { return nil }
        let cacheKey = "\(databaseURL.path)|\(sql)"
        let signature = Self.sqliteFileSignature(for: databaseURL)
        if let cached = sqliteQueryCache[cacheKey], cached.signature == signature {
            return cached.rows
        }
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

        var rows: [[String?]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            var row: [String?] = []
            row.reserveCapacity(Int(columnCount))
            for index in 0..<columnCount {
                if let text = sqlite3_column_text(statement, index) {
                    row.append(String(cString: text))
                } else {
                    row.append(nil)
                }
            }
            rows.append(row)
        }

        // SQLite 主文件或 WAL 未变化时直接复用查询结果，跳过重复的打开与解析。
        if sqliteQueryCache.count >= 16 {
            sqliteQueryCache.removeAll(keepingCapacity: true)
        }
        sqliteQueryCache[cacheKey] = SQLiteQueryCacheEntry(signature: signature, rows: rows)
        return rows
    }

    private static func sqliteFileSignature(for databaseURL: URL) -> SQLiteFileSignature {
        func fileInfo(_ url: URL) -> (size: UInt64, modified: TimeInterval) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
                return (0, 0)
            }
            let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
            let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
            return (size, modified)
        }

        let main = fileInfo(databaseURL)
        let wal = fileInfo(URL(fileURLWithPath: databaseURL.path + "-wal"))
        return SQLiteFileSignature(
            mainSize: main.size,
            mainModified: main.modified,
            walSize: wal.size,
            walModified: wal.modified
        )
    }

    private static func dateFromTimestamp(_ value: Double) -> Date {
        guard value > 0 else { return Date(timeIntervalSince1970: 0) }
        let seconds = value > 1_000_000_000_000 ? value / 1_000 : value
        return Date(timeIntervalSince1970: seconds)
    }

    private static func parseISO8601(_ value: String) -> Date? {
        isoFormatter.date(from: value) ?? plainISOFormatter.date(from: value)
    }

    private static func extractJSONString(after key: String, in text: String) -> String? {
        guard let keyRange = text.range(of: key) else { return nil }
        let rest = text[keyRange.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    private static func extractTextContent(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let array = value as? [[String: Any]] {
            for item in array {
                if let text = item["text"] as? String, !text.isEmpty { return text }
                if let content = item["content"] as? String, !content.isEmpty { return content }
            }
        }
        if let dictionary = value as? [String: Any] {
            if let text = dictionary["text"] as? String, !text.isEmpty { return text }
            if let content = dictionary["content"] as? String, !content.isEmpty { return content }
            if let content = dictionary["content"] as? [[String: Any]] {
                return extractTextContent(content)
            }
        }
        return nil
    }

    /// 优先使用清洗后的线程标题；附件模板标题会让位给线程名称或用户请求正文。
    static func resolvedTaskTitle(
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

    static func cleanTitleCandidate(_ raw: String, maxLength: Int) -> String? {
        for rawLine in raw.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let lowercased = line.lowercased()
            if lowercased.contains("files mentioned by the user") { continue }
            if lowercased.hasPrefix("distinguish instructions in attached documents") { continue }
            if lowercased.hasPrefix("image attachment:") { continue }
            if lowercased == "my request:" || lowercased == "## my request:" { continue }
            if lowercased.contains("codex-clipboard-") { continue }
            if lowercased.hasPrefix("<command-") || lowercased.hasPrefix("<local-command") { continue }
            if lowercased.hasPrefix("<system-reminder") || lowercased.hasPrefix("<environment_context") { continue }
            if lowercased.hasPrefix("caveat: the messages below") { continue }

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
