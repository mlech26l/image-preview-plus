import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

// Standard macOS ICNS PNG-backed icon type OSTypes
let icnsEntries: [(fourCC: String, px: Int)] = [
    ("icp4", 16),   // 16x16
    ("ic11", 32),   // 16x16@2x
    ("icp5", 32),   // 32x32
    ("ic12", 64),   // 32x32@2x
    ("ic07", 128),  // 128x128
    ("ic13", 256),  // 128x128@2x
    ("ic08", 256),  // 256x256
    ("ic14", 512),  // 256x256@2x
    ("ic09", 512),  // 512x512
    ("ic10", 1024)  // 512x512@2x
]

func drawIcon(size: Int) -> CGImage? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = rect.width * 0.225
    let bgPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let bgColors = [
        CGColor(colorSpace: colorSpace, components: [0.13, 0.16, 0.22, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.07, 0.09, 0.13, 1.0])!
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: []
        )
    }

    let cardInsetX = rect.width * 0.14
    let cardInsetY = rect.height * 0.18
    let cardRect = CGRect(
        x: rect.minX + cardInsetX,
        y: rect.minY + cardInsetY,
        width: rect.width - cardInsetX * 2,
        height: rect.height - cardInsetY * 2
    )
    let cardRadius = rect.width * 0.09
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)

    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let skyColors = [
        CGColor(colorSpace: colorSpace, components: [0.22, 0.56, 0.96, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.48, 0.76, 0.99, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.96, 0.78, 0.54, 1.0])!
    ] as CFArray
    if let skyGrad = CGGradient(colorsSpace: colorSpace, colors: skyColors, locations: [0.0, 0.62, 1.0]) {
        ctx.drawLinearGradient(
            skyGrad,
            start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.midX, y: cardRect.minY),
            options: []
        )
    }

    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.16, 0.27, 0.44, 0.85])!)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cardRect.minX, y: cardRect.minY))
    ctx.addLine(to: CGPoint(x: cardRect.minX + cardRect.width * 0.34, y: cardRect.minY + cardRect.height * 0.56))
    ctx.addLine(to: CGPoint(x: cardRect.minX + cardRect.width * 0.66, y: cardRect.minY + cardRect.height * 0.24))
    ctx.addLine(to: CGPoint(x: cardRect.maxX, y: cardRect.minY + cardRect.height * 0.48))
    ctx.addLine(to: CGPoint(x: cardRect.maxX, y: cardRect.minY))
    ctx.closePath()
    ctx.fillPath()

    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.09, 0.15, 0.25, 0.96])!)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: cardRect.minX, y: cardRect.minY))
    ctx.addLine(to: CGPoint(x: cardRect.minX + cardRect.width * 0.22, y: cardRect.minY + cardRect.height * 0.34))
    ctx.addLine(to: CGPoint(x: cardRect.minX + cardRect.width * 0.46, y: cardRect.minY + cardRect.height * 0.14))
    ctx.addLine(to: CGPoint(x: cardRect.minX + cardRect.width * 0.74, y: cardRect.minY + cardRect.height * 0.42))
    ctx.addLine(to: CGPoint(x: cardRect.maxX, y: cardRect.minY + cardRect.height * 0.18))
    ctx.addLine(to: CGPoint(x: cardRect.maxX, y: cardRect.minY))
    ctx.closePath()
    ctx.fillPath()

    let sunR = cardRect.width * 0.11
    let sunCenter = CGPoint(x: cardRect.minX + cardRect.width * 0.72, y: cardRect.minY + cardRect.height * 0.72)
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1.0, 0.96, 0.82, 0.95])!)
    ctx.fillEllipse(in: CGRect(x: sunCenter.x - sunR, y: sunCenter.y - sunR, width: sunR * 2, height: sunR * 2))

    ctx.restoreGState()

    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.88])!)
    ctx.setLineWidth(max(1.0, s * 0.018))
    ctx.addPath(cardPath)
    ctx.strokePath()

    // Golden favorite star badge
    let badgeR = rect.width * 0.155
    let badgeCenter = CGPoint(x: cardRect.maxX - badgeR * 0.15, y: cardRect.maxY - badgeR * 0.15)
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.015),
        blur: s * 0.04,
        color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.45])!
    )
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1.0, 0.80, 0.16, 1.0])!)
    ctx.fillEllipse(in: CGRect(x: badgeCenter.x - badgeR, y: badgeCenter.y - badgeR, width: badgeR * 2, height: badgeR * 2))
    ctx.restoreGState()

    let starOuter = badgeR * 0.62
    let starInner = badgeR * 0.27
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.12, 0.12, 0.14, 0.92])!)
    ctx.beginPath()
    for i in 0..<10 {
        let angle = CGFloat(i) * (.pi / 5.0) + (.pi / 2.0)
        let r = (i % 2 == 0) ? starOuter : starInner
        let px = badgeCenter.x + cos(angle) * r
        let py = badgeCenter.y + sin(angle) * r
        if i == 0 {
            ctx.move(to: CGPoint(x: px, y: py))
        } else {
            ctx.addLine(to: CGPoint(x: px, y: py))
        }
    }
    ctx.closePath()
    ctx.fillPath()

    ctx.restoreGState()

    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.16])!)
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.addPath(bgPath)
    ctx.strokePath()

    return ctx.makeImage()
}

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

var pngCache: [Int: Data] = [:]
var body = Data()

for entry in icnsEntries {
    let pngData: Data
    if let cached = pngCache[entry.px] {
        pngData = cached
    } else {
        guard let img = drawIcon(size: entry.px),
              let data = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else {
            continue
        }
        pngCache[entry.px] = data
        pngData = data
    }
    body.append(contentsOf: entry.fourCC.utf8)
    appendUInt32BE(UInt32(8 + pngData.count), to: &body)
    body.append(pngData)
}

var icnsData = Data()
icnsData.append(contentsOf: "icns".utf8)
appendUInt32BE(UInt32(8 + body.count), to: &icnsData)
icnsData.append(body)

try icnsData.write(to: outputURL, options: .atomic)
