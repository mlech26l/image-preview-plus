import Foundation
import ImageIO

public struct ImageMetadata: Equatable, Sendable {
    // File section
    public let fileName: String
    public let folderPath: String
    public let fileSizeBytes: Int64?
    public let formatName: String
    public let pixelWidth: Int?
    public let pixelHeight: Int?
    public let colorProfile: String?
    public let createdDate: Date?
    public let modifiedDate: Date?

    // Camera (EXIF) section
    public let cameraMake: String?
    public let cameraModel: String?
    public let lensModel: String?
    public let focalLength: String?
    public let aperture: String?
    public let shutterSpeed: String?
    public let iso: String?
    public let dateTaken: Date?

    // Location (GPS) section
    public let latitude: Double?
    public let longitude: Double?

    public var hasCameraInfo: Bool {
        cameraMake != nil || cameraModel != nil || lensModel != nil ||
        focalLength != nil || aperture != nil || shutterSpeed != nil ||
        iso != nil || dateTaken != nil
    }

    public var hasLocationInfo: Bool {
        latitude != nil && longitude != nil
    }

    public var formattedDimensions: String? {
        guard let w = pixelWidth, let h = pixelHeight, w > 0, h > 0 else { return nil }
        return "\(w) × \(h)"
    }

    public var formattedFileSize: String? {
        guard let bytes = fileSizeBytes else { return nil }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    public var formattedGPS: String? {
        guard let lat = latitude, let lon = longitude else { return nil }
        let latDir = lat >= 0 ? "N" : "S"
        let lonDir = lon >= 0 ? "E" : "W"
        return String(format: "%.5f° %@, %.5f° %@", abs(lat), latDir, abs(lon), lonDir)
    }

    public static func load(from url: URL, pendingQuarterTurnsCW: Int = 0) -> ImageMetadata {
        let format = ImageFormat.detect(url: url)
        let formatName = format?.displayName ?? url.pathExtension.uppercased()
        let resourceValues = try? url.resourceValues(forKeys: [
            .fileSizeKey,
            .creationDateKey,
            .contentModificationDateKey
        ])

        var width: Int?
        var height: Int?
        var colorProfile: String?
        var cameraMake: String?
        var cameraModel: String?
        var lensModel: String?
        var focalLength: String?
        var aperture: String?
        var shutterSpeed: String?
        var iso: String?
        var dateTaken: Date?
        var latitude: Double?
        var longitude: Double?

        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            var rawW = props[kCGImagePropertyPixelWidth] as? Int
            var rawH = props[kCGImagePropertyPixelHeight] as? Int

            let rawOrientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value
                ?? ((props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFOrientation] as? NSNumber)?.uint32Value
            let orientation = ExifOrientation(rawOrientation: rawOrientation)
                .rotated(quarterTurnsClockwise: pendingQuarterTurnsCW)

            if orientation.swapsWidthAndHeight {
                swap(&rawW, &rawH)
            }
            width = rawW
            height = rawH

            if let profile = props[kCGImagePropertyProfileName] as? String, !profile.isEmpty {
                colorProfile = profile
            } else if let model = props[kCGImagePropertyColorModel] as? String, !model.isEmpty {
                colorProfile = model
            }

            if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                cameraMake = cleanString(tiff[kCGImagePropertyTIFFMake] as? String)
                cameraModel = cleanString(tiff[kCGImagePropertyTIFFModel] as? String)
            }

            if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                lensModel = cleanString(exif[kCGImagePropertyExifLensModel] as? String)

                if let fl = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue, fl > 0 {
                    let flStr = fl.truncatingRemainder(dividingBy: 1) == 0
                        ? String(format: "%.0f mm", fl)
                        : String(format: "%.1f mm", fl)
                    if let fl35 = (exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber)?.intValue, fl35 > 0, Int(fl.rounded()) != fl35 {
                        focalLength = "\(flStr) (\(fl35) mm eq)"
                    } else {
                        focalLength = flStr
                    }
                }

                if let fnum = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue, fnum > 0 {
                    aperture = fnum.truncatingRemainder(dividingBy: 1) == 0
                        ? String(format: "f/%.0f", fnum)
                        : String(format: "f/%.1f", fnum)
                }

                if let exp = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue, exp > 0 {
                    shutterSpeed = formatShutterSpeed(exp)
                }

                if let isoArray = exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber], let first = isoArray.first {
                    iso = "ISO \(first.intValue)"
                } else if let isoVal = (exif[kCGImagePropertyExifISOSpeedRatings] as? NSNumber)?.intValue {
                    iso = "ISO \(isoVal)"
                }

                if let dateStr = exif[kCGImagePropertyExifDateTimeOriginal] as? String ?? exif[kCGImagePropertyExifDateTimeDigitized] as? String {
                    dateTaken = parseExifDate(dateStr)
                }
            }

            if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
               let latVal = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
               let lonVal = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue {
                let latRef = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() ?? "N"
                let lonRef = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() ?? "E"
                latitude = latRef == "S" ? -abs(latVal) : abs(latVal)
                longitude = lonRef == "W" ? -abs(lonVal) : abs(lonVal)
            }
        }

        return ImageMetadata(
            fileName: url.lastPathComponent,
            folderPath: url.deletingLastPathComponent().path,
            fileSizeBytes: resourceValues?.fileSize.map { Int64($0) },
            formatName: formatName,
            pixelWidth: width,
            pixelHeight: height,
            colorProfile: colorProfile,
            createdDate: resourceValues?.creationDate,
            modifiedDate: resourceValues?.contentModificationDate,
            cameraMake: cameraMake,
            cameraModel: cameraModel,
            lensModel: lensModel,
            focalLength: focalLength,
            aperture: aperture,
            shutterSpeed: shutterSpeed,
            iso: iso,
            dateTaken: dateTaken,
            latitude: latitude,
            longitude: longitude
        )
    }

    private static func cleanString(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func formatShutterSpeed(_ seconds: Double) -> String {
        if seconds >= 1.0 {
            if seconds.truncatingRemainder(dividingBy: 1) < 0.05 {
                return String(format: "%.0f s", seconds)
            }
            return String(format: "%.1f s", seconds)
        } else if seconds >= 0.3 {
            return String(format: "%.1f s", seconds)
        } else {
            let denom = Int((1.0 / seconds).rounded())
            return "1/\(max(1, denom)) s"
        }
    }

    private static func parseExifDate(_ string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: string)
    }
}
