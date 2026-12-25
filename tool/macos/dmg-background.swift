// Draws the DMG window background make-dmg.sh ships. Design units are the
// window's points, 600x400; the two PNGs it writes (1x at 72dpi, 2x at 144)
// are merged into one TIFF per screen scale, which Finder reads the layout's
// background from. To iterate on the look by hand:
//   swift tool/macos/dmg-background.swift /tmp/dmg-1x.png /tmp/dmg-2x.png
//   tiffutil -cathidpicheck /tmp/dmg-1x.png /tmp/dmg-2x.png \
//       -out /tmp/dmg-background.tiff
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let w = CGFloat(600), h = CGFloat(400)

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// y below is from the top down: the context's origin is bottom-left, so the
// baseline y converts to `h - y` in CG space.
func render(_ scale: CGFloat) -> CGImage {
    let ctx = CGContext(
        data: nil, width: Int(w * scale), height: Int(h * scale), bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: scale, y: scale)

    // Deep sunset, from cookie.svg's palette: its dark blue and mid blue hold
    // the white copy legible, darkening again at the bottom where the footer
    // sits, with the icon's cyan lighting the right side and its sunset pink
    // climbing the bottom corners.
    ctx.drawLinearGradient(
        CGGradient(
            colorsSpace: ctx.colorSpace!,
            colors: [rgb(0x0B3D5C), rgb(0x115E88), rgb(0x0A3A58)] as CFArray,
            locations: [0, 0.55, 1])!,
        start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
    ctx.drawRadialGradient(
        CGGradient(
            colorsSpace: ctx.colorSpace!,
            colors: [rgb(0x38BDF8, 0.38), rgb(0x38BDF8, 0)] as CFArray, locations: [0, 1])!,
        startCenter: CGPoint(x: w * 0.82, y: h * 0.5), startRadius: 0,
        endCenter: CGPoint(x: w * 0.82, y: h * 0.5), endRadius: 280, options: [])
    // Taller than wide, as on the icon, so the pink climbs the sides while the
    // bottom centre between the corners keeps its blue.
    let pink = CGGradient(
        colorsSpace: ctx.colorSpace!,
        colors: [rgb(0xF6B3C6, 0.72), rgb(0xF6B3C6, 0)] as CFArray,
        locations: [0, 1])!
    for cornerX in [CGFloat(0), w] {
        ctx.saveGState()
        ctx.translateBy(x: cornerX, y: 0)
        ctx.scaleBy(x: 1, y: 1.35)
        ctx.drawRadialGradient(
            pink, startCenter: .zero, startRadius: 0,
            endCenter: .zero, endRadius: 260, options: [])
        ctx.restoreGState()
    }

    func drawLine(_ text: String, fontName: String, size: CGFloat, color: CGColor, y: CGFloat) {
        let font = CTFontCreateWithName(fontName as CFString, size, nil)
        let attributes = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color,
        ] as [NSAttributedString.Key: Any]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: attributes))
        // The return value is the width; the pointer params take the metrics.
        let lineWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
        ctx.textPosition = CGPoint(x: (w - lineWidth) / 2, y: h - y)
        CTLineDraw(line, ctx)
    }

    drawLine("Entoli", fontName: "HelveticaNeue-Bold", size: 46, color: rgb(0xFFFFFF), y: 98)
    drawLine(
        "A coding agent on your machine", fontName: "HelveticaNeue", size: 19,
        color: rgb(0xFFFFFF, 0.72), y: 129)

    // Between the icon glyphs: make-dmg.sh centers them on 30% and 70% of the
    // window width, straddling the row line this arrow paints 65% down.
    // Top-down here too, hence the `h - y` conversion, CG's y being bottom-up.
    let row = h * 0.65
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.5))
    ctx.setLineWidth(6)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: 250, y: h - row))
    ctx.addLine(to: CGPoint(x: 336, y: h - row))
    ctx.move(to: CGPoint(x: 322, y: h - (row - 14)))
    ctx.addLine(to: CGPoint(x: 350, y: h - row))
    ctx.addLine(to: CGPoint(x: 322, y: h - (row + 14)))
    ctx.strokePath()

    drawLine(
        "Drag Entoli into Applications to install", fontName: "HelveticaNeue", size: 17,
        color: rgb(0xFFFFFF, 0.62), y: 374)

    return ctx.makeImage()!
}

func write(_ image: CGImage, _ path: String, _ dpi: Int) {
    let destination = CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(
        destination, image,
        [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
            as [CFString: Any] as CFDictionary)
    CGImageDestinationFinalize(destination)
}

let out1x = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "dmg-background-1x.png"
let out2x = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "dmg-background-2x.png"
write(render(1), out1x, 72)
write(render(2), out2x, 144)
