import AppKit
import ImagePreviewPlusCore

final class ThumbnailCellItem: NSCollectionViewItem {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("ThumbnailCellItem")

    private let thumbContainer = NSView()
    private let thumbImageView = NSImageView()
    private let starBadge = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")

    private var currentURL: URL?
    private var loadTask: Task<Void, Never>?

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        self.view = root

        thumbContainer.wantsLayer = true
        thumbContainer.layer?.cornerRadius = 6
        thumbContainer.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.6).cgColor
        thumbContainer.layer?.masksToBounds = true
        thumbContainer.translatesAutoresizingMaskIntoConstraints = false

        thumbImageView.imageScaling = .scaleProportionallyUpOrDown
        thumbImageView.imageAlignment = .alignCenter
        thumbImageView.translatesAutoresizingMaskIntoConstraints = false
        thumbContainer.addSubview(thumbImageView)

        let starConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .bold)
        starBadge.image = NSImage(systemSymbolName: "star.fill", accessibilityDescription: "Starred")?
            .withSymbolConfiguration(starConfig)
        starBadge.contentTintColor = NSColor.systemYellow
        starBadge.wantsLayer = true
        starBadge.layer?.shadowColor = NSColor.black.cgColor
        starBadge.layer?.shadowOpacity = 0.75
        starBadge.layer?.shadowRadius = 2.0
        starBadge.layer?.shadowOffset = CGSize(width: 0, height: -1)
        starBadge.isHidden = true
        starBadge.translatesAutoresizingMaskIntoConstraints = false
        thumbContainer.addSubview(starBadge)

        nameLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        nameLabel.textColor = .labelColor
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.maximumNumberOfLines = 1
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(thumbContainer)
        root.addSubview(nameLabel)

        NSLayoutConstraint.activate([
            thumbContainer.topAnchor.constraint(equalTo: root.topAnchor, constant: 4),
            thumbContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 4),
            thumbContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4),
            thumbContainer.bottomAnchor.constraint(equalTo: nameLabel.topAnchor, constant: -4),

            thumbImageView.topAnchor.constraint(equalTo: thumbContainer.topAnchor),
            thumbImageView.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor),
            thumbImageView.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor),
            thumbImageView.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor),

            starBadge.topAnchor.constraint(equalTo: thumbContainer.topAnchor, constant: 5),
            starBadge.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor, constant: -5),
            starBadge.widthAnchor.constraint(equalToConstant: 16),
            starBadge.heightAnchor.constraint(equalToConstant: 16),

            nameLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 4),
            nameLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4),
            nameLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -2),
            nameLabel.heightAnchor.constraint(equalToConstant: 15)
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        currentURL = nil
        thumbImageView.image = nil
        starBadge.isHidden = true
        updateHighlight(isCurrent: false)
    }

    func configure(
        item: FolderItem,
        isCurrent: Bool,
        isStarred: Bool,
        thumbnailCache: ImageCache
    ) {
        let sameURL = (currentURL == item.url)
        currentURL = item.url
        nameLabel.stringValue = item.fileName
        starBadge.isHidden = !isStarred
        updateHighlight(isCurrent: isCurrent)

        if let cached = thumbnailCache.get(url: item.url, variant: .thumbnail) {
            loadTask?.cancel()
            loadTask = nil
            thumbImageView.image = NSImage(
                cgImage: cached.cgImage,
                size: NSSize(width: cached.cgImage.width, height: cached.cgImage.height)
            )
            return
        }

        if sameURL && loadTask != nil {
            return
        }

        loadTask?.cancel()
        thumbImageView.image = nil
        let targetURL = item.url

        loadTask = Task { @MainActor [weak self, thumbnailCache] in
            let decoded: DecodedImage? = await Task.detached(priority: .utility) {
                guard !Task.isCancelled else { return nil }
                return ImageDecoder.decodeThumbnail(url: targetURL, maxPixelSize: 280)
            }.value
            guard !Task.isCancelled, let decoded else { return }
            thumbnailCache.set(decoded, for: targetURL, variant: .thumbnail)
            guard let self, self.currentURL == targetURL else { return }
            self.thumbImageView.image = NSImage(
                cgImage: decoded.cgImage,
                size: NSSize(width: decoded.cgImage.width, height: decoded.cgImage.height)
            )
        }
    }

    func updateHighlight(isCurrent: Bool) {
        if isCurrent {
            thumbContainer.layer?.borderWidth = 2.5
            thumbContainer.layer?.borderColor = NSColor.controlAccentColor.cgColor
            nameLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            nameLabel.textColor = .controlAccentColor
        } else {
            thumbContainer.layer?.borderWidth = 0.5
            thumbContainer.layer?.borderColor = NSColor.separatorColor.cgColor
            nameLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
            nameLabel.textColor = .labelColor
        }
    }
}
