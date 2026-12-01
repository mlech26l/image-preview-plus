import CryptoKit
import Foundation

public struct SidecarPayload: Codable, Equatable, Sendable {
    public let version: Int
    public var starred: [String]

    public init(version: Int = 1, starred: [String] = []) {
        self.version = version
        self.starred = starred
    }
}

/// Manages per-folder `.imagepreviewplus.json` sidecar files for starred images.
/// Creates the sidecar only when the first image is starred, writes atomically,
/// and transparently falls back to Application Support if the folder is read-only.
public final class SidecarStore: @unchecked Sendable {
    public static let sidecarFileName = ".imagepreviewplus.json"

    private let appSupportBaseURL: URL

    public init(appSupportBaseURL: URL? = nil) {
        if let custom = appSupportBaseURL {
            self.appSupportBaseURL = custom
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.appSupportBaseURL = base.appendingPathComponent("ImagePreviewPlus/sidecars", isDirectory: true)
        }
    }

    public func sidecarURL(for folderURL: URL) -> URL {
        folderURL.standardizedFileURL.appendingPathComponent(Self.sidecarFileName)
    }

    public func fallbackURL(for folderURL: URL) -> URL {
        let path = folderURL.standardizedFileURL.path
        let digest = SHA256.hash(data: Data(path.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return appSupportBaseURL.appendingPathComponent("\(hex).json")
    }

    /// Loads starred file names for a folder. Never creates any file on disk.
    public func loadStarred(for folderURL: URL) -> Set<String> {
        let primary = sidecarURL(for: folderURL)
        if let loaded = readFile(at: primary) {
            return Set(loaded.starred)
        }
        let fallback = fallbackURL(for: folderURL)
        if let loaded = readFile(at: fallback) {
            return Set(loaded.starred)
        }
        return []
    }

    /// Persists starred file names atomically.
    /// Does not create a new sidecar file if `starred` is empty and no sidecar already exists.
    /// Returns `true` if saved to the folder sidecar, `false` if saved to Application Support fallback.
    @discardableResult
    public func saveStarred(_ starred: Set<String>, for folderURL: URL) throws -> Bool {
        let primary = sidecarURL(for: folderURL)
        let fallback = fallbackURL(for: folderURL)
        let fm = FileManager.default

        let primaryExists = fm.fileExists(atPath: primary.path)
        let fallbackExists = fm.fileExists(atPath: fallback.path)

        if starred.isEmpty && !primaryExists && !fallbackExists {
            return true
        }

        let sorted = starred.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let payload = SidecarPayload(version: 1, starred: sorted)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(payload)

        do {
            try data.write(to: primary, options: .atomic)
            // If a fallback existed previously and primary now works, clean up fallback
            if fallbackExists {
                try? fm.removeItem(at: fallback)
            }
            return true
        } catch {
            // Folder is likely read-only; fall back to Application Support
            try fm.createDirectory(at: appSupportBaseURL, withIntermediateDirectories: true)
            try data.write(to: fallback, options: .atomic)
            return false
        }
    }

    private func readFile(at url: URL) -> SidecarPayload? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SidecarPayload.self, from: data)
    }
}
