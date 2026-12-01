import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ImagePreviewPlusCore

@Suite("Image Cropping")
struct ImageCropperTests {
    @Test func cropPreservesMetadataAndHandlesRotatedImage() throws {
        let dir = try TestImageFactory.makeTempDirectory(prefix: "crop-test")
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcURL = dir.appendingPathComponent("original.jpg")
        let dstURL = dir.appendingPathComponent("original-cropped.jpg")

        let img = TestImageFactory.makeQuadrantCGImage(width: 400, height: 200)
        let props: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "Apple",
                kCGImagePropertyTIFFModel: "iPhone 17 Pro"
            ],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifFNumber: 1.8,
                kCGImagePropertyExifISOSpeedRatings: [100]
            ]
        ]
        try TestImageFactory.writeImage(img, to: srcURL, utType: .jpeg, properties: props)

        // Rotate 90° CW -> displayed dimensions are now 200 x 400
        try ImageRotator.rotateFile(at: srcURL, quarterTurnsClockwise: 1)

        // Crop top-right quadrant in displayed coords: (100, 0, 100, 200) -> pure Red
        try ImageCropper.cropImage(
            sourceURL: srcURL,
            cropRect: CGRect(x: 100, y: 0, width: 100, height: 200),
            destinationURL: dstURL,
            outputFormat: .jpeg
        )

        let decoded = try #require(ImageDecoder.decodeFullResolution(url: dstURL))
        #expect(decoded.cgImage.width == 100)
        #expect(decoded.cgImage.height == 200)

        let centerColor = TestImageFactory.rgb(of: decoded.cgImage, atTopLeftX: 50, y: 100)
        #expect(centerColor.r > 180)
        #expect(centerColor.g < 60)

        let meta = ImageMetadata.load(from: dstURL)
        #expect(meta.cameraMake == "Apple")
        #expect(meta.cameraModel == "iPhone 17 Pro")
        #expect(meta.pixelWidth == 100)
        #expect(meta.pixelHeight == 200)
    }

    @Test func defaultSaveAsFileName() {
        let heic = URL(fileURLWithPath: "/tmp/IMG_0412.HEIC")
        #expect(ImageCropper.defaultSaveAsFileName(for: heic, outputFormat: .heic) == "IMG_0412-cropped.heic")

        let webp = URL(fileURLWithPath: "/tmp/banner.webp")
        #expect(ImageCropper.defaultSaveAsFileName(for: webp, outputFormat: .png) == "banner-cropped.png")
        #expect(ImageCropper.defaultSaveAsFileName(for: webp, outputFormat: .jpeg) == "banner-cropped.jpg")
    }
}
