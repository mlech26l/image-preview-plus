import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ImagePreviewPlusCore

@Suite("Performance & Decoding")
struct PerformanceTests {
    @Test func animatedGIFDecoding() throws {
        let dir = try TestImageFactory.makeTempDirectory(prefix: "perf-gif")
        defer { try? FileManager.default.removeItem(at: dir) }

        let gifURL = dir.appendingPathComponent("loop.gif")
        try TestImageFactory.writeAnimatedGIF(to: gifURL, frameCount: 5, size: 64)

        let firstFrame = try #require(ImageDecoder.decodeDownsampled(url: gifURL, maxPixelSize: 512))
        #expect(firstFrame.cgImage.width == 64)

        let frames = try #require(ImageDecoder.decodeAnimatedGIF(url: gifURL))
        #expect(frames.count == 5)
        #expect(frames.allSatisfy { $0.duration >= 0.02 })
    }

    @Test func prefetchHitUnder16msAndMemoryUnderCeiling() async throws {
        let dir = try TestImageFactory.makeTempDirectory(prefix: "perf-prefetch")
        defer { try? FileManager.default.removeItem(at: dir) }

        let img = TestImageFactory.makeQuadrantCGImage(width: 1600, height: 1066)
        var items: [FolderItem] = []
        for i in 1...12 {
            let url = dir.appendingPathComponent(String(format: "IMG_%04d.jpg", i))
            try TestImageFactory.writeImage(img, to: url, utType: .jpeg, properties: [
                kCGImageDestinationLossyCompressionQuality: 0.85
            ])
            items.append(try #require(FolderItem(url: url)))
        }

        let ceilingBytes = 20 * 1024 * 1024
        let cache = ImageCache(maxBytes: ceilingBytes, listenForMemoryPressure: false)
        let prefetcher = PrefetchManager(cache: cache)
        defer { prefetcher.cancelAll() }

        let firstDecoded = try #require(ImageDecoder.decodeDownsampled(url: items[0].url, maxPixelSize: 1200))
        cache.set(firstDecoded, for: items[0].url, variant: .fit)
        prefetcher.updatePrefetch(items: items, currentIndex: 0, direction: 1, maxPixelSize: 1200)

        try await Task.sleep(nanoseconds: 300_000_000)

        let start = CFAbsoluteTimeGetCurrent()
        let prefetchedNext = cache.getBestDisplayImage(url: items[1].url)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

        #expect(prefetchedNext != nil)
        #expect(elapsedMs < 16.0)

        for idx in 1..<items.count {
            if cache.getBestDisplayImage(url: items[idx].url) == nil {
                if let d = ImageDecoder.decodeDownsampled(url: items[idx].url, maxPixelSize: 1200) {
                    cache.set(d, for: items[idx].url, variant: .fit)
                }
            }
            prefetcher.updatePrefetch(items: items, currentIndex: idx, direction: 1, maxPixelSize: 1200)
            #expect(cache.currentBytes <= ceilingBytes)
        }
    }
}
