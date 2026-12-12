import Foundation

public struct AlphaMask: Sendable {
    public let data: [Float]
    public let width: Int
    public let height: Int
    public let mean: Float
    public let std: Float

    public init(data: [Float], width: Int, height: Int) {
        self.data = data
        self.width = width
        self.height = height
        let m = Self.computeMean(data)
        self.mean = m
        self.std = Self.computeStd(data, mean: m)
    }

    private static func computeMean(_ arr: [Float]) -> Float {
        guard !arr.isEmpty else { return 0 }
        var sum: Float = 0
        for v in arr { sum += v }
        return sum / Float(arr.count)
    }

    private static func computeStd(_ arr: [Float], mean: Float) -> Float {
        guard !arr.isEmpty else { return 0 }
        var variance: Float = 0
        for v in arr {
            let d = v - mean
            variance += d * d
        }
        return sqrt(variance / Float(arr.count))
    }

    public static let base48: AlphaMask = {
        let rawBase64 = "AAABAAAAAQABAAEBAAEAAQAAAQABAAFDQwAAAQABAAEAAAAAAAABAAAAAAEAAAABAAAAAAAAAQAAAAABAAEAAAAAAAAAABNNTBQAAQAAAAAAAAAAAAAAAAEAAAEAAQAAAAAAAAAAAQABAAABAAEAAQAAAAAAACxMTCsAAAABAAEAAAAAAAABAAEAAAAAAQABAAAAAAAAAQAAAAAAAAEAAAAAAAAAAENMTEgAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAABAAAAAQABAQAAAAAAAAAAAAAAE01MTU0UAAAAAAAAAAAAAAABAAEBAAAAAAAAAAAAAAAAAAAAAQABAQAAAAAAAAAAMExMTEw6AQAAAAAAAAAAAAAAAAABAAEAAAAAAQAAAAEBAAAAAAAAAAAAAAEAAAAKTUxMTExMCgAAAAABAAAAAQEAAQAAAAAAAAAAAAAAAAABAAEAAQEAAAAAAAAAAAAwTExMTExNMAAAAQAAAAAAAAAAAQABAQAAAAAAAAAAAAAAAAABAAEAAAABAAAAAApMTExMTUxMTBQAAQAAAAAAAAAAAAEAAQAAAAEAAQAAAAABAAEAAAAAAQABAAEAAENMTUxMTExMTDoAAQABAAAAAAAAAAAAAAAAAAAAAQAAAQEAAAEAAAAAAAAAAAEAJkxMTExNTExMTEwiAAABAAABAAAAAQAAAAAAAAEAAQAAAAABAAEAAAAAAAABAAEKTExMTUxMTExMTExIDgABAAAAAAEAAAAAAAAAAAEAAQABAAABAAAAAAAAAQABAApDTExMTExMTExMTExMQwUBAAAAAAAAAAAAAQAAAAEAAAABAQAAAAAAAAAAAAAAAD5MTE1MTExMTExMTExMTDoAAAEBAQAAAAAAAAAAAAAAAAAAAAAAAAABAQEBAAEAMExMTExMTExMTExMTExMTEwwAAAAAAAAAAEBAQABAQABAAEBAAAAAQAAAAAAAAEwTUxMTUxMTExMTExMTExMTE1MMAEAAAABAAAAAAAAAQABAAABAAEAAQABAQABBTpMTExMTUxNTExMTE1MTExMTE1MTD4KAAABAAAAAAEAAQABAAAAAAAAAQAAAAAPQ0xMTExMTExMTExMTExMTUxNTExMTExDCgABAAEAAAEAAQAAAAAAAAAAAQABACJITExMTUxMTExMTE1MTExMTExMTE1MTExMTCcBAAEAAAEAAQABAAAAAAAAAAAUOkxMTExMTExMTExMTExMTExMTExMTExMTExMTExDCgAAAAAAAQAAAAAAAAAACjBMTExMTExMTExMTExMTExMTExMTExMTExMTExMTExNTDAKAAAAAAAAAAAAABQ6TExMTExMTUxMTExMTExMTExMTExNTExMTExMTExMTExMTExMMBQAAAAAARQrSExNTExMTExMTExMTExMTExMTUxMTExMTExMTExMTExMTExMTExMTExDKxQAQ0xNTExMTExMTE1MTExMTExMTExMTExNTE1NTExMTExMTExMTExMTUxNTUxMTExDRExMTExMTE1NTExMTUxMTExMTExMTExMTExMTE1MTExMTExMTExMTExMTUxMTExEARMrRExNTExMTExMTExMTE1MTExMTExMTExMTExMTExNTExMTE1MTExMTExIKxMAAQAAARMwTExMTExMTExMTExMTExMTExNTExMTExMTExMTExMTExMTExMOhMAAAEAAQAAAAAACjBMTExMTExNTE1MTExMTExNTExMTExMTExMTExMTExMTDAKAAAAAAEAAQABAAAAAAAKRExMTExMTExMTExMTUxMTExMTExMTExMTExMTEw6EwAAAAAAAAEAAAABAQAAAAAAACZMTExMTExMTExMTExMTExMTExMTExMTExMSCEAAAAAAAAAAAAAAAAAAAAAAAABAQEKRExMTExMTExMTExMTExMTExNTExMTExEDwAAAAABAQEBAQABAAEBAAAAAQAAAAAACj9MTUxMTExMTExMTExMTExNTE1MTDoFAAABAAAAAAAAAQABAAABAAAAAQAAAAABAAEwTExMTExMTExMTExMTUxMTExMMAAAAAABAAAAAAEAAQAAAAAAAAAAAQABAAABAAEAMExMTExMTE1MTExMTUxMTEwwAAAAAAABAAEAAAEAAAAAAAAAAAAAAQABAAAAAAEAATpMTExMTE1MTExMTExMTD8AAAAAAAABAAEAAAAAAQABAAAAAAAAAQAAAAAAAAEAAAVETExMTExMTExMTExMRAoAAAAAAAABAAAAAAAAAQAAAAAAAAAAAQABAQAAAAAAAAAPSExMTE1MTExMTExMCgAAAAAAAAABAAEBAAAAAAAAAAAAAAAAAAAAAQABAAAAAAAAIkxMTExMTExMTE0nAAAAAAAAAAAAAAABAAEAAAAAAQAAAAEBAAEAAAAAAAAAAAEAADpMTExMTExMTEQAAAAAAAAAAQEAAQAAAAAAAAAAAAAAAAAAAAEAAQEAAAAAAAAAABNMTExNTE1NTAoAAAAAAAAAAAAAAQABAQAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAwTExMTUxMMAAAAQAAAAAAAAAAAAEAAQAAAAEAAQAAAAAAAAAAAAAAAQAAAAEAAAAKTExMTExMCgAAAAABAAAAAAAAAAAAAAABAAEAAAAAAQAAAAEAAAAAAAAAAAAAAAAAOkxMTEwwAAAAAQAAAAABAAAAAAAAAAAAAAEAAQAAAAAAAAEAAAAAAAABAAAAAAAAE0xMTEwUAAAAAQAAAAAAAAAAAQAAAAAAAAEAAQABAAAAAAAAAAAAAAABAAAAAQAAAEhMTEQAAAAAAQABAAAAAAAAAAAAAAAAAAEAAAABAAAAAAAAAAAAAAAAAAAAAQEAACxMTCsAAAAAAAAAAAEBAAAAAAAAAAAAAAAAAAAAAAAAAAABAQAAAQEAAQAAAAAAABNMTBQBAQABAAEAAAAAAAAAAAEBAAEBAQABAAABAAAAAAAAAAAAAAEAAQABAAAAAAFERAAAAAABAAEAAQEAAAAAAAAAAAAAAQAB"
        guard let raw = Data(base64Encoded: rawBase64), raw.count == 48 * 48 else {
            fatalError("Failed to decode embedded 48x48 alpha mask")
        }
        let alpha = raw.map { Float($0) / 255.0 }
        return AlphaMask(data: alpha, width: 48, height: 48)
    }()

    public func resized(toWidth outW: Int, height outH: Int) -> AlphaMask {
        let w = max(1, outW)
        let h = max(1, outH)
        if w == width && h == height { return self }

        var out = [Float](repeating: 0, count: w * h)
        let rx = Float(width) / Float(w)
        let ry = Float(height) / Float(h)

        for j in 0..<h {
            let sy = min(Float(height - 1), max(0, (Float(j) + 0.5) * ry - 0.5))
            let y0 = Int(floor(sy))
            let fy = sy - Float(y0)
            let y1 = min(height - 1, y0 + 1)

            for i in 0..<w {
                let sx = min(Float(width - 1), max(0, (Float(i) + 0.5) * rx - 0.5))
                let x0 = Int(floor(sx))
                let fx = sx - Float(x0)
                let x1 = min(width - 1, x0 + 1)

                let v00 = data[y0 * width + x0] * (1 - fx) * (1 - fy)
                let v10 = data[y0 * width + x1] * fx * (1 - fy)
                let v01 = data[y1 * width + x0] * (1 - fx) * fy
                let v11 = data[y1 * width + x1] * fx * fy
                out[j * w + i] = v00 + v10 + v01 + v11
            }
        }
        return AlphaMask(data: out, width: w, height: h)
    }

    public func computeGrad() -> (sx: [Int], sy: [Int], gx: [Float], gy: [Float], norm: Float, step: Int) {
        let step = width >= 110 ? 2 : 1
        var sx: [Int] = []
        var sy: [Int] = []
        var gx: [Float] = []
        var gy: [Float] = []
        var norm2: Float = 0

        if height > 2 * step && width > 2 * step {
            for j in step..<(height - step) {
                let row = j * width
                for i in step..<(width - step) {
                    let idx = row + i
                    let dx = data[idx + step] - data[idx - step]
                    let dy = data[idx + step * width] - data[idx - step * width]
                    if abs(dx) + abs(dy) <= 0.02 { continue }
                    sx.append(i)
                    sy.append(j)
                    gx.append(dx)
                    gy.append(dy)
                    norm2 += dx * dx + dy * dy
                }
            }
        }
        return (sx, sy, gx, gy, sqrt(norm2), step)
    }
}
