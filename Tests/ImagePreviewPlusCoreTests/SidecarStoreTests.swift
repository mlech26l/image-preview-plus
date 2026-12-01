import Foundation
import Testing
@testable import ImagePreviewPlusCore

@Suite("Sidecar Store")
struct SidecarStoreTests {
    @Test func notCreatedUntilFirstStarAndPersistsSchema() throws {
        let dir = try TestImageFactory.makeTempDirectory(prefix: "sidecar")
        let fallbackDir = try TestImageFactory.makeTempDirectory(prefix: "sidecar-fb")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: fallbackDir)
        }

        let store = SidecarStore(appSupportBaseURL: fallbackDir)
        let sidecarURL = store.sidecarURL(for: dir)

        #expect(store.loadStarred(for: dir).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: sidecarURL.path))

        try store.saveStarred([], for: dir)
        #expect(!FileManager.default.fileExists(atPath: sidecarURL.path))

        let savedPrimary = try store.saveStarred(["IMG_0419.HEIC", "IMG_0412.HEIC"], for: dir)
        #expect(savedPrimary)
        #expect(FileManager.default.fileExists(atPath: sidecarURL.path))

        let rawData = try Data(contentsOf: sidecarURL)
        let decoded = try JSONDecoder().decode(SidecarPayload.self, from: rawData)
        #expect(decoded.version == 1)
        #expect(decoded.starred == ["IMG_0412.HEIC", "IMG_0419.HEIC"])

        let reloaded = store.loadStarred(for: dir)
        #expect(reloaded == ["IMG_0412.HEIC", "IMG_0419.HEIC"])
    }

    @Test func readOnlyFolderFallsBackToApplicationSupport() throws {
        let dir = try TestImageFactory.makeTempDirectory(prefix: "sidecar-ro")
        let fallbackDir = try TestImageFactory.makeTempDirectory(prefix: "sidecar-ro-fb")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: fallbackDir)
        }

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)

        let store = SidecarStore(appSupportBaseURL: fallbackDir)
        let savedPrimary = try store.saveStarred(["photo1.jpg"], for: dir)
        #expect(!savedPrimary)
        #expect(!FileManager.default.fileExists(atPath: store.sidecarURL(for: dir).path))
        #expect(FileManager.default.fileExists(atPath: store.fallbackURL(for: dir).path))

        let reloaded = store.loadStarred(for: dir)
        #expect(reloaded == ["photo1.jpg"])
    }
}
