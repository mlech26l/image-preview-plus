import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageCropError: LocalizedError {
    case cannotOpenSource
    case invalidCropRect
    case cropFailed
    case unsupportedOutputFormat
    case writeFailed(Error)

    public var errorDescription: String? {
        switch self {
        case .cannotOpenSource:
            return "Could not decode the source image."
        case .invalidCropRect:
            return "The selected crop area is empty or invalid."
        case .cropFailed:
            return "Could not crop the image."
        case .unsupportedOutputFormat:
            return "Saving in this image format is not supported."
        case .writeFailed(let error):
            return error.localizedDescription
        }
    }
}

public enum CropOutputFormat: Equatable, Sendable {
    case jpeg
    case png
    case heic

    public var utTypeIdentifier: String {
        switch self {
        case .jpeg: return UTType.jpeg.identifier
        case .png: return UTType.png.identifier
        case .heic: return UTType.heic.identifier
        }
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        }
    }

    public init?(imageFormat: ImageFormat) {
        switch imageFormat {
        case .jpeg: self = .jpeg
        case .png: self = .png
        case .heic: self = .heic
        case .webp, .gif, .other: return nil
        }
    }
}

public enum ImageCropper {
    public static let defaultJPEGQuality: CGFloat = 0.92
    public static let defaultHEICQuality: CGFloat = 0.92

    /// Crops the image as displayed (accounting for EXIF orientation and any pending rotation)
    /// and writes the result atomically to `destinationURL`, preserving EXIF and color profile metadata.
    /// - Parameters:
    ///   - sourceURL: Source image file URL.
    ///   - cropRect: Crop rectangle in displayed top-left pixel coordinates `(0, 0, displayWidth, displayHeight)`.
    ///   - pendingQuarterTurnsCW: Uncommitted visual quarter-turns CW applied to the displayed image.
    ///   - destinationURL: Destination file URL (may equal `sourceURL` for in-place Save).
    ///   - outputFormat: Target encoding format (`.jpeg`, `.png`, `.heic`).
    ///   - compressionQuality: Compression quality for JPEG/HEIC (default `0.92`).
    public static func cropImage(
        sourceURL: URL,
        cropRect: CGRect,
        pendingQuarterTurnsCW: Int = 0,
        destinationURL: URL,
        outputFormat: CropOutputFormat,
        compressionQuality: CGFloat = defaultJPEGQuality
    ) throws {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let decoded = ImageDecoder.decodeFullResolution(url: sourceURL) else {
            throw ImageCropError.cannotOpenSource
        }

        var workingImage = decoded.cgImage
        let turns = ((pendingQuarterTurnsCW % 4) + 4) % 4
        if turns != 0 {
            guard let rotated = ImageRotator.rotateCGImage(workingImage, quarterTurnsClockwise: turns) else {
                throw ImageCropError.cropFailed
            }
            workingImage = rotated
        }

        let imageBounds = CGRect(x: 0, y: 0, width: workingImage.width, height: workingImage.height)
        let clamped = cropRect.integral.intersection(imageBounds)
        guard !clamped.isNull, clamped.width >= 1, clamped.height >= 1 else {
            throw ImageCropError.invalidCropRect
        }

        guard let cropped = workingImage.cropping(to: clamped) else {
            throw ImageCropError.cropFailed
        }

        // Prepare metadata: keep EXIF, GPS, color profile, reset orientation to 1 (pixels are upright),
        // and clear old pixel dimensions so ImageIO writes the new cropped dimensions.
        var metadata = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        metadata[kCGImagePropertyOrientation] = 1
        metadata.removeValue(forKey: kCGImagePropertyPixelWidth)
        metadata.removeValue(forKey: kCGImagePropertyPixelHeight)

        if var tiff = metadata[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            metadata[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = metadata[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = cropped.width
            exif[kCGImagePropertyExifPixelYDimension] = cropped.height
            metadata[kCGImagePropertyExifDictionary] = exif
        }
        if outputFormat == .jpeg || outputFormat == .heic {
            metadata[kCGImageDestinationLossyCompressionQuality] = compressionQuality
        }

        let fm = FileManager.default
        let isOverwrite = sourceURL.standardizedFileURL == destinationURL.standardizedFileURL
        let originalCreationDate: Date? = isOverwrite
            ? (try? fm.attributesOfItem(atPath: sourceURL.path))?[.creationDate] as? Date
            : nil

        let destDir = destinationURL.deletingLastPathComponent()
        let tempURL = destDir.appendingPathComponent(".\(destinationURL.lastPathComponent).ipp-crop-\(UUID().uuidString)")

        defer {
            if fm.fileExists(atPath: tempURL.path) {
                try? fm.removeItem(at: tempURL)
            }
        }

        guard let destination = CGImageDestinationCreateWithURL(
            tempURL as CFURL,
            outputFormat.utTypeIdentifier as CFString,
            1,
            nil
        ) else {
            throw ImageCropError.unsupportedOutputFormat
        }

        CGImageDestinationAddImage(destination, cropped, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageCropError.cropFailed
        }

        do {
            if isOverwrite {
                var attrs: [FileAttributeKey: Any] = [.modificationDate: Date()]
                if let created = originalCreationDate {
                    attrs[.creationDate] = created
                }
                try? fm.setAttributes(attrs, ofItemAtPath: tempURL.path)
                _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL, backupItemName: nil, options: [.usingNewMetadataOnly])
                if let created = originalCreationDate {
                    try? fm.setAttributes([.creationDate: created], ofItemAtPath: destinationURL.path)
                }
            } else {
                if fm.fileExists(atPath: destinationURL.path) {
                    _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL, backupItemName: nil, options: [.usingNewMetadataOnly])
                } else {
                    try fm.moveItem(at: tempURL, to: destinationURL)
                }
            }
        } catch {
            throw ImageCropError.writeFailed(error)
        }
    }

    /// Suggests the default Save As filename: `<name>-cropped.<ext>`.
    public static func defaultSaveAsFileName(for sourceURL: URL, outputFormat: CropOutputFormat) -> String {
        let stem = sourceURL.deletingPathExtension().lastPathComponent
        let originalExt = sourceURL.pathExtension.lowercased()
        let ext: String
        switch outputFormat {
        case .jpeg:
            ext = (originalExt == "jpeg" || originalExt == "jpg") ? originalExt : "jpg"
        case .png:
            ext = "png"
        case .heic:
            ext = (originalExt == "heif" || originalExt == "heic") ? originalExt : "heic"
        }
        return "\(stem)-cropped.\(ext)"
    }
}
