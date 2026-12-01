import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ImagePreviewPlusCore

@Suite("Image Rotation")
struct ImageRotatorTests {
    /// Extracts the entropy-coded JPEG scan payload starting at the SOS marker (0xFF 0xDA).
    private func extractJPEGScanPayload(from data: Data) -> Data? {
        let bytes = [UInt8](data)
        var i = 0
        guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
        i = 2
        while i + 3 < bytes.count {
            if bytes[i] != 0xFF { return nil }
            while i < bytes.count && bytes[i] == 0xFF { i += 1 }
            guard i < bytes.count else { return nil }
            let marker = bytes[i]
            i += 1
            if marker == 0xDA { // Start Of Scan (SOS)
                return Data(bytes[i...])
            }
            if marker == 0xD9 { return nil }
            guard i + 1 < bytes.count else { return nil }
            let segLen = (Int(bytes[i]) << 8) | Int(bytes[i + 1])
            i += segLen
        }
        return nil
    }

    @Test func jpegLosslessRotationPreservesPixelStreamAndUpdatesOrientation() throws {
        let dir = try TestImageFactory.makeTempDirectory(prefix: "rot-jpeg")
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("test.jpg")
        let img = TestImageFactory.makeQuadrantCGImage(width: 240, height: 120)
        try TestImageFactory.writeImage(img, to: url, utType: .jpeg, properties: [
            kCGImageDestinationLossyCompressionQuality: 0.9
        ])

        let originalData = try Data(contentsOf: url)
        let originalScan = try #require(extractJPEGScanPayload(from: originalData))
        let originalCreated = (try FileManager.default.attributesOfItem(atPath: url.path))[.creationDate] as? Date

        try ImageRotator.rotateFile(at: url, quarterTurnsClockwise: 1)

        let rotatedData = try Data(contentsOf: url)
        let rotatedScan = try #require(extractJPEGScanPayload(from: rotatedData))

        #expect(originalScan == rotatedScan)

        let displaySize = try #require(ImageDecoder.originalDisplayPixelSize(for: url))
        #expect(Int(displaySize.width) == 120)
        #expect(Int(displaySize.height) == 240)

        let newCreated = (try FileManager.default.attributesOfItem(atPath: url.path))[.creationDate] as? Date
        if let orig = originalCreated, let updated = newCreated {
            #expect(abs(orig.timeIntervalSince(updated)) < 1.0)
        }

        try ImageRotator.rotateFile(at: url, quarterTurnsClockwise: 3)
        let restoredSize = try #require(ImageDecoder.originalDisplayPixelSize(for: url))
        #expect(Int(restoredSize.width) == 240)
        #expect(Int(restoredSize.height) == 120)
    }

    @Test func heicLosslessRotationUpdatesOrientation() throws {
        let dir = try TestImageFactory.makeTempDirectory(prefix: "rot-heic")
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("test.heic")
        let img = TestImageFactory.makeQuadrantCGImage(width: 200, height: 100)

        // Try encoding a fresh HEIC; if running in an environment where VideoToolbox XPC is restricted,
        // copy a built-in macOS HEIC asset so we still verify real HEIC lossless metadata rotation!
        var createdHEIC = false
        if (try? TestImageFactory.writeImage(img, to: url, utType: .heic)) != nil {
            createdHEIC = true
        } else {
            let systemHEIC = URL(fileURLWithPath: "/System/Library/Desktop Pictures/iMac Blue.heic")
            if FileManager.default.fileExists(atPath: systemHEIC.path) {
                try FileManager.default.copyItem(at: systemHEIC, to: url)
                createdHEIC = true
            }
        }
        guard createdHEIC else { return }

        let beforeSize = try #require(ImageDecoder.originalDisplayPixelSize(for: url))
        let beforeProps = CGImageSourceCopyPropertiesAtIndex(
            try #require(CGImageSourceCreateWithURL(url as CFURL, nil)), 0, nil
        ) as? [CFString: Any]
        let beforeOrientation = ExifOrientation(rawOrientation: (beforeProps?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value)

        try ImageRotator.rotateFile(at: url, quarterTurnsClockwise: 1)

        let afterSize = try #require(ImageDecoder.originalDisplayPixelSize(for: url))
        let afterProps = CGImageSourceCopyPropertiesAtIndex(
            try #require(CGImageSourceCreateWithURL(url as CFURL, nil)), 0, nil
        ) as? [CFString: Any]
        let afterOrientation = ExifOrientation(rawOrientation: (afterProps?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value)

        #expect(afterOrientation == beforeOrientation.rotatedClockwise())
        #expect(Int(afterSize.width) == Int(beforeSize.height))
        #expect(Int(afterSize.height) == Int(beforeSize.width))
    }

    @Test func pngPixelRotationSwapsDimensionsAndMovesQuadrants() throws {
        let dir = try TestImageFactory.makeTempDirectory(prefix: "rot-png")
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("test.png")
        let img = TestImageFactory.makeQuadrantCGImage(width: 120, height: 60)
        try TestImageFactory.writeImage(img, to: url, utType: .png)

        try ImageRotator.rotateFile(at: url, quarterTurnsClockwise: 1)

        let decoded = try #require(ImageDecoder.decodeFullResolution(url: url))
        #expect(decoded.cgImage.width == 60)
        #expect(decoded.cgImage.height == 120)

        let topLeft = TestImageFactory.rgb(of: decoded.cgImage, atTopLeftX: 10, y: 10)
        let topRight = TestImageFactory.rgb(of: decoded.cgImage, atTopLeftX: 50, y: 10)
        #expect(topLeft.b > 200)
        #expect(topRight.r > 200)
    }

    @Test func rotationQueueDebouncesCoalescedTurns() async throws {
        let dir = try TestImageFactory.makeTempDirectory(prefix: "rot-queue")
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("debounce.jpg")
        let img = TestImageFactory.makeQuadrantCGImage(width: 160, height: 80)
        try TestImageFactory.writeImage(img, to: url, utType: .jpeg)

        let queue = RotationQueue(debounceInterval: 0.15)
        let writeCount: Int = try await withCheckedThrowingContinuation { cont in
            var count = 0
            queue.onWriteSucceeded = { _ in
                count += 1
                cont.resume(returning: count)
            }
            queue.onWriteFailed = { _, error in
                cont.resume(throwing: error)
            }
            queue.enqueueRotation(for: url, deltaQuarterTurnsCW: 1)
            queue.enqueueRotation(for: url, deltaQuarterTurnsCW: 1)
            let net = queue.enqueueRotation(for: url, deltaQuarterTurnsCW: -1)
            #expect(net == 1)
        }
        #expect(writeCount == 1)

        let displaySize = try #require(ImageDecoder.originalDisplayPixelSize(for: url))
        #expect(Int(displaySize.width) == 80)
        #expect(Int(displaySize.height) == 160)
    }
}
