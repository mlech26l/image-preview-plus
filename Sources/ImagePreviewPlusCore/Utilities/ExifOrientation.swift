import Foundation
import ImageIO

public enum ExifOrientation: UInt32, CaseIterable, Sendable {
    case up = 1
    case upMirrored = 2
    case down = 3
    case downMirrored = 4
    case leftMirrored = 5
    case right = 6
    case rightMirrored = 7
    case left = 8

    public init(rawOrientation: UInt32?) {
        if let raw = rawOrientation, let value = ExifOrientation(rawValue: raw) {
            self = value
        } else {
            self = .up
        }
    }

    public init(cgOrientation: CGImagePropertyOrientation) {
        self = ExifOrientation(rawValue: cgOrientation.rawValue) ?? .up
    }

    public var cgOrientation: CGImagePropertyOrientation {
        CGImagePropertyOrientation(rawValue: rawValue) ?? .up
    }

    /// Whether displaying this orientation swaps raw pixel width and height.
    public var swapsWidthAndHeight: Bool {
        switch self {
        case .leftMirrored, .right, .rightMirrored, .left:
            return true
        case .up, .upMirrored, .down, .downMirrored:
            return false
        }
    }

    /// Returns the new EXIF orientation after rotating 90° clockwise on screen.
    public func rotatedClockwise() -> ExifOrientation {
        switch self {
        case .up: return .right
        case .right: return .down
        case .down: return .left
        case .left: return .up
        case .upMirrored: return .rightMirrored
        case .rightMirrored: return .downMirrored
        case .downMirrored: return .leftMirrored
        case .leftMirrored: return .upMirrored
        }
    }

    /// Returns the new EXIF orientation after rotating 90° counter-clockwise on screen.
    public func rotatedCounterClockwise() -> ExifOrientation {
        switch self {
        case .up: return .left
        case .left: return .down
        case .down: return .right
        case .right: return .up
        case .upMirrored: return .leftMirrored
        case .leftMirrored: return .downMirrored
        case .downMirrored: return .rightMirrored
        case .rightMirrored: return .upMirrored
        }
    }

    /// Rotates by an arbitrary integer number of 90° clockwise quarter turns (can be negative for CCW).
    public func rotated(quarterTurnsClockwise turns: Int) -> ExifOrientation {
        let normalized = ((turns % 4) + 4) % 4
        var result = self
        for _ in 0..<normalized {
            result = result.rotatedClockwise()
        }
        return result
    }
}
