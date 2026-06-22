import AppKit
import QuickLookThumbnailing

/// Generates and caches QuickLook thumbnails for FILE clips (the grid in W3-c renders
/// file items through this). Image-DATA clips render directly via `NSImage(data:)` and
/// never touch this service.
///
/// Actor-isolated so the cache and the in-flight dedup map are race-free: a burst of
/// rows asking for the same file's thumbnail shares one `QLThumbnailGenerator` request
/// instead of spawning N. (Approach inspired by a shelf thumbnail cache — clean
/// reimplementation, no copied source.)
actor ThumbnailService {
    static let shared = ThumbnailService()

    private var cache: [String: NSImage] = [:]
    private var pending: [String: Task<NSImage?, Never>] = [:]

    private func key(for url: URL, size: CGSize) -> String {
        "\(url.path)_\(Int(size.width))x\(Int(size.height))"
    }

    /// A cached thumbnail, an awaited in-flight request, or a fresh QuickLook render.
    func thumbnail(for url: URL, size: CGSize) async -> NSImage? {
        let cacheKey = key(for: url, size: size)
        if let hit = cache[cacheKey] { return hit }
        if let inFlight = pending[cacheKey] { return await inFlight.value }

        let task = Task<NSImage?, Never> { [url, size] in
            await Self.render(url: url, size: size)
        }
        pending[cacheKey] = task
        let image = await task.value
        pending[cacheKey] = nil
        if let image { cache[cacheKey] = image }
        return image
    }

    /// Bridge QuickLook's callback API into async/await. `nonisolated` so the
    /// continuation work isn't pinned to the actor's executor.
    private nonisolated static func render(url: URL, size: CGSize) async -> NSImage? {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: size, scale: scale,
            representationTypes: .thumbnail)
        return await withCheckedContinuation { (continuation: CheckedContinuation<NSImage?, Never>) in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                guard let rep else { continuation.resume(returning: nil); return }
                continuation.resume(returning: NSImage(cgImage: rep.cgImage, size: size))
            }
        }
    }
}
