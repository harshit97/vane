#!/usr/bin/env swift
import AppKit
import Foundation

// Deterministic, clean-room CoreGraphics generator for Vane's ultra-minimal macOS AppIcon.icns.
// Pure geometric Swiss/HIG minimalism: matte charcoal macOS squircle + crisp 2-facet white vane pointer.

func drawSquirclePath(in rect: CGRect, radius: CGFloat) -> CGPath {
    // Continuous-curvature rounded rectangle matching macOS icon geometry
    return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func renderIcon(pixelSize: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: pixelSize, height: pixelSize)

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    let s = CGFloat(pixelSize)

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS HIG icon canvas proportions (824/1024 safe squircle centered in 1024 canvas)
    let inset = s * (100.0 / 1024.0)
    let box = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = box.width * 0.2237
    let squircle = drawSquirclePath(in: box, radius: radius)

    // Soft subtle drop shadow under squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.012),
        blur: s * 0.028,
        color: CGColor(gray: 0.0, alpha: 0.28)
    )
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(red: 0.09, green: 0.095, blue: 0.11, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle & paint clean matte obsidian gradient
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.145, green: 0.152, blue: 0.172, alpha: 1.0), // subtle matte slate top
        CGColor(red: 0.075, green: 0.080, blue: 0.094, alpha: 1.0)  // deep charcoal bottom
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: s / 2, y: box.maxY),
            end: CGPoint(x: s / 2, y: box.minY),
            options: []
        )
    }

    // Subtle crisp inner hairline rim
    ctx.addPath(drawSquirclePath(in: box.insetBy(dx: max(0.5, s * 0.002), dy: max(0.5, s * 0.002)), radius: radius))
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
    ctx.setLineWidth(max(1.0, s * 0.004))
    ctx.strokePath()
    ctx.restoreGState()

    // Minimalist geometric Vane pointer (clean 2-facet directional chevron pointing NE)
    // Coordinates normalized to [0..1] inside box
    func pt(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
        CGPoint(x: box.minX + box.width * nx, y: box.minY + box.height * ny)
    }

    let tip    = pt(0.74, 0.74)
    let left   = pt(0.24, 0.54)
    let notch  = pt(0.49, 0.49)
    let bottom = pt(0.54, 0.24)

    // Upper/left facet — crisp pure white
    let upperFacet = CGMutablePath()
    upperFacet.move(to: tip)
    upperFacet.addLine(to: left)
    upperFacet.addLine(to: notch)
    upperFacet.closeSubpath()

    ctx.addPath(upperFacet)
    ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.98))
    ctx.fillPath()

    // Lower/right facet — subtle translucent white for crisp geometric depth
    let lowerFacet = CGMutablePath()
    lowerFacet.move(to: tip)
    lowerFacet.addLine(to: notch)
    lowerFacet.addLine(to: bottom)
    lowerFacet.closeSubpath()

    ctx.addPath(lowerFacet)
    ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.62))
    ctx.fillPath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let args = CommandLine.arguments
let outIcns = args.count > 1 ? args[1] : "Resources/AppIcon.icns"
let previewPng = args.count > 2 ? args[2] : nil

let fm = FileManager.default
let tmpDir = fm.temporaryDirectory.appendingPathComponent("VaneIcon-\(UUID().uuidString)")
let iconsetDir = tmpDir.appendingPathComponent("AppIcon.iconset")
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmpDir) }

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in sizes {
    let rep = renderIcon(pixelSize: px)
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: iconsetDir.appendingPathComponent(filename))
    if px == 512, let preview = previewPng, filename == "icon_512x512.png" {
        try data.write(to: URL(fileURLWithPath: preview))
    }
}

let outURL = URL(fileURLWithPath: outIcns)
try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outURL.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}
print("Generated \(outURL.path)")
