#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates SonosBar's monochrome macOS AppIcon.icns (and an optional fallback 720x436 DMG
// backdrop if Scripts/render-backdrop.sh is not present).
// Usage: swift Scripts/generate-assets.swift [assets-dir] [--fallback-backdrop build-dir]

let args = Array(CommandLine.arguments.dropFirst())
let assetsDirPath = args.first(where: { !$0.hasPrefix("--") }) ?? "Assets"
let outDir = URL(fileURLWithPath: assetsDirPath, isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

var fallbackBackdropDir: URL?
if let idx = args.firstIndex(of: "--fallback-backdrop"), args.indices.contains(idx + 1) {
    fallbackBackdropDir = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
}

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func makeContext(width: Int, height: Int) -> CGContext {
    CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
}

func savePNG(_ image: CGImage, to url: URL, dpi: Double = 72.0) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(
        width: Double(image.width) * 72.0 / dpi,
        height: Double(image.height) * 72.0 / dpi
    )
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "GenerateAssets", code: 1, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
    }
    try data.write(to: url)
}

func continuousSquirclePath(in rect: CGRect, radius: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let minX = rect.minX, maxX = rect.maxX
    let minY = rect.minY, maxY = rect.maxY
    let r = min(radius, min(rect.width, rect.height) / 2)
    let k: CGFloat = 0.62
    let c = r * (1 - k)

    path.move(to: CGPoint(x: minX + r, y: minY))
    path.addLine(to: CGPoint(x: maxX - r, y: minY))
    path.addCurve(
        to: CGPoint(x: maxX, y: minY + r),
        control1: CGPoint(x: maxX - c, y: minY),
        control2: CGPoint(x: maxX, y: minY + c)
    )
    path.addLine(to: CGPoint(x: maxX, y: maxY - r))
    path.addCurve(
        to: CGPoint(x: maxX - r, y: maxY),
        control1: CGPoint(x: maxX, y: maxY - c),
        control2: CGPoint(x: maxX - c, y: maxY)
    )
    path.addLine(to: CGPoint(x: minX + r, y: maxY))
    path.addCurve(
        to: CGPoint(x: minX, y: maxY - r),
        control1: CGPoint(x: minX + c, y: maxY),
        control2: CGPoint(x: minX, y: maxY - c)
    )
    path.addLine(to: CGPoint(x: minX, y: minY + r))
    path.addCurve(
        to: CGPoint(x: minX + r, y: minY),
        control1: CGPoint(x: minX, y: minY + c),
        control2: CGPoint(x: minX + c, y: minY)
    )
    path.closeSubpath()
    return path
}

// MARK: - 1. Monochrome Matte-Black & Satin-White App Icon (1024x1024)

func renderAppIcon(size: Int) -> CGImage {
    let ctx = makeContext(width: size, height: size)
    let s = CGFloat(size) / 1024.0
    ctx.scaleBy(x: s, y: s)

    // macOS HIG icon grid: 824x824 centered inside 1024x1024 canvas
    let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = continuousSquirclePath(in: iconRect, radius: 192)

    // Outer elevation shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -20),
        blur: 36,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.38)
    )
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.05, blue: 0.06, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip interior to squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Deep anodized matte-black hardware gradient
    let bgGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(srgbRed: 0.16, green: 0.165, blue: 0.18, alpha: 1.0),
            CGColor(srgbRed: 0.08, green: 0.082, blue: 0.09, alpha: 1.0),
            CGColor(srgbRed: 0.035, green: 0.037, blue: 0.042, alpha: 1.0),
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: 512, y: 924),
        end: CGPoint(x: 512, y: 100),
        options: []
    )

    // Subtle soft studio rim-light radial wash behind speaker & waves
    let glowGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.12),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.04),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 0.50, 1.0]
    )!
    ctx.drawRadialGradient(
        glowGradient,
        startCenter: CGPoint(x: 512, y: 690),
        startRadius: 0,
        endCenter: CGPoint(x: 512, y: 512),
        endRadius: 460,
        options: []
    )

    // Subtle fine acoustic micro-dot grille texture in upper-right quadrant (very faint)
    ctx.saveGState()
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.028))
    let step: CGFloat = 28
    var y: CGFloat = 156
    while y <= 868 {
        var x: CGFloat = 156
        while x <= 868 {
            ctx.fillEllipse(in: CGRect(x: x - 2, y: y - 2, width: 4, height: 4))
            x += step
        }
        y += step
    }
    ctx.restoreGState()

    // MARK: Speaker cabinet (sculptural satin-white / brushed aluminum)
    let speakerRect = CGRect(x: 244, y: 294, width: 256, height: 436)
    let speakerPath = CGPath(roundedRect: speakerRect, cornerWidth: 68, cornerHeight: 68, transform: nil)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -16),
        blur: 30,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.62)
    )
    ctx.addPath(speakerPath)
    ctx.setFillColor(CGColor(srgbRed: 0.94, green: 0.94, blue: 0.95, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(speakerPath)
    ctx.clip()
    let cabinetGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(srgbRed: 0.99, green: 0.99, blue: 1.00, alpha: 1.0),
            CGColor(srgbRed: 0.90, green: 0.905, blue: 0.92, alpha: 1.0),
            CGColor(srgbRed: 0.77, green: 0.78, blue: 0.80, alpha: 1.0),
        ] as CFArray,
        locations: [0.0, 0.56, 1.0]
    )!
    ctx.drawLinearGradient(
        cabinetGradient,
        start: CGPoint(x: speakerRect.midX, y: speakerRect.maxY),
        end: CGPoint(x: speakerRect.midX, y: speakerRect.minY),
        options: []
    )
    ctx.restoreGState()

    // Crisp specular edge highlight on speaker cabinet
    ctx.saveGState()
    ctx.addPath(speakerPath)
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.75))
    ctx.setLineWidth(3)
    ctx.strokePath()
    ctx.restoreGState()

    let cx = speakerRect.midX

    // Top tweeter driver
    let tweeterCenter = CGPoint(x: cx, y: 626)
    let tweeterOuter = CGRect(x: tweeterCenter.x - 36, y: tweeterCenter.y - 36, width: 72, height: 72)
    let driverDark = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(srgbRed: 0.05, green: 0.05, blue: 0.06, alpha: 1.0),
            CGColor(srgbRed: 0.16, green: 0.165, blue: 0.18, alpha: 1.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.saveGState()
    ctx.addEllipse(in: tweeterOuter)
    ctx.clip()
    ctx.drawLinearGradient(
        driverDark,
        start: CGPoint(x: cx, y: tweeterOuter.maxY),
        end: CGPoint(x: cx, y: tweeterOuter.minY),
        options: []
    )
    ctx.restoreGState()

    // Tweeter brushed aluminum inner dome
    let tweeterInner = CGRect(x: tweeterCenter.x - 13, y: tweeterCenter.y - 13, width: 26, height: 26)
    let silverDomeGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(srgbRed: 0.96, green: 0.96, blue: 0.98, alpha: 1.0),
            CGColor(srgbRed: 0.56, green: 0.58, blue: 0.62, alpha: 1.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.saveGState()
    ctx.addEllipse(in: tweeterInner)
    ctx.clip()
    ctx.drawLinearGradient(
        silverDomeGrad,
        start: CGPoint(x: cx, y: tweeterInner.maxY),
        end: CGPoint(x: cx, y: tweeterInner.minY),
        options: []
    )
    ctx.restoreGState()

    // Bottom woofer driver
    let wooferCenter = CGPoint(x: cx, y: 444)
    let wooferRadius: CGFloat = 84
    let wooferRect = CGRect(
        x: wooferCenter.x - wooferRadius,
        y: wooferCenter.y - wooferRadius,
        width: wooferRadius * 2,
        height: wooferRadius * 2
    )
    ctx.saveGState()
    ctx.addEllipse(in: wooferRect)
    ctx.clip()
    ctx.drawLinearGradient(
        driverDark,
        start: CGPoint(x: cx, y: wooferRect.maxY),
        end: CGPoint(x: cx, y: wooferRect.minY),
        options: []
    )
    // Machined surround ring inside woofer
    let coneRing = CGRect(x: wooferCenter.x - 60, y: wooferCenter.y - 60, width: 120, height: 120)
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.11))
    ctx.setLineWidth(5)
    ctx.strokeEllipse(in: coneRing)
    ctx.restoreGState()

    // Woofer recessed bezel highlight
    ctx.saveGState()
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.38))
    ctx.setLineWidth(2.5)
    ctx.strokeEllipse(in: wooferRect.insetBy(dx: -1.5, dy: -1.5))
    ctx.restoreGState()

    // Woofer center dust cap (precision satin aluminum)
    let capRadius: CGFloat = 31
    let capRect = CGRect(
        x: wooferCenter.x - capRadius,
        y: wooferCenter.y - capRadius,
        width: capRadius * 2,
        height: capRadius * 2
    )
    ctx.saveGState()
    ctx.addEllipse(in: capRect)
    ctx.clip()
    ctx.drawLinearGradient(
        silverDomeGrad,
        start: CGPoint(x: cx, y: capRect.maxY),
        end: CGPoint(x: cx, y: capRect.minY),
        options: []
    )
    ctx.restoreGState()

    // MARK: Monochrome acoustic waves (luminous white -> cool silver)
    let waveOrigin = CGPoint(x: 492, y: 512)
    let waveSpecs: [(radius: CGFloat, lineWidth: CGFloat, angle: CGFloat, alpha: CGFloat)] = [
        (112, 34, 0.62, 0.98),
        (194, 34, 0.70, 0.78),
        (276, 32, 0.74, 0.54),
    ]

    let waveGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1.0),
            CGColor(srgbRed: 0.88, green: 0.89, blue: 0.91, alpha: 1.0),
            CGColor(srgbRed: 0.74, green: 0.76, blue: 0.79, alpha: 1.0),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!

    for spec in waveSpecs {
        let arcPath = CGMutablePath()
        arcPath.addArc(
            center: waveOrigin,
            radius: spec.radius,
            startAngle: -spec.angle,
            endAngle: spec.angle,
            clockwise: false
        )
        let stroked = arcPath.copy(
            strokingWithWidth: spec.lineWidth,
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 10
        )

        ctx.saveGState()
        ctx.setAlpha(spec.alpha)
        ctx.setShadow(
            offset: CGSize(width: 0, height: -4),
            blur: 14,
            color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.20)
        )
        ctx.addPath(stroked)
        ctx.clip()
        ctx.drawLinearGradient(
            waveGradient,
            start: CGPoint(x: waveOrigin.x, y: waveOrigin.y + spec.radius),
            end: CGPoint(x: waveOrigin.x + spec.radius, y: waveOrigin.y - spec.radius),
            options: []
        )
        ctx.restoreGState()
    }

    // Inner specular border rim on squircle (keeps silhouette crisp against both dark & light surfaces)
    ctx.saveGState()
    let innerSquircle = continuousSquirclePath(in: iconRect.insetBy(dx: 2.5, dy: 2.5), radius: 190)
    ctx.addPath(innerSquircle)
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.26))
    ctx.setLineWidth(5)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState() // End squircle clip

    return ctx.makeImage()!
}

// MARK: - 2. Build AppIcon.icns

let iconsetURL = outDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try? FileManager.default.removeItem(at: iconsetURL)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let iconSpecs: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for spec in iconSpecs {
    let img = renderAppIcon(size: spec.pixels)
    try savePNG(img, to: iconsetURL.appendingPathComponent(spec.name))
    if spec.pixels == 1024 && args.contains("--preview") {
        try savePNG(img, to: outDir.appendingPathComponent("AppIcon-1024.png"))
    }
}

let icnsURL = outDir.appendingPathComponent("AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconsetURL.path, "-o", icnsURL.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    fputs("iconutil failed with status \(iconutil.terminationStatus)\n", stderr)
    exit(1)
}
try? FileManager.default.removeItem(at: iconsetURL)
print("✓ Generated \(icnsURL.path)")

// MARK: - 3. Optional Fallback 720x436 Monochrome DMG Backdrop

func renderFallbackBackdrop(scale: Int) -> CGImage {
    let logicalW = 720
    let logicalH = 436
    let ctx = makeContext(width: logicalW * scale, height: logicalH * scale)
    let s = CGFloat(scale)
    ctx.scaleBy(x: s, y: s)

    // Deep monochrome obsidian background matching the website's black & white hardware look
    let bgGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(srgbRed: 0.10, green: 0.105, blue: 0.115, alpha: 1.0),
            CGColor(srgbRed: 0.045, green: 0.047, blue: 0.052, alpha: 1.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: 360, y: 436),
        end: CGPoint(x: 360, y: 0),
        options: []
    )

    // Subtle soft white top studio light
    let topGlow = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.06),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        topGlow,
        startCenter: CGPoint(x: 360, y: 410),
        startRadius: 10,
        endCenter: CGPoint(x: 360, y: 360),
        endRadius: 360,
        options: []
    )

    // Icon centers in Finder coordinates are (180, 188) and (540, 188)
    // In CG coordinates (origin bottom-left): y = 436 - 188 = 248
    let iconCGY: CGFloat = 248

    // Subtle dashed ring around Applications drop target
    let targetCircle = CGRect(x: 540 - 78, y: iconCGY - 78, width: 156, height: 156)
    ctx.saveGState()
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.025))
    ctx.fillEllipse(in: targetCircle)
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(1.5)
    ctx.setLineDash(phase: 0, lengths: [5, 5])
    ctx.strokeEllipse(in: targetCircle)
    ctx.restoreGState()

    // Crisp monochrome arrow between (180, 248) and (540, 248)
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(2.6)
    let arrowPath = CGMutablePath()
    arrowPath.move(to: CGPoint(x: 314, y: iconCGY))
    arrowPath.addLine(to: CGPoint(x: 404, y: iconCGY))
    arrowPath.move(to: CGPoint(x: 389, y: iconCGY + 13))
    arrowPath.addLine(to: CGPoint(x: 406, y: iconCGY))
    arrowPath.addLine(to: CGPoint(x: 389, y: iconCGY - 13))
    ctx.addPath(arrowPath)
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.55))
    ctx.strokePath()
    ctx.restoreGState()

    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx

    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
        .foregroundColor: NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1.0),
    ]
    let titleStr = NSAttributedString(string: "SonosBar", attributes: titleAttrs)
    let titleSize = titleStr.size()
    titleStr.draw(at: NSPoint(x: (720 - titleSize.width) / 2, y: 368))

    let subAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .regular),
        .foregroundColor: NSColor(srgbRed: 0.62, green: 0.64, blue: 0.68, alpha: 1.0),
    ]
    let subStr = NSAttributedString(string: "Drag SonosBar into Applications to install", attributes: subAttrs)
    let subSize = subStr.size()
    subStr.draw(at: NSPoint(x: (720 - subSize.width) / 2, y: 66))

    NSGraphicsContext.restoreGraphicsState()

    return ctx.makeImage()!
}

if let backdropDir = fallbackBackdropDir {
    try FileManager.default.createDirectory(at: backdropDir, withIntermediateDirectories: true)
    let bg1x = backdropDir.appendingPathComponent("SonosBar-Background.png")
    let bg2x = backdropDir.appendingPathComponent("SonosBar-Background@2x.png")
    try savePNG(renderFallbackBackdrop(scale: 1), to: bg1x, dpi: 72)
    try savePNG(renderFallbackBackdrop(scale: 2), to: bg2x, dpi: 144)
    print("✓ Generated fallback backdrop in \(backdropDir.path)")
}
