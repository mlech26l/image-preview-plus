import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import ImagePreviewPlusCore

enum TestImageFactory {
    /// Creates an asymmetric 4-quadrant test CGImage:
    /// Top-Left = Red, Top-Right = Green, Bottom-Left = Blue, Bottom-Right = Yellow
    static func makeQuadrantCGImage(width: Int, height: Int) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let hw = width / 2
        let hh = height / 2
        // Note: CGContext origin is bottom-left
        // Bottom-Left: Blue
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: hw, height: hh))
        // Bottom-Right: Yellow
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: hw, y: 0, width: width - hw, height: hh))
        // Top-Left: Red
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: hh, width: hw, height: height - hh))
        // Top-Right: Green
        ctx.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: hw, y: hh, width: width - hw, height: height - hh))
        return ctx.makeImage()!
    }

    static func writeImage(
        _ image: CGImage,
        to url: URL,
        utType: UTType,
        properties: [CFString: Any] = [:]
    ) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, utType.identifier as CFString, 1, nil) else {
            throw NSError(domain: "TestImageFactory", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot create dest for \(utType.identifier)"])
        }
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "TestImageFactory", code: 2, userInfo: [NSLocalizedDescriptionKey: "Finalize failed"])
        }
    }

    static func writeAnimatedGIF(to url: URL, frameCount: Int = 4, size: Int = 64) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frameCount, nil) else {
            throw NSError(domain: "TestImageFactory", code: 3)
        }
        let fileProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)

        for i in 0..<frameCount {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let ctx = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            let r = CGFloat(i) / CGFloat(max(1, frameCount - 1))
            ctx.setFillColor(CGColor(red: r, green: 0.4, blue: 1.0 - r, alpha: 1.0))
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            let frameImg = ctx.makeImage()!
            let frameProps: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.08]
            ]
            CGImageDestinationAddImage(dest, frameImg, frameProps as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "TestImageFactory", code: 4)
        }
    }

    /// Reads RGB values at top-left pixel coordinates `(x, y)` of a CGImage.
    static func rgb(of image: CGImage, atTopLeftX x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixel: [UInt8] = [0, 0, 0, 0]
        let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let cgY = image.height - 1 - y
        ctx.draw(image, in: CGRect(x: -x, y: -cgY, width: image.width, height: image.height))
        return (pixel[0], pixel[1], pixel[2])
    }

    static func makeTempDirectory(prefix: String = "ipp-test") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
