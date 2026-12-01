import AppKit
import ImagePreviewPlusCore
import UniformTypeIdentifiers

private extension NSToolbarItem.Identifier {
    static let rotateLeft = NSToolbarItem.Identifier("rotateLeft")
    static let rotateRight = NSToolbarItem.Identifier("rotateRight")
    static let crop = NSToolbarItem.Identifier("crop")
    static let star = NSToolbarItem.Identifier("star")
    static let toggleSidebar = NSToolbarItem.Identifier("toggleSidebar")
}

final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSSplitViewDelegate {
    private static let sidebarVisibleKey = "SidebarVisible"
    private static let sidebarWidthKey = "SidebarWidth"
    private static let skipCropConfirmKey = "SkipCropOverwriteConfirmation"
    private static let defaultSidebarWidth: CGFloat = 280.0
    private static let minSidebarWidth: CGFloat = 230.0
    private static let maxSidebarWidth: CGFloat = 460.0

    // Core engines
    private let mainCache = ImageCache(maxBytes: ImageCache.defaultMainCeilingBytes)
    private let thumbnailCache = ImageCache(maxBytes: ImageCache.defaultThumbnailCeilingBytes)
    private lazy var prefetchManager = PrefetchManager(cache: mainCache)
    private let folderManager = FolderManager()
    private let sidecarStore = SidecarStore()
    private let rotationQueue = RotationQueue(debounceInterval: 1.0)

    // UI components
    private let splitView = NSSplitView()
    private let canvasContainer = NSView()
    private let canvasView = ImageCanvasView()
    private lazy var sidebarVC = SidebarViewController(thumbnailCache: thumbnailCache)
    private var cropOverlay: CropOverlayView?

    // Non-blocking toast banner
    private let toastContainer = NSVisualEffectView()
    private let toastLabel = NSTextField(labelWithString: "")
    private var toastHideWorkItem: DispatchWorkItem?

    // Toolbar buttons
    private var rotateLeftItem: NSToolbarItem?
    private var rotateRightItem: NSToolbarItem?
    private var cropItem: NSToolbarItem?
    private var starItem: NSToolbarItem?
    private var sidebarToggleItem: NSToolbarItem?

    // Navigation & state
    private var items: [FolderItem] = []
    private var currentIndex: Int = -1
    private var lastNavDirection: Int = 1
    private var starredNames: Set<String> = []
    private var isCropMode: Bool = false
    private var isSidebarVisible: Bool = false
    private var savedSidebarWidth: CGFloat = defaultSidebarWidth

    // Async tasks
    private var primaryDecodeTask: Task<Void, Never>?
    private var fullResDecodeTask: Task<Void, Never>?
    private var gifDecodeTask: Task<Void, Never>?
    private var metadataTask: Task<Void, Never>?
    private var repeatSettleWorkItem: DispatchWorkItem?
    private var transferTask: Task<Void, Never>?
    private var localKeyMonitor: Any?

    var currentItem: FolderItem? {
        guard currentIndex >= 0, currentIndex < items.count else { return nil }
        return items[currentIndex]
    }

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 640, height: 420)
        window.title = "Image Preview Plus"
        window.collectionBehavior = [.fullScreenPrimary]
        window.toolbarStyle = .unifiedCompact
        window.center()
        window.setFrameAutosaveName("ImagePreviewPlusMainWindow")

        super.init(window: window)
        window.delegate = self

        loadSidebarPreferences()
        setupToolbar()
        setupLayout()
        setupCallbacks()
        setupKeyMonitor()
        updateUIState()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    // MARK: - Setup

    private func loadSidebarPreferences() {
        let defaults = UserDefaults.standard
        // Hidden on first launch; remembers state & width afterwards
        if defaults.object(forKey: Self.sidebarVisibleKey) != nil {
            isSidebarVisible = defaults.bool(forKey: Self.sidebarVisibleKey)
        } else {
            isSidebarVisible = false
        }
        let width = CGFloat(defaults.double(forKey: Self.sidebarWidthKey))
        if width >= Self.minSidebarWidth && width <= Self.maxSidebarWidth {
            savedSidebarWidth = width
        } else {
            savedSidebarWidth = Self.defaultSidebarWidth
        }
    }

    private func setupToolbar() {
        let toolbar = NSToolbar(identifier: "MainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window?.toolbar = toolbar
    }

    private func setupLayout() {
        guard let contentView = window?.contentView else { return }

        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.translatesAutoresizingMaskIntoConstraints = false

        canvasContainer.translatesAutoresizingMaskIntoConstraints = true
        canvasContainer.autoresizingMask = [.width, .height]
        canvasView.translatesAutoresizingMaskIntoConstraints = false
        canvasContainer.addSubview(canvasView)

        NSLayoutConstraint.activate([
            canvasView.topAnchor.constraint(equalTo: canvasContainer.topAnchor),
            canvasView.bottomAnchor.constraint(equalTo: canvasContainer.bottomAnchor),
            canvasView.leadingAnchor.constraint(equalTo: canvasContainer.leadingAnchor),
            canvasView.trailingAnchor.constraint(equalTo: canvasContainer.trailingAnchor)
        ])

        setupToastBanner()

        let sidebarView = sidebarVC.view
        sidebarView.translatesAutoresizingMaskIntoConstraints = true
        sidebarView.autoresizingMask = [.height]

        splitView.addArrangedSubview(canvasContainer)
        if isSidebarVisible {
            splitView.addArrangedSubview(sidebarView)
        }

        contentView.addSubview(splitView)
        NSLayoutConstraint.activate([
            splitView.topAnchor.constraint(equalTo: contentView.topAnchor),
            splitView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            splitView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])

        DispatchQueue.main.async { [weak self] in
            self?.layoutSplitView()
        }
    }

    private func setupToastBanner() {
        toastContainer.material = .hudWindow
        toastContainer.blendingMode = .withinWindow
        toastContainer.state = .active
        toastContainer.wantsLayer = true
        toastContainer.layer?.cornerRadius = 8
        toastContainer.layer?.borderWidth = 0.5
        toastContainer.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.16).cgColor
        toastContainer.alphaValue = 0
        toastContainer.isHidden = true
        toastContainer.translatesAutoresizingMaskIntoConstraints = false

        toastLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        toastLabel.textColor = .white
        toastLabel.alignment = .center
        toastLabel.maximumNumberOfLines = 2
        toastLabel.translatesAutoresizingMaskIntoConstraints = false

        toastContainer.addSubview(toastLabel)
        canvasContainer.addSubview(toastContainer)

        NSLayoutConstraint.activate([
            toastLabel.topAnchor.constraint(equalTo: toastContainer.topAnchor, constant: 7),
            toastLabel.bottomAnchor.constraint(equalTo: toastContainer.bottomAnchor, constant: -7),
            toastLabel.leadingAnchor.constraint(equalTo: toastContainer.leadingAnchor, constant: 14),
            toastLabel.trailingAnchor.constraint(equalTo: toastContainer.trailingAnchor, constant: -14),

            toastContainer.centerXAnchor.constraint(equalTo: canvasContainer.centerXAnchor),
            toastContainer.topAnchor.constraint(equalTo: canvasContainer.topAnchor, constant: 14),
            toastContainer.widthAnchor.constraint(lessThanOrEqualTo: canvasContainer.widthAnchor, constant: -40)
        ])
    }

    private func setupCallbacks() {
        canvasView.onNavigateNext = { [weak self] in
            self?.step(by: 1, isKeyRepeat: false)
        }
        canvasView.onNavigatePrevious = { [weak self] in
            self?.step(by: -1, isKeyRepeat: false)
        }
        canvasView.onNeedsFullResolution = { [weak self] in
            self?.loadFullResolutionForCurrentImage()
        }
        canvasView.onDroppedURLs = { [weak self] urls in
            self?.open(urls: urls)
        }
        canvasView.onOpenButtonClicked = { [weak self] in
            self?.showOpenPanel()
        }

        folderManager.onItemsChanged = { [weak self] newItems in
            self?.handleFolderItemsChanged(newItems)
        }

        rotationQueue.onWriteSucceeded = { [weak self] url in
            self?.handleRotationWriteSucceeded(for: url)
        }
        rotationQueue.onWriteFailed = { [weak self] url, error in
            self?.showToast("Couldn't save rotation for \(url.lastPathComponent): \(error.localizedDescription)")
        }

        sidebarVC.browserVC.onSelectImage = { [weak self] url in
            self?.jumpToImage(url: url)
        }
        sidebarVC.browserVC.onMoveToSelected = { [weak self] in
            self?.moveStarredToSelected()
        }
        sidebarVC.browserVC.onMoveToFolder = { [weak self] in
            self?.moveStarredToChosenFolder()
        }
        sidebarVC.browserVC.onCopyToFolder = { [weak self] in
            self?.copyStarredToChosenFolder()
        }
        sidebarVC.browserVC.onCancelTransfer = { [weak self] in
            self?.transferTask?.cancel()
        }
        sidebarVC.browserVC.onGoToParentFolder = { [weak self] in
            self?.openParentFolder()
        }
    }

    private func setupKeyMonitor() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window?.isKeyWindow == true else { return event }
            if self.handleKeyEvent(event) {
                return nil
            }
            return event
        }
    }

    // MARK: - Keyboard Handling

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        // Ignore if user is typing in a text field
        if let responder = window?.firstResponder, responder is NSTextView {
            return false
        }

        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

        // Escape exits crop mode
        if event.keyCode == 53 {
            if isCropMode {
                exitCropMode()
                return true
            }
            return false
        }

        // Chrome / Firefox / native macOS zoom keyboard shortcuts:
        // Cmd+=, Cmd++ (Cmd+Shift+=), Cmd+Numpad+, Cmd+-, Cmd+_, Cmd+Numpad-, Cmd+0, Cmd+Numpad0, Cmd+1
        if mods == .command || mods == [.command, .shift] {
            let chars = event.charactersIgnoringModifiers ?? ""
            let keyCode = event.keyCode

            // Zoom In: '=', '+', Numpad '+' (keyCode 69)
            if chars == "=" || chars == "+" || keyCode == 69 || keyCode == 24 {
                if !isCropMode && currentItem != nil {
                    canvasView.zoomIn()
                    return true
                }
            }
            // Zoom Out: '-', '_', Numpad '-' (keyCode 78)
            if chars == "-" || chars == "_" || keyCode == 78 || keyCode == 27 {
                if !isCropMode && currentItem != nil {
                    canvasView.zoomOut()
                    return true
                }
            }
            // Reset Zoom (Fit to Window): Cmd+0 or Cmd+Numpad 0 (keyCode 82)
            if mods == .command && (chars == "0" || keyCode == 82 || keyCode == 29) {
                if !isCropMode && currentItem != nil {
                    canvasView.zoomToFit()
                    return true
                }
            }
            // Actual Size (100%): Cmd+1
            if mods == .command && (chars == "1" || keyCode == 18) {
                if !isCropMode && currentItem != nil {
                    canvasView.zoomToActualSize()
                    return true
                }
            }
        }

        // Unmodified navigation & action keys
        if mods.isEmpty {
            switch event.keyCode {
            case 124: // Right arrow
                if !isCropMode {
                    step(by: 1, isKeyRepeat: event.isARepeat)
                    return true
                }
            case 123: // Left arrow
                if !isCropMode {
                    step(by: -1, isKeyRepeat: event.isARepeat)
                    return true
                }
            case 115: // Home
                if !isCropMode {
                    jumpToFirst()
                    return true
                }
            case 119: // End
                if !isCropMode {
                    jumpToLast()
                    return true
                }
            default:
                break
            }

            if let chars = event.charactersIgnoringModifiers?.lowercased() {
                switch chars {
                case "c":
                    if !isCropMode && currentItem?.format.canCrop == true {
                        enterCropMode()
                        return true
                    }
                case "s":
                    if !isCropMode && currentItem != nil {
                        toggleStarCurrent()
                        return true
                    }
                default:
                    break
                }
            }
        }

        return false
    }

    // MARK: - Opening Files & Folders

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .folder]
        panel.message = "Choose an image or folder to view"

        panel.beginSheetModal(for: window!) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.open(urls: [url])
        }
    }

    func open(urls: [URL]) {
        guard let first = urls.first else { return }
        if isCropMode {
            exitCropMode()
        }
        flushCurrentPendingRotation()

        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir)
        guard exists else {
            showToast("File not found: \(first.lastPathComponent)")
            return
        }

        if isDir.boolValue {
            openFolder(first)
        } else {
            openSingleFile(first)
        }
    }

    private func openSingleFile(_ fileURL: URL) {
        guard let singleItem = FolderItem(url: fileURL) else {
            showToast("Unsupported file format: \(fileURL.lastPathComponent)")
            return
        }

        let parentFolder = singleItem.url.deletingLastPathComponent()
        let folderChanged = folderManager.folderURL != parentFolder

        if folderChanged {
            mainCache.removeAll()
            thumbnailCache.removeAll()
            prefetchManager.cancelAll()
            starredNames = sidecarStore.loadStarred(for: parentFolder)
        }

        // Display the single file immediately without waiting for folder enumeration
        items = [singleItem]
        currentIndex = 0
        displayCurrentImage(isKeyRepeat: false)
        updateUIState()

        folderManager.openFile(singleItem.url) { [weak self] enumerated, index in
            guard let self else { return }
            self.items = enumerated
            self.currentIndex = enumerated.isEmpty ? -1 : index
            self.updateUIState()
            self.updateSidebarFolderList()
            self.schedulePrefetch()
        }
    }

    private func openFolder(_ folderURL: URL) {
        mainCache.removeAll()
        thumbnailCache.removeAll()
        prefetchManager.cancelAll()
        starredNames = sidecarStore.loadStarred(for: folderURL)

        folderManager.openFolder(folderURL) { [weak self] enumerated in
            guard let self else { return }
            self.items = enumerated
            if enumerated.isEmpty {
                self.currentIndex = -1
                self.canvasView.display(image: nil)
                self.sidebarVC.infoVC.clear()
                self.showToast("No supported images in \(folderURL.lastPathComponent)")
            } else {
                self.currentIndex = 0
                self.displayCurrentImage(isKeyRepeat: false)
            }
            self.updateUIState()
            self.updateSidebarFolderList()
        }
    }

    private func openParentFolder() {
        guard !isCropMode, let currentFolder = folderManager.folderURL else { return }
        let parent = currentFolder.deletingLastPathComponent()
        guard parent != currentFolder else { return }
        openFolder(parent)
    }

    private func handleFolderItemsChanged(_ newItems: [FolderItem]) {
        let previousURL = currentItem?.url
        let previousIndex = currentIndex
        items = newItems

        if items.isEmpty {
            currentIndex = -1
            if isCropMode { exitCropMode() }
            canvasView.display(image: nil)
            sidebarVC.infoVC.clear()
        } else if let prevURL = previousURL, let newIdx = items.firstIndex(where: { $0.url == prevURL }) {
            // Keep the current image seamlessly
            currentIndex = newIdx
        } else {
            // Current file was removed or renamed outside app; stay at closest valid index
            let clamped = max(0, min(items.count - 1, previousIndex))
            currentIndex = clamped
            displayCurrentImage(isKeyRepeat: false)
        }

        updateUIState()
        updateSidebarFolderList()
        schedulePrefetch()
    }

    // MARK: - Navigation

    func step(by delta: Int, isKeyRepeat: Bool) {
        guard !isCropMode, !items.isEmpty else { return }
        let target = max(0, min(items.count - 1, currentIndex + delta))
        guard target != currentIndex else { return }

        flushCurrentPendingRotation()
        lastNavDirection = delta >= 0 ? 1 : -1
        currentIndex = target
        displayCurrentImage(isKeyRepeat: isKeyRepeat)
        updateUIState()
        sidebarVC.browserVC.updateCurrentSelection(currentItem?.url)
    }

    func jumpToFirst() {
        guard !isCropMode, !items.isEmpty, currentIndex != 0 else { return }
        flushCurrentPendingRotation()
        lastNavDirection = 1
        currentIndex = 0
        displayCurrentImage(isKeyRepeat: false)
        updateUIState()
        sidebarVC.browserVC.updateCurrentSelection(currentItem?.url)
    }

    func jumpToLast() {
        guard !isCropMode, !items.isEmpty, currentIndex != items.count - 1 else { return }
        flushCurrentPendingRotation()
        lastNavDirection = -1
        currentIndex = items.count - 1
        displayCurrentImage(isKeyRepeat: false)
        updateUIState()
        sidebarVC.browserVC.updateCurrentSelection(currentItem?.url)
    }

    private func jumpToImage(url: URL) {
        guard !isCropMode else { return }
        let std = url.standardizedFileURL
        guard let idx = items.firstIndex(where: { $0.url == std }), idx != currentIndex else { return }
        flushCurrentPendingRotation()
        lastNavDirection = idx > currentIndex ? 1 : -1
        currentIndex = idx
        displayCurrentImage(isKeyRepeat: false)
        updateUIState()
        sidebarVC.browserVC.updateCurrentSelection(currentItem?.url)
    }

    // MARK: - Image Display & Decoding

    private var targetScreenMaxPixels: Int {
        let screen = window?.screen ?? NSScreen.main
        let scale = screen?.backingScaleFactor ?? 2.0
        let size = screen?.frame.size ?? CGSize(width: 1728, height: 1117)
        return max(1600, Int(max(size.width, size.height) * scale))
    }

    private func displayCurrentImage(isKeyRepeat: Bool) {
        primaryDecodeTask?.cancel()
        fullResDecodeTask?.cancel()
        gifDecodeTask?.cancel()
        metadataTask?.cancel()
        repeatSettleWorkItem?.cancel()

        guard let item = currentItem else {
            canvasView.display(image: nil)
            sidebarVC.infoVC.clear()
            return
        }

        let url = item.url
        let pendingTurns = rotationQueue.pendingQuarterTurns(for: url)
        let screenMax = targetScreenMaxPixels

        // Fast path: cache hit (< 1ms!)
        if let cached = mainCache.getBestDisplayImage(url: url) {
            canvasView.display(image: cached, pendingQuarterTurnsCW: pendingTurns)
            if !isKeyRepeat {
                loadGIFIfNeeded(item: item)
                loadMetadata(for: item, previewImage: cached.cgImage, pendingTurns: pendingTurns)
                schedulePrefetch()
            } else {
                scheduleRepeatSettle(for: item)
            }
            return
        }

        // If holding arrow key and not cached, skip full decode until repeat settles;
        // show thumbnail immediately if already in thumbnail cache.
        if isKeyRepeat {
            if let thumb = thumbnailCache.get(url: url, variant: .thumbnail) {
                canvasView.display(image: thumb, pendingQuarterTurnsCW: pendingTurns)
            }
            scheduleRepeatSettle(for: item)
            return
        }

        // Cache miss on single step: decode downsampled on high-priority background thread
        primaryDecodeTask = Task { @MainActor [weak self, mainCache] in
            let decoded: DecodedImage? = await Task.detached(priority: .userInitiated) {
                guard !Task.isCancelled else { return nil }
                return ImageDecoder.decodeDownsampled(url: url, maxPixelSize: screenMax)
            }.value
            guard !Task.isCancelled, let self else { return }
            if let decoded {
                mainCache.set(decoded, for: url, variant: .fit)
            }
            guard self.currentItem?.url == url else { return }
            let turns = self.rotationQueue.pendingQuarterTurns(for: url)
            if let decoded {
                self.canvasView.display(image: decoded, pendingQuarterTurnsCW: turns)
                self.loadGIFIfNeeded(item: item)
                self.loadMetadata(for: item, previewImage: decoded.cgImage, pendingTurns: turns)
                self.schedulePrefetch()
            } else {
                self.canvasView.display(image: nil)
                self.showToast("Could not decode \(item.fileName)")
            }
        }
    }

    private func scheduleRepeatSettle(for item: FolderItem) {
        repeatSettleWorkItem?.cancel()
        let url = item.url
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.currentItem?.url == url else { return }
            self.displayCurrentImage(isKeyRepeat: false)
        }
        repeatSettleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func loadFullResolutionForCurrentImage() {
        fullResDecodeTask?.cancel()
        guard let item = currentItem else { return }
        let url = item.url

        if let full = mainCache.get(url: url, variant: .full) {
            canvasView.upgradeToFullResolution(full)
            return
        }

        fullResDecodeTask = Task { @MainActor [weak self, mainCache] in
            let full: DecodedImage? = await Task.detached(priority: .userInitiated) {
                guard !Task.isCancelled else { return nil }
                return ImageDecoder.decodeFullResolution(url: url)
            }.value
            guard !Task.isCancelled, let full else { return }
            mainCache.set(full, for: url, variant: .full)
            guard let self, self.currentItem?.url == url else { return }
            self.canvasView.upgradeToFullResolution(full)
        }
    }

    private func loadGIFIfNeeded(item: FolderItem) {
        gifDecodeTask?.cancel()
        guard item.format.isAnimatedCapable, !isCropMode else { return }
        let url = item.url
        gifDecodeTask = Task { @MainActor [weak self] in
            let frames: [AnimatedFrame]? = await Task.detached(priority: .utility) {
                guard !Task.isCancelled else { return nil }
                return ImageDecoder.decodeAnimatedGIF(url: url)
            }.value
            guard !Task.isCancelled, let frames else { return }
            guard let self, self.currentItem?.url == url, !self.isCropMode else { return }
            self.canvasView.startGIFAnimation(frames: frames)
        }
    }

    private func loadMetadata(for item: FolderItem, previewImage: CGImage?, pendingTurns: Int) {
        metadataTask?.cancel()
        let url = item.url
        metadataTask = Task { @MainActor [weak self] in
            let meta: ImageMetadata = await Task.detached(priority: .utility) {
                ImageMetadata.load(from: url, pendingQuarterTurnsCW: pendingTurns)
            }.value
            guard !Task.isCancelled, let self, self.currentItem?.url == url else { return }
            self.sidebarVC.infoVC.update(metadata: meta, previewImage: previewImage)
        }
    }

    private func schedulePrefetch() {
        guard !items.isEmpty, currentIndex >= 0 else { return }
        prefetchManager.updatePrefetch(
            items: items,
            currentIndex: currentIndex,
            direction: lastNavDirection,
            maxPixelSize: targetScreenMaxPixels
        )
    }

    // MARK: - Rotation

    @objc func rotateLeft(_ sender: Any?) {
        rotateCurrent(deltaQuarterTurnsCW: -1)
    }

    @objc func rotateRight(_ sender: Any?) {
        rotateCurrent(deltaQuarterTurnsCW: 1)
    }

    private func rotateCurrent(deltaQuarterTurnsCW delta: Int) {
        guard !isCropMode, let item = currentItem, item.format.canRotate else { return }
        let totalTurns = rotationQueue.enqueueRotation(for: item.url, deltaQuarterTurnsCW: delta)
        canvasView.setPendingQuarterTurnsCW(totalTurns)
        loadMetadata(for: item, previewImage: canvasView.currentImage?.cgImage, pendingTurns: totalTurns)
    }

    private func flushCurrentPendingRotation() {
        guard let url = currentItem?.url else { return }
        if rotationQueue.pendingQuarterTurns(for: url) != 0 {
            rotationQueue.flush(url: url)
        }
    }

    private func handleRotationWriteSucceeded(for url: URL) {
        mainCache.removeAll(for: url)
        thumbnailCache.removeAll(for: url)
        updateSidebarFolderList()

        // If still viewing this image, silently reload rotated bitmap so pendingTurns resets to 0
        guard let current = currentItem, current.url == url, !isCropMode else { return }
        let screenMax = targetScreenMaxPixels
        Task { @MainActor [weak self, mainCache] in
            let decoded: DecodedImage? = await Task.detached(priority: .userInitiated) {
                ImageDecoder.decodeDownsampled(url: url, maxPixelSize: screenMax)
            }.value
            guard let decoded else { return }
            mainCache.set(decoded, for: url, variant: .fit)
            guard let self, self.currentItem?.url == url, !self.isCropMode else { return }
            let nowPending = self.rotationQueue.pendingQuarterTurns(for: url)
            self.canvasView.display(image: decoded, pendingQuarterTurnsCW: nowPending, preserveZoom: true)
            self.loadMetadata(for: current, previewImage: decoded.cgImage, pendingTurns: nowPending)
        }
    }

    func flushAllRotationsSync() {
        rotationQueue.flushAllSync()
    }

    // MARK: - Crop Mode

    @objc func toggleCropMode(_ sender: Any?) {
        if isCropMode {
            exitCropMode()
        } else {
            enterCropMode()
        }
    }

    private func enterCropMode() {
        guard let item = currentItem, item.format.canCrop, canvasView.currentImage != nil else { return }
        isCropMode = true
        canvasView.setCropModeActive(true)
        sidebarVC.browserVC.setInteractionDisabled(true)

        let overlay = CropOverlayView(canvasView: canvasView)
        overlay.configure(
            imagePixelSize: canvasView.effectiveDisplayPixelSize,
            canSaveInPlace: item.format.canSaveInPlace
        )
        overlay.onCancel = { [weak self] in
            self?.exitCropMode()
        }
        overlay.onSave = { [weak self] cropRect in
            self?.handleCropSave(cropRect: cropRect)
        }
        overlay.onSaveAs = { [weak self] cropRect in
            self?.handleCropSaveAs(cropRect: cropRect)
        }

        canvasContainer.addSubview(overlay, positioned: .below, relativeTo: toastContainer)
        overlay.frame = canvasContainer.bounds
        cropOverlay = overlay
        window?.makeFirstResponder(overlay)
        updateUIState()
    }

    private func exitCropMode() {
        guard isCropMode else { return }
        isCropMode = false
        cropOverlay?.removeFromSuperview()
        cropOverlay = nil
        canvasView.setCropModeActive(false)
        sidebarVC.browserVC.setInteractionDisabled(false)
        window?.makeFirstResponder(canvasView)
        updateUIState()

        if let item = currentItem {
            loadGIFIfNeeded(item: item)
        }
    }

    private func handleCropSave(cropRect: CGRect) {
        guard let item = currentItem,
              item.format.canSaveInPlace,
              let outputFormat = CropOutputFormat(imageFormat: item.format) else { return }

        let skipConfirm = UserDefaults.standard.bool(forKey: Self.skipCropConfirmKey)
        if skipConfirm {
            performCropWrite(sourceItem: item, cropRect: cropRect, destinationURL: item.url, outputFormat: outputFormat, isOverwrite: true)
            return
        }

        let alert = NSAlert()
        alert.messageText = "Overwrite \"\(item.fileName)\"?"
        alert.informativeText = "Saving will replace the original image on disk with the cropped version."
        alert.alertStyle = .warning
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't ask again"
        alert.addButton(withTitle: "Overwrite")
        alert.addButton(withTitle: "Cancel")

        alert.beginSheetModal(for: window!) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            if alert.suppressionButton?.state == .on {
                UserDefaults.standard.set(true, forKey: Self.skipCropConfirmKey)
            }
            self.performCropWrite(sourceItem: item, cropRect: cropRect, destinationURL: item.url, outputFormat: outputFormat, isOverwrite: true)
        }
    }

    private func handleCropSaveAs(cropRect: CGRect) {
        guard let item = currentItem else { return }

        let panel = NSSavePanel()
        panel.directoryURL = item.url.deletingLastPathComponent()
        panel.canCreateDirectories = true

        let formatPopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 140, height: 26), pullsDown: false)
        var selectedFormat: CropOutputFormat = CropOutputFormat(imageFormat: item.format) ?? .png

        if !item.format.canSaveInPlace {
            // Read-only formats like WebP offer PNG or JPEG
            let accessory = NSStackView()
            accessory.orientation = .horizontal
            accessory.alignment = .centerY
            accessory.spacing = 8
            accessory.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)

            let label = NSTextField(labelWithString: "Format:")
            formatPopup.addItems(withTitles: ["PNG (Lossless)", "JPEG (92% Quality)"])
            formatPopup.selectItem(at: 0)
            accessory.addArrangedSubview(label)
            accessory.addArrangedSubview(formatPopup)
            panel.accessoryView = accessory
            panel.allowedContentTypes = [.png, .jpeg]
        } else {
            switch selectedFormat {
            case .jpeg: panel.allowedContentTypes = [.jpeg]
            case .png: panel.allowedContentTypes = [.png]
            case .heic: panel.allowedContentTypes = [.heic]
            }
        }

        panel.nameFieldStringValue = ImageCropper.defaultSaveAsFileName(for: item.url, outputFormat: selectedFormat)

        panel.beginSheetModal(for: window!) { [weak self] response in
            guard let self, response == .OK, var destURL = panel.url else { return }
            if !item.format.canSaveInPlace {
                selectedFormat = (formatPopup.indexOfSelectedItem == 1) ? .jpeg : .png
                let targetExt = selectedFormat.fileExtension
                if destURL.pathExtension.lowercased() != targetExt && !(selectedFormat == .jpeg && destURL.pathExtension.lowercased() == "jpeg") {
                    destURL = destURL.deletingPathExtension().appendingPathExtension(targetExt)
                }
            }
            let isOverwrite = destURL.standardizedFileURL == item.url.standardizedFileURL
            self.performCropWrite(sourceItem: item, cropRect: cropRect, destinationURL: destURL, outputFormat: selectedFormat, isOverwrite: isOverwrite)
        }
    }

    private func performCropWrite(
        sourceItem: FolderItem,
        cropRect: CGRect,
        destinationURL: URL,
        outputFormat: CropOutputFormat,
        isOverwrite: Bool
    ) {
        let pendingTurns = rotationQueue.pendingQuarterTurns(for: sourceItem.url)

        Task { @MainActor [weak self] in
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try ImageCropper.cropImage(
                        sourceURL: sourceItem.url,
                        cropRect: cropRect,
                        pendingQuarterTurnsCW: pendingTurns,
                        destinationURL: destinationURL,
                        outputFormat: outputFormat
                    )
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self else { return }
            switch result {
            case .success:
                if isOverwrite && pendingTurns != 0 {
                    // Cancel any pending rotation since crop already baked the rotated orientation
                    _ = self.rotationQueue.enqueueRotation(for: sourceItem.url, deltaQuarterTurnsCW: -pendingTurns)
                }
                self.mainCache.removeAll(for: destinationURL)
                self.thumbnailCache.removeAll(for: destinationURL)
                self.exitCropMode()
                if isOverwrite {
                    self.displayCurrentImage(isKeyRepeat: false)
                    self.showToast("Saved cropped image")
                } else {
                    self.folderManager.reload()
                    self.showToast("Saved \(destinationURL.lastPathComponent)")
                }
                self.updateSidebarFolderList()
            case .failure(let error):
                self.showToast("Crop failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Starring & Sidecar

    @objc func toggleStar(_ sender: Any?) {
        toggleStarCurrent()
    }

    private func toggleStarCurrent() {
        guard !isCropMode, let item = currentItem, let folderURL = folderManager.folderURL else { return }
        if starredNames.contains(item.fileName) {
            starredNames.remove(item.fileName)
        } else {
            starredNames.insert(item.fileName)
        }
        updateStarToolbarItem()
        updateSidebarToolbarItem()
        sidebarVC.browserVC.updateStarred(starredNames)

        let snapshot = starredNames
        Task.detached(priority: .utility) { [sidecarStore] in
            try? sidecarStore.saveStarred(snapshot, for: folderURL)
        }
    }

    // MARK: - Starred Actions (Move to Selected / Move to / Copy to)

    private var starredItemsInFolder: [FolderItem] {
        items.filter { starredNames.contains($0.fileName) }
    }

    @objc func moveStarredToSelectedAction(_ sender: Any?) {
        moveStarredToSelected()
    }

    private func moveStarredToSelected() {
        guard !isCropMode, let folderURL = folderManager.folderURL else { return }
        let targets = starredItemsInFolder
        guard !targets.isEmpty else { return }

        let selectedDir = folderURL.appendingPathComponent(FileTransferManager.defaultSelectedFolderName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: selectedDir, withIntermediateDirectories: true)
        } catch {
            showToast("Could not create Selected folder: \(error.localizedDescription)")
            return
        }

        runTransfer(items: targets, to: selectedDir, mode: .move)
    }

    @objc func moveStarredToFolderAction(_ sender: Any?) {
        moveStarredToChosenFolder()
    }

    private func moveStarredToChosenFolder() {
        guard !isCropMode, !starredItemsInFolder.isEmpty else { return }
        chooseDestinationFolder(prompt: "Move") { [weak self] destURL in
            guard let self else { return }
            self.runTransfer(items: self.starredItemsInFolder, to: destURL, mode: .move)
        }
    }

    @objc func copyStarredToFolderAction(_ sender: Any?) {
        copyStarredToChosenFolder()
    }

    private func copyStarredToChosenFolder() {
        guard !isCropMode, !starredItemsInFolder.isEmpty else { return }
        chooseDestinationFolder(prompt: "Copy") { [weak self] destURL in
            guard let self else { return }
            self.runTransfer(items: self.starredItemsInFolder, to: destURL, mode: .copy)
        }
    }

    private func chooseDestinationFolder(prompt: String, completion: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        panel.directoryURL = folderManager.folderURL

        panel.beginSheetModal(for: window!) { response in
            guard response == .OK, let url = panel.url else { return }
            completion(url)
        }
    }

    private func runTransfer(items targetItems: [FolderItem], to destinationFolder: URL, mode: FileTransferMode) {
        guard let folderURL = folderManager.folderURL, !targetItems.isEmpty else { return }
        flushCurrentPendingRotation()

        let urls = targetItems.map { $0.url }
        let sameVolumeMove = (mode == .move) && FileTransferManager.isSameVolume(sourceDir: folderURL, destDir: destinationFolder)

        transferTask?.cancel()
        transferTask = Task { [weak self] in
            guard let self else { return }

            let result = await FileTransferManager.transfer(
                files: urls,
                to: destinationFolder,
                mode: mode
            ) { [weak self] progress in
                // Show progress UI for copies or cross-volume moves (or multi-item transfers)
                if !sameVolumeMove || progress.total > 50 {
                    DispatchQueue.main.async {
                        self?.sidebarVC.browserVC.showTransferProgress(progress)
                    }
                }
            }

            await MainActor.run {
                self.finishTransfer(result: result, mode: mode, folderURL: folderURL)
            }
        }
    }

    private func finishTransfer(result: TransferResult, mode: FileTransferMode, folderURL: URL) {
        sidebarVC.browserVC.showTransferProgress(nil)
        transferTask = nil

        let movedCount = result.succeededSourceURLs.count

        if mode == .move && movedCount > 0 {
            let movedURLSet = Set(result.succeededSourceURLs.map { $0.standardizedFileURL })
            let movedNames = Set(result.succeededSourceURLs.map { $0.lastPathComponent })
            let previousURL = currentItem?.url
            let previousIdx = currentIndex

            folderManager.removeItems(urls: movedURLSet)
            items = folderManager.items
            for u in movedURLSet {
                mainCache.removeAll(for: u)
                thumbnailCache.removeAll(for: u)
            }
            starredNames.subtract(movedNames)
            let updatedStars = starredNames
            Task.detached(priority: .utility) { [sidecarStore] in
                try? sidecarStore.saveStarred(updatedStars, for: folderURL)
            }

            if items.isEmpty {
                currentIndex = -1
                canvasView.display(image: nil)
                sidebarVC.infoVC.clear()
            } else if let prevURL = previousURL, let stillHere = items.firstIndex(where: { $0.url == prevURL }) {
                currentIndex = stillHere
            } else {
                // Current image was moved: show the next image in folder
                currentIndex = max(0, min(items.count - 1, previousIdx))
                displayCurrentImage(isKeyRepeat: false)
            }

            updateUIState()
            updateSidebarFolderList()
            schedulePrefetch()
        }

        let verb = mode == .move ? "Moved" : "Copied"
        let folderName = result.destinationFolder.lastPathComponent
        var message: String
        if result.wasCancelled {
            message = "Cancelled (\(verb.lowercased()) \(movedCount))"
        } else if !result.failedItems.isEmpty {
            message = "\(verb) \(movedCount) to \(folderName) (\(result.failedItems.count) failed)"
        } else {
            let noun = movedCount == 1 ? "image" : "images"
            message = "\(verb) \(movedCount) \(noun) to \(folderName)"
        }

        sidebarVC.browserVC.showTransferComplete(message: message, revealURLs: result.destinationURLs)
        showToast(message)
    }

    // MARK: - Copy Image to Clipboard (⌘C)

    @objc func copy(_ sender: Any?) {
        guard let item = currentItem else { return }
        let url = item.url
        let pendingTurns = rotationQueue.pendingQuarterTurns(for: url)
        let cropRect = isCropMode ? cropOverlay?.cropRectPixels : nil
        let cachedFull = mainCache.get(url: url, variant: .full)?.cgImage
        let fallbackDisplayed = canvasView.currentImage?.cgImage

        Task { @MainActor [weak self] in
            let encoded: (png: Data?, tiff: Data?)? = await Task.detached(priority: .userInitiated) {
                let cgImage = cachedFull ?? ImageDecoder.decodeFullResolution(url: url)?.cgImage ?? fallbackDisplayed
                guard var working = cgImage else { return nil }

                if pendingTurns != 0, let rotated = ImageRotator.rotateCGImage(working, quarterTurnsClockwise: pendingTurns) {
                    working = rotated
                }

                if let cropRect {
                    let bounds = CGRect(x: 0, y: 0, width: working.width, height: working.height)
                    let clamped = cropRect.integral.intersection(bounds)
                    if !clamped.isNull, clamped.width >= 1, clamped.height >= 1, let cropped = working.cropping(to: clamped) {
                        working = cropped
                    }
                }

                let rep = NSBitmapImageRep(cgImage: working)
                let pngData = rep.representation(using: .png, properties: [:])
                let tiffData = rep.representation(using: .tiff, properties: [:])
                return (pngData, tiffData)
            }.value

            guard let self, let encoded, (encoded.png != nil || encoded.tiff != nil) else {
                self?.showToast("Could not copy image to clipboard")
                return
            }

            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            let pbItem = NSPasteboardItem()
            if let png = encoded.png {
                pbItem.setData(png, forType: .png)
            }
            if let tiff = encoded.tiff {
                pbItem.setData(tiff, forType: .tiff)
            }
            pasteboard.writeObjects([pbItem])

            self.showToast(cropRect != nil ? "Copied cropped area to clipboard" : "Copied image to clipboard")
        }
    }

    // MARK: - Zoom Menu Actions

    @objc func zoomInAction(_ sender: Any?) {
        canvasView.zoomIn()
    }

    @objc func zoomOutAction(_ sender: Any?) {
        canvasView.zoomOut()
    }

    @objc func zoomToFitAction(_ sender: Any?) {
        canvasView.zoomToFit()
    }

    @objc func zoomToActualSizeAction(_ sender: Any?) {
        canvasView.zoomToActualSize()
    }

    // MARK: - Sidebar Toggle & Split View

    @objc func toggleSidebar(_ sender: Any?) {
        isSidebarVisible.toggle()
        UserDefaults.standard.set(isSidebarVisible, forKey: Self.sidebarVisibleKey)

        let sidebarView = sidebarVC.view
        if isSidebarVisible {
            sidebarView.isHidden = false
            if !splitView.arrangedSubviews.contains(sidebarView) {
                splitView.addArrangedSubview(sidebarView)
            }
            layoutSplitView()
            updateSidebarFolderList()
        } else {
            let currentW = sidebarView.frame.width
            if currentW >= Self.minSidebarWidth && currentW <= Self.maxSidebarWidth {
                savedSidebarWidth = currentW
                UserDefaults.standard.set(Double(savedSidebarWidth), forKey: Self.sidebarWidthKey)
            }
            if splitView.arrangedSubviews.contains(sidebarView) {
                splitView.removeArrangedSubview(sidebarView)
                sidebarView.removeFromSuperview()
            }
            layoutSplitView()
        }

        updateSidebarToolbarItem()
    }

    private func layoutSplitView(updateDivider: Bool = true) {
        let totalWidth = splitView.bounds.width
        let height = splitView.bounds.height
        guard totalWidth > 0, height > 0 else { return }

        let sidebarView = sidebarVC.view
        if isSidebarVisible && splitView.arrangedSubviews.contains(sidebarView) {
            let dividerThickness = splitView.dividerThickness
            let maxAllowedSidebar = max(Self.minSidebarWidth, totalWidth - 360 - dividerThickness)
            let sidebarW = max(Self.minSidebarWidth, min(min(Self.maxSidebarWidth, maxAllowedSidebar), savedSidebarWidth))
            let canvasW = max(200, totalWidth - sidebarW - dividerThickness)
            canvasContainer.frame = NSRect(x: 0, y: 0, width: canvasW, height: height)
            sidebarView.frame = NSRect(x: canvasW + dividerThickness, y: 0, width: totalWidth - canvasW - dividerThickness, height: height)
            if updateDivider {
                splitView.setPosition(canvasW, ofDividerAt: 0)
            }
            sidebarView.needsLayout = true
        } else {
            canvasContainer.frame = NSRect(x: 0, y: 0, width: totalWidth, height: height)
        }
        canvasContainer.needsLayout = true
        canvasView.needsLayout = true
    }

    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        false
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(360, splitView.bounds.width - Self.maxSidebarWidth)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(360, splitView.bounds.width - Self.minSidebarWidth)
    }

    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
        layoutSplitView(updateDivider: false)
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard isSidebarVisible, splitView.arrangedSubviews.contains(sidebarVC.view) else { return }
        let width = sidebarVC.view.frame.width
        if width >= Self.minSidebarWidth && width <= Self.maxSidebarWidth {
            savedSidebarWidth = width
            UserDefaults.standard.set(Double(width), forKey: Self.sidebarWidthKey)
        }
    }

    private func updateSidebarToolbarItem() {
        if let button = sidebarToggleItem?.view as? NSButton {
            button.contentTintColor = isSidebarVisible ? NSColor.controlAccentColor : nil
        }
    }

    // MARK: - UI State & Toast

    private func updateUIState() {
        if let item = currentItem {
            window?.title = "\(item.fileName) — \(currentIndex + 1) of \(items.count)"
        } else {
            window?.title = "Image Preview Plus"
        }

        let hasImage = currentItem != nil
        let canRotate = !isCropMode && (currentItem?.format.canRotate ?? false)
        let canCrop = currentItem?.format.canCrop ?? false

        rotateLeftItem?.isEnabled = canRotate
        rotateRightItem?.isEnabled = canRotate
        cropItem?.isEnabled = hasImage && canCrop
        starItem?.isEnabled = hasImage && !isCropMode

        updateStarToolbarItem()
        updateSidebarToolbarItem()

        if let cropBtn = cropItem?.view as? NSButton {
            cropBtn.contentTintColor = isCropMode ? NSColor.controlAccentColor : nil
        }

        canvasView.setNavigationAvailability(
            canPrevious: !isCropMode && currentIndex > 0,
            canNext: !isCropMode && currentIndex >= 0 && currentIndex < items.count - 1
        )
    }

    private func updateStarToolbarItem() {
        let isStarred = currentItem.map { starredNames.contains($0.fileName) } ?? false
        if let button = starItem?.view as? NSButton {
            let symbolName = isStarred ? "star.fill" : "star"
            button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: isStarred ? "Unstar" : "Star")
            button.contentTintColor = isStarred ? NSColor.systemYellow : nil
        }
    }

    private func updateSidebarFolderList() {
        sidebarVC.browserVC.update(
            folderURL: folderManager.folderURL,
            items: items,
            starredNames: starredNames,
            currentURL: currentItem?.url
        )
    }

    func showToast(_ message: String, duration: TimeInterval = 2.8) {
        toastHideWorkItem?.cancel()
        toastLabel.stringValue = message
        toastContainer.isHidden = false

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            toastContainer.animator().alphaValue = 1.0
        }

        let hideWork = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                self.toastContainer.animator().alphaValue = 0.0
            }, completionHandler: {
                if self.toastContainer.alphaValue == 0 {
                    self.toastContainer.isHidden = true
                }
            })
        }
        toastHideWorkItem = hideWork
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: hideWork)
    }

    // MARK: - NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.rotateLeft, .rotateRight, .crop, .star, .flexibleSpace, .toggleSidebar]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // Spec: Toolbar, left to right: Rotate left, Rotate right, Crop, Star, Sidebar toggle.
        [.rotateLeft, .rotateRight, .crop, .star, .flexibleSpace, .toggleSidebar]
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 32, height: 24))
        button.bezelStyle = .texturedRounded
        button.imagePosition = .imageOnly
        button.target = self

        switch itemIdentifier {
        case .rotateLeft:
            item.label = "Rotate Left"
            item.toolTip = "Rotate Left (⌘L)"
            button.image = NSImage(systemSymbolName: "rotate.left", accessibilityDescription: "Rotate Left")
            button.action = #selector(rotateLeft(_:))
            item.view = button
            rotateLeftItem = item

        case .rotateRight:
            item.label = "Rotate Right"
            item.toolTip = "Rotate Right (⌘R)"
            button.image = NSImage(systemSymbolName: "rotate.right", accessibilityDescription: "Rotate Right")
            button.action = #selector(rotateRight(_:))
            item.view = button
            rotateRightItem = item

        case .crop:
            item.label = "Crop"
            item.toolTip = "Crop Image (C)"
            button.image = NSImage(systemSymbolName: "crop", accessibilityDescription: "Crop")
            button.action = #selector(toggleCropMode(_:))
            item.view = button
            cropItem = item

        case .star:
            item.label = "Star"
            item.toolTip = "Star / Unstar (S)"
            button.image = NSImage(systemSymbolName: "star", accessibilityDescription: "Star")
            button.action = #selector(toggleStar(_:))
            item.view = button
            starItem = item

        case .toggleSidebar:
            item.label = "Sidebar"
            item.toolTip = "Toggle Sidebar (⌥⌘S)"
            button.image = NSImage(systemSymbolName: "sidebar.trailing", accessibilityDescription: "Toggle Sidebar")
            button.action = #selector(toggleSidebar(_:))
            item.view = button
            sidebarToggleItem = item

        default:
            return nil
        }

        return item
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        flushAllRotationsSync()
    }
}

extension MainWindowController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else { return true }
        switch action {
        case #selector(NSText.copy(_:)):
            menuItem.title = isCropMode ? "Copy Cropped Image" : "Copy Image"
            return currentItem != nil
        case #selector(rotateLeft(_:)), #selector(rotateRight(_:)):
            return !isCropMode && (currentItem?.format.canRotate ?? false)
        case #selector(toggleCropMode(_:)):
            menuItem.title = isCropMode ? "Cancel Crop" : "Crop"
            return currentItem?.format.canCrop ?? false
        case #selector(toggleStar(_:)):
            let starred = currentItem.map { starredNames.contains($0.fileName) } ?? false
            menuItem.title = starred ? "Unstar Image" : "Star Image"
            return !isCropMode && currentItem != nil
        case #selector(zoomInAction(_:)), #selector(zoomOutAction(_:)),
             #selector(zoomToFitAction(_:)), #selector(zoomToActualSizeAction(_:)):
            return !isCropMode && currentItem != nil
        case #selector(moveStarredToSelectedAction(_:)):
            let count = starredItemsInFolder.count
            menuItem.title = count > 0 ? "Move \(count) Starred to \"Selected\"" : "Move Starred to \"Selected\""
            return !isCropMode && count > 0
        case #selector(moveStarredToFolderAction(_:)):
            let count = starredItemsInFolder.count
            return !isCropMode && count > 0
        case #selector(copyStarredToFolderAction(_:)):
            let count = starredItemsInFolder.count
            return !isCropMode && count > 0
        default:
            return true
        }
    }
}
