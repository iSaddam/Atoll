/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * Originally from boring.notch project
 * Modified and adapted for Atoll (DynamicIsland)
 * See NOTICE for details.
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
import SwiftUI

class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()
    /// Whether the SwiftUI settings content has been created. It is built on
    /// first show: a hidden NSHostingView still updates its whole Form every
    /// time the state it observes changes -- on every notch open and close --
    /// for the whole session, even if Settings is never opened.
    private var hasContent = false
    
    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        
        super.init(window: window)
        
        setupWindow()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    /// 当前窗口内容的页签；内容释放后重建时要沿用，避免再次打开时跳回「通用」。
    private var currentTab: SettingsTab = .general

    private func installContent() {
        guard let window = window else { return }
        let hostingView = NSHostingView(rootView: SettingsView(initialTab: currentTab))
        window.contentView = hostingView
        hasContent = true
    }
    
    private func setupWindow() {
        guard let window = window else { return }
        
        window.title = String(localized: "Atoll Settings")
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .visible
        window.toolbarStyle = .unified
        window.isMovableByWindowBackground = true
        window.level = .normal
        
        // Make it behave like a regular app window with proper Spaces support
        window.collectionBehavior = [.managed, .participatesInCycle]
        
        // Ensure proper window behavior
        window.hidesOnDeactivate = false
        window.isExcludedFromWindowsMenu = false
        
        // Configure window to be a standard document-style window
        window.isRestorable = true
        window.identifier = NSUserInterfaceItemIdentifier("DynamicIslandSettingsWindow")
        
        // Recreate the SwiftUI content only if it was already shown;
        // otherwise `showWindow()` creates it.
        if hasContent {
            installContent()
        }
        
        // Handle window closing
        window.delegate = self
        
        ScreenCaptureVisibilityManager.shared.register(window, scope: .panelsOnly)
    }
    
    /// 打开设置窗口；传入 `selecting` 时直接定位到该页签（菜单栏「关于」入口使用）。
    func showWindow(selecting tab: SettingsTab? = nil) {
        // Ensure window exists
        _ = window
        if let tab {
            // 明确指定页签：内容已存在且页签不同才重建，避免破坏窗口里已有的滚动位置。
            if !hasContent || tab != currentTab {
                currentTab = tab
                installContent()
            }
        } else if !hasContent {
            // 内容已释放：从菜单栏「设置」进入时回到默认页签，与改动前的行为保持一致。
            currentTab = .general
            installContent()
        }

        // Reassert regular window semantics in case any prior state mutated this window.
        window?.level = .normal
        window?.collectionBehavior = [.managed, .participatesInCycle]
        
        // If window is already visible, bring it to front properly
        if window?.isVisible == true {
            NSApp.activate(ignoringOtherApps: true)
            window?.orderFrontRegardless()
            window?.makeKeyAndOrderFront(nil)
            return
        }
        
        // Show the window with proper ordering
        window?.orderFrontRegardless()
        window?.makeKeyAndOrderFront(nil)
        window?.center()
        
        // Activate the app and ensure window gets focus
        NSApp.activate(ignoringOtherApps: true)
        
        // Force window to front after activation
        DispatchQueue.main.async { [weak self] in
            self?.window?.makeKeyAndOrderFront(nil)
        }
    }
    
    override func close() {
        super.close()
        relinquishFocus()
    }
    
    private func relinquishFocus() {
        window?.orderOut(nil)
        releaseContent()
        
        // Set app back to accessory mode immediately
        NSApp.setActivationPolicy(.accessory)
    }

    /// 释放 SwiftUI 设置页视图树：隐藏窗口里的 Form 仍会保留整棵视图并继续响应状态变化，
    /// 下次打开时由 `showWindow()` 重新构建即可，避免设置页在关闭后长期占用内存。
    private func releaseContent() {
        guard hasContent, let window else { return }
        window.contentView = nil
        hasContent = false
        PetRemoteImageCache.shared.clearMemoryCache()
    }
    
    deinit {
        if let window = window {
            ScreenCaptureVisibilityManager.shared.unregister(window)
        }
    }
}

extension SettingsWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        relinquishFocus()
    }
    
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        return true
    }
    
    func windowDidBecomeKey(_ notification: Notification) {
        // Ensure app is in regular mode when window becomes key
        NSApp.setActivationPolicy(.regular)
    }
    
    func windowDidResignKey(_ notification: Notification) {
    }
    
}
