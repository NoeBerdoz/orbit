// Generate all ten macOS icon representations without a design-tool dependency.
import AppKit

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
        blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func icon(_ pixels: Int) -> NSBitmapImageRep {
    let scale = CGFloat(pixels) / 1024
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
        bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: scale, y: scale)
    func fill(_ path: CGPath, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        context.drawLinearGradient(
            gradient, start: from, end: to,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }
    func glow(_ path: CGPath, _ tint: CGColor, blur: CGFloat) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -6 * scale), blur: blur * scale, color: tint)
        context.setFillColor(tint)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
    }

    let tile = CGPath(
        roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
        cornerWidth: 188, cornerHeight: 188, transform: nil)
    glow(tile, color(0x00071a, 0.43), blur: 26)
    let top = CGPoint(x: 310, y: 920)
    let bottom = CGPoint(x: 685, y: 90)
    fill(tile, [color(0xffffff), color(0xeaf0ff), color(0xc0d5f5)], from: top, to: bottom)
    context.addPath(tile)
    context.clip()
    context.setStrokeColor(color(0xffffff, 0.65))
    context.setLineWidth(9)
    context.addPath(tile)
    context.strokePath()

    // A circular swell cut from a single disk. The white curl and open
    // counter are deliberately broad enough to survive at 16 points.
    let disk = CGPath(ellipseIn: CGRect(x: 204, y: 204, width: 616, height: 616), transform: nil)
    context.addPath(disk)
    context.clip()
    fill(
        disk, [color(0x2459ff), color(0x123ec7), color(0x081235)],
        from: CGPoint(x: 490, y: 760), to: CGPoint(x: 550, y: 180))
    let curl = CGMutablePath()
    curl.move(to: CGPoint(x: 175, y: 405))
    curl.addCurve(
        to: CGPoint(x: 650, y: 670), control1: CGPoint(x: 385, y: 392), control2: CGPoint(x: 358, y: 766))
    curl.addCurve(
        to: CGPoint(x: 581, y: 397), control1: CGPoint(x: 470, y: 640), control2: CGPoint(x: 451, y: 397))
    curl.addCurve(
        to: CGPoint(x: 845, y: 595), control1: CGPoint(x: 735, y: 397), control2: CGPoint(x: 775, y: 601))
    curl.addLine(to: CGPoint(x: 856, y: 415))
    curl.addCurve(
        to: CGPoint(x: 538, y: 308), control1: CGPoint(x: 749, y: 394), control2: CGPoint(x: 706, y: 270))
    curl.addCurve(
        to: CGPoint(x: 178, y: 290), control1: CGPoint(x: 365, y: 347), control2: CGPoint(x: 361, y: 250))
    curl.closeSubpath()
    fill(curl, [color(0xffffff), color(0xeaf0ff)], from: top, to: bottom)
    let sun = CGPath(ellipseIn: CGRect(x: 571, y: 479, width: 124, height: 124), transform: nil)
    fill(sun, [color(0xe2f7ff), color(0x84dcff)], from: CGPoint(x: 633, y: 603), to: CGPoint(x: 633, y: 479))
    return NSBitmapImageRep(cgImage: context.makeImage()!)
}

// Each ICNS chunk encodes a nominal size and pixel density.
func chunk(_ type: String, _ payload: Data) -> Data {
    var size = UInt32(payload.count + 8).bigEndian
    return Data(type.utf8) + withUnsafeBytes(of: &size) { Data($0) } + payload
}
var contents = Data()
// macOS reads the smallest 1x icons as classic ARGB with a separate mask.
for (size, image, mask) in [(16, "is32", "s8mk"), (32, "il32", "l8mk")] {
    let rep = icon(size)
    var rgb = Data()
    var alpha = Data()
    for y in 0..<size {
        for x in 0..<size {
            let pixel = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            rgb.append(0)
            for channel in [pixel.redComponent, pixel.greenComponent, pixel.blueComponent] {
                rgb.append(UInt8(clamping: Int(channel * 255)))
            }
            alpha.append(UInt8(clamping: Int(pixel.alphaComponent * 255)))
        }
    }
    contents.append(chunk(image, rgb))
    contents.append(chunk(mask, alpha))
}
for (pixels, type) in [
    (32, "ic11"), (64, "ic12"), (128, "ic07"), (256, "ic13"),
    (256, "ic08"), (512, "ic14"), (512, "ic09"), (1024, "ic10"),
] {
    contents.append(chunk(type, icon(pixels).representation(using: .png, properties: [:])!))
}
try chunk("icns", contents).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
