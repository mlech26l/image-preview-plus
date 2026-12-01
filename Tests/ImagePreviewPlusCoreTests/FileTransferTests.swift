import Foundation
import Testing
@testable import ImagePreviewPlusCore

@Suite("File Transfer Actions")
struct FileTransferTests {
    @Test func moveToSelectedNeverOverwrites() async throws {
        let dir = try TestImageFactory.makeTempDirectory(prefix: "transfer-move")
        defer { try? FileManager.default.removeItem(at: dir) }

        let selectedDir = dir.appendingPathComponent("Selected", isDirectory: true)
        try FileManager.default.createDirectory(at: selectedDir, withIntermediateDirectories: true)

        let existing = selectedDir.appendingPathComponent("IMG_0001.jpg")
        try Data("existing-original".utf8).write(to: existing)

        let src1 = dir.appendingPathComponent("IMG_0001.jpg")
        let src2 = dir.appendingPathComponent("IMG_0002.jpg")
        try Data("new-photo-1".utf8).write(to: src1)
        try Data("new-photo-2".utf8).write(to: src2)

        let result = try await FileTransferManager.moveToSelected(files: [src1, src2], inFolder: dir)

        #expect(result.succeededSourceURLs.count == 2)
        #expect(result.failedItems.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: src1.path))
        #expect(!FileManager.default.fileExists(atPath: src2.path))

        #expect(try Data(contentsOf: existing) == Data("existing-original".utf8))
        let renamed = selectedDir.appendingPathComponent("IMG_0001 (1).jpg")
        #expect(FileManager.default.fileExists(atPath: renamed.path))
        #expect(try Data(contentsOf: renamed) == Data("new-photo-1".utf8))
        #expect(FileManager.default.fileExists(atPath: selectedDir.appendingPathComponent("IMG_0002.jpg").path))
    }

    @Test func copyKeepsOriginals() async throws {
        let srcDir = try TestImageFactory.makeTempDirectory(prefix: "transfer-copy-src")
        let dstDir = try TestImageFactory.makeTempDirectory(prefix: "transfer-copy-dst")
        defer {
            try? FileManager.default.removeItem(at: srcDir)
            try? FileManager.default.removeItem(at: dstDir)
        }

        let files = (1...3).map { srcDir.appendingPathComponent("pic_\($0).png") }
        for f in files {
            try Data("imgdata".utf8).write(to: f)
        }

        let result = await FileTransferManager.transfer(files: files, to: dstDir, mode: .copy)
        #expect(result.succeededSourceURLs.count == 3)

        for f in files {
            #expect(FileManager.default.fileExists(atPath: f.path))
            #expect(FileManager.default.fileExists(atPath: dstDir.appendingPathComponent(f.lastPathComponent).path))
        }
    }
}
