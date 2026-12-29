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
import Sparkle
import SwiftUI

/// 「关于」面板：展示应用名称、版本、作者与开源致谢，并提供更新检查与自动更新开关。
struct AboutSettings: View {
    @Default(.updateChannel) private var updateChannel

    private let updater = AppUpdater.updater

    /// 源码仓库地址，与 `git remote origin` 保持一致；改名或迁移仓库时只需改这一处。
    private let sourceRepositoryURL = URL(string: "https://github.com/iSaddam/Atoll")!

    private func highlightID(_ title: String) -> String {
        SettingsTab.about.highlightID(for: title)
    }

    private var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private var buildVersion: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    var body: some View {
        Form {
            headerSection
            updateSection
            creditsSection
        }
        .navigationTitle("About")
    }

    // MARK: - 应用信息

    private var headerSection: some View {
        Section {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 96, height: 96)
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 4)

                // 应用名、版本号与作者署名都是专有名词，不走本地化查找，避免被译成别的写法。
                Text(verbatim: "Atoll")
                    .font(.system(size: 22, weight: .semibold))

                Text("The notch, made useful.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Text(verbatim: "Version \(shortVersion) (\(buildVersion))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                HStack(spacing: 6) {
                    Text("Author")
                        .foregroundStyle(.secondary)
                    Text(verbatim: "iSaddam")
                        .textSelection(.enabled)
                }
                .font(.callout)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    // MARK: - 软件更新

    private var updateSection: some View {
        Section {
            LabeledContent("Update channel") {
                Picker("", selection: $updateChannel) {
                    ForEach(UpdateChannel.availableChannels) { channel in
                        Text(channel.displayName).tag(channel)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }

            CheckForUpdatesView(updater: updater)
                .settingsHighlight(id: highlightID("Check for Updates"))

            UpdaterToggleRows(updater: updater)
        } header: {
            Text("Software updates")
        } footer: {
            Text("Updates are downloaded from the channel you choose and installed after you confirm.")
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
                .font(.caption)
        }
    }

    // MARK: - 致谢与许可

    private var creditsSection: some View {
        Section {
            LabeledContent("License") {
                Text("GPL-3.0")
            }

            Link("Source code on GitHub", destination: sourceRepositoryURL)

            VStack(alignment: .leading, spacing: 6) {
                Text("Built on boring.notch")
                    .font(.body)
                Text("The original media player, AirDrop, shelf and calendar foundations come from the boring.notch project (GPL-3.0).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 6) {
                Text("Fingerprint Scan animation")
                    .font(.body)
                Text("The Fingerprint Scan animation is by Eddy Gann, used under the Lottie Simple License.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        } header: {
            Text("Credits")
        } footer: {
            Text("Atoll is not affiliated with Apple.")
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
                .font(.caption)
        }
    }
}
