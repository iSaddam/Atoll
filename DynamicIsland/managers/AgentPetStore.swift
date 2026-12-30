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

import CoreGraphics
import Foundation
import ImageIO

private enum AgentPetEndpoints {
    static let builtInBase = "https://persistent.oaistatic.com/codex/pets/v1/"
    static let marketBase = "https://codex-pets.net"
}

/// Codex 宠物资源：8 列网格，帧高按 192×208 的原始宽高比推算行数。
struct CodexPetAsset: Identifiable, Equatable {
    enum Origin: Equatable {
        case local
        case builtIn
    }

    let id: String
    let displayName: String
    let description: String?
    let spritesheetURL: URL
    let columns: Int
    let rows: Int
    var frameCounts: [Int]
    let origin: Origin

    var isBuiltIn: Bool {
        origin == .builtIn
    }

    var frameWidthRatio: CGFloat {
        1 / CGFloat(max(columns, 1))
    }

    var frameHeightRatio: CGFloat {
        1 / CGFloat(max(rows, 1))
    }

    func row(for state: AgentPetState) -> Int {
        let preferredRow: Int
        switch state {
        case .idle: preferredRow = 0
        case .work: preferredRow = 1
        case .think: preferredRow = 7
        case .done: preferredRow = 4
        }
        return min(max(preferredRow, 0), max(rows - 1, 0))
    }

    func frameCount(for state: AgentPetState) -> Int {
        let row = row(for: state)
        let detected = frameCounts.indices.contains(row) ? frameCounts[row] : columns
        return max(1, min(detected, max(columns, 1)))
    }
}

/// 宠物视图最终采用的渲染来源；没有可用素材时不再生成占位宠物。
enum AgentPetRenderSource: Equatable {
    case codex(CodexPetAsset)
    case unavailable
}

enum AgentPetImportError: LocalizedError {
    case invalidID
    case untrustedDownload
    case downloadFailed
    case invalidPackage
    case unzipFailed
    case copyFailed

    var errorDescription: String? {
        switch self {
        case .invalidID:
            return String(localized: "The pet identifier is invalid.")
        case .untrustedDownload:
            return String(localized: "Only secure pet downloads from codex-pets.net are allowed.")
        case .downloadFailed:
            return String(localized: "The pet package could not be downloaded.")
        case .invalidPackage:
            return String(localized: "The downloaded pet package is invalid.")
        case .unzipFailed:
            return String(localized: "The pet package could not be extracted.")
        case .copyFailed:
            return String(localized: "The pet package could not be installed.")
        }
    }
}

/// Codex 宠物（本机 ~/.codex/pets、官方内置缓存与 codex-pets.net 市场）。
@MainActor
final class AgentPetStore: ObservableObject {
    static let shared = AgentPetStore()

    @Published private(set) var codexPets: [CodexPetAsset] = []
    @Published private(set) var selectedCodexAvatarID: String?
    @Published private(set) var isLoadingSelectedBuiltInPet = false
    @Published private(set) var selectedBuiltInPetError: String?

    @Published private(set) var marketPets: [CodexMarketPet] = []
    @Published private(set) var marketPage = 0
    @Published private(set) var marketTotalPages = 1
    @Published private(set) var marketTotal = 0
    @Published private(set) var isLoadingMarketPets = false
    @Published private(set) var isLoadingMoreMarketPets = false
    @Published private(set) var marketError: String?
    @Published private(set) var installingPetIDs: Set<String> = []

    private let fileManager = FileManager.default
    private var analyzedSheetPaths: Set<String> = []
    private var attemptedBuiltInDownloads: Set<String> = []
    private var marketRequestToken = UUID()

    private static let marketPageSize = 12
    nonisolated static var codexHomeDirectoryURL: URL {
        if let configured = ProcessInfo.processInfo.environment["CODEX_HOME"],
           !configured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: configured, isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".codex", isDirectory: true)
    }

    nonisolated static var codexPetsDirectoryURL: URL {
        codexHomeDirectoryURL.appendingPathComponent("pets", isDirectory: true)
    }

    nonisolated static var codexConfigURL: URL {
        codexHomeDirectoryURL.appendingPathComponent("config.toml")
    }

    nonisolated static var builtInCacheDirectoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("Atoll", isDirectory: true)
            .appendingPathComponent("AgentPets", isDirectory: true)
            .appendingPathComponent("BuiltIn", isDirectory: true)
    }

    private init() {
        reload()
    }

    var selectedCodexPet: CodexPetAsset? {
        guard let selectedCodexAvatarID else { return nil }
        return codexPets.first { $0.id == selectedCodexAvatarID && !$0.id.isEmpty }
    }

    var selectedCodexBuiltInPet: CodexBuiltInPet? {
        guard let selectedCodexAvatarID else { return nil }
        return CodexBuiltInPet.pet(for: selectedCodexAvatarID)
    }

    func reload() {
        selectedCodexAvatarID = Self.readSelectedCodexAvatarID()
        codexPets = Self.loadLocalCodexPets() + Self.loadCachedBuiltInPets()
        analyzeCodexFrameCountsIfNeeded()
        ensureSelectedBuiltInPetIfNeeded()
    }

    /// 手动刷新时允许重新尝试此前失败的内置宠物下载。
    func refresh() {
        CodexPetFrameCache.shared.invalidateAll()
        analyzedSheetPaths.removeAll()
        if !isLoadingSelectedBuiltInPet {
            attemptedBuiltInDownloads.removeAll()
            selectedBuiltInPetError = nil
        }
        reload()
    }

    func reloadAfterExternalChange() {
        reload()
    }

    func assignment(for kind: AgentKind, assignments: [String: String]) -> String {
        let stored = assignments[kind.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let stored, !stored.isEmpty {
            return stored
        }
        return AgentPetSelection.followCodex
    }

    func renderSource(for kind: AgentKind, assignments: [String: String]) -> AgentPetRenderSource {
        let petID = assignment(for: kind, assignments: assignments)
        if petID != AgentPetSelection.followCodex,
           let asset = codexPets.first(where: { $0.id == petID }) {
            return .codex(asset)
        }
        return followCodexRenderSource()
    }

    private func followCodexRenderSource() -> AgentPetRenderSource {
        if let selectedCodexAvatarID {
            if let asset = codexPets.first(where: { $0.id == selectedCodexAvatarID }) {
                return .codex(asset)
            }
            if CodexBuiltInPet.pet(for: selectedCodexAvatarID) != nil {
                return .unavailable
            }
        }
        if let fallback = codexPets.first {
            return .codex(fallback)
        }
        return .unavailable
    }

    // MARK: - 本机与官方内置宠物

    nonisolated private static func loadLocalCodexPets() -> [CodexPetAsset] {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: codexPetsDirectoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var loaded: [CodexPetAsset] = []
        for entry in entries {
            let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDirectory else { continue }
            let metadataURL = entry.appendingPathComponent("pet.json")
            guard let data = try? Data(contentsOf: metadataURL),
                  let metadata = try? JSONDecoder().decode(CodexPetMetadata.self, from: data)
            else { continue }

            let sheetPath = metadata.spritesheetPath ?? "spritesheet.webp"
            guard let sheetURL = safeRelativeURL(sheetPath, in: entry) else { continue }
            let id = metadata.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? entry.lastPathComponent
                : metadata.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let asset = makeAsset(
                id: id,
                displayName: metadata.displayName ?? id,
                description: metadata.description,
                spritesheetURL: sheetURL,
                origin: .local
            ) else { continue }
            loaded.append(asset)
        }
        return loaded.sorted { lhs, rhs in
            let order = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if order == .orderedSame { return lhs.id < rhs.id }
            return order == .orderedAscending
        }
    }

    nonisolated private static func loadCachedBuiltInPets() -> [CodexPetAsset] {
        CodexBuiltInPet.all.compactMap { builtIn in
            let directory = builtInCacheDirectoryURL.appendingPathComponent(builtIn.id, isDirectory: true)
            let sheetURL = directory.appendingPathComponent(builtIn.spritesheetName)
            guard FileManager.default.fileExists(atPath: sheetURL.path) else { return nil }
            return makeAsset(
                id: builtIn.id,
                displayName: builtIn.displayName,
                description: builtIn.summary,
                spritesheetURL: sheetURL,
                origin: .builtIn
            )
        }
    }

    private func ensureSelectedBuiltInPetIfNeeded() {
        guard let selectedCodexAvatarID,
              let builtIn = CodexBuiltInPet.pet(for: selectedCodexAvatarID)
        else { return }
        guard !codexPets.contains(where: { $0.id == builtIn.id && $0.isBuiltIn }) else { return }
        guard !isLoadingSelectedBuiltInPet, !attemptedBuiltInDownloads.contains(builtIn.id) else { return }

        attemptedBuiltInDownloads.insert(builtIn.id)
        isLoadingSelectedBuiltInPet = true
        selectedBuiltInPetError = nil

        Task { @MainActor [weak self] in
            do {
                let asset = try await Self.fetchBuiltInAsset(builtIn)
                guard let self else { return }
                self.isLoadingSelectedBuiltInPet = false
                self.selectedBuiltInPetError = nil
                if !self.codexPets.contains(where: {
                    $0.id == asset.id && $0.spritesheetURL == asset.spritesheetURL
                }) {
                    self.codexPets.append(asset)
                }
                self.analyzeCodexFrameCountsIfNeeded()
            } catch {
                guard let self else { return }
                self.isLoadingSelectedBuiltInPet = false
                self.selectedBuiltInPetError = error.localizedDescription
            }
        }
    }

    nonisolated private static func fetchBuiltInAsset(_ builtIn: CodexBuiltInPet) async throws -> CodexPetAsset {
        guard let remoteURL = URL(string: AgentPetEndpoints.builtInBase + builtIn.spritesheetName) else {
            throw AgentPetImportError.invalidPackage
        }
        var request = URLRequest(url: remoteURL)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              !data.isEmpty
        else {
            throw AgentPetImportError.downloadFailed
        }
        guard let dimensions = imageDimensions(from: data), dimensions.width > 0, dimensions.height > 0 else {
            throw AgentPetImportError.invalidPackage
        }

        let directory = builtInCacheDirectoryURL.appendingPathComponent(builtIn.id, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(builtIn.spritesheetName)
        try data.write(to: destination, options: .atomic)

        guard let asset = makeAsset(
            id: builtIn.id,
            displayName: builtIn.displayName,
            description: builtIn.summary,
            spritesheetURL: destination,
            origin: .builtIn
        ) else {
            throw AgentPetImportError.invalidPackage
        }
        return asset
    }

    private func analyzeCodexFrameCountsIfNeeded() {
        let assets = codexPets.filter { !analyzedSheetPaths.contains($0.spritesheetURL.path) }
        guard !assets.isEmpty else { return }
        for asset in assets {
            analyzedSheetPaths.insert(asset.spritesheetURL.path)
        }

        Task.detached(priority: .utility) { [weak self] in
            let analyzed = assets.map { asset -> CodexPetAsset in
                var updated = asset
                updated.frameCounts = CodexPetFrameAnalyzer.frameCounts(for: asset)
                return updated
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                let countsByPath = Dictionary(
                    uniqueKeysWithValues: analyzed.map { ($0.spritesheetURL.path, $0.frameCounts) }
                )
                self.codexPets = self.codexPets.map { asset in
                    guard let counts = countsByPath[asset.spritesheetURL.path] else { return asset }
                    var updated = asset
                    updated.frameCounts = counts
                    return updated
                }
            }
        }
    }

    // MARK: - codex-pets.net 市场

    func loadMarketPets(query: String, sort: CodexMarketSort, reset: Bool) async {
        let targetPage = reset ? 1 : marketPage + 1
        if reset {
            marketRequestToken = UUID()
            isLoadingMarketPets = true
            isLoadingMoreMarketPets = false
            marketError = nil
        } else {
            guard !isLoadingMarketPets, !isLoadingMoreMarketPets, marketPage < marketTotalPages else { return }
            isLoadingMoreMarketPets = true
            marketError = nil
        }
        let token = marketRequestToken

        defer {
            if token == marketRequestToken {
                isLoadingMarketPets = false
                isLoadingMoreMarketPets = false
            }
        }

        do {
            let page = try await Self.fetchMarketPage(
                query: query.trimmingCharacters(in: .whitespacesAndNewlines),
                sort: sort,
                page: targetPage,
                pageSize: Self.marketPageSize
            )
            guard token == marketRequestToken else { return }
            if reset {
                marketPets = page.pets
            } else {
                let existingIDs = Set(marketPets.map(\.id))
                marketPets.append(contentsOf: page.pets.filter { !existingIDs.contains($0.id) })
            }
            marketPage = page.page
            marketTotalPages = max(1, page.totalPages)
            marketTotal = page.total
            marketError = nil
        } catch is CancellationError {
            return
        } catch {
            guard token == marketRequestToken else { return }
            marketError = String(localized: "Could not load pets from codex-pets.net.")
        }
    }

    func isMarketPetInstalled(_ pet: CodexMarketPet) -> Bool {
        codexPets.contains { !$0.isBuiltIn && $0.id == pet.id }
            || fileManager.fileExists(
                atPath: Self.codexPetsDirectoryURL
                    .appendingPathComponent(pet.id, isDirectory: true)
                    .appendingPathComponent("pet.json").path
            )
    }

    func installMarketPet(_ pet: CodexMarketPet) async throws {
        guard !installingPetIDs.contains(pet.id) else { return }
        guard let url = pet.downloadURL,
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              host == "codex-pets.net" || host.hasSuffix(".codex-pets.net")
        else {
            throw AgentPetImportError.untrustedDownload
        }

        installingPetIDs.insert(pet.id)
        defer { installingPetIDs.remove(pet.id) }

        let installedSheetURL = try await Self.downloadAndInstallMarketPet(
            pet: pet,
            downloadURL: url
        )
        CodexPetFrameCache.shared.invalidate(url: installedSheetURL)
        analyzedSheetPaths.remove(installedSheetURL.path)
        reload()
    }

    nonisolated private static func fetchMarketPage(
        query: String,
        sort: CodexMarketSort,
        page: Int,
        pageSize: Int
    ) async throws -> CodexMarketPage {
        guard var components = URLComponents(string: AgentPetEndpoints.marketBase + "/api/pets") else {
            throw AgentPetImportError.downloadFailed
        }
        var items = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "pageSize", value: String(pageSize)),
            URLQueryItem(name: "sort", value: sort.apiValue)
        ]
        if !query.isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        components.queryItems = items
        guard let url = components.url else {
            throw AgentPetImportError.downloadFailed
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AgentPetImportError.downloadFailed
        }
        let decoded = try JSONDecoder().decode(CodexMarketPage.self, from: data)
        let safePets = decoded.pets.filter { pet in
            !pet.tags.contains { $0.lowercased() == "nsfw" }
        }
        return CodexMarketPage(
            pets: safePets,
            page: decoded.page,
            pageSize: decoded.pageSize,
            total: decoded.total,
            totalPages: decoded.totalPages
        )
    }

    nonisolated private static func downloadAndInstallMarketPet(
        pet: CodexMarketPet,
        downloadURL: URL
    ) async throws -> URL {
        let fileManager = FileManager.default
        let temporaryRoot = fileManager.temporaryDirectory
            .appendingPathComponent("AtollPetInstall-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: temporaryRoot) }

        var request = URLRequest(url: downloadURL)
        request.timeoutInterval = 30
        let (downloadedURL, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AgentPetImportError.downloadFailed
        }

        let zipURL = temporaryRoot.appendingPathComponent("pet.zip")
        try fileManager.moveItem(at: downloadedURL, to: zipURL)
        let extractedDirectory = temporaryRoot.appendingPathComponent("extracted", isDirectory: true)
        try fileManager.createDirectory(at: extractedDirectory, withIntermediateDirectories: true)
        try await extractZip(zipURL, to: extractedDirectory)

        guard let packageRoot = findPetPackageRoot(in: extractedDirectory) else {
            throw AgentPetImportError.invalidPackage
        }
        let metadataURL = packageRoot.appendingPathComponent("pet.json")
        guard let metadataData = try? Data(contentsOf: metadataURL),
              let metadata = try? JSONDecoder().decode(CodexPetMetadata.self, from: metadataData)
        else {
            throw AgentPetImportError.invalidPackage
        }

        let directoryID = pet.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidPetID(directoryID) else {
            throw AgentPetImportError.invalidID
        }
        let metadataID = metadata.id.trimmingCharacters(in: .whitespacesAndNewlines)
        if !metadataID.isEmpty, !isValidPetID(metadataID) {
            throw AgentPetImportError.invalidID
        }

        let sheetRelativePath = metadata.spritesheetPath ?? "spritesheet.webp"
        guard let sourceSheetURL = safeRelativeURL(sheetRelativePath, in: packageRoot),
              let dimensions = imageDimensions(at: sourceSheetURL),
              dimensions.width > 0,
              dimensions.height > 0
        else {
            throw AgentPetImportError.invalidPackage
        }

        let petsDirectory = codexPetsDirectoryURL
        try fileManager.createDirectory(at: petsDirectory, withIntermediateDirectories: true)
        let stagingDirectory = petsDirectory.appendingPathComponent(
            ".atoll-staging-\(UUID().uuidString)",
            isDirectory: true
        )
        let destinationDirectory = petsDirectory.appendingPathComponent(directoryID, isDirectory: true)
        defer {
            if fileManager.fileExists(atPath: stagingDirectory.path) {
                try? fileManager.removeItem(at: stagingDirectory)
            }
        }

        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        try fileManager.copyItem(at: metadataURL, to: stagingDirectory.appendingPathComponent("pet.json"))
        let stagedSheetURL = stagingDirectory.appendingPathComponent(sheetRelativePath)
        try fileManager.createDirectory(
            at: stagedSheetURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try fileManager.copyItem(at: sourceSheetURL, to: stagedSheetURL)

        let backupDirectory = petsDirectory.appendingPathComponent(
            ".atoll-backup-\(UUID().uuidString)",
            isDirectory: true
        )
        let hadExisting = fileManager.fileExists(atPath: destinationDirectory.path)
        do {
            if hadExisting {
                try fileManager.moveItem(at: destinationDirectory, to: backupDirectory)
            }
            do {
                try fileManager.moveItem(at: stagingDirectory, to: destinationDirectory)
            } catch {
                if hadExisting {
                    try? fileManager.moveItem(at: backupDirectory, to: destinationDirectory)
                }
                throw error
            }
            if hadExisting {
                try? fileManager.removeItem(at: backupDirectory)
            }
        } catch {
            if hadExisting, fileManager.fileExists(atPath: backupDirectory.path),
               !fileManager.fileExists(atPath: destinationDirectory.path) {
                try? fileManager.moveItem(at: backupDirectory, to: destinationDirectory)
            }
            throw AgentPetImportError.copyFailed
        }

        return destinationDirectory.appendingPathComponent(sheetRelativePath)
    }

    nonisolated private static func extractZip(_ zipURL: URL, to destination: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            Task.detached(priority: .utility) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                process.arguments = ["-x", "-k", zipURL.path, destination.path]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    process.waitUntilExit()
                } catch {
                    continuation.resume(throwing: AgentPetImportError.unzipFailed)
                    return
                }
                if process.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: AgentPetImportError.unzipFailed)
                }
            }
        }
    }

    nonisolated private static func findPetPackageRoot(in directory: URL) -> URL? {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: directory.appendingPathComponent("pet.json").path) {
            return directory
        }
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return nil }

        var visited = 0
        for case let item as URL in enumerator {
            visited += 1
            if visited > 200 { break }
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard values?.isDirectory == true else { continue }
            if fileManager.fileExists(atPath: item.appendingPathComponent("pet.json").path) {
                return item
            }
        }
        return nil
    }

    // MARK: - Codex 选择与通用解析

    nonisolated static func readSelectedCodexAvatarID(from configURL: URL = codexConfigURL) -> String? {
        guard let content = try? String(contentsOf: configURL, encoding: .utf8) else { return nil }
        var inDesktopSection = false
        var fallback: String?
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("[") {
                if let close = line.firstIndex(of: "]") {
                    let start = line.index(after: line.startIndex)
                    let section = line[start..<close].trimmingCharacters(in: .whitespaces)
                    inDesktopSection = section == "desktop"
                }
                continue
            }
            guard let equalsIndex = line.firstIndex(of: "=") else { continue }
            let key = line[..<equalsIndex].trimmingCharacters(in: .whitespaces)
            guard key == "selected-avatar-id" else { continue }
            let rawValue = String(line[line.index(after: equalsIndex)...])
            guard let value = parseTOMLString(rawValue) else { continue }
            if inDesktopSection {
                return normalizeCodexAvatarID(value)
            }
            if fallback == nil {
                fallback = value
            }
        }
        return fallback.flatMap(normalizeCodexAvatarID)
    }

    nonisolated private static func parseTOMLString(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first else { return nil }
        if first == "\"" || first == "'" {
            var result = ""
            var escaped = false
            for character in trimmed.dropFirst() {
                if first == "\"", escaped {
                    result.append(character)
                    escaped = false
                    continue
                }
                if first == "\"", character == "\\" {
                    escaped = true
                    continue
                }
                if character == first {
                    let value = result.trimmingCharacters(in: .whitespaces)
                    return value.isEmpty ? nil : value
                }
                result.append(character)
            }
            return nil
        }
        let uncommented = trimmed
            .split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init) ?? ""
        let value = uncommented.trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    nonisolated private static func normalizeCodexAvatarID(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowercased = trimmed.lowercased()
        for prefix in ["custom:", "builtin:", "built-in:", "official:"] where lowercased.hasPrefix(prefix) {
            let stripped = String(trimmed.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return stripped.isEmpty ? nil : stripped
        }
        return trimmed
    }

    nonisolated private static func isValidPetID(_ id: String) -> Bool {
        guard !id.isEmpty, id != ".", id != ".." else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return id.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    nonisolated private static func safeRelativeURL(_ relativePath: String, in directory: URL) -> URL? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else { return nil }
        let components = trimmed.split(separator: "/").map(String.init)
        guard !components.contains(".."), !components.contains(".") else { return nil }
        let base = directory.standardizedFileURL
        let candidate = base.appendingPathComponent(trimmed).standardizedFileURL
        guard candidate.path.hasPrefix(base.path + "/"),
              FileManager.default.fileExists(atPath: candidate.path)
        else { return nil }
        return candidate
    }

    nonisolated private static func makeAsset(
        id: String,
        displayName: String,
        description: String?,
        spritesheetURL: URL,
        origin: CodexPetAsset.Origin
    ) -> CodexPetAsset? {
        guard let dimensions = imageDimensions(at: spritesheetURL),
              dimensions.width > 0,
              dimensions.height > 0
        else { return nil }
        let columns = 8
        let estimatedFrameHeight = Double(dimensions.width) / Double(columns) * (208.0 / 192.0)
        let rows = max(1, Int((Double(dimensions.height) / max(estimatedFrameHeight, 1)).rounded()))
        return CodexPetAsset(
            id: id,
            displayName: displayName,
            description: description,
            spritesheetURL: spritesheetURL,
            columns: columns,
            rows: rows,
            frameCounts: Array(repeating: columns, count: rows),
            origin: origin
        )
    }

    nonisolated private static func imageDimensions(at url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        else { return nil }
        return (width, height)
    }

    nonisolated private static func imageDimensions(from data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        else { return nil }
        return (width, height)
    }
}

// MARK: - API 模型

private struct CodexMarketPage: Decodable {
    let pets: [CodexMarketPet]
    let page: Int
    let pageSize: Int
    let total: Int
    let totalPages: Int
}

private struct CodexPetMetadata: Decodable {
    let id: String
    let displayName: String?
    let description: String?
    let spritesheetPath: String?

    private enum CodingKeys: String, CodingKey {
        case id, displayName, description, spritesheetPath
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        spritesheetPath = try container.decodeIfPresent(String.self, forKey: .spritesheetPath)
    }
}

// MARK: - Codex 帧缓存与空白帧分析

final class CodexPetFrameCache {
    static let shared = CodexPetFrameCache()

    private final class ImageBox {
        let image: CGImage

        init(_ image: CGImage) {
            self.image = image
        }
    }

    private let cache = NSCache<NSString, ImageBox>()
    private let trimCache = NSCache<NSString, NSValue>()
    private let trimmedFrameCache = NSCache<NSString, ImageBox>()

    private init() {
        cache.countLimit = 3
        cache.totalCostLimit = 24 * 1024 * 1024
        trimmedFrameCache.countLimit = 96
        trimmedFrameCache.totalCostLimit = 8 * 1024 * 1024
    }

    func sheetImage(for asset: CodexPetAsset) -> CGImage? {
        let key = asset.spritesheetURL.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached.image
        }
        guard let source = CGImageSourceCreateWithURL(asset.spritesheetURL as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let cost = image.width * image.height * 4
        cache.setObject(ImageBox(image), forKey: key, cost: cost)
        return image
    }

    func frame(for asset: CodexPetAsset, state: AgentPetState, index: Int) -> CGImage? {
        guard let sheet = sheetImage(for: asset) else { return nil }
        guard let rect = Self.frameRect(for: asset, state: state, index: index, sheet: sheet) else {
            return nil
        }
        return sheet.cropping(to: rect)
    }

    /// 返回裁掉整行动画透明边距后的帧；同一动作共用裁切框，避免逐帧抖动。
    func trimmedFrame(for asset: CodexPetAsset, state: AgentPetState, index: Int) -> CGImage? {
        guard let sheet = sheetImage(for: asset) else { return nil }
        let frameKey = "\(asset.spritesheetURL.path)#trim#\(state.rawValue)#\(index)#\(sheet.width)x\(sheet.height)" as NSString
        if let cached = trimmedFrameCache.object(forKey: frameKey) {
            return cached.image
        }
        let key = "\(asset.spritesheetURL.path)#\(state.rawValue)#\(sheet.width)x\(sheet.height)" as NSString
        let unitRect: CGRect
        if let cached = trimCache.object(forKey: key) {
            unitRect = cached.rectValue
        } else {
            unitRect = Self.visibleUnitRect(for: asset, state: state, sheet: sheet)
            trimCache.setObject(NSValue(rect: unitRect), forKey: key)
        }
        guard let raw = Self.frameRect(for: asset, state: state, index: index, sheet: sheet) else {
            return nil
        }
        let cropRect = CGRect(
            x: raw.minX + unitRect.minX * raw.width,
            y: raw.minY + unitRect.minY * raw.height,
            width: max(1, unitRect.width * raw.width),
            height: max(1, unitRect.height * raw.height)
        ).integral.intersection(raw)
        let cropped = (!cropRect.isNull && !cropRect.isEmpty)
            ? sheet.cropping(to: cropRect)
            : sheet.cropping(to: raw)
        if let cropped {
            trimmedFrameCache.setObject(
                ImageBox(cropped),
                forKey: frameKey,
                cost: cropped.width * cropped.height * 4
            )
        }
        return cropped
    }

    private static func frameRect(
        for asset: CodexPetAsset,
        state: AgentPetState,
        index: Int,
        sheet: CGImage
    ) -> CGRect? {
        let row = asset.row(for: state)
        let frameCount = asset.frameCount(for: state)
        let column = max(0, min(index, frameCount - 1)) % max(frameCount, 1)
        let width = CGFloat(sheet.width)
        let height = CGFloat(sheet.height)
        let columns = CGFloat(max(asset.columns, 1))
        let rows = CGFloat(max(asset.rows, 1))
        let x0 = floor(CGFloat(column) * width / columns)
        let x1 = floor(CGFloat(column + 1) * width / columns)
        let y0 = floor(CGFloat(row) * height / rows)
        let y1 = floor(CGFloat(row + 1) * height / rows)
        return CGRect(
            x: x0,
            y: y0,
            width: max(1, x1 - x0),
            height: max(1, y1 - y0)
        ).integral
    }

    /// 采样整行动画帧的可见像素并集，得到稳定的透明边裁切范围（单位坐标）。
    private static func visibleUnitRect(
        for asset: CodexPetAsset,
        state: AgentPetState,
        sheet: CGImage
    ) -> CGRect {
        let grid = 64
        var union = CGRect.null
        for index in 0..<asset.frameCount(for: state) {
            guard let rect = frameRect(for: asset, state: state, index: index, sheet: sheet),
                  let cell = sheet.cropping(to: rect) else { continue }
            var pixels = [UInt8](repeating: 0, count: grid * grid * 4)
            guard let context = CGContext(
                data: &pixels,
                width: grid,
                height: grid,
                bitsPerComponent: 8,
                bytesPerRow: grid * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            context.interpolationQuality = .low
            context.draw(cell, in: CGRect(x: 0, y: 0, width: grid, height: grid))
            var minX = grid
            var minY = grid
            var maxX = -1
            var maxY = -1
            for y in 0..<grid {
                for x in 0..<grid where pixels[(y * grid + x) * 4 + 3] > 8 {
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
            guard maxX >= minX, maxY >= minY else { continue }
            let visible = CGRect(
                x: CGFloat(minX) / CGFloat(grid),
                y: CGFloat(minY) / CGFloat(grid),
                width: CGFloat(maxX - minX + 1) / CGFloat(grid),
                height: CGFloat(maxY - minY + 1) / CGFloat(grid)
            )
            union = union.isNull ? visible : union.union(visible)
        }
        guard !union.isNull else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        // 外扩一个采样格，避免裁掉边缘抗锯齿像素。
        let pad = 1.0 / CGFloat(grid)
        return union.insetBy(dx: -pad, dy: -pad)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func invalidate(url: URL) {
        cache.removeObject(forKey: url.path as NSString)
        trimCache.removeAllObjects()
        trimmedFrameCache.removeAllObjects()
    }

    func invalidateAll() {
        cache.removeAllObjects()
        trimCache.removeAllObjects()
        trimmedFrameCache.removeAllObjects()
    }
}

private enum CodexPetFrameAnalyzer {
    static func frameCounts(for asset: CodexPetAsset) -> [Int] {
        var counts = Array(repeating: asset.columns, count: max(asset.rows, 1))
        for row in 0..<asset.rows {
            var lastVisible = -1
            for column in 0..<asset.columns {
                guard let frame = frame(at: row, column: column, asset: asset) else { continue }
                if hasVisiblePixels(frame) {
                    lastVisible = column
                }
            }
            if lastVisible >= 0 {
                counts[row] = lastVisible + 1
            }
        }
        return counts
    }

    private static func frame(at row: Int, column: Int, asset: CodexPetAsset) -> CGImage? {
        guard let sheet = CodexPetFrameCache.shared.sheetImage(for: asset) else { return nil }
        let width = CGFloat(sheet.width)
        let height = CGFloat(sheet.height)
        let columns = CGFloat(max(asset.columns, 1))
        let rows = CGFloat(max(asset.rows, 1))
        let x0 = floor(CGFloat(column) * width / columns)
        let x1 = floor(CGFloat(column + 1) * width / columns)
        let y0 = floor(CGFloat(row) * height / rows)
        let y1 = floor(CGFloat(row + 1) * height / rows)
        let rect = CGRect(
            x: x0,
            y: y0,
            width: max(1, x1 - x0),
            height: max(1, y1 - y0)
        ).integral
        return sheet.cropping(to: rect)
    }

    private static func hasVisiblePixels(_ image: CGImage) -> Bool {
        // 1×1 降采样只采样到角落透明像素，会把“完成/待机”等动作行误判为空；
        // 用固定小网格覆盖整帧再检查透明度，才能准确算出每行动画的真实帧数。
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return true }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        for index in stride(from: 3, to: pixels.count, by: 4) where pixels[index] > 16 {
            return true
        }
        return false
    }
}
