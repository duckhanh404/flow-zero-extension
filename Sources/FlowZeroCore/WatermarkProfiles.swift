import Foundation

public struct VideoAnchorProfile: Sendable {
    public let size: Int
    public let marginX: Int
    public let marginY: Int
}

public struct VideoAnchor: Sendable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int
    public let marginX: Int
    public let marginY: Int
    public let autoAligned: Bool
    public let dx: Int
    public let dy: Int

    public init(x: Int, y: Int, width: Int, height: Int, marginX: Int, marginY: Int, autoAligned: Bool = false, dx: Int = 0, dy: Int = 0) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.marginX = marginX
        self.marginY = marginY
        self.autoAligned = autoAligned
        self.dx = dx
        self.dy = dy
    }
}

public enum WatermarkProfiles {
    public static let nccThreshold: Float = 0.40
    public static let robustNccThreshold: Float = 0.58
    public static let exactProfileNccThreshold: Float = 0.45
    public static let exactProfileFallbackThreshold: Float = 0.68
    public static let exactProfileTrustFloor: Float = 0.12
    public static let proportionalGradThreshold: Float = 0.55
    public static let proportionalMinNcc: Float = 0.20

    public static let unblendClip: Float = 0.97
    public static let unblendMinAlpha: Float = 0.002
    public static let darkLumThreshold: Float = 55.0
    public static let bilatRadius: Int = 2
    public static let bilatSigmaSpace: Float = 8.0
    public static let bilatSigmaRange: Float = 900.0
    public static let bilatMaxBlend: Float = 0.92

    public static let imageMargins: [String: Int] = [
        "1024x1024": 78,
        "1024x768": 74,
        "768x1024": 74,
        "1376x768": 73,
        "768x1376": 73,
        "1024x576": 74,
        "576x1024": 74,
        "896x1200": 76,
        "1200x896": 76,
        "864x1152": 74,
        "1152x864": 74,
        "1080x1350": 89,
        "1350x1080": 89,
        "1536x2048": 89,
        "2048x1536": 89,
        "1536x864": 89,
        "864x1536": 89,
        "2048x2048": 96,
        "2752x1536": 89,
        "1536x2752": 89,
        "1792x2400": 94,
        "2400x1792": 94,
        "2400x1350": 96,
        "1350x2400": 96,
        "2048x1152": 96,
        "1152x2048": 96,
        "4096x4096": 192,
        "3072x4096": 178,
        "4096x3072": 178,
        "3840x2160": 178,
        "2160x3840": 178,
        "3840x2880": 178,
        "2880x3840": 178,
        "4800x2700": 192,
        "2700x4800": 192,
    ]

    public static let fallbackMargins: [Int] = [78, 76, 74, 73, 89, 94, 96, 80, 61]

    public static let videoProfiles: [String: VideoAnchorProfile] = [
        "1280x720": VideoAnchorProfile(size: 48, marginX: 96, marginY: 96),
        "720x1280": VideoAnchorProfile(size: 48, marginX: 96, marginY: 96),
        "1920x1080": VideoAnchorProfile(size: 72, marginX: 144, marginY: 144),
        "1080x1920": VideoAnchorProfile(size: 72, marginX: 144, marginY: 144),
    ]

    public static func videoAnchor(width: Int, height: Int) -> VideoAnchor {
        let key = "\(width)x\(height)"
        let size: Int
        let marginX: Int
        let marginY: Int

        if let profile = videoProfiles[key] {
            size = profile.size
            marginX = profile.marginX
            marginY = profile.marginY
        } else {
            let shortSide = min(width, height)
            let k = Double(shortSide) / 720.0
            size = max(24, Int((48.0 * k).rounded()))
            marginX = Int((96.0 * k).rounded())
            marginY = Int((96.0 * k).rounded())
        }

        return VideoAnchor(
            x: max(0, width - size - marginX),
            y: max(0, height - size - marginY),
            width: size,
            height: size,
            marginX: marginX,
            marginY: marginY
        )
    }
}
