import Foundation
import Testing
import UniformTypeIdentifiers
@testable import ImagePreviewPlusCore

@Suite("Folder Enumeration & Watching")
struct FolderManagerTests {
    @Test func naturalSortAndFormatFiltering() throws {
        let dir = try TestImageFactory.makeTempDirectory(prefix: "folder-sort")
        defer { try? FileManager.default.removeItem(at: dir) }

        let img = TestImageFactory.makeQuadrantCGImage(width: 32, height: 32)
        try TestImageFactory.writeImage(img, to: dir.appendingPathComponent("IMG_10.jpg"), utType: .jpeg)
        try TestImageFactory.writeImage(img, to: dir.appendingPathComponent("IMG_2.jpg"), utType: .jpeg)
        try TestImageFactory.writeImage(img, to: dir.appendingPathComponent("IMG_1.png"), utType: .png)
        try Data("heic-placeholder".utf8).write(to: dir.appendingPathComponent("IMG_20.heic"))
        try TestImageFactory.writeAnimatedGIF(to: dir.appendingPathComponent("anim.gif"))

        // Non-image, hidden, WebM, and subfolder should be skipped
        try Data("hello".utf8).write(to: dir.appendingPathComponent("notes.txt"))
        try Data("fake webm".utf8).write(to: dir.appendingPathComponent("clip.webm"))
        try Data("{}".utf8).write(to: dir.appendingPathComponent(".imagepreviewplus.json"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Subfolder"), withIntermediateDirectories: true)

        let items = FolderManager.enumerateImages(in: dir)
        let names = items.map { $0.fileName }

        #expect(names == ["anim.gif", "IMG_1.png", "IMG_2.jpg", "IMG_10.jpg", "IMG_20.heic"])
        #expect(!ImageFormat.isSupported(url: dir.appendingPathComponent("clip.webm")))
        #expect(ImageFormat.detect(url: dir.appendingPathComponent("photo.webp")) == .webp)
    }

    @Test func folderWatcherDetectsNewFile() async throws {
        let dir = try TestImageFactory.makeTempDirectory(prefix: "folder-watch")
        defer { try? FileManager.default.removeItem(at: dir) }

        let img = TestImageFactory.makeQuadrantCGImage(width: 32, height: 32)
        try TestImageFactory.writeImage(img, to: dir.appendingPathComponent("a.jpg"), utType: .jpeg)

        let fm = FolderManager()
        defer { fm.stopWatching() }

        let initialCount: Int = await withCheckedContinuation { cont in
            fm.openFolder(dir) { items in
                cont.resume(returning: items.count)
            }
        }
        #expect(initialCount == 1)

        let updatedCount: Int = await withCheckedContinuation { cont in
            var resumed = false
            fm.onItemsChanged = { items in
                if items.count == 2 && !resumed {
                    resumed = true
                    cont.resume(returning: items.count)
                }
            }
            try? TestImageFactory.writeImage(img, to: dir.appendingPathComponent("b.png"), utType: .png)
        }
        #expect(updatedCount == 2)
    }
}
