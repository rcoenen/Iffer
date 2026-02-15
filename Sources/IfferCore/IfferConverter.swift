/*
 *  IfferConverter.swift
 *
 *  Top-level conversion pipeline: image file in → ILBM data out.
 *  Orchestrates the three stages (decode → quantize → encode) and
 *  stitches their progress callbacks into a single 0-to-1 range.
 */

import Foundation

/// Top-level entry point for converting a standard image (PNG/JPEG) to Amiga ILBM format.
///
/// The conversion pipeline has three stages:
///
///   1. **Decode** — Load the source image and render it into a BGRA8 pixel buffer
///      via CoreGraphics. This normalizes any input format into a consistent layout.
///
///   2. **Quantize** — Reduce the full-color image to a fixed palette using median-cut
///      color quantization, then map every pixel to its nearest palette entry. This is
///      the most expensive phase and is parallelized across available CPU cores.
///
///   3. **Encode** — Pack the palette indices into ILBM interleaved bitplane format
///      and wrap them in IFF FORM/BMHD/CMAP/BODY chunks. Also parallelized.
///
/// Progress is reported as a `Double` from 0.0 to 1.0, split across stages:
///   - 0.0–0.1: image decode
///   - 0.1–0.8: quantization (histogram + palette + mapping)
///   - 0.8–0.99: ILBM encoding
public enum IfferConverter {
    public static func convertImage(
        at inputURL: URL,
        options: ILBMOptions,
        progress: (@Sendable (Double) -> Void)? = nil
    ) throws -> Data {
        var targetDims = options.resizeToScreen ? options.displayMode.typicalDimensions(standard: options.videoStandard) : nil

        // Amiga display modes are always landscape (width ≥ height). If the user
        // chose "Keep original size" but the source image is portrait, force resize
        // to the selected display mode's standard dimensions instead of producing
        // an impossible portrait ILBM. Skipped in Custom IFF mode where portrait is fine.
        if targetDims == nil && options.enforcePortraitGuard {
            let srcDims = try ImageDecode.probeImageDimensions(from: inputURL)
            if srcDims.height > srcDims.width {
                targetDims = options.displayMode.typicalDimensions(standard: options.videoStandard)
            }
        }

        // Clamp palette size to the selected chipset + display mode constraints.
        let maxColors = options.chipset.maxPaletteSize(for: options.displayMode)
        let paletteSize = min(options.paletteSize, maxColors)

        progress?(0.0)
        let img = try ImageDecode.decodeBGRA8(
            from: inputURL,
            targetWidth: targetDims?.width,
            targetHeight: targetDims?.height,
            resizeMode: options.resizeMode
        )
        progress?(0.1)

        let ilbm: ILBMFile

        if options.trueColor {
            // 24-bit direct color: convert BGRA pixels to RGB byte array,
            // skip quantization entirely — no palette, no dithering.
            let rgbPixels = bgraToRGB(img)
            progress?(0.8)
            ilbm = ILBMFile(
                width: img.width, height: img.height,
                nPlanes: 24,
                palette: [],
                indices: [],
                directRGB: rgbPixels
            )
        } else {
            // Indexed path: quantize to a fixed palette, then map pixels to indices.
            let (palette, indices) = try Quantize.quantize(
                img,
                paletteSize: paletteSize,
                dither: options.dither,
                progress: { q in
                    progress?(0.1 + 0.7 * q)
                }
            )
            progress?(0.8)
            let nPlanes = paletteSize.trailingZeroBitCount
            ilbm = ILBMFile(width: img.width, height: img.height, nPlanes: nPlanes, palette: palette, indices: indices)
        }

        let pageDims = options.useStandardPageSize ? options.displayMode.typicalDimensions(standard: options.videoStandard) : nil
        let data = ilbm.encodeILBM(
            deluxePaintCompatible: options.deluxePaintCompatible,
            camgViewModes: options.writeCAMG ? options.displayMode.camgViewModes : nil,
            pageWidth: pageDims?.width,
            pageHeight: pageDims?.height,
            progress: { q in
            progress?(0.8 + 0.19 * q)
        })
        progress?(0.99)
        return data
    }

    /// Convert BGRA8 pixel buffer to a flat R,G,B byte array.
    ///
    /// The source BGRAImage stores pixels as B,G,R,A (4 bytes each) with
    /// possible stride padding at the end of each row. This helper strips
    /// the alpha channel and reorders to R,G,B (3 bytes per pixel).
    private static func bgraToRGB(_ img: BGRAImage) -> [UInt8] {
        var rgb = [UInt8](repeating: 0, count: img.width * img.height * 3)
        var dst = 0
        for y in 0..<img.height {
            let rowStart = y * img.bytesPerRow
            for x in 0..<img.width {
                let src = rowStart + x * 4
                // BGRA layout: [0]=B, [1]=G, [2]=R, [3]=A → emit R, G, B
                rgb[dst]     = img.pixels[src + 2]  // R
                rgb[dst + 1] = img.pixels[src + 1]  // G
                rgb[dst + 2] = img.pixels[src]      // B
                dst += 3
            }
        }
        return rgb
    }
}
