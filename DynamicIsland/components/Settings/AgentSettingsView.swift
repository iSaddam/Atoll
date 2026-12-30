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

/// 本地 Agent 任务监控与 Codex 宠物设置。
struct AgentSettings: View {
    @Default(.enableAgentTaskMonitor) private var enableMonitoring
    @Default(.showAgentPetInClosedNotch) private var showInClosedNotch
    @Default(.agentDisplayMode) private var displayMode
    @Default(.agentCardVisibleRows) private var cardVisibleRows
    @Default(.disabledAgentKinds) private var disabledAgentKinds
    @Default(.agentPetAssignments) private var assignments
    @Default(.agentAccentColors) private var agentAccentColors
    @Default(.agentClosedNotchPetScale) private var closedNotchPetScale
    @Default(.agentClosedNotchTextSize) private var closedNotchTextSize
    @Default(.agentHoverPanelScale) private var hoverPanelScale
    @Default(.agentCompletionCheckScale) private var completionCheckScale
    @Default(.agentCompletionAnimation) private var completionAnimation
    @Default(.removedAgentKinds) private var removedAgentKinds
    @Default(.addedAgentKinds) private var addedAgentKinds

    @ObservedObject private var manager = AgentTaskManager.shared
    @ObservedObject private var liveMetrics = AgentLiveMetricsStore.shared
    @ObservedObject private var petStore = AgentPetStore.shared
    @Environment(\.openURL) private var openURL

    @State private var selectedAgent: AgentKind = .codex
    @State private var marketQuery = ""
    @State private var marketSort: CodexMarketSort = .newest
    @State private var didLoadMarket = false
    @State private var installError: String?
    @State private var installedKinds: Set<AgentKind> = []
    @State private var installedOtherNames: [String] = []

    private let marketSiteURL = URL(string: "https://codex-pets.net/")!

    private func highlightID(_ title: String) -> String {
        SettingsTab.agents.highlightID(for: title)
    }

    var body: some View {
        Form {
            monitoringSection
            closedNotchAppearanceSection
            localAgentsSection
            codexPetSection
            installedPetsSection
            marketSection
        }
        .navigationTitle("Agents")
        .task {
            petStore.reload()
            manager.refresh()
            refreshInstalledAgents()
            guard !didLoadMarket else { return }
            didLoadMarket = true
            await petStore.loadMarketPets(query: marketQuery, sort: marketSort, reset: true)
        }
        .alert(
            "Install Failed",
            isPresented: Binding(
                get: { installError != nil },
                set: { if !$0 { installError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { installError = nil }
        } message: {
            Text(installError ?? "")
        }
    }

    private var closedNotchAppearanceSection: some View {
        Section {
            AgentClosedNotchAppearancePreview(kind: selectedAgent)
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Closed notch pet size")
                    Spacer(minLength: 8)
                    Text(verbatim: "\(Int((closedNotchPetScale * 100).rounded()))%")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(value: $closedNotchPetScale, in: 0.55...1.0, step: 0.05)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Closed notch status text size")
                    Spacer(minLength: 8)
                    Text(verbatim: String(format: "%.1f pt", closedNotchTextSize))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(value: $closedNotchTextSize, in: 8...14, step: 0.5)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Hover task panel size")
                    Spacer(minLength: 8)
                    Text(verbatim: "\(Int((hoverPanelScale * 100).rounded()))%")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(value: $hoverPanelScale, in: 0.8...1.4, step: 0.05)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Completion check size")
                    Spacer(minLength: 8)
                    Text(verbatim: "\(Int((completionCheckScale * 100).rounded()))%")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(value: $completionCheckScale, in: 0.4...1.0, step: 0.05)
            }

            Picker("Completion animation", selection: $completionAnimation) {
                ForEach(AgentCompletionAnimation.allCases) { animation in
                    Text(animation.title).tag(animation)
                }
            }

            AgentCompletionAnimationPreview(kind: selectedAgent)

            Text("Sizes are limited so the pet, completion check, status and task text stay inside the notch and remain readable.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("Closed Notch Appearance")
        }
    }

    private var monitoringSection: some View {
        Section {
            Defaults.Toggle(key: .enableAgentTaskMonitor) {
                Text("Enable local agent monitoring")
            }
            .settingsHighlight(id: highlightID("Enable local agent monitoring"))

            Defaults.Toggle(key: .showAgentPetInClosedNotch) {
                Text("Show pet in closed notch")
            }
            .disabled(!enableMonitoring)
            .settingsHighlight(id: highlightID("Show pet in closed notch"))

            Picker("Multiple active agents", selection: $displayMode) {
                ForEach(AgentDisplayMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .disabled(!enableMonitoring)
            .settingsHighlight(id: highlightID("Multiple active agents"))

            VStack(alignment: .leading, spacing: 6) {
                Text("Agent card rows")
                    .font(.system(size: 12.5, weight: .medium))
                Picker("Agent card rows", selection: $cardVisibleRows) {
                    ForEach(agentCardRowRange, id: \.self) { count in
                        Text(verbatim: "\(count) \(String(localized: "rows"))").tag(count)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            .disabled(!enableMonitoring)
            .settingsHighlight(id: highlightID("Agent card rows"))

            Text("Choose how many tasks to show per agent on the Agent card. The notch height follows this setting.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("Process activity and task titles are read locally on this Mac. Nothing is uploaded.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("Monitoring")
        }
    }

    private var localAgentsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                if visibleAgentKinds.isEmpty {
                    Text("No local agents detected. Use Add Agent to show one manually.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(visibleAgentKinds) { kind in
                        agentRow(for: kind)
                    }
                }

                HStack(spacing: 8) {
                    Menu {
                        ForEach(addableAgentKinds) { kind in
                            Button {
                                addAgent(kind)
                            } label: {
                                Text(verbatim: addAgentLabel(for: kind))
                            }
                        }
                        if addableAgentKinds.isEmpty {
                            Text("All agents are already shown")
                        }
                        Divider()
                        Button {
                            refreshInstalledAgents()
                        } label: {
                            Label("Rescan Installed Agents", systemImage: "arrow.clockwise")
                        }
                    } label: {
                        Label("Add Agent", systemImage: "plus.circle")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Spacer(minLength: 4)

                    Button {
                        refreshInstalledAgents()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .help(Text("Rescan Installed Agents"))
                    .accessibilityLabel(Text("Rescan Installed Agents"))
                }
            }
        } header: {
            Text("Local Agents")
        }
    }

    private var visibleAgentKinds: [AgentKind] {
        let removed = Set(removedAgentKinds)
        let added = Set(addedAgentKinds)
        return AgentKind.allCases.filter { kind in
            if removed.contains(kind.rawValue) { return false }
            if added.contains(kind.rawValue) { return true }
            return installedKinds.contains(kind)
        }
    }

    private var addableAgentKinds: [AgentKind] {
        AgentKind.allCases.filter { !visibleAgentKinds.contains($0) }
    }

    private func addAgentLabel(for kind: AgentKind) -> String {
        kind.displayName
    }

    private func refreshInstalledAgents() {
        let snapshot = AgentInstallationDetector.detect()
        installedKinds = snapshot.installedKinds
        installedOtherNames = snapshot.otherAgentNames
        if !visibleAgentKinds.contains(selectedAgent), let first = visibleAgentKinds.first {
            selectedAgent = first
        }
    }

    private func addAgent(_ kind: AgentKind) {
        removedAgentKinds.removeAll { $0 == kind.rawValue }
        var added = Set(addedAgentKinds)
        added.insert(kind.rawValue)
        addedAgentKinds = Array(added)
        var disabled = Set(disabledAgentKinds)
        disabled.remove(kind.rawValue)
        disabledAgentKinds = Array(disabled)
        selectedAgent = kind
    }

    private func removeAgent(_ kind: AgentKind) {
        var added = Set(addedAgentKinds)
        added.remove(kind.rawValue)
        addedAgentKinds = Array(added)
        var removed = Set(removedAgentKinds)
        removed.insert(kind.rawValue)
        removedAgentKinds = Array(removed)
        var disabled = Set(disabledAgentKinds)
        disabled.insert(kind.rawValue)
        disabledAgentKinds = Array(disabled)
        if selectedAgent == kind, let first = visibleAgentKinds.first {
            selectedAgent = first
        }
    }

    private var codexPetSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    Group {
                        if let asset = petStore.selectedCodexPet {
                            CodexPetAssetPreviewView(asset: asset, size: 56)
                        } else if petStore.isLoadingSelectedBuiltInPet {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "pawprint.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(.secondary.opacity(0.5))
                        }
                    }
                    .frame(width: 64, height: 64)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.secondary.opacity(0.07))
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        if let asset = petStore.selectedCodexPet {
                            Text(asset.displayName)
                                .font(.system(size: 13, weight: .semibold))
                            if let description = asset.description, !description.isEmpty {
                                Text(description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        } else if petStore.isLoadingSelectedBuiltInPet {
                            Text("Downloading Codex pet…")
                                .font(.system(size: 12.5, weight: .semibold))
                        } else if let error = petStore.selectedBuiltInPetError {
                            Text("Codex pet unavailable")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        } else {
                            Text("No Codex pet selected")
                                .font(.system(size: 12.5, weight: .semibold))
                        }

                        Text("Atoll follows the avatar selected in Codex. Open codex-pets.net to browse more pets.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 8) {
                    Button("Open codex-pets.net") {
                        openURL(marketSiteURL)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Refresh") {
                        petStore.refresh()
                        manager.refresh()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.vertical, 2)
            .settingsHighlight(id: highlightID("Codex Pet"))
        } header: {
            Text("Codex Pet")
        }
    }

    private var installedPetsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Assigning pet to")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(selectedAgent.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    Spacer(minLength: 8)
                    Text("~/.codex/pets")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                if petStore.codexPets.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No pets installed in ~/.codex/pets")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Install pets from codex-pets.net to use them here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)
                        ],
                        spacing: 10
                    ) {
                        followCodexCard
                        ForEach(petStore.codexPets) { asset in
                            installedPetCard(asset)
                        }
                    }
                }
            }
            .padding(.vertical, 2)
            .settingsHighlight(id: highlightID("Installed Pets"))
        } header: {
            Text("Installed Pets")
        }
    }

    private var marketSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextField("Search pets", text: $marketQuery)
                            .textFieldStyle(.plain)
                            .onSubmit {
                                reloadMarket()
                            }
                        if !marketQuery.isEmpty {
                            Button {
                                marketQuery = ""
                                reloadMarket()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.secondary.opacity(0.08))
                    )

                    Picker("Sort", selection: $marketSort) {
                        ForEach(CodexMarketSort.allCases) { sort in
                            Text(sort.title).tag(sort)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 86)
                    .onChange(of: marketSort) { _, _ in
                        reloadMarket()
                    }

                    Button {
                        reloadMarket()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel(Text("Refresh"))
                }

                if let marketError = petStore.marketError {
                    Text(marketError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                if petStore.isLoadingMarketPets && petStore.marketPets.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Loading…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
                } else if petStore.marketPets.isEmpty && petStore.marketError == nil {
                    Text("No pets found")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(petStore.marketPets) { pet in
                            marketPetRow(pet)
                        }
                    }
                }

                if petStore.isLoadingMoreMarketPets {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else if petStore.marketPage < petStore.marketTotalPages,
                          !petStore.marketPets.isEmpty {
                    Button("Load More") {
                        Task {
                            await petStore.loadMarketPets(
                                query: marketQuery,
                                sort: marketSort,
                                reset: false
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(.vertical, 2)
            .settingsHighlight(id: highlightID("Browse codex-pets.net"))
        } header: {
            Text("Browse codex-pets.net")
        }
    }

    private func agentRow(for kind: AgentKind) -> some View {
        let isSelected = selectedAgent == kind
        let isAgentEnabled = !disabledAgentKinds.contains(kind.rawValue)
        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(agentTint(for: kind).opacity(0.16))
                Image(systemName: kind.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(agentTint(for: kind))
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(kind.displayName)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(statusText(for: kind, isAgentEnabled: isAgentEnabled))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            ColorPicker("", selection: agentAccentBinding(for: kind), supportsOpacity: false)
                .labelsHidden()
                .frame(width: 26)
                .help(Text("Accent color"))
                .accessibilityLabel(Text(verbatim: "\(kind.displayName) \(String(localized: "Accent color"))"))

            Menu {
                Button("Follow Codex pet") {
                    assignments[kind.rawValue] = AgentPetSelection.followCodex
                }
                Divider()
                ForEach(petStore.codexPets) { asset in
                    Button(asset.displayName) {
                        assignments[kind.rawValue] = asset.id
                    }
                }
                if petStore.codexPets.isEmpty {
                    Text("No pets installed")
                }
            } label: {
                HStack(spacing: 4) {
                    Text(currentPetLabel(for: kind))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                .font(.system(size: 10.5, weight: .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color.secondary.opacity(0.12))
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Toggle("", isOn: agentEnabledBinding(for: kind))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!enableMonitoring)
                .accessibilityLabel(Text(verbatim: "\(kind.displayName) \(String(localized: "Enabled"))"))

            Button {
                removeAgent(kind)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help(Text("Remove from Local Agents"))
            .accessibilityLabel(Text(verbatim: "\(kind.displayName) \(String(localized: "Remove"))"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor.opacity(0.45) : Color.clear,
                    lineWidth: 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            selectedAgent = kind
        }
    }

    private var followCodexCard: some View {
        let isSelected = effectivePetID(for: selectedAgent) == AgentPetSelection.followCodex
        return Button {
            assignments[selectedAgent.rawValue] = AgentPetSelection.followCodex
        } label: {
            HStack(spacing: 8) {
                Group {
                    if let asset = petStore.selectedCodexPet {
                        CodexPetAssetPreviewView(asset: asset, size: 40)
                    } else {
                        Image(systemName: "pawprint.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.secondary.opacity(0.5))
                    }
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Follow Codex pet")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Text(petStore.selectedCodexPet?.displayName ?? String(localized: "Codex built-in"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func installedPetCard(_ asset: CodexPetAsset) -> some View {
        let isSelected = effectivePetID(for: selectedAgent) == asset.id
        return Button {
            assignments[selectedAgent.rawValue] = asset.id
        } label: {
            HStack(spacing: 8) {
                CodexPetAssetPreviewView(asset: asset, size: 40)
                    .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text(asset.displayName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Text(asset.isBuiltIn ? String(localized: "Built-in") : String(localized: "Installed"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func marketPetRow(_ pet: CodexMarketPet) -> some View {
        HStack(alignment: .center, spacing: 10) {
            RemotePetPreviewView(url: pet.previewURL, size: 52)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.secondary.opacity(0.06))
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(pet.displayName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Text(pet.ownerName.isEmpty ? "codex-pets.net" : "@\(pet.ownerName)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !pet.summary.isEmpty {
                    Text(pet.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 6)
            marketActionButton(for: pet)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.secondary.opacity(0.05))
        )
    }

    @ViewBuilder
    private func marketActionButton(for pet: CodexMarketPet) -> some View {
        if petStore.installingPetIDs.contains(pet.id) {
            ProgressView()
                .controlSize(.small)
                .frame(width: 54)
        } else if petStore.isMarketPetInstalled(pet) {
            if effectivePetID(for: selectedAgent) == pet.id {
                Text("In Use")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 54)
            } else {
                Button("Use") {
                    assignments[selectedAgent.rawValue] = pet.id
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        } else {
            Button("Install") {
                installMarketPet(pet)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    private func reloadMarket() {
        Task {
            await petStore.loadMarketPets(query: marketQuery, sort: marketSort, reset: true)
        }
    }

    private func installMarketPet(_ pet: CodexMarketPet) {
        installError = nil
        Task { @MainActor in
            do {
                try await petStore.installMarketPet(pet)
            } catch {
                installError = error.localizedDescription
            }
        }
    }

    private func effectivePetID(for kind: AgentKind) -> String {
        let assigned = petStore.assignment(for: kind, assignments: assignments)
        if assigned == AgentPetSelection.followCodex {
            return AgentPetSelection.followCodex
        }
        if petStore.codexPets.contains(where: { $0.id == assigned }) {
            return assigned
        }
        return AgentPetSelection.followCodex
    }

    private func agentTint(for kind: AgentKind) -> Color {
        kind.accentColor
    }

    private func agentAccentBinding(for kind: AgentKind) -> Binding<Color> {
        Binding(
            get: { kind.accentColor },
            set: { newColor in
                var updated = agentAccentColors
                if let hex = newColor.agentHexString {
                    updated[kind.rawValue] = hex
                    agentAccentColors = updated
                }
            }
        )
    }

    private func currentPetLabel(for kind: AgentKind) -> String {
        let petID = effectivePetID(for: kind)
        if petID == AgentPetSelection.followCodex {
            if let asset = petStore.selectedCodexPet {
                return asset.displayName
            }
            if petStore.isLoadingSelectedBuiltInPet {
                return String(localized: "Codex built-in")
            }
            return String(localized: "Follow Codex pet")
        }
        return petStore.codexPets.first { $0.id == petID }?.displayName ?? petID
    }

    private func statusText(for kind: AgentKind, isAgentEnabled: Bool) -> String {
        let isInstalled = kind == .other ? !installedOtherNames.isEmpty : installedKinds.contains(kind)
        if !isInstalled {
            return String(localized: "Not installed")
        }
        guard enableMonitoring else { return String(localized: "Monitoring is off") }
        guard isAgentEnabled else { return String(localized: "Monitoring disabled") }
        if let snapshot = manager.snapshot(for: kind), snapshot.state != .idle {
            let processCount = liveMetrics.metrics(for: kind).processCount
            let processText = processCount > 0
                ? " · \(processCount) \(String(localized: "processes"))"
                : ""
            return snapshot.state.title + processText
        }
        if kind == .other {
            return installedOtherNames.isEmpty
                ? String(localized: "Not running")
                : "\(String(localized: "Installed")) · \(installedOtherNames.joined(separator: " · "))"
        }
        return String(localized: "Not running")
    }

    private func agentEnabledBinding(for kind: AgentKind) -> Binding<Bool> {
        Binding(
            get: { !disabledAgentKinds.contains(kind.rawValue) },
            set: { isEnabled in
                var updated = Set(disabledAgentKinds)
                if isEnabled {
                    updated.remove(kind.rawValue)
                } else {
                    updated.insert(kind.rawValue)
                }
                disabledAgentKinds = Array(updated)
            }
        )
    }
}
