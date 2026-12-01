import AppKit
import ImagePreviewPlusCore

final class BrowserTabViewController: NSViewController, NSCollectionViewDataSource, NSCollectionViewDelegate, NSCollectionViewDelegateFlowLayout {
    enum FilterMode: Int {
        case all = 0
        case starred = 1
    }

    // Callbacks
    var onSelectImage: ((URL) -> Void)?
    var onMoveToSelected: (() -> Void)?
    var onMoveToFolder: (() -> Void)?
    var onCopyToFolder: (() -> Void)?
    var onCancelTransfer: (() -> Void)?
    var onGoToParentFolder: (() -> Void)?

    private let thumbnailCache: ImageCache
    private var allItems: [FolderItem] = []
    private var displayedItems: [FolderItem] = []
    private var starredNames: Set<String> = []
    private var currentURL: URL?
    private var filterMode: FilterMode = .all
    private var isInteractionDisabled: Bool = false

    // Header UI
    private let folderHeaderRow = NSStackView()
    private let folderNameLabel = NSTextField(labelWithString: "No Folder")
    private let upFolderButton = NSButton()
    private let filterControl = NSSegmentedControl(labels: ["All", "Starred"], trackingMode: .selectOne, target: nil, action: nil)

    // Collection view
    private let scrollView = NSScrollView()
    private let collectionView = NSCollectionView()
    private let flowLayout = NSCollectionViewFlowLayout()
    private let emptyFilterLabel = NSTextField(labelWithString: "No starred images yet.\nPress S to star an image.")

    // Bottom starred actions panel
    private let actionsContainer = NSView()
    private let moveToSelectedButton = NSButton(title: "Move to \"Selected\"", target: nil, action: nil)
    private let moveToButton = NSButton(title: "Move to…", target: nil, action: nil)
    private let copyToButton = NSButton(title: "Copy to…", target: nil, action: nil)

    // Progress panel (shown during copy / cross-volume move)
    private let progressContainer = NSStackView()
    private let progressLabel = NSTextField(labelWithString: "")
    private let progressBar = NSProgressIndicator()
    private let cancelTransferButton = NSButton(title: "Cancel", target: nil, action: nil)

    // Completion banner with Reveal in Finder
    private let resultBanner = NSStackView()
    private let resultLabel = NSTextField(labelWithString: "")
    private let revealButton = NSButton(title: "Reveal in Finder", target: nil, action: nil)
    private var lastRevealURLs: [URL] = []

    init(thumbnailCache: ImageCache) {
        self.thumbnailCache = thumbnailCache
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView()
        self.view = root

        setupHeader()
        setupCollectionView()
        setupActionsPanel()

        let topSep = makeSeparator()
        let bottomSep = makeSeparator()

        root.addSubview(folderHeaderRow)
        root.addSubview(filterControl)
        root.addSubview(topSep)
        root.addSubview(scrollView)
        root.addSubview(emptyFilterLabel)
        root.addSubview(bottomSep)
        root.addSubview(actionsContainer)

        NSLayoutConstraint.activate([
            folderHeaderRow.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            folderHeaderRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            folderHeaderRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),

            filterControl.topAnchor.constraint(equalTo: folderHeaderRow.bottomAnchor, constant: 8),
            filterControl.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            filterControl.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),

            topSep.topAnchor.constraint(equalTo: filterControl.bottomAnchor, constant: 8),
            topSep.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topSep.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomSep.topAnchor),

            emptyFilterLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyFilterLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyFilterLabel.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.leadingAnchor, constant: 16),
            emptyFilterLabel.trailingAnchor.constraint(lessThanOrEqualTo: scrollView.trailingAnchor, constant: -16),

            bottomSep.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomSep.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomSep.bottomAnchor.constraint(equalTo: actionsContainer.topAnchor),

            actionsContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            actionsContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            actionsContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        updateActionButtons()
    }

    private func setupHeader() {
        folderHeaderRow.orientation = .horizontal
        folderHeaderRow.alignment = .centerY
        folderHeaderRow.spacing = 6
        folderHeaderRow.translatesAutoresizingMaskIntoConstraints = false

        let folderIcon = NSImageView()
        folderIcon.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        folderIcon.contentTintColor = .secondaryLabelColor
        folderIcon.setContentHuggingPriority(.required, for: .horizontal)

        folderNameLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        folderNameLabel.textColor = .labelColor
        folderNameLabel.lineBreakMode = .byTruncatingMiddle
        folderNameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        upFolderButton.bezelStyle = .accessoryBarAction
        upFolderButton.image = NSImage(systemSymbolName: "arrow.up.to.line", accessibilityDescription: "Parent Folder")
        upFolderButton.toolTip = "Open Parent Folder"
        upFolderButton.target = self
        upFolderButton.action = #selector(handleUpFolder)
        upFolderButton.isEnabled = false
        upFolderButton.setContentHuggingPriority(.required, for: .horizontal)

        folderHeaderRow.addArrangedSubview(folderIcon)
        folderHeaderRow.addArrangedSubview(folderNameLabel)
        folderHeaderRow.addArrangedSubview(upFolderButton)

        filterControl.selectedSegment = 0
        filterControl.segmentStyle = .rounded
        filterControl.target = self
        filterControl.action = #selector(handleFilterChanged)
        filterControl.translatesAutoresizingMaskIntoConstraints = false
    }

    private func setupCollectionView() {
        flowLayout.minimumInteritemSpacing = 6
        flowLayout.minimumLineSpacing = 8
        flowLayout.sectionInset = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)

        collectionView.collectionViewLayout = flowLayout
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = false
        collectionView.backgroundColors = [.clear]
        collectionView.register(ThumbnailCellItem.self, forItemWithIdentifier: ThumbnailCellItem.reuseIdentifier)

        scrollView.documentView = collectionView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyFilterLabel.font = NSFont.systemFont(ofSize: 12)
        emptyFilterLabel.textColor = .secondaryLabelColor
        emptyFilterLabel.alignment = .center
        emptyFilterLabel.maximumNumberOfLines = 3
        emptyFilterLabel.isHidden = true
        emptyFilterLabel.translatesAutoresizingMaskIntoConstraints = false
    }

    private func setupActionsPanel() {
        actionsContainer.translatesAutoresizingMaskIntoConstraints = false

        let mainStack = NSStackView()
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 8
        mainStack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 12, right: 10)
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        // Progress panel
        progressContainer.orientation = .vertical
        progressContainer.alignment = .leading
        progressContainer.spacing = 4
        progressContainer.isHidden = true
        progressContainer.translatesAutoresizingMaskIntoConstraints = false

        let progressTop = NSStackView()
        progressTop.orientation = .horizontal
        progressTop.alignment = .centerY
        progressTop.spacing = 6

        progressLabel.font = NSFont.systemFont(ofSize: 11)
        progressLabel.textColor = .secondaryLabelColor
        progressLabel.lineBreakMode = .byTruncatingMiddle

        cancelTransferButton.bezelStyle = .rounded
        cancelTransferButton.controlSize = .small
        cancelTransferButton.target = self
        cancelTransferButton.action = #selector(handleCancelTransfer)

        progressTop.addArrangedSubview(progressLabel)
        progressTop.addArrangedSubview(cancelTransferButton)

        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.controlSize = .small
        progressBar.style = .bar
        progressBar.translatesAutoresizingMaskIntoConstraints = false

        progressContainer.addArrangedSubview(progressTop)
        progressContainer.addArrangedSubview(progressBar)

        // Completion banner
        resultBanner.orientation = .horizontal
        resultBanner.alignment = .centerY
        resultBanner.spacing = 6
        resultBanner.isHidden = true
        resultBanner.translatesAutoresizingMaskIntoConstraints = false

        resultLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        resultLabel.textColor = .labelColor
        resultLabel.lineBreakMode = .byTruncatingTail

        revealButton.bezelStyle = .inline
        revealButton.controlSize = .small
        revealButton.target = self
        revealButton.action = #selector(handleRevealInFinder)
        revealButton.setContentHuggingPriority(.required, for: .horizontal)

        resultBanner.addArrangedSubview(resultLabel)
        resultBanner.addArrangedSubview(revealButton)

        // Primary action button: Move N to "Selected"
        moveToSelectedButton.bezelStyle = .rounded
        moveToSelectedButton.controlSize = .regular
        moveToSelectedButton.target = self
        moveToSelectedButton.action = #selector(handleMoveToSelected)
        moveToSelectedButton.translatesAutoresizingMaskIntoConstraints = false

        // Secondary buttons row: Move to... / Copy to...
        moveToButton.bezelStyle = .rounded
        moveToButton.controlSize = .regular
        moveToButton.target = self
        moveToButton.action = #selector(handleMoveToFolder)

        copyToButton.bezelStyle = .rounded
        copyToButton.controlSize = .regular
        copyToButton.target = self
        copyToButton.action = #selector(handleCopyToFolder)

        let secondaryRow = NSStackView(views: [moveToButton, copyToButton])
        secondaryRow.orientation = .horizontal
        secondaryRow.distribution = .fillEqually
        secondaryRow.spacing = 6
        secondaryRow.translatesAutoresizingMaskIntoConstraints = false

        mainStack.addArrangedSubview(progressContainer)
        mainStack.addArrangedSubview(resultBanner)
        mainStack.addArrangedSubview(moveToSelectedButton)
        mainStack.addArrangedSubview(secondaryRow)

        actionsContainer.addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: actionsContainer.topAnchor),
            mainStack.bottomAnchor.constraint(equalTo: actionsContainer.bottomAnchor),
            mainStack.leadingAnchor.constraint(equalTo: actionsContainer.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: actionsContainer.trailingAnchor),

            progressContainer.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -20),
            progressTop.widthAnchor.constraint(equalTo: progressContainer.widthAnchor),
            progressBar.widthAnchor.constraint(equalTo: progressContainer.widthAnchor),
            resultBanner.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -20),
            moveToSelectedButton.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -20),
            secondaryRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -20)
        ])
    }

    private func makeSeparator() -> NSBox {
        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        return sep
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        flowLayout.invalidateLayout()
    }

    // MARK: - Public Updates

    func update(
        folderURL: URL?,
        items: [FolderItem],
        starredNames: Set<String>,
        currentURL: URL?
    ) {
        self.allItems = items
        self.starredNames = starredNames
        self.currentURL = currentURL?.standardizedFileURL

        if let folderURL {
            folderNameLabel.stringValue = folderURL.lastPathComponent
            folderNameLabel.toolTip = folderURL.path
            upFolderButton.isEnabled = folderURL.path != "/"
        } else {
            folderNameLabel.stringValue = "No Folder"
            folderNameLabel.toolTip = nil
            upFolderButton.isEnabled = false
        }

        rebuildDisplayedItems()
        updateActionButtons()
        collectionView.reloadData()
        scrollCurrentIntoView()
    }

    func updateCurrentSelection(_ url: URL?) {
        let newStd = url?.standardizedFileURL
        guard newStd != currentURL else { return }
        let oldStd = currentURL
        currentURL = newStd

        // Fast highlight refresh for visible items without full reload
        for visibleItem in collectionView.visibleItems() {
            guard let cell = visibleItem as? ThumbnailCellItem,
                  let idxPath = collectionView.indexPath(for: cell),
                  idxPath.item < displayedItems.count else { continue }
            let item = displayedItems[idxPath.item]
            if item.url == oldStd || item.url == newStd {
                cell.updateHighlight(isCurrent: item.url == newStd)
            }
        }
        scrollCurrentIntoView()
    }

    func updateStarred(_ starredNames: Set<String>) {
        self.starredNames = starredNames
        rebuildDisplayedItems()
        updateActionButtons()
        collectionView.reloadData()
        scrollCurrentIntoView()
    }

    func setInteractionDisabled(_ disabled: Bool) {
        self.isInteractionDisabled = disabled
        updateActionButtons()
    }

    func showTransferProgress(_ progress: TransferProgress?) {
        if let progress {
            resultBanner.isHidden = true
            progressContainer.isHidden = false
            progressBar.doubleValue = progress.fractionCompleted
            progressLabel.stringValue = "\(progress.completed + 1) of \(progress.total): \(progress.currentFileName)"
            moveToSelectedButton.isEnabled = false
            moveToButton.isEnabled = false
            copyToButton.isEnabled = false
        } else {
            progressContainer.isHidden = true
            updateActionButtons()
        }
    }

    func showTransferComplete(message: String, revealURLs: [URL]) {
        progressContainer.isHidden = true
        lastRevealURLs = revealURLs
        resultLabel.stringValue = message
        revealButton.isHidden = revealURLs.isEmpty
        resultBanner.isHidden = false
        updateActionButtons()
    }

    // MARK: - Helpers

    private var activeStarredCount: Int {
        allItems.reduce(0) { $0 + (starredNames.contains($1.fileName) ? 1 : 0) }
    }

    private func rebuildDisplayedItems() {
        let totalCount = allItems.count
        let starredCount = activeStarredCount

        filterControl.setLabel("All (\(totalCount))", forSegment: 0)
        filterControl.setLabel("Starred (\(starredCount))", forSegment: 1)

        switch filterMode {
        case .all:
            displayedItems = allItems
            emptyFilterLabel.stringValue = allItems.isEmpty ? "No images in folder" : ""
            emptyFilterLabel.isHidden = !allItems.isEmpty
        case .starred:
            displayedItems = allItems.filter { starredNames.contains($0.fileName) }
            emptyFilterLabel.stringValue = "No starred images yet.\nPress S to star an image."
            emptyFilterLabel.isHidden = !displayedItems.isEmpty
        }
    }

    private func updateActionButtons() {
        let count = activeStarredCount
        let enabled = count > 0 && !isInteractionDisabled && progressContainer.isHidden

        if count > 0 {
            moveToSelectedButton.title = "Move \(count) to \"Selected\""
            moveToButton.title = "Move \(count) to…"
            copyToButton.title = "Copy \(count) to…"
        } else {
            moveToSelectedButton.title = "Move to \"Selected\""
            moveToButton.title = "Move to…"
            copyToButton.title = "Copy to…"
        }

        moveToSelectedButton.isEnabled = enabled
        moveToButton.isEnabled = enabled
        copyToButton.isEnabled = enabled
    }

    private func scrollCurrentIntoView() {
        guard let currentURL,
              let idx = displayedItems.firstIndex(where: { $0.url == currentURL }) else { return }
        let indexPath = IndexPath(item: idx, section: 0)
        collectionView.scrollToItems(at: [indexPath], scrollPosition: .nearestHorizontalEdge)
    }

    // MARK: - NSCollectionViewDataSource & Delegate

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        displayedItems.count
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        itemForRepresentedObjectAt indexPath: IndexPath
    ) -> NSCollectionViewItem {
        let raw = collectionView.makeItem(withIdentifier: ThumbnailCellItem.reuseIdentifier, for: indexPath)
        guard let cell = raw as? ThumbnailCellItem, indexPath.item < displayedItems.count else {
            return raw
        }
        let item = displayedItems[indexPath.item]
        cell.configure(
            item: item,
            isCurrent: item.url == currentURL,
            isStarred: starredNames.contains(item.fileName),
            thumbnailCache: thumbnailCache
        )
        return cell
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard !isInteractionDisabled, let first = indexPaths.first, first.item < displayedItems.count else {
            collectionView.deselectAll(nil)
            return
        }
        let item = displayedItems[first.item]
        collectionView.deselectAll(nil)
        onSelectImage?(item.url)
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        layout collectionViewLayout: NSCollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> NSSize {
        let insets = flowLayout.sectionInset.left + flowLayout.sectionInset.right
        let spacing = flowLayout.minimumInteritemSpacing
        let availableWidth = max(120, scrollView.contentSize.width - insets)
        let columns: CGFloat = availableWidth >= 340 ? 3 : 2
        let itemWidth = floor((availableWidth - spacing * (columns - 1)) / columns)
        return NSSize(width: max(84, itemWidth), height: max(96, itemWidth * 0.92 + 18))
    }

    // MARK: - Actions

    @objc private func handleFilterChanged() {
        filterMode = FilterMode(rawValue: filterControl.selectedSegment) ?? .all
        rebuildDisplayedItems()
        collectionView.reloadData()
        scrollCurrentIntoView()
    }

    @objc private func handleMoveToSelected() {
        onMoveToSelected?()
    }

    @objc private func handleMoveToFolder() {
        onMoveToFolder?()
    }

    @objc private func handleCopyToFolder() {
        onCopyToFolder?()
    }

    @objc private func handleCancelTransfer() {
        onCancelTransfer?()
    }

    @objc private func handleUpFolder() {
        onGoToParentFolder?()
    }

    @objc private func handleRevealInFinder() {
        guard !lastRevealURLs.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(lastRevealURLs)
    }
}
