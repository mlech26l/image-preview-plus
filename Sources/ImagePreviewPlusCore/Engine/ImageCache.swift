import Foundation

/// Byte-limited, thread-safe LRU cache for decoded images.
/// Supports pinned keys (never evicted during normal LRU sweeps) and system memory-pressure eviction.
public final class ImageCache: @unchecked Sendable {
    public enum Variant: Hashable, Sendable {
        case fit
        case full
        case thumbnail
    }

    public struct Key: Hashable, Sendable {
        public let url: URL
        public let variant: Variant

        public init(url: URL, variant: Variant) {
            self.url = url.standardizedFileURL
            self.variant = variant
        }
    }

    private final class Node {
        let key: Key
        var value: DecodedImage
        var cost: Int
        var prev: Node?
        var next: Node?

        init(key: Key, value: DecodedImage) {
            self.key = key
            self.value = value
            self.cost = value.byteSize
        }
    }

    public let maxBytes: Int
    private let lock = NSLock()
    private var dict: [Key: Node] = [:]
    private var head: Node? // Most recently used
    private var tail: Node? // Least recently used
    private var _currentBytes: Int = 0
    private var pinnedURLs: Set<URL> = []
    private var currentURL: URL?
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    /// Default main image cache ceiling: smaller of 1 GB or 10% of physical RAM.
    public static var defaultMainCeilingBytes: Int {
        let oneGB = 1_073_741_824
        let tenPercent = Int(min(UInt64(Int.max), ProcessInfo.processInfo.physicalMemory / 10))
        return min(oneGB, max(64 * 1024 * 1024, tenPercent))
    }

    /// Default thumbnail cache ceiling: 100 MB.
    public static let defaultThumbnailCeilingBytes: Int = 104_857_600

    public init(maxBytes: Int, listenForMemoryPressure: Bool = true) {
        self.maxBytes = max(1, maxBytes)
        if listenForMemoryPressure {
            setupMemoryPressureListener()
        }
    }

    deinit {
        memoryPressureSource?.cancel()
    }

    public var currentBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return _currentBytes
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return dict.count
    }

    /// Sets the currently active URL (survives memory pressure) and pinned URLs (current + immediate neighbors).
    public func setPinned(current: URL?, neighbors: [URL]) {
        lock.lock()
        let stdCurrent = current?.standardizedFileURL
        self.currentURL = stdCurrent
        var set = Set(neighbors.map { $0.standardizedFileURL })
        if let stdCurrent {
            set.insert(stdCurrent)
        }
        self.pinnedURLs = set
        evictIfNeededLocked()
        lock.unlock()
    }

    public func get(url: URL, variant: Variant) -> DecodedImage? {
        let key = Key(url: url, variant: variant)
        lock.lock()
        defer { lock.unlock() }
        guard let node = dict[key] else { return nil }
        moveToHeadLocked(node)
        return node.value
    }

    /// Returns a cached full-res image if available, otherwise the fit image.
    public func getBestDisplayImage(url: URL) -> DecodedImage? {
        if let full = get(url: url, variant: .full) {
            return full
        }
        return get(url: url, variant: .fit)
    }

    public func set(_ image: DecodedImage, for url: URL, variant: Variant) {
        let key = Key(url: url, variant: variant)
        lock.lock()
        if let existing = dict[key] {
            _currentBytes -= existing.cost
            existing.value = image
            existing.cost = image.byteSize
            _currentBytes += existing.cost
            moveToHeadLocked(existing)
        } else {
            let node = Node(key: key, value: image)
            dict[key] = node
            insertAtHeadLocked(node)
            _currentBytes += node.cost
        }
        evictIfNeededLocked()
        lock.unlock()
    }

    public func removeAll(for url: URL) {
        let std = url.standardizedFileURL
        lock.lock()
        let keysToRemove = dict.keys.filter { $0.url == std }
        for key in keysToRemove {
            if let node = dict.removeValue(forKey: key) {
                removeNodeLocked(node)
                _currentBytes -= node.cost
            }
        }
        lock.unlock()
    }

    public func removeAll() {
        lock.lock()
        dict.removeAll()
        head = nil
        tail = nil
        _currentBytes = 0
        lock.unlock()
    }

    /// Drops everything except the currently displayed image (invoked on system memory pressure).
    public func handleMemoryPressure() {
        lock.lock()
        let keepURL = currentURL
        var cursor = tail
        while let node = cursor {
            let prev = node.prev
            if let keepURL, node.key.url == keepURL {
                // Keep the current image
            } else {
                dict.removeValue(forKey: node.key)
                removeNodeLocked(node)
                _currentBytes -= node.cost
            }
            cursor = prev
        }
        lock.unlock()
    }

    private func setupMemoryPressureListener() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler { [weak self] in
            self?.handleMemoryPressure()
        }
        source.resume()
        self.memoryPressureSource = source
    }

    private func evictIfNeededLocked() {
        guard _currentBytes > maxBytes else { return }
        var cursor = tail
        while _currentBytes > maxBytes, let node = cursor {
            let prev = node.prev
            if !pinnedURLs.contains(node.key.url) {
                dict.removeValue(forKey: node.key)
                removeNodeLocked(node)
                _currentBytes -= node.cost
            }
            cursor = prev
        }
    }

    private func insertAtHeadLocked(_ node: Node) {
        node.prev = nil
        node.next = head
        head?.prev = node
        head = node
        if tail == nil {
            tail = node
        }
    }

    private func removeNodeLocked(_ node: Node) {
        if let prev = node.prev {
            prev.next = node.next
        } else {
            head = node.next
        }
        if let next = node.next {
            next.prev = node.prev
        } else {
            tail = node.prev
        }
        node.prev = nil
        node.next = nil
    }

    private func moveToHeadLocked(_ node: Node) {
        guard head !== node else { return }
        removeNodeLocked(node)
        insertAtHeadLocked(node)
    }
}
