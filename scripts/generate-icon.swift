#!/usr/bin/env swift
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let outputPath = args.count > 1 ? args[1] : "assets/AppIcon-1024.png"
let outputURL = URL(fileURLWithPath: outputPath)

let size: CGFloat = 1024
let pixelSize = Int(size)
let colorSpace = CGColorSpaceCreateDeviceRGB()
let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

guard let ctx = CGContext(
    data: nil,
    width: pixelSize,
    height: pixelSize,
    bitsPerComponent: 8,
    bytesPerRow: pixelSize * 4,
    space: colorSpace,
    bitmapInfo: bitmapInfo
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

// Padding inside macOS icon canvas (standard ~10% margin)
let inset = size * 0.09
let iconSize = size - inset * 2
ctx.translateBy(x: inset, y: inset)

let rect = CGRect(x: 0, y: 0, width: iconSize, height: iconSize)
let cornerRadius = iconSize * 0.225
let bgPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
ctx.addPath(bgPath)
ctx.clip()

let colors = [
    CGColor(red: 0x1E / 255.0, green: 0x22 / 255.0, blue: 0x2B / 255.0, alpha: 1.0),
    CGColor(red: 0x14 / 255.0, green: 0x16 / 255.0, blue: 0x1A / 255.0, alpha: 1.0)
] as CFArray

if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: iconSize),
        end: CGPoint(x: iconSize, y: 0),
        options: []
    )
}

ctx.addPath(bgPath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
ctx.setLineWidth(iconSize * 0.015)
ctx.strokePath()

let cx = iconSize * 0.5
let cy = iconSize * 0.5
let r = iconSize * 0.30
let inner = r * 0.22

let sparkle = CGMutablePath()
sparkle.move(to: CGPoint(x: cx, y: cy + r))
sparkle.addQuadCurve(to: CGPoint(x: cx + r, y: cy), control: CGPoint(x: cx + inner, y: cy + inner))
sparkle.addQuadCurve(to: CGPoint(x: cx, y: cy - r), control: CGPoint(x: cx + inner, y: cy - inner))
sparkle.addQuadCurve(to: CGPoint(x: cx - r, y: cy), control: CGPoint(x: cx - inner, y: cy - inner))
sparkle.addQuadCurve(to: CGPoint(x: cx, y: cy + r), control: CGPoint(x: cx - inner, y: cy + inner))
sparkle.closeSubpath()

ctx.addPath(sparkle)
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
ctx.fillPath()

let cutWidth = iconSize * 0.065
ctx.saveGState()
ctx.translateBy(x: cx, y: cy)
ctx.rotate(by: -.pi / 4.0)
let cutRect = CGRect(x: -iconSize * 0.42, y: -cutWidth * 0.5, width: iconSize * 0.84, height: cutWidth)
ctx.setFillColor(CGColor(red: 0x18 / 255.0, green: 0x1B / 255.0, blue: 0x22 / 255.0, alpha: 1.0))
ctx.fill(cutRect)

let accentLine = CGRect(x: -iconSize * 0.32, y: cutWidth * 0.5 - iconSize * 0.012, width: iconSize * 0.64, height: iconSize * 0.014)
ctx.setFillColor(CGColor(red: 0.45, green: 0.72, blue: 1.0, alpha: 0.85))
ctx.fill(accentLine)
ctx.restoreGState()

guard let cgImage = ctx.makeImage() else {
    fputs("Failed to make CGImage\n", stderr)
    exit(1)
}

try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let dest = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fputs("Failed to create PNG destination\n", stderr)
    exit(1)
}
CGImageDestinationAddImage(dest, cgImage, nil)
if !CGImageDestinationFinalize(dest) {
    fputs("Failed to finalize PNG\n", stderr)
    exit(1)
}
print("Generated \(outputPath)")
