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
import ImageIO
import SwiftUI

/// 灵动岛、首页与设置页共用的宠物视图；仅渲染 Codex 精灵图。
struct AgentPetAvatarView: View {
    let kind: AgentKind
    let state: AgentPetState
    let size: CGFloat
    var animated: Bool = true
    /// 收起态宠物需要去掉精灵图透明留白后填满可用高度。
    var fillsBox: Bool = false

    @ObservedObject private var store = AgentPetStore.shared
    @Default(.agentPetAssignments) private var assignments

    private var source: AgentPetRenderSource {
        store.renderSource(for: kind, assignments: assignments)
    }

    var body: some View {
        Group {
            switch source {
            case .codex(let asset):
                AgentCodexPetView(
                    asset: asset,
                    state: state,
                    animated: animated,
                    trimsTransparentMargins: fillsBox
                )
                // 保持状态切换时的视图身份稳定，只重置动画起点，避免重建导致闪烁。
                .id(asset.id)
            case .unavailable:
                AgentPetUnavailableView(kind: kind, size: size)
            }
        }
        .frame(width: size, height: size)
    }
}

/// 没有可用的 Codex 宠物时只显示传递 Agent 类型的中性图标，不生成假宠物。
private struct AgentPetUnavailableView: View {
    let kind: AgentKind
    let size: CGFloat

    var body: some View {
        Image(systemName: kind.icon)
            .font(.system(size: max(10, size * 0.42), weight: .semibold))
            .foregroundStyle(.white.opacity(0.5))
            .frame(width: size, height: size)
            .accessibilityLabel(Text(verbatim: kind.displayName))
    }
}

private struct AgentCodexPetView: View {
    let asset: CodexPetAsset
    let state: AgentPetState
    let animated: Bool
    var trimsTransparentMargins: Bool = false

    @State private var startDate = Date()

    var body: some View {
        Group {
            if animated {
                TimelineView(.periodic(from: startDate, by: 1.0 / 7.0)) { timeline in
                    frameImage(at: frameIndex(for: timeline.date))
                }
            } else {
                frameImage(at: 0)
            }
        }
        .onChange(of: state) { _, _ in
            startDate = Date()
        }
        .accessibilityLabel(Text(verbatim: asset.displayName))
    }

    private func frameIndex(for date: Date) -> Int {
        let count = asset.frameCount(for: state)
        let elapsed = max(0, date.timeIntervalSince(startDate))
        let index = Int(elapsed * 7.0)
        if state == .done {
            return min(index, count - 1)
        }
        return index % count
    }

    @ViewBuilder
    private func frameImage(at index: Int) -> some View {
        let frame = trimsTransparentMargins
            ? CodexPetFrameCache.shared.trimmedFrame(for: asset, state: state, index: index)
            : CodexPetFrameCache.shared.frame(for: asset, state: state, index: index)
        if let frame {
            Image(decorative: frame, scale: 1, orientation: .up)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
        }
    }
}

/// 设置页静态预览：从 Codex 精灵图裁剪首帧，不启动动画。
struct CodexPetAssetPreviewView: View {
    let asset: CodexPetAsset
    let size: CGFloat

    @State private var frameImage: CGImage?

    var body: some View {
        Group {
            if let frameImage {
                Image(decorative: frameImage, scale: 1, orientation: .up)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(width: size, height: size)
        .task(id: asset.spritesheetURL) {
            let loaded = await Task.detached(priority: .utility) {
                CodexPetFrameCache.shared.frame(for: asset, state: .idle, index: 0)
            }.value
            guard !Task.isCancelled else { return }
            frameImage = loaded
        }
    }
}

/// codex-pets.net 预览图；下载后按显示尺寸降采样并做有上限的内存缓存。
struct RemotePetPreviewView: View {
    let url: URL?
    let size: CGFloat

    @State private var image: NSImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else if url != nil && !didFail {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: max(12, size * 0.34), weight: .semibold))
                    .foregroundStyle(.secondary.opacity(0.5))
            }
        }
        .frame(width: size, height: size)
        .task(id: url) {
            image = nil
            didFail = false
            guard let url else { return }
            let loaded = await PetRemoteImageCache.shared.image(
                for: url,
                maxPixelSize: size * 2
            )
            guard !Task.isCancelled else { return }
            image = loaded
            didFail = loaded == nil
        }
    }
}

final class PetRemoteImageCache {
    static let shared = PetRemoteImageCache()

    private final class ImageBox {
        let image: NSImage

        init(_ image: NSImage) {
            self.image = image
        }
    }

    private let cache = NSCache<NSString, ImageBox>()
    private let session: URLSession

    private init() {
        cache.countLimit = 40
        cache.totalCostLimit = 8 * 1024 * 1024

        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(
            memoryCapacity: 6 * 1024 * 1024,
            diskCapacity: 24 * 1024 * 1024,
            diskPath: "AtollRemotePetPreviews"
        )
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: configuration)
    }

    func image(for url: URL, maxPixelSize: CGFloat) async -> NSImage? {
        let pixelSize = max(32, Int(maxPixelSize.rounded()))
        let key = "\(url.absoluteString)#\(pixelSize)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached.image
        }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !data.isEmpty
            else { return nil }
            let cgImage = await Task.detached(priority: .utility) {
                Self.downsampledImage(data: data, maxPixelSize: pixelSize)
            }.value
            guard let cgImage else { return nil }
            let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            cache.setObject(
                ImageBox(image),
                forKey: key,
                cost: cgImage.width * cgImage.height * 4
            )
            return image
        } catch {
            return nil
        }
    }

    /// 关闭设置页时释放预览图内存缓存，磁盘缓存仍保留用于下次快速打开。
    func clearMemoryCache() {
        cache.removeAllObjects()
    }

    private static func downsampledImage(data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // codex-pets.net 的 preview.webp 是横向动作帧条；先裁出左侧首帧，避免被压缩成一条细线。
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int,
           height > 0,
           width >= height * 3,
           let fullImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
           let firstFrame = fullImage.cropping(to: CGRect(x: 0, y: 0, width: height, height: height)) {
            return resizedImage(firstFrame, maxPixelSize: maxPixelSize)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func resizedImage(_ image: CGImage, maxPixelSize: Int) -> CGImage? {
        let sourceSide = max(image.width, image.height)
        let side = min(maxPixelSize, sourceSide)
        guard side > 0, side < sourceSide else { return image }
        guard let context = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }
}
