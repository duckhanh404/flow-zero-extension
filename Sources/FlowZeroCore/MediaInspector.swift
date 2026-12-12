import Foundation
import ImageIO
import AVFoundation

public enum MediaKind: String, Sendable {
    case image
    case video
}

public struct MediaMetadata: Sendable, Equatable {
    public let url: URL
    public let kind: MediaKind
    public let width: Int
    public let height: Int
    public let aspectRatioLabel: String

    public var dimensionsLabel: String {
        "\(width)×\(height)"
    }
}

public enum MediaInspector {
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "heif"]
    public static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    public static func isSupportedMediaURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return imageExtensions.contains(ext) || videoExtensions.contains(ext)
    }

    public static func isAlreadyCleanedURL(_ url: URL) -> Bool {
        let stem = url.deletingPathExtension().lastPathComponent
        return stem.hasSuffix("_clean")
    }

    public static func outputURL(for inputURL: URL) -> URL {
        let dir = inputURL.deletingLastPathComponent()
        let stem = inputURL.deletingPathExtension().lastPathComponent
        let ext = inputURL.pathExtension
        let cleanName = ext.isEmpty ? "\(stem)_clean" : "\(stem)_clean.\(ext)"
        return dir.appendingPathComponent(cleanName)
    }

    /// Scans only direct children of `folderURL` (ignores subfolders),
    /// filtering to supported media files and excluding already-cleaned (`*_clean.*`) files.
    public static func scanFolder(_ folderURL: URL) throws -> [URL] {
        let fm = FileManager.default
        let contents = try fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        return contents
            .filter { url in
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
                      values.isRegularFile == true else {
                    return false
                }
                return isSupportedMediaURL(url) && !isAlreadyCleanedURL(url)
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Expands a mix of dropped files and folders (non-recursive for folders).
    public static func collectMediaURLs(from droppedURLs: [URL]) -> [URL] {
        var result: [URL] = []
        var seen = Set<URL>()
        let fm = FileManager.default

        for url in droppedURLs {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let folderFiles = try? scanFolder(url) {
                    for file in folderFiles where seen.insert(file.standardizedFileURL).inserted {
                        result.append(file)
                    }
                }
            } else if isSupportedMediaURL(url) && !isAlreadyCleanedURL(url) {
                if seen.insert(url.standardizedFileURL).inserted {
                    result.append(url)
                }
            }
        }
        return result
    }

    public static func inspect(_ url: URL) async -> MediaMetadata? {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) {
            return inspectImage(url)
        } else if videoExtensions.contains(ext) {
            return await inspectVideo(url)
        }
        return nil
    }

    private static func inspectImage(_ url: URL) -> MediaMetadata? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawW = props[kCGImagePropertyPixelWidth] as? Int,
              let rawH = props[kCGImagePropertyPixelHeight] as? Int,
              rawW > 0, rawH > 0 else {
            return nil
        }

        let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
        let swapped = orientation >= 5 && orientation <= 8
        let w = swapped ? rawH : rawW
        let h = swapped ? rawW : rawH

        return MediaMetadata(
            url: url,
            kind: .image,
            width: w,
            height: h,
            aspectRatioLabel: formatAspectRatio(width: w, height: h)
        )
    }

    private static func inspectVideo(_ url: URL) async -> MediaMetadata? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
            return nil
        }
        guard let naturalSize = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else {
            return nil
        }
        let transformed = naturalSize.applying(transform)
        let w = max(1, Int(abs(transformed.width).rounded()))
        let h = max(1, Int(abs(transformed.height).rounded()))

        return MediaMetadata(
            url: url,
            kind: .video,
            width: w,
            height: h,
            aspectRatioLabel: formatAspectRatio(width: w, height: h)
        )
    }

    public static func formatAspectRatio(width: Int, height: Int) -> String {
        guard width > 0, height > 0 else { return "—" }
        let ratio = Double(width) / Double(height)
        let standardRatios: [(String, Double)] = [
            ("1:1", 1.0),
            ("16:9", 16.0 / 9.0),
            ("9:16", 9.0 / 16.0),
            ("4:3", 4.0 / 3.0),
            ("3:4", 3.0 / 4.0),
            ("3:2", 3.0 / 2.0),
            ("2:3", 2.0 / 3.0),
            ("4:5", 4.0 / 5.0),
            ("5:4", 5.0 / 4.0),
            ("21:9", 21.0 / 9.0)
        ]

        for (label, target) in standardRatios {
            if abs(ratio - target) / target < 0.03 {
                return label
            }
        }

        let divisor = gcd(width, height)
        let rw = width / divisor
        let rh = height / divisor
        if rw <= 32 && rh <= 32 {
            return "\(rw):\(rh)"
        }
        return String(format: "%.2f:1", ratio)
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        var x = abs(a)
        var y = abs(b)
        while y != 0 {
            let t = x % y
            x = y
            y = t
        }
        return max(1, x)
    }
}
