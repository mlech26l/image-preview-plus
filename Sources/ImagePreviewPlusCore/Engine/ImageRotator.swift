import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageRotationError: LocalizedError {
    case unsupportedFormat
    case cannotOpenSource
    case cannotCreateDestination
    case metadataCopyFailed(String)
    case pixelRotationFailed
    case writeFailed(Error)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat:
            return "Rotation is not supported for this image format."
        case .cannotOpenSource:
            return "Could not read the image file."
        case .cannotCreateDestination:
            return "Could not prepare output file."
        case .metadataCopyFailed(let detail):
            return "Could not update image orientation metadata: \(detail)"
        case .pixelRotationFailed:
            return "Could not rotate PNG pixels."
        case .writeFailed(let err):
            return err.localizedDescription
        }
    }
}

public enum ImageRotator {
    /// Rotates the image file at `url` by `quarterTurnsClockwise` (positive = CW, negative = CCW).
    /// - JPEG and HEIC: losslessly updates only the EXIF orientation tag via `CGImageDestinationCopyImageSource`.
    /// - PNG: losslessly rotates pixels and re-encodes PNG while preserving metadata.
    /// Writes atomically and preserves the original creation date.
    public static func rotateFile(at url: URL, quarterTurnsClockwise turns: Int) throws {
        let normalizedTurns = ((turns % 4) + 4) % 4
        guard normalizedTurns != 0 else { return }

        guard let format = ImageFormat.detect(url: url), format.canRotate else {
            throw ImageRotationError.unsupportedFormat
        }

        let fm = FileManager.default
        let originalAttrs = try? fm.attributesOfItem(atPath: url.path)
        let originalCreationDate = originalAttrs?[.creationDate] as? Date

        let directory = url.deletingLastPathComponent()
        let tempName = ".\(url.lastPathComponent).ipp-rot-\(UUID().uuidString)"
        let tempURL = directory.appendingPathComponent(tempName)

        defer {
            if fm.fileExists(atPath: tempURL.path) {
                try? fm.removeItem(at: tempURL)
            }
        }

        if format.usesLosslessExifRotation {
            try rotateLosslessMetadata(sourceURL: url, destinationURL: tempURL, format: format, quarterTurnsCW: normalizedTurns)
        } else if format == .png {
            try rotatePNGPixels(sourceURL: url, destinationURL: tempURL, quarterTurnsCW: normalizedTurns)
        } else {
            throw ImageRotationError.unsupportedFormat
        }

        // Preserve original creation date and refresh modification date
        var newAttrs: [FileAttributeKey: Any] = [
            .modificationDate: Date()
        ]
        if let created = originalCreationDate {
            newAttrs[.creationDate] = created
        }
        try? fm.setAttributes(newAttrs, ofItemAtPath: tempURL.path)

        do {
            _ = try fm.replaceItemAt(url, withItemAt: tempURL, backupItemName: nil, options: [.usingNewMetadataOnly])
            if let created = originalCreationDate {
                try? fm.setAttributes([.creationDate: created], ofItemAtPath: url.path)
            }
        } catch {
            throw ImageRotationError.writeFailed(error)
        }
    }

    private static func rotateLosslessMetadata(
        sourceURL: URL,
        destinationURL: URL,
        format: ImageFormat,
        quarterTurnsCW: Int
    ) throws {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else {
            throw ImageRotationError.cannotOpenSource
        }

        let sourceType = CGImageSourceGetType(source) ?? (format.utTypeIdentifier as CFString)
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawOrientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value
            ?? ((props?[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFOrientation] as? NSNumber)?.uint32Value
        let currentOrientation = ExifOrientation(rawOrientation: rawOrientation)
        let newOrientation = currentOrientation.rotated(quarterTurnsClockwise: quarterTurnsCW)

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            sourceType,
            1,
            nil
        ) else {
            throw ImageRotationError.cannotCreateDestination
        }

        // Passing kCGImageDestinationOrientation alone preserves all existing EXIF/XMP/ICC
        // metadata and updates only the orientation tag (JPEG EXIF / HEIC irot) without touching pixel data.
        let options: [CFString: Any] = [
            kCGImageDestinationOrientation: newOrientation.rawValue
        ]

        var cfError: Unmanaged<CFError>?
        let success = CGImageDestinationCopyImageSource(
            destination,
            source,
            options as CFDictionary,
            &cfError
        )

        if !success {
            let msg = (cfError?.takeRetainedValue() as Error?)?.localizedDescription ?? "Unknown ImageIO error"
            throw ImageRotationError.metadataCopyFailed(msg)
        }
    }

    private static func rotatePNGPixels(
        sourceURL: URL,
        destinationURL: URL,
        quarterTurnsCW: Int
    ) throws {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else {
            throw ImageRotationError.cannotOpenSource
        }

        guard let decoded = ImageDecoder.decodeFullResolution(url: sourceURL) else {
            throw ImageRotationError.cannotOpenSource
        }

        guard let rotated = rotateCGImage(decoded.cgImage, quarterTurnsClockwise: quarterTurnsCW) else {
            throw ImageRotationError.pixelRotationFailed
        }

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageRotationError.cannotCreateDestination
        }

        var metadataProps = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        metadataProps[kCGImagePropertyOrientation] = 1
        metadataProps.removeValue(forKey: kCGImagePropertyPixelWidth)
        metadataProps.removeValue(forKey: kCGImagePropertyPixelHeight)
        if var tiff = metadataProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            metadataProps[kCGImagePropertyTIFFDictionary] = tiff
        }

        CGImageDestinationAddImage(destination, rotated, metadataProps as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageRotationError.pixelRotationFailed
        }
    }

    /// Losslessly rotates a `CGImage` by `quarterTurnsClockwise` (1 = 90° CW, 2 = 180°, 3 = 90° CCW).
    public static func rotateCGImage(_ image: CGImage, quarterTurnsClockwise turns: Int) -> CGImage? {
        let normalized = ((turns % 4) + 4) % 4
        if normalized == 0 { return image }

        let srcW = image.width
        let srcH = image.height
        let dstW = (normalized % 2 == 1) ? srcH : srcW
        let dstH = (normalized % 2 == 1) ? srcW : srcH

        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo: UInt32 = {
            let alpha = image.alphaInfo
            if alpha == .none || alpha == .noneSkipFirst || alpha == .noneSkipLast {
                return CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            }
            return CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        }()

        guard let ctx = CGContext(
            data: nil,
            width: dstW,
            height: dstH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.interpolationQuality = .none

        // CoreGraphics coordinate system has origin at bottom-left, so +angle is CCW and -angle is CW
        switch normalized {
        case 1: // 90° CW
            ctx.translateBy(x: 0, y: CGFloat(dstH))
            ctx.rotate(by: -.pi / 2)
        case 2: // 180°
            ctx.translateBy(x: CGFloat(dstW), y: CGFloat(dstH))
            ctx.rotate(by: .pi)
        case 3: // 270° CW (90° CCW)
            ctx.translateBy(x: CGFloat(dstW), y: 0)
            ctx.rotate(by: .pi / 2)
        default:
            break
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: srcW, height: srcH))
        return ctx.makeImage()
    }
}

/// Coalesces rapid rotation presses on an image and persists them in the background
/// ~1 second after the last press (or immediately when flushed on navigation/crop/quit).
public final class RotationQueue: @unchecked Sendable {
    private let debounceInterval: TimeInterval
    private let workQueue = DispatchQueue(label: "com.imagepreviewplus.rotation", qos: .userInitiated)
    private let lock = NSLock()

    private struct PendingEntry {
        var quarterTurnsCW: Int
        var timerWorkItem: DispatchWorkItem?
    }

    private var pending: [URL: PendingEntry] = [:]

    /// Called on main queue after a rotation write succeeds for a URL.
    public var onWriteSucceeded: ((URL) -> Void)?
    /// Called on main queue if a rotation write fails for a URL.
    public var onWriteFailed: ((URL, Error) -> Void)?

    public init(debounceInterval: TimeInterval = 1.0) {
        self.debounceInterval = debounceInterval
    }

    /// Returns the currently uncommitted quarter-turns CW (0...3) for `url`.
    public func pendingQuarterTurns(for url: URL) -> Int {
        let std = url.standardizedFileURL
        lock.lock()
        defer { lock.unlock() }
        return ((pending[std]?.quarterTurnsCW ?? 0) % 4 + 4) % 4
    }

    /// Enqueues a 90° rotation step (+1 CW, -1 CCW) and returns the new total pending quarter-turns (0...3).
    @discardableResult
    public func enqueueRotation(for url: URL, deltaQuarterTurnsCW delta: Int) -> Int {
        let std = url.standardizedFileURL
        lock.lock()
        var entry = pending[std] ?? PendingEntry(quarterTurnsCW: 0, timerWorkItem: nil)
        entry.timerWorkItem?.cancel()
        entry.quarterTurnsCW = ((entry.quarterTurnsCW + delta) % 4 + 4) % 4

        if entry.quarterTurnsCW == 0 {
            pending.removeValue(forKey: std)
            lock.unlock()
            return 0
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.commitPending(for: std)
        }
        entry.timerWorkItem = workItem
        pending[std] = entry
        let total = entry.quarterTurnsCW
        lock.unlock()

        workQueue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
        return total
    }

    /// Immediately writes any pending rotation for `url` on the background queue.
    public func flush(url: URL, completion: (() -> Void)? = nil) {
        let std = url.standardizedFileURL
        workQueue.async { [weak self] in
            self?.commitPending(for: std)
            if let completion {
                DispatchQueue.main.async(execute: completion)
            }
        }
    }

    /// Synchronously flushes all pending rotations (safe to call on app termination).
    public func flushAllSync() {
        workQueue.sync {
            lock.lock()
            let urls = Array(pending.keys)
            lock.unlock()
            for url in urls {
                commitPending(for: url)
            }
        }
    }

    private func commitPending(for stdURL: URL) {
        lock.lock()
        guard let entry = pending.removeValue(forKey: stdURL) else {
            lock.unlock()
            return
        }
        entry.timerWorkItem?.cancel()
        let turns = ((entry.quarterTurnsCW % 4) + 4) % 4
        lock.unlock()

        guard turns != 0 else { return }

        do {
            try ImageRotator.rotateFile(at: stdURL, quarterTurnsClockwise: turns)
            DispatchQueue.main.async { [weak self] in
                self?.onWriteSucceeded?(stdURL)
            }
        } catch {
            DispatchQueue.main.async { [weak self] in
                self?.onWriteFailed?(stdURL, error)
            }
        }
    }
}
