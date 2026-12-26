import Foundation

public struct PdfCropRect: Codable, Equatable, Sendable {
    public let left: Double
    public let top: Double
    public let right: Double
    public let bottom: Double

    public var width: Double { right - left }
    public var height: Double { bottom - top }

    public init(left: Double, top: Double, right: Double, bottom: Double) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public static let full = PdfCropRect(left: 0, top: 0, right: 1, bottom: 1)
}

/// Detects whitespace margins from sampled RGBA8888 bitmap pixels so scanned PDF pages fill iPhone 18 Pro Max width.
public enum PdfMarginCropper {

    public static func detectContentBounds(
        rgbaPixels: [UInt8],
        width: Int,
        height: Int,
        whiteThreshold: Int = 242,
        paddingRatio: Double = 0.018,
        step: Int = 2
    ) -> PdfCropRect {
        guard width > 0, height > 0, rgbaPixels.count >= width * height * 4 else {
            return .full
        }

        let safeStep = max(1, step)
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1

        var y = 0
        while y < height {
            var x = 0
            while x < width {
                let idx = (y * width + x) * 4
                let r = Int(rgbaPixels[idx])
                let g = Int(rgbaPixels[idx + 1])
                let b = Int(rgbaPixels[idx + 2])
                let a = Int(rgbaPixels[idx + 3])
                if a > 12 && (r < whiteThreshold || g < whiteThreshold || b < whiteThreshold) {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
                x += safeStep
            }
            y += safeStep
        }

        guard maxX > minX, maxY > minY else {
            return .full
        }

        let rawW = Double(maxX - minX) / Double(width)
        let rawH = Double(maxY - minY) / Double(height)
        let areaRatio = rawW * rawH
        if areaRatio < 0.12 || areaRatio > 0.94 {
            return .full
        }

        let left = max(0.0, Double(minX) / Double(width) - paddingRatio)
        let top = max(0.0, Double(minY) / Double(height) - paddingRatio)
        let right = min(1.0, Double(maxX) / Double(width) + paddingRatio)
        let bottom = min(1.0, Double(maxY) / Double(height) + paddingRatio)
        return PdfCropRect(left: left, top: top, right: right, bottom: bottom)
    }
}
