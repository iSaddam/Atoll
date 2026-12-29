import SwiftUI

enum MediaAppIconSizing {
    static let range: ClosedRange<Double> = 14...36
    static let referenceSize: Double = 24

    static func clamped(_ configured: Double) -> Double {
        min(max(configured, range.lowerBound), range.upperBound)
    }

    /// 标准刘海播放器封面约 90pt，直接使用用户设定的点数并限制在安全范围内。
    static func notchSize(configured: Double) -> CGFloat {
        CGFloat(clamped(configured))
    }

    /// 极简播放器封面仅 50pt，按比例缩放并限制占比，避免图标压过封面。
    static func compactSize(configured: Double, artworkSize: CGFloat) -> CGFloat {
        let scaled = 15 * CGFloat(clamped(configured) / referenceSize)
        return min(max(scaled, 10), max(12, artworkSize * 0.4))
    }

    /// 锁屏封面尺寸变化较大，在原有比例基础上缩放并限制上下限。
    static func lockScreenSize(baseBadge: CGFloat, artworkSize: CGFloat, configured: Double) -> CGFloat {
        let scale = CGFloat(clamped(configured) / referenceSize)
        let upperBound = min(max(18, artworkSize * 0.42), 54)
        return min(max(baseBadge * scale, 12), upperBound)
    }
}

/// 播放器封面上的应用图标徽标；位置由设置中的 MediaAppIconPosition 决定。
struct MediaAppIconBadge: View {
    let bundleIdentifier: String?
    let size: CGFloat

    var body: some View {
        AppIcon(for: bundleIdentifier ?? "com.apple.Music")
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: max(4, size * 0.22), style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: max(4, size * 0.22), style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.35), radius: max(2, size * 0.12), x: 0, y: max(1, size * 0.06))
    }
}
