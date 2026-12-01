import Testing
@testable import ImagePreviewPlusCore

@Suite("EXIF Orientation & Aspect Ratio")
struct ExifOrientationTests {
    @Test func clockwiseAndCounterClockwiseCycles() {
        for orientation in ExifOrientation.allCases {
            #expect(orientation.rotated(quarterTurnsClockwise: 4) == orientation)
            #expect(orientation.rotated(quarterTurnsClockwise: -4) == orientation)
            #expect(orientation.rotatedClockwise().rotatedCounterClockwise() == orientation)
            #expect(orientation.rotatedCounterClockwise().rotatedClockwise() == orientation)
        }

        #expect(ExifOrientation.up.rotatedClockwise() == .right)
        #expect(ExifOrientation.right.rotatedClockwise() == .down)
        #expect(ExifOrientation.down.rotatedClockwise() == .left)
        #expect(ExifOrientation.left.rotatedClockwise() == .up)
        #expect(ExifOrientation.up.rotatedCounterClockwise() == .left)
    }

    @Test func swapsWidthAndHeight() {
        #expect(!ExifOrientation.up.swapsWidthAndHeight)
        #expect(!ExifOrientation.down.swapsWidthAndHeight)
        #expect(ExifOrientation.right.swapsWidthAndHeight)
        #expect(ExifOrientation.left.swapsWidthAndHeight)
    }

    @Test func aspectRatioFormatting() {
        #expect(AspectRatioFormatter.formatDimensions(width: 3024, height: 3024) == "3024 × 3024")
        #expect(AspectRatioFormatter.formatRatio(width: 3024, height: 3024) == "1:1")
        #expect(AspectRatioFormatter.formatRatio(width: 4032, height: 3024) == "4:3")
        #expect(AspectRatioFormatter.formatRatio(width: 1920, height: 1080) == "16:9")
        #expect(AspectRatioFormatter.formatRatio(width: 6000, height: 4000) == "3:2")
    }
}
