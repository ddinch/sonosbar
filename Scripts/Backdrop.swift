import AppKit
import CoreText

// Finder uses a 720 x 436 pt canvas, with icon centers at (180, 188) and (540, 188).
let fontURL = URL(fileURLWithPath: "site/assets/gimble-black.ttf")
let face = CGFont(CGDataProvider(url: fontURL as CFURL)!)!
let display = CTFontCreateWithGraphicsFont(face, 43, nil, nil) as NSFont
let dial = NSImage(contentsOfFile: "site/assets/dial.webp")!
let ink = NSColor(white: 0.97, alpha: 1)

func center(_ text: String, font: NSFont, y: CGFloat) {
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
    let size = text.size(withAttributes: attributes)
    text.draw(at: CGPoint(x: (720 - size.width) / 2, y: 436 - y - size.height / 2),
              withAttributes: attributes)
}

for scale in 1...2 {
    let ctx = CGContext(data: nil, width: 720 * scale, height: 436 * scale,
                        bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    ctx.setFillColor(gray: 0, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 720, height: 436))

    // The edges of a record, with the center cut out for the illustrated dial.
    ctx.setLineWidth(0.8)
    for i in 0..<39 {
        let radius = CGFloat(222 + i * 4)
        ctx.setStrokeColor(gray: 1, alpha: 0.10 + CGFloat(i % 7) * 0.021)
        ctx.strokeEllipse(in: CGRect(x: 360 - radius * 1.74, y: 455 - radius * 2,
                                     width: 3.48 * radius, height: 2 * radius))
    }
    center("INSTALL SONOSBAR", font: display, y: 56)
    center("Drag SonosBar to Applications.", font: .systemFont(ofSize: 17, weight: .medium), y: 96)
    ctx.interpolationQuality = .high
    dial.draw(in: CGRect(x: 242, y: 19, width: 236, height: 118))

    // Finder uses dark filenames even on a black image. Give the real labels
    // room for the .app extension and localized Applications folder names.
    ink.setFill()
    for x in [180, 540] {
        let strip = CGRect(x: x - 72, y: 155, width: 144, height: 30)
        NSBezierPath(roundedRect: strip, xRadius: 15, yRadius: 15).fill()
    }

    ctx.setStrokeColor(ink.cgColor)
    ctx.setLineWidth(4)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: 276, y: 246))
    ctx.addQuadCurve(to: CGPoint(x: 444, y: 247), control: CGPoint(x: 352, y: 298))
    ctx.strokePath()
    ctx.move(to: CGPoint(x: 426, y: 243))
    ctx.addLine(to: CGPoint(x: 446, y: 246))
    ctx.addLine(to: CGPoint(x: 438, y: 265))
    ctx.strokePath()

    // Repeatable white ink wear, kept clear of Finder's icon and label areas.
    var seed: UInt32 = 42
    func random() -> CGFloat {
        seed = seed &* 1664525 &+ 1013904223
        return CGFloat(seed) / CGFloat(UInt32.max)
    }
    for _ in 0..<2700 {
        ctx.setFillColor(gray: 0, alpha: random() * 0.72)
        let dot = 0.3 + random() * 1.4
        ctx.fillEllipse(in: CGRect(x: 150 + random() * 420, y: 350 + random() * 55, width: dot, height: dot))
    }
    NSGraphicsContext.restoreGraphicsState()
    let bitmap = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    bitmap.size = NSSize(width: 720, height: 436)
    let suffix = scale == 1 ? "" : "@2x"
    try bitmap.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: "build/SonosBar-Background\(suffix).png"))
}
