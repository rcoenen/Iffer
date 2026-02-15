/*
 *  ImageDecode.swift
 *
 *  Loads any CoreGraphics-supported image (PNG, JPEG, TIFF, …) and
 *  renders it into a flat BGRA8 premultiplied pixel buffer in sRGB.
 *  This gives the rest of the pipeline a single, predictable format
 *  to work with regardless of the source file type or color profile.
 */

import CoreGraphics
import Foundation
import ImageIO

/// A decoded image stored as a flat array of BGRA8 premultiplied pixels.
///
/// Memory layout per pixel (4 bytes):
///   byte 0 = Blue, byte 1 = Green, byte 2 = Red, byte 3 = Alpha
///
/// This matches the native `kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little`
/// layout that macOS uses internally, so CoreGraphics can often blit without conversion.
/// The "premultiplied" part means each RGB channel is pre-scaled by alpha (R_stored = R * A / 255).
/// For opaque images (A=255 everywhere) the values are identical to straight RGB.
public struct BGRAImage: Sendable {
    public var width: Int
    public var height: Int
    public var bytesPerRow: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = pixels
    }
}

/// Decodes any CoreGraphics-supported image format (PNG, JPEG, TIFF, etc.) into a
/// ``BGRAImage`` with a known pixel layout, suitable for quantization.
public enum ImageDecode {

    /// Read the pixel dimensions of an image without fully decoding it.
    /// Used by the converter to detect portrait orientation before committing to decode.
    public static func probeImageDimensions(from url: URL) throws -> (width: Int, height: Int) {
        guard url.isFileURL else { throw ILBMError.unsupportedImage("Not a file URL: \(url)") }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            throw ILBMError.imageDecodeFailed
        }
        return (w, h)
    }

    public static func decodeBGRA8(
        from url: URL,
        targetWidth: Int? = nil,
        targetHeight: Int? = nil,
        resizeMode: AmigaResizeMode = .fit
    ) throws -> BGRAImage {
        guard url.isFileURL else { throw ILBMError.unsupportedImage("Not a file URL: \(url)") }

        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ILBMError.imageDecodeFailed
        }
        guard let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw ILBMError.imageDecodeFailed
        }

        let srcWidth = cg.width
        let srcHeight = cg.height
        let width = max(1, targetWidth ?? srcWidth)
        let height = max(1, targetHeight ?? srcHeight)
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)

        // Render into sRGB regardless of the source profile so quantization operates
        // in a consistent color space.
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        // premultipliedFirst + byteOrder32Little = BGRA8 in memory.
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

            let drawRect: CGRect = {
                if srcWidth == width && srcHeight == height {
                    return CGRect(x: 0, y: 0, width: width, height: height)
                }

                let tw = CGFloat(width), th = CGFloat(height)
                let sw = CGFloat(srcWidth), sh = CGFloat(srcHeight)

                switch resizeMode {
                case .stretch:
                    return CGRect(x: 0, y: 0, width: tw, height: th)
                case .fit:
                    let scale = min(tw / sw, th / sh)
                    let dw = sw * scale
                    let dh = sh * scale
                    return CGRect(x: (tw - dw) / 2.0, y: (th - dh) / 2.0, width: dw, height: dh)
                case .fill:
                    let scale = max(tw / sw, th / sh)
                    let dw = sw * scale
                    let dh = sh * scale
                    return CGRect(x: (tw - dw) / 2.0, y: (th - dh) / 2.0, width: dw, height: dh)
                }
            }()

            ctx.draw(cg, in: drawRect)
        }

        return BGRAImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: pixels)
    }
}
