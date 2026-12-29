//
//  SettingsComponents.swift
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

/// Disables a control while the selected external display app is the one actually
/// handling those keys.
///
/// Ownership is not the integration toggle on its own. `resolvedControlFlags()`
/// hands the keys over only while integration is enabled *and* the provider is
/// running, so quitting the provider gives them back to Atoll -- and a control
/// gated on the toggle alone stays greyed out over a setting that has started
/// working again.
///
/// A modifier rather than a computed property per view: it carries the
/// observation of both providers with it, so a control re-enables the moment the
/// provider quits without every settings view having to observe them itself.
private struct ExternalKeyOwnershipModifier: ViewModifier {
    @Default(.enableThirdPartyDDCIntegration) private var integrationEnabled
    @Default(.thirdPartyDDCProvider) private var provider
    @ObservedObject private var betterDisplayManager = BetterDisplayManager.shared
    @ObservedObject private var lunarManager = LunarManager.shared

    let message: String

    private var providerRunning: Bool {
        switch provider {
        case .betterDisplay: return betterDisplayManager.isRunning
        case .lunar: return lunarManager.isRunning
        }
    }

    private var externalOwnsKeys: Bool {
        integrationEnabled && providerRunning
    }

    func body(content: Content) -> some View {
        content
            .disabled(externalOwnsKeys)
            .help(externalOwnsKeys ? message : "")
    }
}


extension View {
    /// Greys this control out while the running external display app owns the
    /// keys it configures.
    func disabledWhileExternalAppOwnsKeys(_ message: String) -> some View {
        modifier(ExternalKeyOwnershipModifier(message: message))
    }
}


/// A segmented control styled like the app's panel tab switchers.
///
/// `Picker`'s segmented style paints the selection as a flat accent-coloured
/// rectangle that snaps between segments with no transition, which looks
/// nothing like the rest of the app. This is the same control the panels use
/// -- a soft track with one rounded selection shape that slides between
/// segments -- so settings and panels match.
struct SettingsSegmentedControl<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let label: (Item) -> String
    /// Segments share the width equally instead of sizing to their text. Used
    /// where the control is a tab bar rather than a row's right-hand control.
    var fillsWidth: Bool = false

    @Namespace private var selectionNamespace
    @State private var hovered: Item?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                segment(for: item)
            }
        }
        .padding(2)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        }
        // Driven from the value rather than `withAnimation` at the tap, so
        // only this control animates: a selection changed from anywhere --
        // a tap, settings search switching segments, a Defaults write from
        // another window -- slides the same way.
        .animation(selectionAnimation, value: selection)
    }

    private var selectionAnimation: Animation { .spring(response: 0.32, dampingFraction: 0.82) }

    @ViewBuilder
    private func segment(for item: Item) -> some View {
        let isSelected = selection == item
        let isHovered = hovered == item

        Button {
            guard selection != item else { return }
            // Not `withAnimation`: that would also animate whatever the Form
            // shows or hides for the new value (the Lock Screen tab swaps
            // dozens of rows), and on macOS 15 an animated Form row update
            // loops AppKit's constraint pass until it throws. The slide comes
            // from `.animation(_:value:)` above.
            selection = item
        } label: {
            Text(label(item))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isSelected ? Color.white : Color.secondary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .frame(height: 24)
                .background {
                    if isSelected {
                        // The system accent colour, so the control follows
                        // System Settings > Appearance the way the stock
                        // segmented picker did.
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.accentColor)
                            .matchedGeometryEffect(id: "selectedSegment", in: selectionNamespace)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) {
                if inside {
                    hovered = item
                } else if hovered == item {
                    hovered = nil
                }
            }
        }
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}


/// A settings row whose control is a ``SettingsSegmentedControl``.
///
/// Drop-in for `Picker(title, selection:).pickerStyle(.segmented)`: label on
/// the left, control on the right, same as every other row in the form.
struct SettingsSegmentedPicker<Item: Hashable>: View {
    let title: LocalizedStringKey
    @Binding var selection: Item
    let items: [Item]
    let label: (Item) -> String

    init(
        _ title: LocalizedStringKey,
        selection: Binding<Item>,
        items: [Item],
        label: @escaping (Item) -> String
    ) {
        self.title = title
        self._selection = selection
        self.items = items
        self.label = label
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer(minLength: 8)
            SettingsSegmentedControl(items: items, selection: $selection, label: label)
        }
    }
}


func proFeatureBadge() -> some View {
    Text("Upgrade to Pro")
        .foregroundStyle(Color(red: 0.545, green: 0.196, blue: 0.98))
        .font(.footnote.bold())
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 4).stroke(Color(red: 0.545, green: 0.196, blue: 0.98), lineWidth: 1))
}


func comingSoonTag() -> some View {
    Text("Coming soon")
        .foregroundStyle(.secondary)
        .font(.footnote.bold())
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(Color(nsColor: .secondarySystemFill))
        .clipShape(.capsule)
}


func customBadge(text: String) -> some View {
    Text(LocalizedStringKey(text))
        .foregroundStyle(.secondary)
        .font(.footnote.bold())
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(Color(nsColor: .secondarySystemFill))
        .clipShape(.capsule)
}


func alphaBadge() -> some View {
    Text("ALPHA")
        .font(.system(size: 10, weight: .bold))
        .foregroundStyle(Color.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(Color.orange.opacity(0.9))
        )
}


func warningBadge(_ text: String, _ description: String) -> some View {
    Section {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 22))
                .foregroundStyle(.yellow)
            VStack(alignment: .leading) {
                Text(text)
                    .font(.headline)
                Text(description)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}


struct SettingsPermissionCallout: View {
    let title: String
    let message: String
    let icon: String
    let iconColor: Color
    let requestButtonTitle: String
    let openSettingsButtonTitle: String
    let requestAction: () -> Void
    let openSettingsAction: () -> Void
    let footnote: String?

    /// macOS keeps showing a stale entry as enabled after the app's signature changes.
    static let accessibilityStaleEntryHint = "Already on in System Settings? Remove Atoll from the Accessibility list with the − button, then add it again."

    init(
        title: String = "Accessibility permission required",
        message: String,
        icon: String = "exclamationmark.triangle.fill",
        iconColor: Color = .orange,
        requestButtonTitle: String = "Request Access",
        openSettingsButtonTitle: String = "Open Settings",
        requestAction: @escaping () -> Void,
        openSettingsAction: @escaping () -> Void,
        footnote: String? = nil
    ) {
        self.title = title
        self.message = message
        self.icon = icon
        self.iconColor = iconColor
        self.requestButtonTitle = requestButtonTitle
        self.openSettingsButtonTitle = openSettingsButtonTitle
        self.requestAction = requestAction
        self.openSettingsAction = openSettingsAction
        self.footnote = footnote
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(LocalizedStringKey(title), systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(iconColor)

            Text(LocalizedStringKey(message))
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Button(LocalizedStringKey(requestButtonTitle)) {
                    requestAction()
                }
                .buttonStyle(.borderedProminent)

                Button(LocalizedStringKey(openSettingsButtonTitle)) {
                    openSettingsAction()
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.small)

            if let footnote {
                Text(LocalizedStringKey(footnote))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Fetches the real app icon from the system using bundle identifiers,
/// falling back to an asset catalog image or an SF Symbol.
struct AppIconImage: View {
    let bundleIdentifiers: [String]
    var assetFallback: String? = nil
    var symbolFallback: String = "app.fill"
    var symbolColor: Color = .accentColor
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let nsImage = resolvedIcon() {
                Image(nsImage: nsImage.fitted(toSide: size))
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
            } else if let assetFallback, let nsImage = NSImage(named: NSImage.Name(assetFallback)) {
                Image(nsImage: nsImage.fitted(toSide: size))
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
            } else {
                Image(systemName: symbolFallback)
                    .foregroundColor(symbolColor)
            }
        }
        .frame(width: size, height: size)
    }

    private func resolvedIcon() -> NSImage? {
        for bundleID in bundleIdentifiers {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                let icon = NSWorkspace.shared.icon(forFile: appURL.path)
                // NSWorkspace returns a valid icon even for generic apps;
                // redraw it small to keep memory low. At twice the size it is
                // asked for, so it stays sharp on a Retina display -- the old
                // flat 32 was being scaled *up* wherever this is drawn larger
                // than that, which is why the bigger icons looked soft.
                let side = max(32, size * 2)
                let thumb = NSImage(size: NSSize(width: side, height: side))
                thumb.lockFocus()
                icon.draw(in: NSRect(origin: .zero, size: NSSize(width: side, height: side)),
                          from: NSRect(origin: .zero, size: icon.size),
                          operation: .copy, fraction: 1.0)
                thumb.unlockFocus()
                return thumb
            }
        }
        return nil
    }
}
