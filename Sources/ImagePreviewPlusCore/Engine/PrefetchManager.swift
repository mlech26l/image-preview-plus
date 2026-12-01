import Foundation

/// Prefetches nearby images in the background (+2 in movement direction, -1 behind)
/// at screen size and cancels obsolete work whenever navigation jumps.
public final class PrefetchManager: @unchecked Sendable {
    private let cache: ImageCache
    private let lock = NSLock()
    private var inFlightTasks: [URL: Task<Void, Never>] = [:]

    public init(cache: ImageCache) {
        self.cache = cache
    }

    deinit {
        cancelAll()
    }

    /// Updates pinned keys and schedules directional prefetching around `currentIndex`.
    /// - Parameters:
    ///   - items: Current ordered list of folder items.
    ///   - currentIndex: Index of the currently displayed image.
    ///   - direction: `+1` for forward movement (default), `-1` for backward movement.
    ///   - maxPixelSize: Target screen-size max dimension for downsampled decode.
    public func updatePrefetch(
        items: [FolderItem],
        currentIndex: Int,
        direction: Int,
        maxPixelSize: Int
    ) {
        guard currentIndex >= 0, currentIndex < items.count else {
            cancelAll()
            cache.setPinned(current: nil, neighbors: [])
            return
        }

        let currentURL = items[currentIndex].url
        var neighbors: [URL] = []
        if currentIndex - 1 >= 0 { neighbors.append(items[currentIndex - 1].url) }
        if currentIndex + 1 < items.count { neighbors.append(items[currentIndex + 1].url) }
        cache.setPinned(current: currentURL, neighbors: neighbors)

        // Desired prefetch order: next 2 in movement direction, then 1 behind
        let offsets = direction >= 0 ? [1, 2, -1] : [-1, -2, 1]
        var desiredURLs: [URL] = []
        for offset in offsets {
            let idx = currentIndex + offset
            if idx >= 0 && idx < items.count {
                desiredURLs.append(items[idx].url)
            }
        }

        let desiredSet = Set(desiredURLs)
        let targetMax = max(512, maxPixelSize)

        lock.lock()
        // Cancel tasks no longer in the desired prefetch window
        for (url, task) in inFlightTasks where !desiredSet.contains(url) {
            task.cancel()
            inFlightTasks.removeValue(forKey: url)
        }

        // Launch decode tasks for desired items not yet cached or in-flight
        for url in desiredURLs {
            if cache.get(url: url, variant: .fit) != nil {
                continue
            }
            if inFlightTasks[url] != nil {
                continue
            }
            let task = Task.detached(priority: .utility) { [weak self, cache] in
                guard !Task.isCancelled else { return }
                if let decoded = ImageDecoder.decodeDownsampled(url: url, maxPixelSize: targetMax) {
                    if !Task.isCancelled {
                        cache.set(decoded, for: url, variant: .fit)
                    }
                }
                self?.removeTask(for: url)
            }
            inFlightTasks[url] = task
        }
        lock.unlock()
    }

    public func cancelAll() {
        lock.lock()
        for task in inFlightTasks.values {
            task.cancel()
        }
        inFlightTasks.removeAll()
        lock.unlock()
    }

    private func removeTask(for url: URL) {
        lock.lock()
        inFlightTasks.removeValue(forKey: url)
        lock.unlock()
    }
}
