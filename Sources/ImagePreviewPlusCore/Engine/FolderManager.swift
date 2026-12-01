import Foundation

/// Enumerates a folder's supported image files in Finder-style natural order
/// and watches the folder for live filesystem changes.
public final class FolderManager: @unchecked Sendable {
    public private(set) var folderURL: URL?
    public private(set) var items: [FolderItem] = []

    /// Invoked on the main queue whenever the folder's image list changes.
    public var onItemsChanged: (([FolderItem]) -> Void)?

    private var directoryFD: Int32 = -1
    private var dispatchSource: DispatchSourceFileSystemObject?
    private let watchQueue = DispatchQueue(label: "com.imagepreviewplus.folderwatch", qos: .utility)
    private var debounceWorkItem: DispatchWorkItem?
    private var currentGeneration: UInt64 = 0

    public init() {}

    deinit {
        stopWatching()
    }

    /// Synchronously enumerates supported image files in `directoryURL` sorted by natural name order.
    public static func enumerateImages(in directoryURL: URL) -> [FolderItem] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isHiddenKey],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else {
            return []
        }

        var found: [FolderItem] = []
        found.reserveCapacity(urls.count)
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            if values?.isDirectory == true {
                continue
            }
            if let item = FolderItem(url: url) {
                found.append(item)
            }
        }

        found.sort { lhs, rhs in
            lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
        }
        return found
    }

    /// Opens a single file immediately (setting items to `[file]`) so the UI can show it right away,
    /// then enumerates its parent folder asynchronously and starts watching it.
    public func openFile(_ fileURL: URL, onFolderLoaded: @escaping ([FolderItem], Int) -> Void) {
        let standardized = fileURL.standardizedFileURL
        let parentDir = standardized.deletingLastPathComponent()

        // Immediate single-item state
        if let single = FolderItem(url: standardized) {
            self.items = [single]
        } else {
            self.items = []
        }
        self.folderURL = parentDir
        currentGeneration &+= 1
        let gen = currentGeneration

        startWatching(directoryURL: parentDir)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let enumerated = FolderManager.enumerateImages(in: parentDir)
            DispatchQueue.main.async {
                guard let self, self.currentGeneration == gen else { return }
                self.items = enumerated
                let idx = enumerated.firstIndex(where: { $0.url == standardized }) ?? 0
                onFolderLoaded(enumerated, idx)
            }
        }
    }

    /// Opens a folder asynchronously and invokes `onFolderLoaded` on the main queue.
    public func openFolder(_ directoryURL: URL, onFolderLoaded: @escaping ([FolderItem]) -> Void) {
        let standardized = directoryURL.standardizedFileURL
        self.folderURL = standardized
        self.items = []
        currentGeneration &+= 1
        let gen = currentGeneration

        startWatching(directoryURL: standardized)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let enumerated = FolderManager.enumerateImages(in: standardized)
            DispatchQueue.main.async {
                guard let self, self.currentGeneration == gen else { return }
                self.items = enumerated
                onFolderLoaded(enumerated)
            }
        }
    }

    /// Removes specified URLs immediately from the in-memory list (e.g. after Move to Selected).
    public func removeItems(urls: Set<URL>) {
        let standardized = Set(urls.map { $0.standardizedFileURL })
        items.removeAll { standardized.contains($0.url) }
    }

    /// Forces an immediate background re-scan of the current folder.
    public func reload() {
        guard let dir = folderURL else { return }
        let gen = currentGeneration
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let enumerated = FolderManager.enumerateImages(in: dir)
            DispatchQueue.main.async {
                guard let self, self.currentGeneration == gen else { return }
                if enumerated != self.items {
                    self.items = enumerated
                    self.onItemsChanged?(enumerated)
                }
            }
        }
    }

    public func stopWatching() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        if let source = dispatchSource {
            source.cancel()
            dispatchSource = nil
        }
        // directoryFD is closed by source's cancel handler if source existed
        if directoryFD >= 0 && dispatchSource == nil {
            close(directoryFD)
            directoryFD = -1
        }
    }

    private func startWatching(directoryURL: URL) {
        stopWatching()

        let fd = open(directoryURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        self.directoryFD = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: watchQueue
        )

        source.setEventHandler { [weak self] in
            self?.scheduleReload()
        }

        source.setCancelHandler { [weak self] in
            close(fd)
            if self?.directoryFD == fd {
                self?.directoryFD = -1
            }
        }

        self.dispatchSource = source
        source.resume()
    }

    private func scheduleReload() {
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.reload()
        }
        debounceWorkItem = work
        watchQueue.asyncAfter(deadline: .now() + 0.15, execute: work)
    }
}
