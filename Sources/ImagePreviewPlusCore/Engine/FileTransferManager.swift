import Foundation

public struct TransferProgress: Sendable {
    public let completed: Int
    public let total: Int
    public let currentFileName: String

    public var fractionCompleted: Double {
        guard total > 0 else { return 1.0 }
        return Double(completed) / Double(total)
    }
}

public struct TransferResult: Sendable {
    public let destinationFolder: URL
    public let succeededSourceURLs: [URL]
    public let destinationURLs: [URL]
    public let failedItems: [(url: URL, message: String)]
    public let wasCancelled: Bool
}

public enum FileTransferMode: Sendable {
    case move
    case copy
}

public enum FileTransferManager {
    public static let defaultSelectedFolderName = "Selected"

    /// Generates a collision-free URL inside `directory` by appending ` (1)`, ` (2)`, etc.
    /// Guarantees we never overwrite an existing file.
    public static func uniqueDestinationURL(forFileName fileName: String, in directory: URL) -> URL {
        let fm = FileManager.default
        let candidate = directory.appendingPathComponent(fileName)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }

        let nsName = fileName as NSString
        let ext = nsName.pathExtension
        let stem = ext.isEmpty ? fileName : nsName.deletingPathExtension

        var counter = 1
        while true {
            let suffixed = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            let nextURL = directory.appendingPathComponent(suffixed)
            if !fm.fileExists(atPath: nextURL.path) {
                return nextURL
            }
            counter += 1
        }
    }

    /// Checks whether moving from `sourceDir` to `destDir` is a fast same-volume rename.
    public static func isSameVolume(sourceDir: URL, destDir: URL) -> Bool {
        let srcVol = (try? sourceDir.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        let dstVol = (try? destDir.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        if let srcVol, let dstVol {
            return srcVol.isEqual(dstVol)
        }
        return false
    }

    /// Moves starred files into `<folder>/Selected/` (creating the folder if needed).
    public static func moveToSelected(
        files: [URL],
        inFolder folderURL: URL,
        onProgress: (@Sendable (TransferProgress) -> Void)? = nil
    ) async throws -> TransferResult {
        let selectedDir = folderURL.appendingPathComponent(defaultSelectedFolderName, isDirectory: true)
        try FileManager.default.createDirectory(at: selectedDir, withIntermediateDirectories: true)
        return await transfer(files: files, to: selectedDir, mode: .move, onProgress: onProgress)
    }

    /// Moves or copies `files` into `destinationFolder` asynchronously with collision-free naming,
    /// progress reporting, and cancellation support. Never overwrites existing files.
    public static func transfer(
        files: [URL],
        to destinationFolder: URL,
        mode: FileTransferMode,
        onProgress: (@Sendable (TransferProgress) -> Void)? = nil
    ) async -> TransferResult {
        let total = files.count
        var succeededSources: [URL] = []
        var destinationURLs: [URL] = []
        var failedItems: [(url: URL, message: String)] = []
        var cancelled = false

        let fm = FileManager.default

        for (index, sourceURL) in files.enumerated() {
            if Task.isCancelled {
                cancelled = true
                break
            }

            let fileName = sourceURL.lastPathComponent
            onProgress?(TransferProgress(completed: index, total: total, currentFileName: fileName))

            // Skip if source and destination folders are literally the same directory on a move
            if mode == .move && sourceURL.deletingLastPathComponent().standardizedFileURL == destinationFolder.standardizedFileURL {
                succeededSources.append(sourceURL)
                destinationURLs.append(sourceURL)
                continue
            }

            let destURL = uniqueDestinationURL(forFileName: fileName, in: destinationFolder)

            do {
                switch mode {
                case .move:
                    try fm.moveItem(at: sourceURL, to: destURL)
                case .copy:
                    try fm.copyItem(at: sourceURL, to: destURL)
                }
                succeededSources.append(sourceURL)
                destinationURLs.append(destURL)
            } catch {
                failedItems.append((url: sourceURL, message: error.localizedDescription))
            }
        }

        if !cancelled {
            onProgress?(TransferProgress(completed: total, total: total, currentFileName: ""))
        }

        return TransferResult(
            destinationFolder: destinationFolder,
            succeededSourceURLs: succeededSources,
            destinationURLs: destinationURLs,
            failedItems: failedItems,
            wasCancelled: cancelled
        )
    }
}
