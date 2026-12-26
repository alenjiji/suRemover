// Draws the app icon: an app tile breaking apart into pixels.
// Usage: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Resources/AppIcon.icns")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

/// All coordinates are for a 1024-point canvas; the context scales them.
func draw(pixels: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)

    // Apple's icon grid: an 824-point rounded square centred on the canvas.
    let plate = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    context.saveGState()
    // Shadow values ignore the context's scale, so scale them here.
    context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 24 * scale, color: color(0x000000, 0.35))
    context.addPath(plate)
    context.setFillColor(color(0x2C2C2C))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(plate)
    context.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [color(0x7A7A7A), color(0x1E1E1E)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 300, y: 924), end: CGPoint(x: 724, y: 100),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()

    // A 5 by 5 tile. Blocks near the top right have drifted off and faded.
    let block: CGFloat = 82, step: CGFloat = 92, origin: CGFloat = 262
    let drift: [[(dx: CGFloat, dy: CGFloat, size: CGFloat, alpha: CGFloat)?]] = [
        [nil, nil, nil, nil, nil],
        [nil, nil, nil, nil, (10, 6, 0.86, 0.9)],
        [nil, nil, nil, (10, 10, 0.86, 0.9), (36, 22, 0.66, 0.7)],
        [nil, nil, (8, 12, 0.86, 0.9), (30, 34, 0.64, 0.7), (62, 50, 0.46, 0.5)],
        [nil, (4, 10, 0.86, 0.9), (22, 38, 0.64, 0.7), (50, 62, 0.44, 0.5), (84, 84, 0.3, 0.4)],
    ]
    for (row, cells) in drift.enumerated() {
        for (column, cell) in cells.enumerated() {
            let moved = cell ?? (dx: 0, dy: 0, size: 1, alpha: 1)
            // Settled blocks join into one solid tile.
            let side = cell == nil ? step + 1 : block * moved.size
            let x = origin + CGFloat(column) * step + moved.dx + (cell == nil ? 0 : (step - side) / 2)
            let y = origin + CGFloat(row) * step + moved.dy + (cell == nil ? 0 : (step - side) / 2)
            context.setFillColor(color(0xFFFFFF, moved.alpha))
            if cell == nil {
                context.saveGState()
                // Round the tile's outer corners.
                context.addPath(CGPath(roundedRect: CGRect(x: origin, y: origin, width: step * 5 + 1, height: step * 5 + 1),
                                       cornerWidth: 64, cornerHeight: 64, transform: nil))
                context.clip()
                context.setShouldAntialias(false)
                context.fill(CGRect(x: x, y: y, width: side, height: side))
                context.restoreGState()
            } else {
                context.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: side, height: side),
                                       cornerWidth: side * 0.2, cornerHeight: side * 0.2, transform: nil))
                context.fillPath()
            }
        }
    }
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("suRemover-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: folder) }
for size in [16, 32, 128, 256, 512] {
    try draw(pixels: size).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(pixels: size * 2).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["--convert", "icns", "--output", output.path, folder.path]
try tool.run()
tool.waitUntilExit()
print(tool.terminationStatus == 0 ? "Wrote \(output.path)" : "iconutil failed")
