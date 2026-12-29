//
//  GeneralSettingsView.swift
//  DynamicIsland
//
//  Split from SettingsView.swift for maintainability.
//
import AppKit
import AVFoundation
import Combine
import Defaults
import EventKit
import KeyboardShortcuts
import LaunchAtLogin
import LottieUI
import SwiftUI
import SwiftUIIntrospect
import UniformTypeIdentifiers

struct GeneralSettings: View {
    @State private var screens: [(uuid: String, label: String)] = NSScreen.displayPickerItems()
    @EnvironmentObject var vm: DynamicIslandViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var coordinator = DynamicIslandViewCoordinator.shared
    @Default(.mirrorShape) var mirrorShape
    @Default(.showEmojis) var showEmojis
    @Default(.gestureSensitivity) var gestureSensitivity
    @Default(.minimumHoverDuration) var minimumHoverDuration
    @Default(.notchAnimationSpeed) var notchAnimationSpeed
    @Default(.nonNotchHeight) var nonNotchHeight
    @Default(.nonNotchHeightMode) var nonNotchHeightMode
    @Default(.notchHeight) var notchHeight
    @Default(.closedNotchWidth) var closedNotchWidth
    @Default(.customizePhysicalNotchWidth) var customizePhysicalNotchWidth
    @Default(.notchHeightMode) var notchHeightMode
    @Default(.showOnAllDisplays) var showOnAllDisplays
    @Default(.automaticallySwitchDisplay) var automaticallySwitchDisplay
    @Default(.enableGestures) var enableGestures
    @Default(.openNotchOnHover) var openNotchOnHover
    @Default(.enableMinimalisticUI) var enableMinimalisticUI
    @Default(.showBatteryIndicator) var showBatteryIndicator
    @Default(.showMinimalisticBatteryIndicator) var showMinimalisticBatteryIndicator
    @Default(.showKeyboardCleaningIcon) var showKeyboardCleaningIcon
    @Default(.enableHorizontalMusicGestures) var enableHorizontalMusicGestures
    @Default(.musicGestureBehavior) var musicGestureBehavior
    @Default(.reverseSwipeGestures) var reverseSwipeGestures
    @Default(.reverseScrollGestures) var reverseScrollGestures
    @Default(.externalDisplayStyle) var externalDisplayStyle
    @Default(.dynamicIslandTopMargin) var dynamicIslandTopMargin
    @Default(.hideNonNotchUntilHover) var hideNonNotchUntilHover
    @Default(.enableCaffeinate) var enableCaffeinate
    @Default(.caffeinateDefaultDuration) var caffeinateDefaultDuration

    private func highlightID(_ title: String) -> String {
        SettingsTab.general.highlightID(for: title)
    }

    /// Bridges the picker to the coordinator: persists the stable display UUID and
    /// keeps the legacy display-name preference in sync for downstream consumers.
    private var preferredDisplayBinding: Binding<String> {
        Binding(
            get: { coordinator.preferredNSScreen()?.displayUUID ?? coordinator.preferredScreenUUID },
            set: { newUUID in
                coordinator.preferredScreenUUID = newUUID
                if let screen = NSScreen.screens.first(where: { $0.displayUUID == newUUID }) {
                    coordinator.preferredScreen = screen.localizedName
                }
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .menubarIcon) {
                    Text("Menubar icon")
                }
                .settingsHighlight(id: highlightID("Menubar icon"))
                LaunchAtLogin.Toggle {
                    Text("Launch at login")
                }
                .settingsHighlight(id: highlightID("Launch at login"))
                Defaults.Toggle(key: .showOnAllDisplays) {
                    Text("Show on all displays")
                }
                .onChange(of: showOnAllDisplays) {
                    NotificationCenter.default.post(name: Notification.Name.showOnAllDisplaysChanged, object: nil)
                }
                .settingsHighlight(id: highlightID("Show on all displays"))
                Picker("Show on a specific display", selection: preferredDisplayBinding) {
                    ForEach(screens, id: \.uuid) { screen in
                        Text(screen.label).tag(screen.uuid)
                    }
                }
                .onChange(of: NSScreen.screens) {
                    screens = NSScreen.displayPickerItems()
                }
                .disabled(showOnAllDisplays)
                .settingsHighlight(id: highlightID("Show on a specific display"))
                Defaults.Toggle(key: .automaticallySwitchDisplay) {
                    Text("Automatically switch displays")
                }
                .onChange(of: automaticallySwitchDisplay) {
                    NotificationCenter.default.post(name: Notification.Name.automaticallySwitchDisplayChanged, object: nil)
                }
                .disabled(showOnAllDisplays)
                .settingsHighlight(id: highlightID("Automatically switch displays"))
                Defaults.Toggle(key: .hideDynamicIslandFromScreenCapture) {
                    Text("Hide Dynamic Island during screenshots & recordings")
                }
                .settingsHighlight(id: highlightID("Hide Dynamic Island during screenshots & recordings"))
            } header: {
                Text("System features")
            }

            Section {
                Defaults.Toggle(key: .enableMinimalisticUI) {
                    Text("Enable Minimalistic UI")
                }
                .onChange(of: enableMinimalisticUI) { _, newValue in
                    if newValue {
                        // Auto-enable simpler animation mode
                        Defaults[.useModernCloseAnimation] = true
                    }
                }
                .settingsHighlight(id: highlightID("Enable Minimalistic UI"))

                // Only applies to the minimalistic layout; the standard notch uses
                // "Show battery indicator" in Battery settings (#930).
                if enableMinimalisticUI {
                    Defaults.Toggle(key: .showMinimalisticBatteryIndicator) {
                        Text("Show battery in Minimalistic UI")
                    }
                    .settingsHighlight(id: highlightID("Show battery indicator in Minimalistic UI"))
                }
            } header: {
                Text("UI mode")
            } footer: {
                Text("Minimalistic mode focuses on media controls and system HUDs, hiding all extra features for a clean, focused experience. Automatically enables simpler animations.")
            }

            NotchBehaviour()

            Section {
                Picker(selection: $notchHeightMode, label:
                        Text("Notch display height")) {
                    Text("Match real notch size")
                        .tag(WindowHeightMode.matchRealNotchSize)
                    Text("Match menubar height")
                        .tag(WindowHeightMode.matchMenuBar)
                    Text("Custom height")
                        .tag(WindowHeightMode.custom)
                }
                        .onChange(of: notchHeightMode) {
                            switch notchHeightMode {
                            case .matchRealNotchSize:
                                notchHeight = 38
                            case .matchMenuBar:
                                notchHeight = 44
                            case .custom:
                                notchHeight = 38
                            }
                            NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
                        }
                        .settingsHighlight(id: highlightID("Notch display height"))
                if notchHeightMode == .custom {
                    Slider(value: $notchHeight, in: 15...45, step: 1) {
                        Text("Custom notch size - \(notchHeight, specifier: "%.0f")")
                    }
                    .onChange(of: notchHeight) {
                        NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
                    }
                }
                Picker("Non-notch display height", selection: $nonNotchHeightMode) {
                    Text("Match menubar height")
                        .tag(WindowHeightMode.matchMenuBar)
                    Text("Match real notch size")
                        .tag(WindowHeightMode.matchRealNotchSize)
                    Text("Custom height")
                        .tag(WindowHeightMode.custom)
                }
                .onChange(of: nonNotchHeightMode) {
                    switch nonNotchHeightMode {
                    case .matchMenuBar:
                        nonNotchHeight = 24
                    case .matchRealNotchSize:
                        nonNotchHeight = 32
                    case .custom:
                        nonNotchHeight = 32
                    }
                    NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
                }
                if nonNotchHeightMode == .custom {
                    Slider(value: $nonNotchHeight, in: 0...40, step: 1) {
                        Text("Custom notch size - \(nonNotchHeight, specifier: "%.0f")")
                    }
                    .onChange(of: nonNotchHeight) {
                        NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
                    }
                }
            } header: {
                Text("Notch height")
            }

            gestureControls()

            Section {
                Defaults.Toggle(key: .enableCaffeinate) {
                    Text("Enable Keep Awake")
                }
                .settingsHighlight(id: highlightID("Enable Keep Awake"))

                Defaults.Toggle(key: .showCaffeinateIcon) {
                    Text("Show Keep Awake icon in the notch")
                }
                .disabled(!enableCaffeinate)
                .settingsHighlight(id: highlightID("Show Keep Awake icon in the notch"))

                Picker("Default duration", selection: $caffeinateDefaultDuration) {
                    ForEach(CaffeinateDuration.allCases) { duration in
                        Text(duration.displayName).tag(duration)
                    }
                }
                .disabled(!enableCaffeinate)
                .settingsHighlight(id: highlightID("Default duration"))

                Defaults.Toggle(key: .caffeinateKeepsDisplayAwake) {
                    Text("Also keep the display awake")
                }
                .disabled(!enableCaffeinate)
                .settingsHighlight(id: highlightID("Also keep the display awake"))
            } header: {
                Text("Keep Awake")
            } footer: {
                Text("Holds a power assertion so the Mac will not sleep, the way the caffeinate command does. Turning this off also ends a session that is already running. With the display option off, the screen can still sleep while the system stays up.")
            }

            Section {
                Defaults.Toggle(key: .showScreenCleaningIcon) {
                    Text("Clean screen")
                }
                .settingsHighlight(id: highlightID("Clean screen"))

                Defaults.Toggle(key: .showKeyboardCleaningIcon) {
                    Text("Clean keyboard")
                }
                // Ask for Accessibility when the user opts in, not on first use in the notch.
                .onChange(of: showKeyboardCleaningIcon) {
                    if showKeyboardCleaningIcon {
                        KeyboardCleaningManager.shared.requestAccessibilityPermissionIfNeeded()
                    }
                }
                .settingsHighlight(id: highlightID("Clean keyboard"))

                Text("Cleaning the keyboard blocks key presses and needs Accessibility permission. Click anywhere to finish; it also stops on its own after two minutes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Cleaning")
            } footer: {
                Text("Adds buttons to the notch header. Cleaning modes are never restored after a restart.")
            }

            SettingsPorterSection()
        }
        .toolbar {
            Button("Quit app") {
                NSApp.terminate(self)
            }
            .controlSize(.extraLarge)
        }
        .navigationTitle("General")
        .onChange(of: openNotchOnHover) {
            if !openNotchOnHover {
                enableGestures = true
            }
        }
    }

    @ViewBuilder
    func gestureControls() -> some View {
        Section {
            Defaults.Toggle(key: .enableGestures) {
                Text("Enable gestures")
            }
            .disabled(!openNotchOnHover)
            .settingsHighlight(id: highlightID("Enable gestures"))
            if enableGestures {
                Defaults.Toggle(key: .enableHorizontalMusicGestures) {
                    Text("Media change with horizontal gestures")
                }
                .settingsHighlight(id: highlightID("Horizontal media gestures"))

                if enableHorizontalMusicGestures {
                    SettingsSegmentedPicker(
                        "Gesture skip behavior",
                        selection: $musicGestureBehavior,
                        items: Array(MusicSkipBehavior.allCases)
                    ) { $0.displayName }
                    .settingsHighlight(id: highlightID("Gesture skip behavior"))

                    Text(musicGestureBehavior.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Defaults.Toggle(key: .reverseSwipeGestures) {
                        Text("Reverse swipe gestures")
                    }
                    .settingsHighlight(id: highlightID("Reverse swipe gestures"))
                }

                Defaults.Toggle(key: .swipeBetweenTabs) {
                    Text("Swipe between tabs")
                }
                .settingsHighlight(id: highlightID("Swipe between tabs"))

                Text("Swipe two fingers left or right over the tab bar to move to the tab on that side. Swipes over the notch's content are unchanged.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Defaults.Toggle(key: .closeGestureEnabled) {
                    Text("Close gesture")
                }
                .settingsHighlight(id: highlightID("Close gesture"))
                Slider(value: $gestureSensitivity, in: 100...300, step: 100) {
                    HStack {
                        Text("Gesture sensitivity")
                        Spacer()
                        Text(Defaults[.gestureSensitivity] == 100 ? "High" : Defaults[.gestureSensitivity] == 200 ? "Medium" : "Low")
                            .foregroundStyle(.secondary)
                    }
                }

                Defaults.Toggle(key: .reverseScrollGestures) {
                    Text("Reverse open/close scroll gestures")
                }
                .settingsHighlight(id: highlightID("Reverse scroll gestures"))

            }

            // Outside the gestures block on purpose: an arrow key is a keyboard
            // shortcut, not a gesture, and NotchSeekKeyMonitor does not consult
            // `enableGestures`. Nesting it there would hide the switch while the
            // feature carried on working.
            Defaults.Toggle(key: .arrowKeySeekEnabled) {
                Text("Seek with arrow keys while the notch is open")
            }
            .settingsHighlight(id: highlightID("Arrow key seek"))

            Text("Left and right seek by 10 seconds while the notch is open on the home view and Atoll has keyboard focus. Arrow keys typed into other apps or text fields are never used for seeking.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            HStack {
                Text("Gesture control")
                customBadge(text: "Beta")
            }
        } footer: {
            Text("Two-finger swipe up on notch to close, two-finger swipe down on notch to open when **Open notch on hover** option is disabled")
        }
    }

    private func openDestinationName(_ destination: NotchOpenDestination) -> String {
        switch destination {
        case .automatic: return String(localized: "Automatic")
        case .lastUsed: return String(localized: "Remember last tab")
        case .home: return String(localized: "Home")
        }
    }

    @ViewBuilder
    func NotchBehaviour() -> some View {
        Section {
            Defaults.Toggle(key: .extendHoverArea) {
                Text("Extend hover area")
            }
            .settingsHighlight(id: highlightID("Extend hover area"))
            Defaults.Toggle(key: .enableHaptics) {
                Text("Enable haptics")
            }
            .settingsHighlight(id: highlightID("Enable haptics"))
            Defaults.Toggle(key: .openNotchOnHover) {
                Text("Open notch on hover")
            }
            .settingsHighlight(id: highlightID("Open notch on hover"))
            Picker("Open to", selection: Binding(
                get: { coordinator.selectedOpenDestination },
                set: { coordinator.setOpenDestination($0) }
            )) {
                Text("Automatic").tag(NotchOpenDestination.automatic)
                Text("Remember last tab").tag(NotchOpenDestination.lastUsed)
                ForEach(coordinator.availableStandardTabs, id: \.self) { destination in
                    Text(openDestinationName(destination)).tag(destination)
                        .disabled(!coordinator.alwaysShowTabs)
                }
                if coordinator.selectedOpenDestination.isFixed && !coordinator.availableStandardTabs.contains(coordinator.selectedOpenDestination) {
                    Text("Unavailable — \(openDestinationName(coordinator.selectedOpenDestination))")
                        .tag(coordinator.selectedOpenDestination)
                }
            }
            .disabled(enableMinimalisticUI)
            .settingsHighlight(id: highlightID("Open to"))
            if enableMinimalisticUI {
                Text("Minimalistic mode always opens Home.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !coordinator.alwaysShowTabs {
                Text("Opening to a specific tab requires “Always show tabs” in Appearance.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Slider(value: $notchAnimationSpeed, in: 1...2, step: 0.1) {
                HStack {
                    Text("Notch animation speed")
                    Spacer()
                    Text("\(notchAnimationSpeed, specifier: "%.1f")×")
                        .foregroundStyle(.secondary)
                }
            }
            .settingsHighlight(id: highlightID("Notch animation speed"))
            if reduceMotion {
                Text("Animation speed applies when Reduce Motion is off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if openNotchOnHover {
                Slider(value: $minimumHoverDuration, in: 0...1, step: 0.1) {
                    HStack {
                        Text("Minimum hover duration")
                        Spacer()
                        Text("\(minimumHoverDuration, specifier: "%.1f")s")
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: minimumHoverDuration) {
                    NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
                }
            }
            Picker("External display style", selection: $externalDisplayStyle) {
                ForEach(ExternalDisplayStyle.allCases) { style in
                    Text(style.localizedName)
                        .tag(style)
                }
            }
            .onChange(of: externalDisplayStyle) {
                NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
            }
            .settingsHighlight(id: highlightID("External display style"))
            Text(externalDisplayStyle.description)
                .font(.caption)
                .foregroundStyle(.secondary)
            if externalDisplayStyle == .dynamicIsland {
                Slider(value: $dynamicIslandTopMargin, in: 0...12, step: 1) {
                    HStack {
                        Text("Island top margin")
                        Spacer()
                        Text("\(Int(dynamicIslandTopMargin)) pt")
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: dynamicIslandTopMargin) {
                    NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
                }
                .settingsHighlight(id: highlightID("Island top margin"))
            }
            Defaults.Toggle(key: .hideNonNotchUntilHover) {
                Text("Hide until hovered on non-notch displays")
            }
            .settingsHighlight(id: highlightID("Hide until hovered"))
            Text("When enabled, the notch slides up and hides on external (non-notch) displays until you hover over it.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if hideNonNotchUntilHover && openNotchOnHover {
                Defaults.Toggle(key: .openFullNotchFromHidden) {
                    Text("Open the full notch when hovered")
                }
                .settingsHighlight(id: highlightID("Open the full notch when hovered"))
                Text("Skips revealing the closed notch first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Notch behavior")
        }
    }
}
