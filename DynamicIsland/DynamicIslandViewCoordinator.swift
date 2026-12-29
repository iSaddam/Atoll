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
import Defaults
import SwiftUI

enum SneakContentType: Equatable {
    case brightness
    case volume
    case backlight
    case music
    case mic
    case battery
    case download
    case reminder
    case recording
    case doNotDisturb
    case bluetoothAudio
    case privacy
    case lockScreen
    case capsLock
}

extension SneakContentType {
    static func == (lhs: SneakContentType, rhs: SneakContentType) -> Bool {
        switch (lhs, rhs) {
        case (.brightness, .brightness),
             (.volume, .volume),
             (.backlight, .backlight),
             (.music, .music),
             (.mic, .mic),
             (.battery, .battery),
             (.download, .download),
             (.reminder, .reminder),
             (.recording, .recording),
             (.doNotDisturb, .doNotDisturb),
             (.bluetoothAudio, .bluetoothAudio),
             (.privacy, .privacy),
             (.lockScreen, .lockScreen),
             (.capsLock, .capsLock):
            return true
        default:
            return false
        }
    }
}

struct sneakPeek {
    var show: Bool = false
    var type: SneakContentType = .music
    var value: CGFloat = 0
    var icon: String = ""
    var title: String = ""
    var subtitle: String = ""
    var accentColor: Color?
    var styleOverride: SneakPeekStyle? = nil
    var targetScreenName: String? = nil
}

struct ExpandedItem {
    var show: Bool = false
    var type: SneakContentType = .battery
    var value: CGFloat = 0
    var autoHideDuration: TimeInterval? = nil
}

@MainActor
class DynamicIslandViewCoordinator: ObservableObject {
    static let shared = DynamicIslandViewCoordinator()
    private var cancellables = Set<AnyCancellable>()
    private var hoverOpenSuppressedUntil: Date = .distantPast
    
    private static let tabOrder: [NotchViews] = [.home]
    
    /// Direction of the most recent tab switch (true = forward/right, false = backward/left)
    @Published var tabSwitchForward: Bool = true
    
    @Published var currentView: NotchViews = .home {
        didSet {
            if Defaults[.enableMinimalisticUI] && currentView != .home {
                currentView = .home
                return
            }
            // Track direction before SwiftUI re-renders
            let oldIdx = Self.tabOrder.firstIndex(of: oldValue) ?? 0
            let newIdx = Self.tabOrder.firstIndex(of: currentView) ?? 0
            tabSwitchForward = newIdx >= oldIdx
        }
    }
    
    @AppStorage("firstLaunch") var firstLaunch: Bool = true
    @AppStorage("musicLiveActivityEnabled") var musicLiveActivityEnabled: Bool = true
    
    @AppStorage("alwaysShowTabs") var alwaysShowTabs: Bool = true {
        didSet {
            if !alwaysShowTabs {
                // Remembered and fixed tabs both need the tab bar.
                if selectedOpenDestination != .automatic {
                    notchOpenDestination = NotchOpenDestination.automatic.rawValue
                }
                openLastTabByDefault = false
                currentView = .home
            }
        }
    }
    
    @AppStorage("openLastTabByDefault") var openLastTabByDefault: Bool = false {
        didSet {
            if openLastTabByDefault {
                alwaysShowTabs = true
            }
        }
    }
    
    @AppStorage("notchOpenDestination") var notchOpenDestination: String = ""

    var selectedOpenDestination: NotchOpenDestination {
        NotchOpenDestination.selected(notchOpenDestination, rememberLast: openLastTabByDefault)
    }

    func setOpenDestination(_ destination: NotchOpenDestination) {
        notchOpenDestination = destination.rawValue
        openLastTabByDefault = destination == .lastUsed
    }

    var availableStandardTabs: [NotchOpenDestination] {
        StandardNotchTabAvailability(
            home: Defaults[.enableMinimalisticUI]
                || Defaults[.showStandardMediaControls]
                || homeWidgetsEnabled()
                || Defaults[.showMirror]
        ).available
    }

    func selectOpenDestination() {
        guard !Defaults[.enableMinimalisticUI] else { currentView = .home; return }
        let destination = selectedOpenDestination
        guard destination.isFixed else { return }
        guard let tab = destination.resolved(available: availableStandardTabs) else {
            currentView = .home
            return
        }
        switch tab {
        case .home: currentView = .home
        case .automatic, .lastUsed: break
        }
    }

    @AppStorage("hudReplacement") var hudReplacement: Bool = true
    
    @AppStorage("preferred_screen_name") var preferredScreen = NSScreen.main?.localizedName ?? "Unknown" {
        didSet {
            selectedScreen = preferredScreen
            NotificationCenter.default.post(name: Notification.Name.selectedScreenChanged, object: nil)
        }
    }

    /// UUID of the preferred display (`CGDisplayCreateUUIDFromDisplayID`). Unlike
    /// `preferredScreen` (the display's localized name), it tells identical monitors
    /// apart, and unlike a `CGDirectDisplayID` it is stable across reconnects and
    /// reboots. Empty means "not set" (legacy installs only stored the name).
    @AppStorage(NSScreen.preferredDisplayUUIDDefaultsKey) var preferredScreenUUID: String = "" {
        didSet {
            NotificationCenter.default.post(name: Notification.Name.selectedScreenChanged, object: nil)
        }
    }

    @Published var selectedScreen: String = NSScreen.main?.localizedName ?? "Unknown"

    /// The display the user picked in Settings, matched by its stable UUID so
    /// identical monitors (which share a localized name) can be told apart. Falls
    /// back to the stored name when no UUID is stored or that display isn't connected.
    func preferredNSScreen() -> NSScreen? {
        if !preferredScreenUUID.isEmpty,
           let match = NSScreen.screens.first(where: { $0.displayUUID == preferredScreenUUID }) {
            return match
        }
        return NSScreen.screens.first(where: { $0.localizedName == preferredScreen })
    }

    /// Legacy installs only stored the preferred display's name; backfill its UUID.
    private func migratePreferredScreenUUIDIfNeeded() {
        guard preferredScreenUUID.isEmpty,
              let uuid = NSScreen.screens.first(where: { $0.localizedName == preferredScreen })?.displayUUID
        else { return }
        preferredScreenUUID = uuid
    }

    @Published var optionKeyPressed: Bool = true
    
    private init() {
        // 上一版把首页内容改成单选项 homeContent；这里迁移成可同时启用的开关。
        // 迁移活动监视器时保留日历，避免用户升级后再次丢失日历入口。
        if UserDefaults.standard.object(forKey: "showActivityMonitor") == nil,
           let legacyRaw = UserDefaults.standard.string(forKey: "homeContent") {
            // Defaults 对 Codable 枚举存的是 JSON 字符串（带引号），这里兼容两种写法。
            let legacyHomeContent = legacyRaw.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            switch legacyHomeContent {
            case "calendar":
                Defaults[.showCalendar] = true
                Defaults[.showActivityMonitor] = false
                Defaults[.selectedHomeWidget] = .calendar
            case "activityMonitor":
                Defaults[.showCalendar] = true
                Defaults[.showActivityMonitor] = true
                Defaults[.selectedHomeWidget] = .activityMonitor
            case "none":
                Defaults[.showCalendar] = false
                Defaults[.showActivityMonitor] = false
            default:
                break
            }
            UserDefaults.standard.removeObject(forKey: "homeContent")
        }

        selectedScreen = preferredScreen
        migratePreferredScreenUUIDIfNeeded()
        Defaults.publisher(.enableMinimalisticUI)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in
                self?.handleMinimalisticModeChange(change.newValue)
            }
            .store(in: &cancellables)

        // Observe all tab-affecting settings to enforce minimum notch width
        Publishers.MergeMany(
            Defaults.publisher(.showStandardMediaControls).map { _ in () }.eraseToAnyPublisher(),
            Defaults.publisher(.showCalendar).map { _ in () }.eraseToAnyPublisher(),
            Defaults.publisher(.showActivityMonitor).map { _ in () }.eraseToAnyPublisher(),
            Defaults.publisher(.showAgentActivity).map { _ in () }.eraseToAnyPublisher(),
            Defaults.publisher(.showMirror).map { _ in () }.eraseToAnyPublisher(),
            Defaults.publisher(.enableMinimalisticUI).map { _ in () }.eraseToAnyPublisher()
        )
        .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
        .sink { _ in
            enforceMinimumNotchWidth()
        }
        .store(in: &cancellables)

        // Enforce minimum width on launch for existing configurations
        enforceMinimumNotchWidth()
    }

    var isHoverOpenSuppressed: Bool {
        Date() < hoverOpenSuppressedUntil
    }

    func suppressHoverOpen(for duration: TimeInterval = 0.35) {
        hoverOpenSuppressedUntil = Date().addingTimeInterval(max(0, duration))
    }

    private func handleMinimalisticModeChange(_ isEnabled: Bool) {
        guard isEnabled else { return }
        if currentView != .home {
            withAnimation(.smooth) {
                currentView = .home
            }
        }
    }

    func toggleSneakPeek(
        status: Bool,
        type: SneakContentType,
        duration: TimeInterval = 1.5,
        value: CGFloat = 0,
        icon: String = "",
        title: String = "",
        subtitle: String = "",
        accentColor: Color? = nil,
        styleOverride: SneakPeekStyle? = nil,
        onScreen targetScreen: NSScreen? = nil
    ) {
        let resolvedDuration: TimeInterval
        switch type {
        case .reminder:
            resolvedDuration = Defaults[.reminderSneakPeekDuration]
        default:
            resolvedDuration = duration
        }
        sneakPeekDuration = resolvedDuration
        let bypassedTypes: [SneakContentType] = [.music, .reminder, .bluetoothAudio]

        if !bypassedTypes.contains(type) && !Defaults[.enableSystemHUD] {
            return
        }
        DispatchQueue.main.async {
            // Guard against redundant hide
            if !status && !self.sneakPeek.show {
                return
            }

            // If already showing the exact same sneak peek, just renew the timer without re-animating
            let current = self.sneakPeek
            if status && current.show
                && current.type == type
                && current.icon == icon
                && abs(current.value - value) < 0.01
                && current.title == title
                && current.subtitle == subtitle
                && current.accentColor == accentColor
                && current.styleOverride == styleOverride
                && current.targetScreenName == targetScreen?.localizedName {
                self.scheduleSneakPeekHide(after: self.sneakPeekDuration)
                return
            }

            // Single write so `sneakPeek.didSet` (which schedules the auto-hide)
            // fires once, not once per field — the per-field writes raced the hide
            // Task and could wedge `show == true` with no pending hide.
            var updated = self.sneakPeek
            updated.show = status
            updated.type = type
            updated.value = value
            updated.icon = icon
            updated.title = title
            updated.subtitle = subtitle
            updated.accentColor = accentColor
            updated.styleOverride = styleOverride
            updated.targetScreenName = targetScreen?.localizedName
            withAnimation(.smooth(duration: 0.3)) {
                self.sneakPeek = updated
            }
        }
    }
    
    private var sneakPeekDuration: TimeInterval = 1.5
    private var sneakPeekTask: Task<Void, Never>?

    // Helper function to manage sneakPeek timer using Swift Concurrency
    private func scheduleSneakPeekHide(after duration: TimeInterval) {
        sneakPeekTask?.cancel()
        
        // Don't schedule auto-hide if duration is infinite (for persistent indicators like Caps Lock)
        guard duration.isFinite else { return }

        sneakPeekTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self = self, !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation {
                    // Hide the sneak peek with the correct type that was showing
                    self.toggleSneakPeek(status: false, type: self.sneakPeek.type)
                    self.sneakPeekDuration = 1.5
                }
            }
        }
    }
    
    @Published var sneakPeek: sneakPeek = .init() {
        didSet {
            if sneakPeek.show {
                scheduleSneakPeekHide(after: sneakPeekDuration)
            } else {
                sneakPeekTask?.cancel()
            }
        }
    }
    
    func toggleExpandingView(
        status: Bool,
        type: SneakContentType,
        value: CGFloat = 0,
        autoHideDuration: TimeInterval? = nil
    ) {
        Task { @MainActor in
            withAnimation(.smooth) {
                self.expandingView.show = status
                self.expandingView.type = type
                self.expandingView.value = value
                self.expandingView.autoHideDuration = autoHideDuration
            }
        }
    }

    private var expandingViewTask: Task<Void, Never>?
    
    @Published var expandingView: ExpandedItem = .init() {
        didSet {
            if expandingView.show {
                expandingViewTask?.cancel()
                // Only auto-hide for battery, not for downloads (DownloadManager handles that)
                if expandingView.type != .download {
                    let duration = expandingView.autoHideDuration ?? 3
                    expandingViewTask = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(duration))
                        guard let self = self, !Task.isCancelled else { return }
                        self.toggleExpandingView(status: false, type: .battery)
                    }
                }
            } else {
                expandingViewTask?.cancel()
            }
        }
    }

    
    func showEmpty() {
        currentView = .home
    }
    
}
