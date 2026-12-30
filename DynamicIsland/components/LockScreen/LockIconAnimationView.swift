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

import SwiftUI
import Defaults

@MainActor
final class LockIconAnimator: ObservableObject {
    @Published private(set) var progress: CGFloat

    private var animationTask: Task<Void, Never>?
    private let animationDuration: TimeInterval = 0.35
    private let animationSteps: Int = 48

    init(initiallyLocked: Bool) {
        progress = initiallyLocked ? 1.0 : 0.0
    }

    deinit {
        animationTask?.cancel()
    }

    func update(isLocked: Bool, animated: Bool = true) {
        let target = isLocked ? 1.0 : 0.0
        let clampedTarget = max(0.0, min(1.0, target))

        if !animated {
            animationTask?.cancel()
            progress = clampedTarget
            return
        }

        guard abs(progress - clampedTarget) > 0.0005 else {
            progress = clampedTarget
            return
        }

        animationTask?.cancel()

        let startProgress = progress
        let delta = clampedTarget - startProgress
        let stepDuration = animationDuration / Double(animationSteps)
        let stepNanoseconds = UInt64(stepDuration * 1_000_000_000)

        animationTask = Task { [weak self] in
            guard let self else { return }

            for step in 0...animationSteps {
                if Task.isCancelled { return }

                if step > 0 {
                    try? await Task.sleep(nanoseconds: stepNanoseconds)
                }

                let fraction = Double(step) / Double(animationSteps)
                let eased = easeOutCubic(fraction)
                progress = startProgress + CGFloat(eased) * CGFloat(delta)
            }

            progress = clampedTarget
        }
    }

    private func easeOutCubic(_ t: Double) -> Double {
        let clamped = max(0.0, min(1.0, t))
        return 1.0 - pow(1.0 - clamped, 3)
    }
}

struct LockIconProgressView: View {
    var progress: CGFloat
    var iconColor: Color = .white

    @ObservedObject private var lockScreenManager = LockScreenManager.shared
    @Default(.lockScreenLiveActivityIconStyle) private var iconStyle

    private var isLocked: Bool {
        progress >= 0.5 && !lockScreenManager.isFingerprintAnimating
    }

    var body: some View {
        // 使用系统锁图标，通过符号替换动画表达开锁/上锁状态变化。
        Group {
            if iconStyle.showsLock {
                Image(systemName: isLocked ? "lock.fill" : "lock.open.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(iconColor)
                    .contentTransition(.symbolEffect(.replace.downUp))
                    .animation(.snappy(duration: 0.28), value: isLocked)
            }
        }
    }
}

/// Biometric affordance shown instead of the lock icon. The lock-screen manager
/// starts one shared scan state for both the in-app view and delegated overlay.
struct LockScreenFingerprintProgressView: View {
    var iconColor: Color = .white

    @ObservedObject private var lockScreenManager = LockScreenManager.shared
    @Default(.lockScreenLiveActivityIconStyle) private var iconStyle
    @State private var isPulsing = false

    var body: some View {
        Group {
            if iconStyle.showsFingerprint {
                Image(systemName: "touchid")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(lockScreenManager.isFingerprintAnimating ? Color.green : iconColor)
                    .scaleEffect(lockScreenManager.isFingerprintAnimating ? (isPulsing ? 1.16 : 0.92) : 1)
                    .opacity(lockScreenManager.isFingerprintAnimating ? (isPulsing ? 1 : 0.55) : 1)
                    .onAppear { syncPulse(lockScreenManager.isFingerprintAnimating) }
                    .onChange(of: lockScreenManager.isFingerprintAnimating) { _, isAnimating in
                        syncPulse(isAnimating)
                    }
                    .accessibilityLabel(lockScreenManager.isFingerprintAnimating ? "Unlocking" : "Fingerprint unlock")
            }
        }
    }

    private func syncPulse(_ isAnimating: Bool) {
        if isAnimating {
            isPulsing = false
            withAnimation(.easeInOut(duration: 0.56).repeatForever(autoreverses: true)) {
                isPulsing = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                isPulsing = false
            }
        }
    }
}
