import AppKit
import ImagePreviewPlusCore

final class CropOverlayView: NSView {
    enum DragHandle {
        case none
        case inside
        case topLeft, topRight, bottomLeft, bottomRight
        case top, bottom, left, right
    }

    // Callbacks
    var onCancel: (() -> Void)?
    var onSave: ((CGRect) -> Void)?
    var onSaveAs: ((CGRect) -> Void)?

    // Geometry provided by canvas
    private weak var canvasView: ImageCanvasView?
    private var canSaveInPlace: Bool = true

    /// Crop rectangle in displayed image top-left pixel coordinates `(0, 0, pixelW, pixelH)`.
    private(set) var cropRectPixels: CGRect = .zero
    private var imagePixelSize: CGSize = .zero

    // Drag tracking
    private var activeHandle: DragHandle = .none
    private var dragStartPoint: NSPoint = .zero
    private var dragStartCropPixels: CGRect = .zero
    private var trackingAreaRef: NSTrackingArea?

    // UI Controls
    private let topRightBar = NSVisualEffectView()
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private let saveAsButton = NSButton(title: "Save As…", target: nil, action: nil)
    private let saveButton = NSButton(title: "Save", target: nil, action: nil)

    private let bottomReadoutPill = NSVisualEffectView()
    private let readoutLabel = NSTextField(labelWithString: "")

    override var acceptsFirstResponder: Bool { true }

    init(canvasView: ImageCanvasView) {
        self.canvasView = canvasView
        super.init(frame: canvasView.bounds)
        autoresizingMask = [.width, .height]
        setupControls()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupControls() {
        wantsLayer = true

        // Top-right action bar
        topRightBar.material = .hudWindow
        topRightBar.blendingMode = .withinWindow
        topRightBar.state = .active
        topRightBar.wantsLayer = true
        topRightBar.layer?.cornerRadius = 10
        topRightBar.layer?.borderWidth = 0.5
        topRightBar.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.16).cgColor
        topRightBar.translatesAutoresizingMaskIntoConstraints = false

        cancelButton.target = self
        cancelButton.action = #selector(handleCancel)
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"

        saveAsButton.target = self
        saveAsButton.action = #selector(handleSaveAs)
        saveAsButton.bezelStyle = .rounded

        saveButton.target = self
        saveButton.action = #selector(handleSave)
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.contentTintColor = nil
        saveButton.hasDestructiveAction = false

        let buttonStack = NSStackView(views: [cancelButton, saveAsButton, saveButton])
        buttonStack.orientation = .horizontal
        buttonStack.spacing = 8
        buttonStack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        buttonStack.translatesAutoresizingMaskIntoConstraints = false
        topRightBar.addSubview(buttonStack)

        // Bottom live pixel size + aspect ratio pill
        bottomReadoutPill.material = .hudWindow
        bottomReadoutPill.blendingMode = .withinWindow
        bottomReadoutPill.state = .active
        bottomReadoutPill.wantsLayer = true
        bottomReadoutPill.layer?.cornerRadius = 9
        bottomReadoutPill.layer?.borderWidth = 0.5
        bottomReadoutPill.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.16).cgColor
        bottomReadoutPill.translatesAutoresizingMaskIntoConstraints = false

        readoutLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        readoutLabel.textColor = .white
        readoutLabel.alignment = .center
        readoutLabel.translatesAutoresizingMaskIntoConstraints = false
        bottomReadoutPill.addSubview(readoutLabel)

        addSubview(topRightBar)
        addSubview(bottomReadoutPill)

        NSLayoutConstraint.activate([
            buttonStack.topAnchor.constraint(equalTo: topRightBar.topAnchor),
            buttonStack.bottomAnchor.constraint(equalTo: topRightBar.bottomAnchor),
            buttonStack.leadingAnchor.constraint(equalTo: topRightBar.leadingAnchor),
            buttonStack.trailingAnchor.constraint(equalTo: topRightBar.trailingAnchor),

            topRightBar.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            topRightBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),

            readoutLabel.topAnchor.constraint(equalTo: bottomReadoutPill.topAnchor, constant: 6),
            readoutLabel.bottomAnchor.constraint(equalTo: bottomReadoutPill.bottomAnchor, constant: -6),
            readoutLabel.leadingAnchor.constraint(equalTo: bottomReadoutPill.leadingAnchor, constant: 14),
            readoutLabel.trailingAnchor.constraint(equalTo: bottomReadoutPill.trailingAnchor, constant: -14),

            bottomReadoutPill.centerXAnchor.constraint(equalTo: centerXAnchor),
            bottomReadoutPill.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16)
        ])
    }

    func configure(imagePixelSize: CGSize, canSaveInPlace: Bool) {
        self.imagePixelSize = imagePixelSize
        self.canSaveInPlace = canSaveInPlace
        self.cropRectPixels = CGRect(origin: .zero, size: imagePixelSize)
        self.saveButton.isHidden = !canSaveInPlace
        self.saveButton.isEnabled = canSaveInPlace
        updateReadout()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    // MARK: - Coordinate Conversion

    private var imageFrameInView: CGRect {
        canvasView?.displayedImageFrameInView ?? .zero
    }

    private func viewRect(for pixelRect: CGRect) -> CGRect {
        let imgFrame = imageFrameInView
        guard imagePixelSize.width > 0, imagePixelSize.height > 0, imgFrame.width > 0, imgFrame.height > 0 else {
            return .zero
        }
        let sx = imgFrame.width / imagePixelSize.width
        let sy = imgFrame.height / imagePixelSize.height

        // Pixel coordinates are top-left origin; AppKit view coordinates are bottom-left origin
        let x = imgFrame.minX + pixelRect.minX * sx
        let width = pixelRect.width * sx
        let height = pixelRect.height * sy
        let y = imgFrame.maxY - pixelRect.maxY * sy
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func pixelDelta(forViewDelta delta: CGPoint) -> CGPoint {
        let imgFrame = imageFrameInView
        guard imagePixelSize.width > 0, imagePixelSize.height > 0, imgFrame.width > 0, imgFrame.height > 0 else {
            return .zero
        }
        let pxPerPtX = imagePixelSize.width / imgFrame.width
        let pxPerPtY = imagePixelSize.height / imgFrame.height
        // Flip Y for top-left pixel coordinates
        return CGPoint(x: delta.x * pxPerPtX, y: -delta.y * pxPerPtY)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let cropViewRect = viewRect(for: cropRectPixels)
        guard cropViewRect.width > 0, cropViewRect.height > 0 else { return }

        // 1. Dimmed area outside crop rect (full brightness inside)
        ctx.saveGState()
        let scrimPath = CGMutablePath()
        scrimPath.addRect(bounds)
        scrimPath.addRect(cropViewRect)
        ctx.addPath(scrimPath)
        ctx.setFillColor(NSColor(calibratedWhite: 0.0, alpha: 0.58).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // 2. Rule-of-thirds subtle grid lines
        ctx.saveGState()
        let gridAlpha: CGFloat = (activeHandle != .none) ? 0.42 : 0.20
        ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: gridAlpha).cgColor)
        ctx.setLineWidth(0.75)
        for i in 1...2 {
            let frac = CGFloat(i) / 3.0
            let vx = cropViewRect.minX + cropViewRect.width * frac
            ctx.move(to: CGPoint(x: vx, y: cropViewRect.minY))
            ctx.addLine(to: CGPoint(x: vx, y: cropViewRect.maxY))
            let hy = cropViewRect.minY + cropViewRect.height * frac
            ctx.move(to: CGPoint(x: cropViewRect.minX, y: hy))
            ctx.addLine(to: CGPoint(x: cropViewRect.maxX, y: hy))
        }
        ctx.strokePath()
        ctx.restoreGState()

        // 3. Crisp outer crop border
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(cropViewRect)
        ctx.restoreGState()

        // 4. Corner L-brackets and edge midpoint handles
        drawHandles(in: ctx, rect: cropViewRect)
    }

    private func drawHandles(in ctx: CGContext, rect: CGRect) {
        let armLen: CGFloat = min(18, min(rect.width, rect.height) * 0.35)
        let thickness: CGFloat = 3.5

        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(thickness)
        ctx.setLineCap(.square)

        // Top-left (AppKit maxY)
        ctx.move(to: CGPoint(x: rect.minX, y: rect.maxY - armLen))
        ctx.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        ctx.addLine(to: CGPoint(x: rect.minX + armLen, y: rect.maxY))

        // Top-right
        ctx.move(to: CGPoint(x: rect.maxX - armLen, y: rect.maxY))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - armLen))

        // Bottom-left (AppKit minY)
        ctx.move(to: CGPoint(x: rect.minX, y: rect.minY + armLen))
        ctx.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        ctx.addLine(to: CGPoint(x: rect.minX + armLen, y: rect.minY))

        // Bottom-right
        ctx.move(to: CGPoint(x: rect.maxX - armLen, y: rect.minY))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + armLen))
        ctx.strokePath()

        // Edge midpoint handles
        let edgeLen: CGFloat = min(22, min(rect.width, rect.height) * 0.25)
        if edgeLen >= 6 {
            ctx.setLineCap(.round)
            // Top edge
            ctx.move(to: CGPoint(x: rect.midX - edgeLen / 2, y: rect.maxY))
            ctx.addLine(to: CGPoint(x: rect.midX + edgeLen / 2, y: rect.maxY))
            // Bottom edge
            ctx.move(to: CGPoint(x: rect.midX - edgeLen / 2, y: rect.minY))
            ctx.addLine(to: CGPoint(x: rect.midX + edgeLen / 2, y: rect.minY))
            // Left edge
            ctx.move(to: CGPoint(x: rect.minX, y: rect.midY - edgeLen / 2))
            ctx.addLine(to: CGPoint(x: rect.minX, y: rect.midY + edgeLen / 2))
            // Right edge
            ctx.move(to: CGPoint(x: rect.maxX, y: rect.midY - edgeLen / 2))
            ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.midY + edgeLen / 2))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    // MARK: - Hit Testing & Interaction

    private func hitTestHandle(at point: NSPoint) -> DragHandle {
        let rect = viewRect(for: cropRectPixels)
        let cornerRadius: CGFloat = 16
        let edgeThreshold: CGFloat = 12

        func near(_ a: CGPoint, _ b: CGPoint, radius: CGFloat) -> Bool {
            hypot(a.x - b.x, a.y - b.y) <= radius
        }

        // Corners first (highest priority)
        if near(point, CGPoint(x: rect.minX, y: rect.maxY), radius: cornerRadius) { return .topLeft }
        if near(point, CGPoint(x: rect.maxX, y: rect.maxY), radius: cornerRadius) { return .topRight }
        if near(point, CGPoint(x: rect.minX, y: rect.minY), radius: cornerRadius) { return .bottomLeft }
        if near(point, CGPoint(x: rect.maxX, y: rect.minY), radius: cornerRadius) { return .bottomRight }

        // Edges
        if abs(point.y - rect.maxY) <= edgeThreshold && point.x >= rect.minX - edgeThreshold && point.x <= rect.maxX + edgeThreshold {
            return .top
        }
        if abs(point.y - rect.minY) <= edgeThreshold && point.x >= rect.minX - edgeThreshold && point.x <= rect.maxX + edgeThreshold {
            return .bottom
        }
        if abs(point.x - rect.minX) <= edgeThreshold && point.y >= rect.minY - edgeThreshold && point.y <= rect.maxY + edgeThreshold {
            return .left
        }
        if abs(point.x - rect.maxX) <= edgeThreshold && point.y >= rect.minY - edgeThreshold && point.y <= rect.maxY + edgeThreshold {
            return .right
        }

        if rect.contains(point) {
            return .inside
        }
        return .none
    }

    private func cursor(for handle: DragHandle) -> NSCursor {
        switch handle {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            return .crosshair
        case .inside:
            return activeHandle == .inside ? .closedHand : .openHand
        case .none:
            return .arrow
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        let handle = hitTestHandle(at: loc)
        cursor(for: handle).set()
    }

    override func mouseDown(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        // Let clicks on floating bars pass through to buttons
        if topRightBar.frame.contains(loc) || bottomReadoutPill.frame.contains(loc) {
            super.mouseDown(with: event)
            return
        }
        activeHandle = hitTestHandle(at: loc)
        dragStartPoint = loc
        dragStartCropPixels = cropRectPixels
        cursor(for: activeHandle).set()
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard activeHandle != .none else { return }
        let loc = convert(event.locationInWindow, from: nil)
        let viewDelta = CGPoint(x: loc.x - dragStartPoint.x, y: loc.y - dragStartPoint.y)
        let delta = pixelDelta(forViewDelta: viewDelta)

        let minDim = min(16.0, min(imagePixelSize.width, imagePixelSize.height))
        let maxW = imagePixelSize.width
        let maxH = imagePixelSize.height

        var left = dragStartCropPixels.minX
        var right = dragStartCropPixels.maxX
        var top = dragStartCropPixels.minY
        var bottom = dragStartCropPixels.maxY

        switch activeHandle {
        case .inside:
            let w = dragStartCropPixels.width
            let h = dragStartCropPixels.height
            let newX = max(0, min(maxW - w, dragStartCropPixels.minX + delta.x))
            let newY = max(0, min(maxH - h, dragStartCropPixels.minY + delta.y))
            cropRectPixels = CGRect(x: newX.rounded(), y: newY.rounded(), width: w.rounded(), height: h.rounded())
            updateReadout()
            needsDisplay = true
            return

        case .left:
            left = max(0, min(right - minDim, left + delta.x))
        case .right:
            right = min(maxW, max(left + minDim, right + delta.x))
        case .top:
            top = max(0, min(bottom - minDim, top + delta.y))
        case .bottom:
            bottom = min(maxH, max(top + minDim, bottom + delta.y))

        case .topLeft:
            left = max(0, min(right - minDim, left + delta.x))
            top = max(0, min(bottom - minDim, top + delta.y))
        case .topRight:
            right = min(maxW, max(left + minDim, right + delta.x))
            top = max(0, min(bottom - minDim, top + delta.y))
        case .bottomLeft:
            left = max(0, min(right - minDim, left + delta.x))
            bottom = min(maxH, max(top + minDim, bottom + delta.y))
        case .bottomRight:
            right = min(maxW, max(left + minDim, right + delta.x))
            bottom = min(maxH, max(top + minDim, bottom + delta.y))

        case .none:
            return
        }

        let rx = left.rounded()
        let ry = top.rounded()
        let rw = max(1, (right - left).rounded())
        let rh = max(1, (bottom - top).rounded())

        cropRectPixels = CGRect(
            x: max(0, min(maxW - 1, rx)),
            y: max(0, min(maxH - 1, ry)),
            width: min(maxW - rx, rw),
            height: min(maxH - ry, rh)
        )
        updateReadout()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        activeHandle = .none
        let loc = convert(event.locationInWindow, from: nil)
        cursor(for: hitTestHandle(at: loc)).set()
        needsDisplay = true
    }

    private func updateReadout() {
        let w = Int(cropRectPixels.width.rounded())
        let h = Int(cropRectPixels.height.rounded())
        let dims = AspectRatioFormatter.formatDimensions(width: w, height: h)
        let ratio = AspectRatioFormatter.formatRatio(width: w, height: h)
        readoutLabel.stringValue = "\(dims)   •   \(ratio)"
    }

    @objc private func handleCancel() {
        onCancel?()
    }

    @objc private func handleSave() {
        onSave?(cropRectPixels)
    }

    @objc private func handleSaveAs() {
        onSaveAs?(cropRectPixels)
    }
}
