import Foundation

public enum AspectRatioFormatter {
    private static let commonRatios: [(w: Int, h: Int)] = [
        (1, 1),
        (4, 3), (3, 4),
        (3, 2), (2, 3),
        (16, 9), (9, 16),
        (16, 10), (10, 16),
        (5, 4), (4, 5),
        (5, 3), (3, 5),
        (21, 9), (9, 21),
        (2, 1), (1, 2),
        (7, 5), (5, 7)
    ]

    public static func formatDimensions(width: Int, height: Int) -> String {
        "\(max(0, width)) × \(max(0, height))"
    }

    public static func formatRatio(width: Int, height: Int) -> String {
        guard width > 0, height > 0 else { return "—" }

        let d = gcd(width, height)
        let rw = width / d
        let rh = height / d

        if rw <= 24 && rh <= 24 {
            return "\(rw):\(rh)"
        }

        let actual = Double(width) / Double(height)
        for candidate in commonRatios {
            let target = Double(candidate.w) / Double(candidate.h)
            if abs(actual - target) / target < 0.006 {
                return "~\(candidate.w):\(candidate.h)"
            }
        }

        if actual >= 1.0 {
            return String(format: "%.2f:1", actual)
        } else {
            return String(format: "1:%.2f", 1.0 / actual)
        }
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        var x = abs(a)
        var y = abs(b)
        while y != 0 {
            let t = y
            y = x % y
            x = t
        }
        return max(1, x)
    }
}
