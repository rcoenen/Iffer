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
        let targetDims = options.resizeToScreen ? options.displayMode.typicalDimensions(standard: options.videoStandard) : nil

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
        let ilbm = ILBMFile(width: img.width, height: img.height, nPlanes: nPlanes, palette: palette, indices: indices)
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
}
