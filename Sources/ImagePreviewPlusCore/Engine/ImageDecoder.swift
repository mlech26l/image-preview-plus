import CoreGraphics
import Foundation
import ImageIO

public struct AnimatedFrame: @unchecked Sendable {
    public let cgImage: CGImage
    public let duration: TimeInterval

    public init(cgImage: CGImage, duration: TimeInterval) {
        self.cgImage = cgImage
        self.duration = duration
    }
}

public final class DecodedImage: @unchecked Sendable {
    public let cgImage: CGImage
    /// The full displayed pixel dimensions of the image on disk (after EXIF orientation).
    public let originalPixelSize: CGSize
    /// The pixel dimensions of `cgImage` (may be downsampled for fit view).
    public let decodedPixelSize: CGSize
    public let isFullResolution: Bool
    public let byteSize: Int

    public init(
        cgImage: CGImage,
        originalPixelSize: CGSize,
        isFullResolution: Bool
    ) {
        self.cgImage = cgImage
        self.originalPixelSize = originalPixelSize
        self.decodedPixelSize = CGSize(width: cgImage.width, height: cgImage.height)
        self.isFullResolution = isFullResolution
        self.byteSize = max(1, cgImage.bytesPerRow * cgImage.height)
    }
}

public enum ImageDecoder {
    /// Reads image header properties only (zero pixel decoding) to get the displayed pixel size.
    public static func originalDisplayPixelSize(for url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return originalDisplayPixelSize(for: source)
    }

    public static func originalDisplayPixelSize(for source: CGImageSource) -> CGSize? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = props[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else {
            return nil
        }
        let rawOrientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value
            ?? ((props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFOrientation] as? NSNumber)?.uint32Value
        let orientation = ExifOrientation(rawOrientation: rawOrientation)
        if orientation.swapsWidthAndHeight {
            return CGSize(width: height, height: width)
        }
        return CGSize(width: width, height: height)
    }

    /// Decodes an image downsampled to fit within `maxPixelSize` (using Apple ImageIO hardware decode),
    /// with EXIF orientation baked in and immediate pixel caching so display takes < 1 frame.
    public static func decodeDownsampled(url: URL, maxPixelSize: Int) -> DecodedImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }

        let originalSize = originalDisplayPixelSize(for: source)
        let targetMax = max(64, maxPixelSize)

        let maxOrigDim = Int(max(originalSize?.width ?? 0, originalSize?.height ?? 0))
        let effectiveMax = maxOrigDim > 0 ? min(targetMax, maxOrigDim) : targetMax
        let isFullRes = maxOrigDim > 0 && effectiveMax >= maxOrigDim

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: effectiveMax,
            kCGImageSourceShouldCacheImmediately: true
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            // Fallback to standard decode
            return decodeFullResolution(url: url)
        }

        let resolvedOriginalSize = originalSize ?? CGSize(width: cgImage.width, height: cgImage.height)
        return DecodedImage(
            cgImage: cgImage,
            originalPixelSize: resolvedOriginalSize,
            isFullResolution: isFullRes || (cgImage.width >= Int(resolvedOriginalSize.width) && cgImage.height >= Int(resolvedOriginalSize.height))
        )
    }

    /// Decodes the image at full resolution with EXIF orientation applied and immediate caching.
    public static func decodeFullResolution(url: URL) -> DecodedImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }

        let originalSize = originalDisplayPixelSize(for: source)
        let maxDim = Int(max(originalSize?.width ?? 0, originalSize?.height ?? 0))

        if maxDim > 0 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDim,
                kCGImageSourceShouldCacheImmediately: true
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return DecodedImage(
                    cgImage: cgImage,
                    originalPixelSize: originalSize ?? CGSize(width: cgImage.width, height: cgImage.height),
                    isFullResolution: true
                )
            }
        }

        let fallbackOptions: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, fallbackOptions as CFDictionary) else {
            return nil
        }
        return DecodedImage(
            cgImage: cgImage,
            originalPixelSize: originalSize ?? CGSize(width: cgImage.width, height: cgImage.height),
            isFullResolution: true
        )
    }

    /// Fast thumbnail decode for the sidebar Browser tab, preferring embedded EXIF thumbnails when present.
    public static func decodeThumbnail(url: URL, maxPixelSize: Int = 320) -> DecodedImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }

        // First try embedded thumbnail if present (super fast for camera JPEGs / HEICs)
        let embeddedOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize),
            kCGImageSourceShouldCacheImmediately: true
        ]

        if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, embeddedOptions as CFDictionary) {
            let orig = originalDisplayPixelSize(for: source) ?? CGSize(width: thumb.width, height: thumb.height)
            return DecodedImage(cgImage: thumb, originalPixelSize: orig, isFullResolution: false)
        }

        return decodeDownsampled(url: url, maxPixelSize: maxPixelSize)
    }

    /// Decodes all frames of an animated GIF (or returns nil if single-frame / not animated).
    /// Caps memory usage so extremely large GIFs remain safe.
    public static func decodeAnimatedGIF(
        url: URL,
        maxTotalBytes: Int = 128 * 1024 * 1024
    ) -> [AnimatedFrame]? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return nil }

        var frames: [AnimatedFrame] = []
        frames.reserveCapacity(count)
        var usedBytes = 0

        let frameOptions: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true
        ]

        for i in 0..<count {
            if Task.isCancelled { return nil }
            guard let image = CGImageSourceCreateImageAtIndex(source, i, frameOptions as CFDictionary) else {
                continue
            }
            let frameBytes = image.bytesPerRow * image.height
            if usedBytes + frameBytes > maxTotalBytes && !frames.isEmpty {
                break
            }
            usedBytes += frameBytes
            let duration = gifFrameDuration(source: source, index: i)
            frames.append(AnimatedFrame(cgImage: image, duration: duration))
        }

        return frames.count > 1 ? frames : nil
    }

    private static func gifFrameDuration(source: CGImageSource, index: Int) -> TimeInterval {
        var delay: TimeInterval = 0.1
        if let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
           let gifProps = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            if let unclamped = gifProps[kCGImagePropertyGIFUnclampedDelayTime] as? TimeInterval, unclamped > 0 {
                delay = unclamped
            } else if let clamped = gifProps[kCGImagePropertyGIFDelayTime] as? TimeInterval, clamped > 0 {
                delay = clamped
            }
        }
        // Standard GIF convention: delays < 20ms are treated as 100ms
        if delay < 0.02 {
            delay = 0.1
        }
        return delay
    }
}
