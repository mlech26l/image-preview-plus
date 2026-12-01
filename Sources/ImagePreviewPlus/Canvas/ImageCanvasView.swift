import AppKit
import ImagePreviewPlusCore
import QuartzCore

final class ImageCanvasView: NSView {
    enum ViewMode: Equatable {
        case fit
        case explicit(zoom: CGFloat)
    }

    // Callbacks
    var onNavigateNext: (() -> Void)?
    var onNavigatePrevious: (() -> Void)?
    var onNeedsFullResolution: (() -> Void)?
    var onDroppedURLs: (([URL]) -> Void)?
    var onOpenButtonClicked: (() -> Void)?
    var onZoomChanged: ((CGFloat, Bool) -> Void)? // (zoom, isFit)

    // Configuration
    static let maxZoom: CGFloat = 8.0

    // State
    private(set) var currentImage: DecodedImage?
    private(set) var pendingQuarterTurnsCW: Int = 0
    private(set) var viewMode: ViewMode = .fit
    private var panOffset: CGPoint = .zero
    private var cropModeActive: Bool = false
    private var canNavigatePrevious: Bool = false
    private var canNavigateNext: Bool = false
    private var fullResRequested: Bool = false

    // Layers
    private let imageLayer = CALayer()

    // Hover navigation buttons
    private lazy var prevButton = HoverNavButton(
        symbolName: "chevron.left",
        accessibilityLabel: "Previous Image",
        target: self,
        action: #selector(handlePrevButton)
    )
    private lazy var nextButton = HoverNavButton(
        symbolName: "chevron.right",
        accessibilityLabel: "Next Image",
        target: self,
        action: #selector(handleNextButton)
    )

    // Empty state UI
    private let emptyContainer = NSStackView()

    // Interaction state
    private var isDraggingPan = false
    private var dragStartPoint: NSPoint = .zero
    private var dragStartPan: CGPoint = .zero
    private var swipeAccumX: CGFloat = 0
    private var swipeTriggeredForGesture = false
    private var trackingAreaRef: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupView() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 1.0).cgColor
        layer?.masksToBounds = true

        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .trilinear
        imageLayer.minificationFilter = .trilinear
        imageLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer?.addSublayer(imageLayer)

        setupHoverButtons()
        setupEmptyState()

        registerForDraggedTypes([.fileURL])
    }

    private func setupHoverButtons() {
        prevButton.translatesAutoresizingMaskIntoConstraints = false
        nextButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(prevButton)
        addSubview(nextButton)

        NSLayoutConstraint.activate([
            prevButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            prevButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            prevButton.widthAnchor.constraint(equalToConstant: 44),
            prevButton.heightAnchor.constraint(equalToConstant: 44),

            nextButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            nextButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            nextButton.widthAnchor.constraint(equalToConstant: 44),
            nextButton.heightAnchor.constraint(equalToConstant: 44)
        ])
    }

    private func setupEmptyState() {
        emptyContainer.orientation = .vertical
        emptyContainer.alignment = .centerX
        emptyContainer.spacing = 12
        emptyContainer.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView()
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 44, weight: .light)
        iconView.image = NSImage(systemSymbolName: "photo.on.rectangle.angled", accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig)
        iconView.contentTintColor = NSColor(calibratedWhite: 0.55, alpha: 1.0)

        let titleLabel = NSTextField(labelWithString: "Image Preview Plus")
        titleLabel.font = NSFont.systemFont(ofSize: 18, weight: .semibold)
        titleLabel.textColor = NSColor(calibratedWhite: 0.85, alpha: 1.0)

        let subtitleLabel = NSTextField(labelWithString: "Drop an image or folder here, or press ⌘O to open.")
        subtitleLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        subtitleLabel.textColor = NSColor(calibratedWhite: 0.58, alpha: 1.0)

        let openButton = NSButton(title: "Open Image or Folder…", target: self, action: #selector(handleOpenButton))
        openButton.bezelStyle = .rounded
        openButton.controlSize = .large

        emptyContainer.addArrangedSubview(iconView)
        emptyContainer.addArrangedSubview(titleLabel)
        emptyContainer.addArrangedSubview(subtitleLabel)
        emptyContainer.addArrangedSubview(openButton)

        addSubview(emptyContainer)
        NSLayoutConstraint.activate([
            emptyContainer.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyContainer.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    // MARK: - Public API

    func setNavigationAvailability(canPrevious: Bool, canNext: Bool) {
        self.canNavigatePrevious = canPrevious
        self.canNavigateNext = canNext
        if !canPrevious { prevButton.setVisible(false, animated: true) }
        if !canNext { nextButton.setVisible(false, animated: true) }
    }

    func setCropModeActive(_ active: Bool) {
        cropModeActive = active
        if active {
            prevButton.setVisible(false, animated: false)
            nextButton.setVisible(false, animated: false)
            stopGIFAnimation()
            viewMode = .fit
            panOffset = .zero
            updateLayerLayout()
        } else {
            viewMode = .fit
            panOffset = .zero
            updateLayerLayout()
        }
    }

    /// Displays a new image, resetting to fit-to-window mode (unless `preserveZoom` is true).
    func display(
        image: DecodedImage?,
        pendingQuarterTurnsCW: Int = 0,
        preserveZoom: Bool = false
    ) {
        stopGIFAnimation()
        self.currentImage = image
        self.pendingQuarterTurnsCW = ((pendingQuarterTurnsCW % 4) + 4) % 4
        self.fullResRequested = image?.isFullResolution ?? false

        emptyContainer.isHidden = (image != nil)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image?.cgImage
        imageLayer.isHidden = (image == nil)
        CATransaction.commit()

        if !preserveZoom {
            viewMode = .fit
            panOffset = .zero
        }
        updateLayerLayout()
    }

    /// Seamlessly upgrades the displayed bitmap to full resolution without disturbing zoom or pan.
    func upgradeToFullResolution(_ image: DecodedImage) {
        guard currentImage != nil else { return }
        self.currentImage = image
        self.fullResRequested = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image.cgImage
        CATransaction.commit()
    }

    /// Starts GPU-driven Core Animation playback for an animated GIF.
    func startGIFAnimation(frames: [AnimatedFrame]) {
        guard !cropModeActive, frames.count > 1 else { return }
        let totalDuration = frames.reduce(0.0) { $0 + $1.duration }
        guard totalDuration > 0 else { return }

        var keyTimes: [NSNumber] = []
        keyTimes.reserveCapacity(frames.count)
        var elapsed: TimeInterval = 0
        for frame in frames {
            keyTimes.append(NSNumber(value: elapsed / totalDuration))
            elapsed += frame.duration
        }

        let anim = CAKeyframeAnimation(keyPath: "contents")
        anim.values = frames.map { $0.cgImage }
        anim.keyTimes = keyTimes
        anim.duration = totalDuration
        anim.calculationMode = .discrete
        anim.repeatCount = .infinity
        anim.isRemovedOnCompletion = false

        imageLayer.add(anim, forKey: "gifAnimation")
    }

    func stopGIFAnimation() {
        imageLayer.removeAnimation(forKey: "gifAnimation")
    }

    /// Instantly updates the visual rotation preview (0...3 quarter-turns CW).
    func setPendingQuarterTurnsCW(_ turns: Int) {
        pendingQuarterTurnsCW = ((turns % 4) + 4) % 4
        if viewMode == .fit {
            panOffset = .zero
        }
        updateLayerLayout()
    }

    // MARK: - Zoom API

    var effectiveDisplayPixelSize: CGSize {
        guard let image = currentImage else { return .zero }
        let base = image.originalPixelSize
        if pendingQuarterTurnsCW % 2 == 1 {
            return CGSize(width: base.height, height: base.width)
        }
        return base
    }

    var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
    }

    /// Minimum zoom level (fit-to-window; never enlarges images smaller than window beyond 100%).
    var fitZoom: CGFloat {
        let pixelSize = effectiveDisplayPixelSize
        guard pixelSize.width > 0, pixelSize.height > 0, bounds.width > 0, bounds.height > 0 else {
            return 1.0
        }
        let scale = backingScale
        let inset: CGFloat = cropModeActive ? 40.0 : 0.0
        let availW = max(1, (bounds.width - inset * 2) * scale)
        let availH = max(1, (bounds.height - inset * 2) * scale)
        let rawFit = min(availW / pixelSize.width, availH / pixelSize.height)
        return min(rawFit, 1.0)
    }

    var currentZoom: CGFloat {
        switch viewMode {
        case .fit:
            return fitZoom
        case .explicit(let z):
            return max(fitZoom, min(Self.maxZoom, z))
        }
    }

    var isZoomedInPastFit: Bool {
        guard currentImage != nil else { return false }
        let displayed = displayedImageSizeInPoints
        return displayed.width > bounds.width + 1.0 || displayed.height > bounds.height + 1.0
    }

    var displayedImageSizeInPoints: CGSize {
        let px = effectiveDisplayPixelSize
        let scale = backingScale
        let z = currentZoom
        return CGSize(width: px.width * z / scale, height: px.height * z / scale)
    }

    /// Exact frame of the currently displayed (and visually rotated) image in this view's coordinates.
    var displayedImageFrameInView: CGRect {
        let size = displayedImageSizeInPoints
        let centerX = bounds.midX + panOffset.x
        let centerY = bounds.midY + panOffset.y
        return CGRect(
            x: centerX - size.width / 2,
            y: centerY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    func zoomToFit() {
        viewMode = .fit
        panOffset = .zero
        updateLayerLayout()
    }

    func zoomToActualSize(anchorInView: CGPoint? = nil) {
        guard currentImage != nil else { return }
        if fitZoom >= 0.999 {
            // Image is already at 100% in fit mode
            zoomToFit()
            return
        }
        setZoom(1.0, anchorInView: anchorInView ?? CGPoint(x: bounds.midX, y: bounds.midY))
    }

    func zoomIn(anchorInView: CGPoint? = nil) {
        guard currentImage != nil, !cropModeActive else { return }
        let target = min(Self.maxZoom, currentZoom * 1.25)
        setZoom(target, anchorInView: anchorInView ?? CGPoint(x: bounds.midX, y: bounds.midY))
    }

    func zoomOut(anchorInView: CGPoint? = nil) {
        guard currentImage != nil, !cropModeActive else { return }
        let target = currentZoom / 1.25
        setZoom(target, anchorInView: anchorInView ?? CGPoint(x: bounds.midX, y: bounds.midY))
    }

    func setZoom(_ newZoomRaw: CGFloat, anchorInView: CGPoint) {
        guard currentImage != nil, !cropModeActive else { return }
        let minZ = fitZoom
        let clampedZ = max(minZ, min(Self.maxZoom, newZoomRaw))

        if clampedZ <= minZ + 0.0005 {
            viewMode = .fit
            panOffset = .zero
            updateLayerLayout()
            return
        }

        let oldZ = currentZoom
        let viewCenter = CGPoint(x: bounds.midX, y: bounds.midY)
        let v = CGPoint(x: anchorInView.x - viewCenter.x, y: anchorInView.y - viewCenter.y)
        let ratio = clampedZ / max(0.0001, oldZ)
        let newPan = CGPoint(
            x: v.x - (v.x - panOffset.x) * ratio,
            y: v.y - (v.y - panOffset.y) * ratio
        )

        viewMode = .explicit(zoom: clampedZ)
        panOffset = newPan
        updateLayerLayout()
    }

    // MARK: - Layout

    override func layout() {
        super.layout()
        updateLayerLayout()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateLayerLayout()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func updateLayerLayout() {
        guard let image = currentImage else { return }

        // Keep explicit zoom clamped if window grew larger than explicit zoom
        if case .explicit(let z) = viewMode {
            if z <= fitZoom + 0.0005 {
                viewMode = .fit
                panOffset = .zero
            }
        }

        let scale = backingScale
        let z = currentZoom
        let effSize = effectiveDisplayPixelSize
        let dispW = effSize.width * z / scale
        let dispH = effSize.height * z / scale

        // Clamp pan to image edges
        let maxPanX = max(0, (dispW - bounds.width) / 2.0)
        let maxPanY = max(0, (dispH - bounds.height) / 2.0)
        panOffset.x = max(-maxPanX, min(maxPanX, panOffset.x))
        panOffset.y = max(-maxPanY, min(maxPanY, panOffset.y))

        let baseW = image.originalPixelSize.width * z / scale
        let baseH = image.originalPixelSize.height * z / scale

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contentsScale = scale
        imageLayer.bounds = CGRect(x: 0, y: 0, width: baseW, height: baseH)
        imageLayer.position = CGPoint(x: bounds.midX + panOffset.x, y: bounds.midY + panOffset.y)
        let angle = -CGFloat(pendingQuarterTurnsCW) * (.pi / 2.0)
        imageLayer.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        CATransaction.commit()

        // Request full-resolution decode if zoomed beyond the currently decoded bitmap resolution
        if !image.isFullResolution && !fullResRequested {
            let neededW = effSize.width * z
            let neededH = effSize.height * z
            let decodedMax = max(image.decodedPixelSize.width, image.decodedPixelSize.height)
            if max(neededW, neededH) > decodedMax * 1.05 {
                fullResRequested = true
                onNeedsFullResolution?()
            }
        }

        onZoomChanged?(z, viewMode == .fit)
    }

    // MARK: - Mouse & Trackpad Events

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard !cropModeActive, currentImage != nil else {
            prevButton.setVisible(false, animated: true)
            nextButton.setVisible(false, animated: true)
            return
        }
        let loc = convert(event.locationInWindow, from: nil)
        let edgeZone: CGFloat = min(130, bounds.width * 0.22)
        let nearLeft = loc.x >= 0 && loc.x <= edgeZone && bounds.contains(loc)
        let nearRight = loc.x <= bounds.width && loc.x >= bounds.width - edgeZone && bounds.contains(loc)

        prevButton.setVisible(nearLeft && canNavigatePrevious, animated: true)
        nextButton.setVisible(nearRight && canNavigateNext, animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        prevButton.setVisible(false, animated: true)
        nextButton.setVisible(false, animated: true)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard !cropModeActive, currentImage != nil else { return }

        if event.clickCount == 2 {
            let loc = convert(event.locationInWindow, from: nil)
            if viewMode == .fit {
                zoomToActualSize(anchorInView: loc)
            } else {
                zoomToFit()
            }
            return
        }

        if isZoomedInPastFit {
            isDraggingPan = true
            dragStartPoint = convert(event.locationInWindow, from: nil)
            dragStartPan = panOffset
            NSCursor.closedHand.push()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDraggingPan, !cropModeActive else { return }
        let loc = convert(event.locationInWindow, from: nil)
        panOffset = CGPoint(
            x: dragStartPan.x + (loc.x - dragStartPoint.x),
            y: dragStartPan.y + (loc.y - dragStartPoint.y)
        )
        updateLayerLayout()
    }

    override func mouseUp(with event: NSEvent) {
        if isDraggingPan {
            isDraggingPan = false
            NSCursor.pop()
        }
    }

    override func magnify(with event: NSEvent) {
        guard !cropModeActive, currentImage != nil else { return }
        let loc = convert(event.locationInWindow, from: nil)
        let factor = max(0.5, 1.0 + event.magnification)
        setZoom(currentZoom * factor, anchorInView: loc)
    }

    override func scrollWheel(with event: NSEvent) {
        guard !cropModeActive, currentImage != nil else { return }

        let mods = event.modifierFlags.intersection([.command, .control, .option])
        let loc = convert(event.locationInWindow, from: nil)

        // 1. Cmd+scroll or Ctrl+scroll (Chrome/Firefox style) zooms centered on cursor for both mouse & trackpad
        if mods.contains(.command) || mods.contains(.control) {
            let rawY = normalizedWheelDeltaY(for: event)
            guard abs(rawY) > 0.0001 else { return }
            let sensitivity: CGFloat = event.hasPreciseScrollingDeltas ? 0.01 : 0.14
            let clampedDelta = max(-6.0, min(6.0, rawY * sensitivity))
            let factor = exp(clampedDelta)
            setZoom(currentZoom * factor, anchorInView: loc)
            return
        }

        // 2. Mouse scroll wheel (discrete wheel OR smooth-scroll mouse driver with empty gesture phase):
        // vertical wheel zooms centered on cursor; horizontal tilt wheel navigates next/previous.
        let isMouseWheel = !event.hasPreciseScrollingDeltas || (event.phase == [] && event.momentumPhase == [])
        if isMouseWheel {
            let vertical = normalizedWheelDeltaY(for: event)
            let horizontal = abs(event.scrollingDeltaX) > 0.001 ? event.scrollingDeltaX : event.deltaX

            if abs(vertical) >= abs(horizontal), abs(vertical) > 0.0001 {
                let factor: CGFloat
                if event.hasPreciseScrollingDeltas {
                    // Smooth-scrolling mouse driver (e.g. Logitech Options+ / LinearMouse)
                    let clamped = max(-6.0, min(6.0, vertical * 0.012))
                    factor = exp(clamped)
                } else {
                    // Standard discrete mouse wheel (~15% per detent click)
                    let clampedStep = max(-4.0, min(4.0, vertical))
                    factor = pow(1.15, clampedStep)
                }
                setZoom(currentZoom * factor, anchorInView: loc)
                return
            }

            if abs(horizontal) > 0.0001 {
                if isZoomedInPastFit {
                    let mult: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 16.0
                    panOffset.x += horizontal * mult
                    updateLayerLayout()
                } else if horizontal < 0 {
                    onNavigateNext?()
                } else {
                    onNavigatePrevious?()
                }
                return
            }
            return
        }

        // 3. Trackpad / Magic Mouse (precise deltas): pan when zoomed in
        if isZoomedInPastFit {
            panOffset.x += event.scrollingDeltaX
            panOffset.y -= event.scrollingDeltaY
            updateLayerLayout()
            return
        }

        // 4. Trackpad / Magic Mouse at fit zoom: two-finger horizontal swipe navigates next/previous
        if event.phase == .began {
            swipeAccumX = 0
            swipeTriggeredForGesture = false
        }

        // Ignore inertial momentum phase so a single swipe never skips multiple images
        if event.momentumPhase != [] {
            return
        }

        if event.phase == .changed || (event.phase == [] && event.momentumPhase == []) {
            if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.15 {
                swipeAccumX += event.scrollingDeltaX
                let threshold: CGFloat = 42.0
                if !swipeTriggeredForGesture && abs(swipeAccumX) >= threshold {
                    swipeTriggeredForGesture = true
                    // Swiping fingers left produces negative scrollingDeltaX (with natural scrolling) -> Next image
                    if swipeAccumX < 0 {
                        onNavigateNext?()
                    } else {
                        onNavigatePrevious?()
                    }
                }
            }
        }

        if event.phase == .ended || event.phase == .cancelled {
            swipeAccumX = 0
            swipeTriggeredForGesture = false
        }
    }

    /// Returns a vertical scroll delta where rolling a physical wheel up/forward is always positive
    /// (zoom in) and rolling down/backward is always negative (zoom out), regardless of macOS Natural Scrolling.
    private func normalizedWheelDeltaY(for event: NSEvent) -> CGFloat {
        let baseDelta: CGFloat
        if event.hasPreciseScrollingDeltas {
            baseDelta = event.scrollingDeltaY
        } else {
            // Discrete mouse wheels report lines/clicks in deltaY (and sometimes scaled pixels in scrollingDeltaY)
            baseDelta = abs(event.deltaY) > 0.0001 ? event.deltaY : event.scrollingDeltaY
        }
        return event.isDirectionInvertedFromDevice ? -baseDelta : baseDelta
    }

    override func swipe(with event: NSEvent) {
        guard !cropModeActive, currentImage != nil, !isZoomedInPastFit else { return }
        if event.deltaX < 0 {
            onNavigateNext?()
        } else if event.deltaX > 0 {
            onNavigatePrevious?()
        }
    }

    // MARK: - Drag & Drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !cropModeActive else { return [] }
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return .copy
        }
        return []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !cropModeActive else { return false }
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty else {
            return false
        }
        onDroppedURLs?(urls)
        return true
    }

    // MARK: - Actions

    @objc private func handlePrevButton() {
        onNavigatePrevious?()
    }

    @objc private func handleNextButton() {
        onNavigateNext?()
    }

    @objc private func handleOpenButton() {
        onOpenButtonClicked?()
    }
}
