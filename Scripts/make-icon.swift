// Draws Snappy's app icon and writes every size the asset catalog needs.
// Run from the repository root: swift Scripts/make-icon.swift

import AppKit

let iconset = URL(filePath: "Snappy/Assets.xcassets/AppIcon.appiconset", directoryHint: .isDirectory)

func drawIcon(pixels: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    // Everything below is laid out on the 1024-point grid Apple's macOS icon template uses.
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let plateShape = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.3))
    context.addPath(plateShape)
    context.setFillColor(CGColor(gray: 0.1, alpha: 1))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(plateShape)
    context.clip()
    let graphite = [CGColor(srgbRed: 0.20, green: 0.20, blue: 0.23, alpha: 1), CGColor(srgbRed: 0.07, green: 0.07, blue: 0.09, alpha: 1)]
    let gradient = CGGradient(colorsSpace: nil, colors: graphite as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: plate.maxY), end: CGPoint(x: 512, y: plate.minY), options: [])
    context.restoreGState()

    // Viewfinder: four corner brackets around the capture.
    let frame = plate.insetBy(dx: 176, dy: 176)
    let arm: CGFloat = 132
    let radius: CGFloat = 52
    context.setStrokeColor(CGColor(gray: 1, alpha: 1))
    context.setLineWidth(46)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    for (corner, horizontal, vertical) in [
        (CGPoint(x: frame.minX, y: frame.maxY), CGFloat(1), CGFloat(-1)),
        (CGPoint(x: frame.maxX, y: frame.maxY), -1, -1),
        (CGPoint(x: frame.minX, y: frame.minY), 1, 1),
        (CGPoint(x: frame.maxX, y: frame.minY), -1, 1),
    ] {
        context.move(to: CGPoint(x: corner.x + horizontal * arm, y: corner.y))
        context.addArc(
            tangent1End: corner,
            tangent2End: CGPoint(x: corner.x, y: corner.y + vertical * arm),
            radius: radius
        )
        context.addLine(to: CGPoint(x: corner.x, y: corner.y + vertical * arm))
        context.strokePath()
    }

    // The note: a warm card with two lines of writing, centered in the viewfinder.
    let card = CGRect(x: 0, y: 0, width: 236, height: 196).offsetBy(dx: 512 - 118, dy: 512 - 98)
    context.addPath(CGPath(roundedRect: card, cornerWidth: 40, cornerHeight: 40, transform: nil))
    context.setFillColor(CGColor(srgbRed: 1.0, green: 0.80, blue: 0.16, alpha: 1))
    context.fillPath()
    context.setStrokeColor(CGColor(srgbRed: 0.16, green: 0.13, blue: 0.05, alpha: 1))
    context.setLineWidth(24)
    for (y, length) in [(card.midY + 34, CGFloat(124)), (card.midY - 34, 76)] {
        context.move(to: CGPoint(x: card.minX + 56, y: y))
        context.addLine(to: CGPoint(x: card.minX + 56 + length, y: y))
        context.strokePath()
    }

    return context.makeImage()!
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        let bitmap = NSBitmapImageRep(cgImage: drawIcon(pixels: points * scale))
        try bitmap.representation(using: .png, properties: [:])!.write(to: iconset.appending(path: name))
        images.append(["filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
    }
}

let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: iconset.appending(path: "Contents.json"))
