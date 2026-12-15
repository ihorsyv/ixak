// iOS-вариант иконки IXAK: тот же ёж из ixak-mac-utility/Scripts/generate_icon.swift,
// но квадрат на весь холст без прозрачности (скругление делает сама iOS).
// Запуск из папки ios/: swift Scripts/generate_icon.swift
// Пишет иконку приложения и логотип для главного экрана, это один и тот же рисунок.
import AppKit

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


let px = 1024
let ctx = CGContext(
    data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
)!
let tile = CGRect(x: 0, y: 0, width: px, height: px)
ctx.setFillColor(background)
ctx.fill(tile)
ctx.translateBy(x: tile.minX, y: tile.maxY)
ctx.scaleBy(x: tile.width / artworkTile.width, y: -tile.height / artworkTile.height)
ctx.translateBy(x: -artworkTile.minX, y: -artworkTile.minY)
for (path, fill) in [(hedgehogBody(), ink), (middleSpike(), accent), (rearSpike(), ink)] {
    ctx.addPath(path); ctx.setFillColor(fill); ctx.fillPath()
}
let image = ctx.makeImage()!
for path in ["CleanerPhone/Assets.xcassets/AppIcon.appiconset/icon-1024.png",
             "CleanerPhone/Assets.xcassets/Logo.imageset/logo.png"] {
    let url = URL(fileURLWithPath: path)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        fatalError("Не удалось открыть \(path). Запускайте из папки ios/.")
    }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    print("Wrote \(path)")
}
