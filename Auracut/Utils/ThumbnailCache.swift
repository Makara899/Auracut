import Foundation
import AVFoundation
import UIKit

/// Thread-safe LRU memory cache + asynchronous `AVAssetImageGenerator` filmstrip extractor.
/// Automatically evicts entries under memory pressure (`didReceiveMemoryWarningNotification`).
public actor ThumbnailCache {
    public static let shared = ThumbnailCache()

    private struct CacheKey: Hashable {
        let urlPath: String
        let bucketMs: Int
        let width: Int
    }

    private final class Node {
        let key: CacheKey
        let image: UIImage
        let costBytes: Int
        var prev: Node?
        var next: Node?

        init(key: CacheKey, image: UIImage, costBytes: Int) {
            self.key = key
            self.image = image
            self.costBytes = costBytes
        }
    }

    private var map: [CacheKey: Node] = [:]
    private var head: Node?
    private var tail: Node?
    private var currentBytes: Int = 0
    private let maxBytes: Int = 24 * 1024 * 1024 // 24 MB cap (safe for iPhone 11 4GB RAM)
    private var inFlightTasks: [CacheKey: Task<UIImage?, Never>] = [:]

    public init() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            Task { await self.purgeAll() }
        }
    }

    /// Extracts or retrieves a cached thumbnail at `timeSeconds` for a video or image asset.
    public func thumbnail(for url: URL, at timeSeconds: Double, targetWidth: CGFloat = 120) async -> UIImage? {
        let widthInt = max(32, Int(targetWidth.rounded()))
        let bucketMs = max(0, Int((timeSeconds * 1000.0 / 100.0).rounded()) * 100)
        let key = CacheKey(urlPath: url.path, bucketMs: bucketMs, width: widthInt)

        if let existing = getFromLRU(key) {
            return existing
        }

        if let running = inFlightTasks[key] {
            return await running.value
        }

        let task = Task<UIImage?, Never> {
            await Self.generateImage(url: url, timeSeconds: Double(bucketMs) / 1000.0, targetWidth: CGFloat(widthInt))
        }
        inFlightTasks[key] = task
        let image = await task.value
        inFlightTasks[key] = nil

        if let image {
            insertIntoLRU(key: key, image: image)
        }
        return image
    }

    /// Generates evenly-spaced filmstrip thumbnails with bounded concurrency (max 2 hardware decoders at once)
    /// so iPhone 11 VideoToolbox never stalls or freezes on 4K clips.
    public func filmstrip(
        for url: URL,
        startTime: Double,
        duration: Double,
        count: Int,
        targetWidth: CGFloat = 72
    ) async -> [UIImage] {
        guard count > 0, duration > 0 else { return [] }
        let cappedCount = min(count, 10)
        let step = duration / Double(cappedCount)
        var results: [UIImage] = []
        results.reserveCapacity(cappedCount)

        // Sequential / low-concurrency decode keeps iPhone 11 UI at 60fps
        for idx in 0..<cappedCount {
            if Task.isCancelled { break }
            let sampleTime = startTime + (Double(idx) + 0.5) * step
            if let img = await self.thumbnail(for: url, at: sampleTime, targetWidth: targetWidth) {
                results.append(img)
            }
        }
        return results
    }

    public func purgeAll() {
        map.removeAll()
        head = nil
        tail = nil
        currentBytes = 0
    }

    // MARK: - LRU Operations

    private func getFromLRU(_ key: CacheKey) -> UIImage? {
        guard let node = map[key] else { return nil }
        moveToHead(node)
        return node.image
    }

    private func insertIntoLRU(key: CacheKey, image: UIImage) {
        let pixelCount = Int(image.size.width * image.scale * image.size.height * image.scale)
        let cost = max(4096, pixelCount * 4)

        if let existing = map[key] {
            removeNode(existing)
            currentBytes -= existing.costBytes
        }

        let node = Node(key: key, image: image, costBytes: cost)
        map[key] = node
        addToHead(node)
        currentBytes += cost

        while currentBytes > maxBytes, let lru = tail {
            removeNode(lru)
            map.removeValue(forKey: lru.key)
            currentBytes -= lru.costBytes
        }
    }

    private func addToHead(_ node: Node) {
        node.prev = nil
        node.next = head
        head?.prev = node
        head = node
        if tail == nil { tail = node }
    }

    private func removeNode(_ node: Node) {
        node.prev?.next = node.next
        node.next?.prev = node.prev
        if head === node { head = node.next }
        if tail === node { tail = node.prev }
        node.prev = nil
        node.next = nil
    }

    private func moveToHead(_ node: Node) {
        guard head !== node else { return }
        removeNode(node)
        addToHead(node)
    }

    // MARK: - Asset Extraction

    private static func generateImage(url: URL, timeSeconds: Double, targetWidth: CGFloat) async -> UIImage? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        // Handle static images directly
        let ext = url.pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "heic", "webp"].contains(ext) {
            guard let source = UIImage(contentsOfFile: url.path) else { return nil }
            let scale = targetWidth / max(1, source.size.width)
            let targetSize = CGSize(width: targetWidth, height: max(1, source.size.height * scale))
            let renderer = UIGraphicsImageRenderer(size: targetSize)
            return renderer.image { _ in
                source.draw(in: CGRect(origin: .zero, size: targetSize))
            }
        }

        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: targetWidth * 2, height: targetWidth * 2)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)

        let cmTime = CMTime(seconds: max(0.0, timeSeconds), preferredTimescale: 600)
        do {
            let (cgImage, _) = try await generator.image(at: cmTime)
            return UIImage(cgImage: cgImage)
        } catch {
            return nil
        }
    }
}
