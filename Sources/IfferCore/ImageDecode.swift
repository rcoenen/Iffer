import CoreGraphics
import Foundation
import ImageIO

public struct BGRAImage: Sendable {
    public var width: Int
    public var height: Int
    public var bytesPerRow: Int
    public var pixels: [UInt8] // BGRA8 premultiplied (alpha last byte in memory)

    public init(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = pixels
    }
}

public enum ImageDecode {
    public static func decodeBGRA8(from url: URL) throws -> BGRAImage {
        guard url.isFileURL else { throw ILBMError.unsupportedImage("Not a file URL: \(url)") }

        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ILBMError.imageDecodeFailed
        }
        guard let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw ILBMError.imageDecodeFailed
        }

        let width = cg.width
        let height = cg.height
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)

        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        // Force a predictable pixel layout: BGRA8 premultiplied (matches common macOS pixel buffers).
        // Byte layout in memory: B, G, R, A.
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
            .union(.byteOrder32Little)

        try pixels.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress else { throw ILBMError.imageDecodeFailed }
            guard let ctx = CGContext(
                data: base,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: cs,
                bitmapInfo: bitmapInfo.rawValue
            ) else {
                throw ILBMError.imageDecodeFailed
            }

            ctx.interpolationQuality = .high
            ctx.setBlendMode(.copy)
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        return BGRAImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: pixels)
    }
}
