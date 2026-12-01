import CoreGraphics
import Foundation
import Testing
@testable import ImagePreviewPlusCore

@Suite("Image Cache")
struct ImageCacheTests {
    private func makeDecoded(width: Int, height: Int) -> DecodedImage {
        let cg = TestImageFactory.makeQuadrantCGImage(width: width, height: height)
        return DecodedImage(
            cgImage: cg,
            originalPixelSize: CGSize(width: width, height: height),
            isFullResolution: true
        )
    }

    @Test func lruEvictionAndPinnedProtection() {
        let img1 = makeDecoded(width: 100, height: 100)
        let cost = img1.byteSize
        let cache = ImageCache(maxBytes: cost * 2 + 100, listenForMemoryPressure: false)

        let u1 = URL(fileURLWithPath: "/tmp/img1.jpg")
        let u2 = URL(fileURLWithPath: "/tmp/img2.jpg")
        let u3 = URL(fileURLWithPath: "/tmp/img3.jpg")
        let u4 = URL(fileURLWithPath: "/tmp/img4.jpg")

        cache.setPinned(current: u1, neighbors: [u2])
        cache.set(img1, for: u1, variant: .fit)
        cache.set(makeDecoded(width: 100, height: 100), for: u2, variant: .fit)
        cache.set(makeDecoded(width: 100, height: 100), for: u3, variant: .fit)
        cache.set(makeDecoded(width: 100, height: 100), for: u4, variant: .fit)

        #expect(cache.get(url: u1, variant: .fit) != nil)
        #expect(cache.get(url: u2, variant: .fit) != nil)
        #expect(cache.get(url: u3, variant: .fit) == nil)
    }

    @Test func memoryPressureDropsAllExceptCurrent() {
        let cache = ImageCache(maxBytes: 10_000_000, listenForMemoryPressure: false)
        let u1 = URL(fileURLWithPath: "/tmp/cur.jpg")
        let u2 = URL(fileURLWithPath: "/tmp/next.jpg")
        let u3 = URL(fileURLWithPath: "/tmp/prev.jpg")

        cache.setPinned(current: u1, neighbors: [u2, u3])
        cache.set(makeDecoded(width: 64, height: 64), for: u1, variant: .fit)
        cache.set(makeDecoded(width: 64, height: 64), for: u2, variant: .fit)
        cache.set(makeDecoded(width: 64, height: 64), for: u3, variant: .fit)

        #expect(cache.count == 3)
        cache.handleMemoryPressure()

        #expect(cache.count == 1)
        #expect(cache.get(url: u1, variant: .fit) != nil)
        #expect(cache.get(url: u2, variant: .fit) == nil)
        #expect(cache.get(url: u3, variant: .fit) == nil)
    }
}
