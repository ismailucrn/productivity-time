import AppKit
import Foundation

// Draws the app icon: the stopwatch rings in the colors of the first activity (see
// StopwatchRings.swift and ActivityPalette). The second ring is complete, the third is still
// being drawn. All measures are for a 1024 point canvas with the origin at the top left.

private let canvasSize = 1_024
private let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
private let tileRadius = 185.0
private let center = CGPoint(x: 600, y: 445)
private let currentRingPart = 0.64

private let groundColor = color(0xDDE7FF)
private let strongColor = color(0x8FB0FF)
private let softColor = color(0xB6CCFF)
private let dotColor = color(0x0B1B4D)

private func color(_ hex: Int) -> CGColor {
    CGColor(
        srgbRed: Double((hex >> 16) & 0xFF) / 255,
        green: Double((hex >> 8) & 0xFF) / 255,
        blue: Double(hex & 0xFF) / 255,
        alpha: 1
    )
}

/// The rounded square of macOS icons, whose corners bend more smoothly than a circle.
private func tilePath() -> CGPath {
    // Distances from the corner along its two sides, in corner radii.
    let corner: [(Double, Double)] = [
        (1.52866, 0), (1.08849, 0), (0.86841, 0), (0.63149, 0.07491), (0.37282, 0.16906),
        (0.16906, 0.37282), (0.07491, 0.63149), (0, 0.86841), (0, 1.08849), (0, 1.52866),
    ]
    let path = CGMutablePath()
    for quarter in 0..<4 {
        let points = corner.map { along, across in
            let a = along * tileRadius
            let b = across * tileRadius
            return switch quarter {
            case 0: CGPoint(x: tile.maxX - a, y: tile.minY + b)
            case 1: CGPoint(x: tile.maxX - b, y: tile.maxY - a)
            case 2: CGPoint(x: tile.minX + a, y: tile.maxY - b)
            default: CGPoint(x: tile.minX + b, y: tile.minY + a)
            }
        }
        if quarter == 0 { path.move(to: points[0]) } else { path.addLine(to: points[0]) }
        for start in stride(from: 1, to: 10, by: 3) {
            path.addCurve(to: points[start + 2], control1: points[start], control2: points[start + 1])
        }
    }
    path.closeSubpath()
    return path
}

private func drawIcon(in context: CGContext, size: Int) {
    // The smallest sizes have a larger dot and wider rings, so that they stay legible.
    let isSmall = size <= 32
    let ringWidth = isSmall ? 160.0 : 148.0
    let dotRadius = isSmall ? 92.0 : 74.0

    func drawRing(_ index: Int, part: Double, color: CGColor) {
        let path = CGMutablePath()
        // The canvas is flipped, so a growing angle goes clockwise.
        path.addRelativeArc(
            center: center,
            radius: dotRadius + (Double(index) + 0.5) * ringWidth,
            startAngle: -.pi / 2,
            delta: part * 2 * .pi
        )
        context.addPath(path)
        context.setLineWidth(ringWidth)
        context.setStrokeColor(color)
        context.strokePath()
    }

    let scale = Double(size) / Double(canvasSize)
    context.translateBy(x: 0, y: Double(size))
    context.scaleBy(x: scale, y: -scale)

    // Shadows ignore the scale of the context.
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -10 * scale),
        blur: 20 * scale,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28)
    )
    context.addPath(tilePath())
    context.setFillColor(groundColor)
    context.fillPath()
    context.restoreGState()

    context.addPath(tilePath())
    context.clip()
    // From the outside in, so that each ring covers the inner edge of the next one.
    drawRing(2, part: currentRingPart, color: strongColor)
    drawRing(1, part: 1, color: softColor)
    drawRing(0, part: 1, color: strongColor)
    context.setFillColor(dotColor)
    context.fillEllipse(in: CGRect(x: center.x, y: center.y, width: 0, height: 0).insetBy(dx: -dotRadius, dy: -dotRadius))
}

private func pngData(size: Int) throws -> Data {
    guard let context = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "ProductivityTimeIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not create a \(size) pixel canvas."])
    }
    drawIcon(in: context, size: size)
    guard let image = context.makeImage(),
          let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw NSError(domain: "ProductivityTimeIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not encode PNG icon."])
    }
    return data
}

private func appendBigEndian(_ value: UInt32, to data: inout Data) {
    withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
}

private func writeICNS(to url: URL) throws {
    let images: [(type: String, size: Int)] = [
        ("icp4", 16),
        ("icp5", 32),
        ("icp6", 64),
        ("ic07", 128),
        ("ic08", 256),
        ("ic09", 512),
        ("ic10", 1_024),
        // The same sizes for Retina displays: 16, 32, 128 and 256 points.
        ("ic11", 32),
        ("ic12", 64),
        ("ic13", 256),
        ("ic14", 512),
    ]
    var payload = Data()
    for (type, size) in images {
        let imageData = try pngData(size: size)
        payload.append(contentsOf: type.utf8)
        appendBigEndian(UInt32(imageData.count + 8), to: &payload)
        payload.append(imageData)
    }

    var container = Data("icns".utf8)
    appendBigEndian(UInt32(payload.count + 8), to: &container)
    container.append(payload)
    try container.write(to: url, options: .atomic)
}

let outputDirectory = CommandLine.arguments.dropFirst().first.map(URL.init(fileURLWithPath:))
    ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../ProductivityTime/Resources", isDirectory: true).standardizedFileURL
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
try pngData(size: canvasSize)
    .write(to: outputDirectory.appendingPathComponent("ProductivityTime-Icon-Preview.png"), options: .atomic)
try writeICNS(to: outputDirectory.appendingPathComponent("ProductivityTime.icns"))
print("Generated the app icon at \(outputDirectory.path)")
