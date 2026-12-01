// Draws the IXAK app icon (a hedgehog mark on a light rounded square) as
// vector paths at every size macOS expects, then builds AppIcon.icns via
// iconutil. Fully offline, no external assets.
//
// Run from the project root: swift Scripts/generate_icon.swift
import AppKit

let sizes: [(Int, String)] = [
    (16, "16x16"), (32, "16x16@2x"),
    (32, "32x32"), (64, "32x32@2x"),
    (128, "128x128"), (256, "128x128@2x"),
    (256, "256x256"), (512, "256x256@2x"),
    (512, "512x512"), (1024, "512x512@2x"),
]

let fm = FileManager.default
let iconsetURL = URL(fileURLWithPath: "Resources/AppIcon.iconset")
try? fm.removeItem(at: iconsetURL)
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func color(_ r: Int, _ g: Int, _ b: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
}

let background = color(252, 246, 239)
let ink = color(44, 39, 43)
let accent = color(254, 200, 3)

// The mark's coordinates were traced from the approved artwork, y pointing
// down; there the tile spans x 112...1130, y 114...1139.
let artworkTile = CGRect(x: 112, y: 114, width: 1018, height: 1025)

func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

/// Head outline, first spike and belly line.
func hedgehogBody() -> CGPath {
    let path = CGMutablePath()
    path.move(to: p(740, 409))
    path.addLine(to: p(672, 548))
    path.addCurve(to: p(635, 546), control1: p(660, 546), control2: p(648, 546))
    path.addCurve(to: p(482, 615), control1: p(575, 547), control2: p(526, 573))
    path.addCurve(to: p(322, 756), control1: p(430, 662), control2: p(375, 718))
    path.addCurve(to: p(457, 790), control1: p(360, 777), control2: p(405, 789))
    path.addCurve(to: p(873, 785), control1: p(600, 791), control2: p(790, 792))
    path.addCurve(to: p(776, 829), control1: p(843, 811), control2: p(813, 829))
    path.addLine(to: p(432, 829))
    path.addCurve(to: p(310, 781), control1: p(382, 829), control2: p(348, 814))
    path.addLine(to: p(278, 748))
    path.addCurve(to: p(269, 727), control1: p(271, 742), control2: p(269, 736))
    path.addLine(to: p(269, 692))
    path.addCurve(to: p(287, 674), control1: p(269, 680), control2: p(275, 674))
    path.addLine(to: p(362, 674))
    path.addCurve(to: p(397, 654), control1: p(378, 674), control2: p(385, 668))
    path.addLine(to: p(500, 532))
    path.addCurve(to: p(540, 493), control1: p(515, 514), control2: p(524, 501))
    path.addCurve(to: p(740, 409), control1: p(603, 461), control2: p(672, 434))
    path.closeSubpath()
    return path
}

func middleSpike() -> CGPath {
    let path = CGMutablePath()
    path.move(to: p(672, 548))
    path.addCurve(to: p(877, 463), control1: p(725, 508), control2: p(800, 482))
    path.addLine(to: p(797, 597))
    path.addCurve(to: p(672, 548), control1: p(758, 574), control2: p(716, 556))
    path.closeSubpath()
    return path
}

func rearSpike() -> CGPath {
    let path = CGMutablePath()
    path.move(to: p(798, 598))
    path.addCurve(to: p(961, 551), control1: p(848, 569), control2: p(903, 554))
    path.addLine(to: p(890, 673))
    path.addCurve(to: p(798, 598), control1: p(866, 645), control2: p(833, 619))
    path.closeSubpath()
    return path
}

func drawIcon(size px: Int) -> NSBitmapImageRep {
    // A bitmap of exactly px x px, independent of the screen's scale.
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!.retagging(with: .sRGB)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let scale = CGFloat(px) / 1024

    // macOS icon grid: an 824 pt tile centered on a 1024 pt canvas.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    ctx.scaleBy(x: scale, y: scale)
    ctx.saveGState()
    // Shadow values are in pixels, so they are scaled by hand.
    ctx.setShadow(
        offset: CGSize(width: 0, height: -10 * scale), blur: 24 * scale,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.3)
    )
    ctx.addPath(tilePath)
    ctx.setFillColor(background)
    ctx.fillPath()
    ctx.restoreGState()

    // Switch to artwork coordinates (y down) for the mark.
    ctx.translateBy(x: tile.minX, y: tile.maxY)
    ctx.scaleBy(x: tile.width / artworkTile.width, y: -tile.height / artworkTile.height)
    ctx.translateBy(x: -artworkTile.minX, y: -artworkTile.minY)

    for (path, fill) in [(hedgehogBody(), ink), (middleSpike(), accent), (rearSpike(), ink)] {
        ctx.addPath(path)
        ctx.setFillColor(fill)
        ctx.fillPath()
    }

    ctx.flush()
    return rep
}

for (px, name) in sizes {
    guard let png = drawIcon(size: px).representation(using: .png, properties: [:]) else {
        fatalError("Failed to render icon at size \(px)")
    }
    let fileURL = iconsetURL.appendingPathComponent("icon_\(name).png")
    try png.write(to: fileURL)
    print("Wrote \(fileURL.lastPathComponent)")
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", "Resources/AppIcon.icns"]
try process.run()
process.waitUntilExit()

if process.terminationStatus == 0 {
    print("Created Resources/AppIcon.icns")
} else {
    print("iconutil failed with status \(process.terminationStatus)")
    exit(1)
}
