/*
 *  Ditherer.swift
 *
 *  Protocol for pixel-to-palette mapping strategies. Each conforming type
 *  implements a different dithering algorithm (or none at all). New ditherers
 *  can be added by creating a new file in this directory and adding a case
 *  to DitherMode.
 */

import Foundation

/// A strategy for mapping full-color pixels to palette indices.
///
/// Conforming types receive the decoded image, palette, and a precomputed
/// 15-bit LUT (mapping every 5-bit-per-channel color bin to its nearest
/// palette index). They return a flat `[UInt8]` of per-pixel palette indices.
protocol Ditherer {
    static func mapPixels(
        _ img: BGRAImage,
        palette: [RGB],
        paletteSize: Int,
        lut: [UInt8],
        progress: (@Sendable (Double) -> Void)?
    ) -> [UInt8]
}
