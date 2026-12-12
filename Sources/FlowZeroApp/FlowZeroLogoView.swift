import SwiftUI
import AppKit

public enum FlowZeroLogo {
    /// Renders the minimal FlowZero logo (dark slate squircle + sliced white 4-point sparkle)
    /// into an `NSImage` suitable for the macOS Dock/application icon.
    public static func renderNSImage(size: CGFloat) -> NSImage {
        let pixelSize = Int(size.rounded())
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        if let ctx = NSGraphicsContext.current?.cgContext {
            drawLogo(in: ctx, size: CGFloat(pixelSize))
        }
        image.unlockFocus()
        return image
    }

    public static func drawLogo(in ctx: CGContext, size: CGFloat) {
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        let cornerRadius = size * 0.225

        ctx.saveGState()
        let bgPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        ctx.addPath(bgPath)
        ctx.clip()

        // Subtle dark charcoal/slate gradient (#14161A -> #1E222B)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let colors = [
            CGColor(red: 0x1E / 255.0, green: 0x22 / 255.0, blue: 0x2B / 255.0, alpha: 1.0),
            CGColor(red: 0x14 / 255.0, green: 0x16 / 255.0, blue: 0x1A / 255.0, alpha: 1.0)
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: size),
                end: CGPoint(x: size, y: 0),
                options: []
            )
        }

        // Crisp subtle inner border
        ctx.addPath(bgPath)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
        ctx.setLineWidth(max(1.0, size * 0.015))
        ctx.strokePath()

        // 4-point sparkle centered
        let cx = size * 0.5
        let cy = size * 0.5
        let r = size * 0.30
        let inner = r * 0.22

        let sparkle = CGMutablePath()
        sparkle.move(to: CGPoint(x: cx, y: cy + r))
        sparkle.addQuadCurve(to: CGPoint(x: cx + r, y: cy), control: CGPoint(x: cx + inner, y: cy + inner))
        sparkle.addQuadCurve(to: CGPoint(x: cx, y: cy - r), control: CGPoint(x: cx + inner, y: cy - inner))
        sparkle.addQuadCurve(to: CGPoint(x: cx - r, y: cy), control: CGPoint(x: cx - inner, y: cy - inner))
        sparkle.addQuadCurve(to: CGPoint(x: cx, y: cy + r), control: CGPoint(x: cx - inner, y: cy + inner))
        sparkle.closeSubpath()

        // Draw white sparkle
        ctx.addPath(sparkle)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
        ctx.fillPath()

        // Subtle diagonal slash/erase cut across the sparkle
        let cutWidth = max(2.0, size * 0.065)
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        ctx.rotate(by: -.pi / 4.0)

        let cutRect = CGRect(x: -size * 0.42, y: -cutWidth * 0.5, width: size * 0.84, height: cutWidth)
        ctx.setBlendMode(.clear)
        ctx.fill(cutRect)

        // Re-fill the cleared band with the dark background tone so it's opaque
        ctx.setBlendMode(.normal)
        ctx.setFillColor(CGColor(red: 0x18 / 255.0, green: 0x1B / 255.0, blue: 0x22 / 255.0, alpha: 1.0))
        ctx.fill(cutRect)

        // Thin crisp accent stroke along one edge of the cut
        let accentLine = CGRect(x: -size * 0.32, y: cutWidth * 0.5 - max(1.0, size * 0.012), width: size * 0.64, height: max(1.0, size * 0.014))
        ctx.setFillColor(CGColor(red: 0.45, green: 0.72, blue: 1.0, alpha: 0.85))
        ctx.fill(accentLine)
        ctx.restoreGState()

        ctx.restoreGState()
    }
}

struct FlowZeroLogoView: View {
    var size: CGFloat = 24

    var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height)
            let cornerRadius = s * 0.225
            let rect = CGRect(x: 0, y: 0, width: s, height: s)
            let bgShape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect)

            context.fill(
                bgShape,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0x1E / 255.0, green: 0x22 / 255.0, blue: 0x2B / 255.0),
                        Color(red: 0x14 / 255.0, green: 0x16 / 255.0, blue: 0x1A / 255.0)
                    ]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: s, y: s)
                )
            )

            context.stroke(bgShape, with: .color(.white.opacity(0.1)), lineWidth: max(1, s * 0.015))

            let cx = s * 0.5
            let cy = s * 0.5
            let r = s * 0.30
            let inner = r * 0.22

            var sparkle = Path()
            sparkle.move(to: CGPoint(x: cx, y: cy - r))
            sparkle.addQuadCurve(to: CGPoint(x: cx + r, y: cy), control: CGPoint(x: cx + inner, y: cy - inner))
            sparkle.addQuadCurve(to: CGPoint(x: cx, y: cy + r), control: CGPoint(x: cx + inner, y: cy + inner))
            sparkle.addQuadCurve(to: CGPoint(x: cx - r, y: cy), control: CGPoint(x: cx - inner, y: cy + inner))
            sparkle.addQuadCurve(to: CGPoint(x: cx, y: cy - r), control: CGPoint(x: cx - inner, y: cy - inner))
            sparkle.closeSubpath()

            context.fill(sparkle, with: .color(.white.opacity(0.96)))

            context.drawLayer { layer in
                layer.translateBy(x: cx, y: cy)
                layer.rotate(by: .radians(.pi / 4.0))
                let cutWidth = max(2.0, s * 0.065)
                let cutRect = CGRect(x: -s * 0.42, y: -cutWidth * 0.5, width: s * 0.84, height: cutWidth)
                layer.fill(Path(cutRect), with: .color(Color(red: 0x18 / 255.0, green: 0x1B / 255.0, blue: 0x22 / 255.0)))

                let accentH = max(1.0, s * 0.014)
                let accentRect = CGRect(x: -s * 0.32, y: -cutWidth * 0.5, width: s * 0.64, height: accentH)
                layer.fill(Path(accentRect), with: .color(Color(red: 0.45, green: 0.72, blue: 1.0, opacity: 0.85)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
    }
}
