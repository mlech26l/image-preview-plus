import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageFormat: Equatable, Hashable, Sendable {
    case jpeg
    case png
    case heic
    case webp
    case gif
    case other(utType: String, extensionName: String)

    /// Cached set of UTI identifiers supported by Apple ImageIO on this machine,
    /// explicitly excluding video/movie formats like WebM.
    private static let supportedImageIOTypeIDs: Set<String> = {
        guard let ids = CGImageSourceCopyTypeIdentifiers() as? [String] else {
            return []
        }
        return Set(ids.filter { id in
            let lower = id.lowercased()
            if lower.contains("webm") && !lower.contains("webp") {
                return false
            }
            if let ut = UTType(id) {
                if ut.conforms(to: .movie) || ut.conforms(to: .video) || ut.conforms(to: .audiovisualContent) {
                    return false
                }
            }
            return true
        })
    }()

    /// Known extensions explicitly excluded (video / non-image formats).
    private static let excludedExtensions: Set<String> = [
        "webm", "mp4", "mov", "m4v", "avi", "mkv", "wmv", "flv", "ts", "mts",
        "pdf", "eps", "ps", "ai", "psd", "svg", "json", "txt", "md", "xml",
        "html", "zip", "tar", "gz", "dmg", "pkg", "app", "mp3", "m4a", "wav", "flac"
    ]

    /// Primary extensions we always recognize fast without hitting disk.
    private static let fastExtensionMap: [String: ImageFormat] = [
        "jpg": .jpeg,
        "jpeg": .jpeg,
        "jpe": .jpeg,
        "jfif": .jpeg,
        "png": .png,
        "heic": .heic,
        "heif": .heic,
        "hif": .heic,
        "webp": .webp,
        "gif": .gif
    ]

    /// Additional static formats decoded for free by ImageIO.
    private static let extraStaticExtensions: [String: String] = [
        "avif": "public.avif",
        "jxl": "public.jpeg-xl",
        "tif": "public.tiff",
        "tiff": "public.tiff",
        "bmp": "com.microsoft.bmp",
        "ico": "com.microsoft.ico",
        "icns": "com.apple.icns",
        "jp2": "public.jpeg-2000",
        "tga": "com.truevision.tga-image",
        "exr": "com.ilm.openexr-image",
        "hdr": "public.radiance"
    ]

    public static func detect(url: URL) -> ImageFormat? {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return nil }
        if excludedExtensions.contains(ext) {
            return nil
        }
        if let fast = fastExtensionMap[ext] {
            return fast
        }
        if let knownUTI = extraStaticExtensions[ext] {
            if supportedImageIOTypeIDs.contains(knownUTI) {
                return .other(utType: knownUTI, extensionName: ext.uppercased())
            }
            if let ut = UTType(filenameExtension: ext),
               ut.conforms(to: .image),
               supportedImageIOTypeIDs.contains(ut.identifier) {
                return .other(utType: ut.identifier, extensionName: ext.uppercased())
            }
        }
        if let ut = UTType(filenameExtension: ext),
           ut.conforms(to: .image),
           !ut.conforms(to: .movie),
           !ut.conforms(to: .video),
           !ut.conforms(to: .audiovisualContent),
           !ut.conforms(to: .svg),
           supportedImageIOTypeIDs.contains(ut.identifier) {
            return .other(utType: ut.identifier, extensionName: ext.uppercased())
        }
        return nil
    }

    public static func isSupported(url: URL) -> Bool {
        detect(url: url) != nil
    }

    public var canRotate: Bool {
        switch self {
        case .jpeg, .png, .heic:
            return true
        case .webp, .gif, .other:
            return false
        }
    }

    public var usesLosslessExifRotation: Bool {
        switch self {
        case .jpeg, .heic:
            return true
        case .png, .webp, .gif, .other:
            return false
        }
    }

    public var canCrop: Bool {
        switch self {
        case .jpeg, .png, .heic, .webp, .other:
            return true
        case .gif:
            return false
        }
    }

    public var canSaveInPlace: Bool {
        switch self {
        case .jpeg, .png, .heic:
            return true
        case .webp, .gif, .other:
            return false
        }
    }

    public var isAnimatedCapable: Bool {
        self == .gif
    }

    public var displayName: String {
        switch self {
        case .jpeg: return "JPEG"
        case .png: return "PNG"
        case .heic: return "HEIC"
        case .webp: return "WebP"
        case .gif: return "GIF"
        case .other(_, let ext): return ext
        }
    }

    public var utTypeIdentifier: String {
        switch self {
        case .jpeg: return UTType.jpeg.identifier
        case .png: return UTType.png.identifier
        case .heic: return UTType.heic.identifier
        case .webp: return UTType.webP.identifier
        case .gif: return UTType.gif.identifier
        case .other(let utType, _): return utType
        }
    }

    public var defaultFileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .webp: return "webp"
        case .gif: return "gif"
        case .other(_, let ext): return ext.lowercased()
        }
    }
}
