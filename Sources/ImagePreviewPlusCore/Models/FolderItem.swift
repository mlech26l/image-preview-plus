import Foundation

public struct FolderItem: Equatable, Hashable, Sendable {
    public let url: URL
    public let fileName: String
    public let format: ImageFormat

    public init(url: URL, format: ImageFormat) {
        self.url = url.standardizedFileURL
        self.fileName = url.lastPathComponent
        self.format = format
    }

    public init?(url: URL) {
        guard let format = ImageFormat.detect(url: url) else { return nil }
        self.init(url: url, format: format)
    }
}
