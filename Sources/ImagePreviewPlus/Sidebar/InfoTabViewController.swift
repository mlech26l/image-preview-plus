import AppKit
import ImagePreviewPlusCore

final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

final class InfoTabViewController: NSViewController {
    private let scrollView = NSScrollView()
    private let documentView = FlippedDocumentView()
    private let stackView = NSStackView()
    private let previewContainer = NSView()
    private let previewImageView = NSImageView()
    private let emptyLabel = NSTextField(labelWithString: "No image selected")

    private var currentGPS: (Double, Double)?

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()

    override func loadView() {
        let root = NSView()
        self.view = root

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        documentView.translatesAutoresizingMaskIntoConstraints = false

        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = 14
        stackView.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 18, right: 14)
        stackView.translatesAutoresizingMaskIntoConstraints = false

        // Preview box at top
        previewContainer.wantsLayer = true
        previewContainer.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.35).cgColor
        previewContainer.layer?.cornerRadius = 8
        previewContainer.translatesAutoresizingMaskIntoConstraints = false

        previewImageView.imageScaling = .scaleProportionallyDown
        previewImageView.imageAlignment = .alignCenter
        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(previewImageView)

        NSLayoutConstraint.activate([
            previewContainer.heightAnchor.constraint(equalToConstant: 156),
            previewImageView.topAnchor.constraint(equalTo: previewContainer.topAnchor, constant: 6),
            previewImageView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: -6),
            previewImageView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 6),
            previewImageView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -6)
        ])

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = NSFont.systemFont(ofSize: 13)
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        documentView.addSubview(stackView)
        scrollView.documentView = documentView

        root.addSubview(scrollView)
        root.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            stackView.topAnchor.constraint(equalTo: documentView.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor)
        ])

        clear()
    }

    func clear() {
        currentGPS = nil
        previewImageView.image = nil
        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        emptyLabel.isHidden = false
        scrollView.isHidden = true
    }

    func update(metadata: ImageMetadata, previewImage: CGImage?) {
        emptyLabel.isHidden = true
        scrollView.isHidden = false

        if let cg = previewImage {
            previewImageView.image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        } else {
            previewImageView.image = nil
        }

        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        // Top preview
        stackView.addArrangedSubview(previewContainer)
        previewContainer.widthAnchor.constraint(equalTo: stackView.widthAnchor, constant: -28).isActive = true

        // File section
        var fileRows: [(String, String)] = [
            ("Name", metadata.fileName),
            ("Folder", metadata.folderPath)
        ]
        if let size = metadata.formattedFileSize { fileRows.append(("Size", size)) }
        if !metadata.formatName.isEmpty { fileRows.append(("Format", metadata.formatName)) }
        if let dims = metadata.formattedDimensions { fileRows.append(("Dimensions", dims)) }
        if let profile = metadata.colorProfile { fileRows.append(("Color Profile", profile)) }
        if let created = metadata.createdDate { fileRows.append(("Created", Self.dateFormatter.string(from: created))) }
        if let modified = metadata.modifiedDate { fileRows.append(("Modified", Self.dateFormatter.string(from: modified))) }

        addSection(title: "File", rows: fileRows)

        // Camera (EXIF) section
        if metadata.hasCameraInfo {
            var cameraRows: [(String, String)] = []
            if let make = metadata.cameraMake { cameraRows.append(("Make", make)) }
            if let model = metadata.cameraModel { cameraRows.append(("Model", model)) }
            if let lens = metadata.lensModel { cameraRows.append(("Lens", lens)) }
            if let fl = metadata.focalLength { cameraRows.append(("Focal Length", fl)) }
            if let ap = metadata.aperture { cameraRows.append(("Aperture", ap)) }
            if let shutter = metadata.shutterSpeed { cameraRows.append(("Shutter", shutter)) }
            if let iso = metadata.iso { cameraRows.append(("ISO", iso)) }
            if let taken = metadata.dateTaken { cameraRows.append(("Date Taken", Self.dateFormatter.string(from: taken))) }

            if !cameraRows.isEmpty {
                addSection(title: "Camera", rows: cameraRows)
            }
        }

        // Location (GPS) section
        if metadata.hasLocationInfo, let gpsText = metadata.formattedGPS, let lat = metadata.latitude, let lon = metadata.longitude {
            currentGPS = (lat, lon)
            addSection(title: "Location", rows: [("Coordinates", gpsText)])

            let mapsButton = NSButton(title: "Open in Apple Maps", target: self, action: #selector(openInMaps))
            mapsButton.bezelStyle = .inline
            mapsButton.controlSize = .small
            mapsButton.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            stackView.addArrangedSubview(mapsButton)
        } else {
            currentGPS = nil
        }
    }

    private func addSection(title: String, rows: [(String, String)]) {
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        stackView.addArrangedSubview(separator)
        separator.widthAnchor.constraint(equalTo: stackView.widthAnchor, constant: -28).isActive = true

        let header = NSTextField(labelWithString: title.uppercased())
        header.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        header.textColor = .secondaryLabelColor
        stackView.addArrangedSubview(header)

        let rowsStack = NSStackView()
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 6
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        for (label, value) in rows {
            let row = makeMetadataRow(label: label, value: value)
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }

        stackView.addArrangedSubview(rowsStack)
        rowsStack.widthAnchor.constraint(equalTo: stackView.widthAnchor, constant: -28).isActive = true
    }

    private func makeMetadataRow(label: String, value: String) -> NSView {
        let container = NSStackView()
        container.orientation = .horizontal
        container.alignment = .top
        container.spacing = 8
        container.translatesAutoresizingMaskIntoConstraints = false

        let keyField = NSTextField(labelWithString: label)
        keyField.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        keyField.textColor = .secondaryLabelColor
        keyField.setContentHuggingPriority(.required, for: .horizontal)
        keyField.setContentCompressionResistancePriority(.required, for: .horizontal)
        keyField.widthAnchor.constraint(equalToConstant: 82).isActive = true

        let valueField = NSTextField(wrappingLabelWithString: value)
        valueField.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        valueField.textColor = .labelColor
        valueField.isSelectable = true
        valueField.lineBreakMode = .byTruncatingMiddle
        valueField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        container.addArrangedSubview(keyField)
        container.addArrangedSubview(valueField)
        return container
    }

    @objc private func openInMaps() {
        guard let (lat, lon) = currentGPS else { return }
        if let url = URL(string: "https://maps.apple.com/?ll=\(lat),\(lon)&q=Photo%20Location") {
            NSWorkspace.shared.open(url)
        }
    }
}
