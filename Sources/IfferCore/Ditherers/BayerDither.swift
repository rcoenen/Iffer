/*
 *  BayerDither.swift
 *
 *  Ordered dithering using a standard 8×8 Bayer threshold matrix. Each pixel
 *  receives a position-dependent bias before LUT lookup, creating a regular
 *  crosshatch pattern characteristic of classic Amiga and early PC graphics.
 *
 *  No pixel dependencies — fully parallelized across available CPU cores.
 */

import Foundation

enum BayerDither: Ditherer {

    /// Standard 8×8 Bayer threshold matrix (values 0–63).
    ///
    /// Each value represents the threshold at which a pixel at position (x%8, y%8)
    /// should "round up" vs "round down" when choosing between two palette colors.
    private static let matrix8x8: [Int] = [
         0, 32,  8, 40,  2, 34, 10, 42,
        48, 16, 56, 24, 50, 18, 58, 26,
        12, 44,  4, 36, 14, 46,  6, 38,
        60, 28, 52, 20, 62, 30, 54, 22,
         3, 35, 11, 43,  1, 33,  9, 41,
        51, 19, 59, 27, 49, 17, 57, 25,
        15, 47,  7, 39, 13, 45,  5, 37,
        63, 31, 55, 23, 61, 29, 53, 21
    ]

    static func mapPixels(
        _ img: BGRAImage,
        palette: [RGB],
        paletteSize: Int,
        lut: [UInt8],
        progress: (@Sendable (Double) -> Void)?
    ) -> [UInt8] {
        let w = img.width
        let h = img.height
        if w <= 0 || h <= 0 { progress?(1.0); return [] }

        // Spread scales the Bayer threshold into a color bias.
        // Larger palettes need less dithering; smaller ones need more.
        let spread = max(16, 512 / max(1, paletteSize))

        var out = [UInt8](repeating: 0, count: w * h)
        let nThreads = max(1, min(h, ProcessInfo.processInfo.activeProcessorCount))

        out.withUnsafeMutableBufferPointer { outBuf in
            guard let outBaseSafe = outBuf.baseAddress else { return }
            img.pixels.withUnsafeBufferPointer { srcBuf in
                guard let srcBaseSafe = srcBuf.baseAddress else { return }
                lut.withUnsafeBufferPointer { lutBuf in
                    guard let lutBaseSafe = lutBuf.baseAddress else { return }
                    nonisolated(unsafe) let outBase = outBaseSafe
                    nonisolated(unsafe) let srcBase = srcBaseSafe
                    nonisolated(unsafe) let lutBase = lutBaseSafe
                    let bytesPerRow = img.bytesPerRow

                    DispatchQueue.concurrentPerform(iterations: nThreads) { t in
                        let yStart = t * h / nThreads
                        let yEnd = (t + 1) * h / nThreads
                        for y in yStart..<yEnd {
                            let yMod = y & 7
                            var p = srcBase + y * bytesPerRow
                            var o = outBase + y * w
                            for x in 0..<w {
                                // Bayer bias: centered around 0, range [-spread/2, +spread/2).
                                let threshold = matrix8x8[yMod * 8 + (x & 7)]
                                let bias = (threshold - 32) * spread / 64

                                let r = max(0, min(255, Int(p[2]) + bias))
                                let g = max(0, min(255, Int(p[1]) + bias))
                                let b = max(0, min(255, Int(p[0]) + bias))

                                let bin = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3)
                                o.pointee = lutBase[bin]
                                p += 4
                                o += 1
                            }
                        }
                    }
                }
            }
        }
        progress?(1.0)
        return out
    }
}
