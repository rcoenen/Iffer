/*
 *  BlueNoiseDither.swift
 *
 *  Ordered dithering using a 64×64 blue noise threshold texture derived
 *  from the R2 quasi-random sequence (Martin Roberts, 2018). Produces a
 *  smooth, organic dither pattern without the regular crosshatch of Bayer
 *  or the graininess of white noise.
 *
 *  No pixel dependencies — fully parallelized across available CPU cores.
 */

import Foundation

enum BlueNoiseDither: Ditherer {

    /// 64×64 blue noise threshold texture, lazily generated from the R2
    /// quasi-random sequence.
    ///
    /// The R2 sequence is based on the plastic constant and produces a
    /// low-discrepancy 2D distribution — energy is concentrated at high
    /// spatial frequencies, which is the defining property of blue noise.
    ///
    /// The texture is generated once (64×64 = 4096 entries, each 0–63)
    /// and tiled across the image. At typical Amiga resolutions the 64-pixel
    /// repeat period is not perceptible.
    private static let texture64: [Int] = {
        let n = 64
        let g = 1.32471795724474602596  // plastic constant
        let a1 = 1.0 / g               // ≈ 0.7549
        let a2 = 1.0 / (g * g)         // ≈ 0.5698
        var table = [Int](repeating: 0, count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                let v = 0.5 + a1 * Double(x) + a2 * Double(y)
                let f = v - v.rounded(.down)  // fract(v), range [0, 1)
                table[y * n + x] = min(63, Int(f * 64.0))
            }
        }
        return table
    }()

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

        let spread = max(16, 512 / max(1, paletteSize))

        var out = [UInt8](repeating: 0, count: w * h)
        let nThreads = max(1, min(h, ProcessInfo.processInfo.activeProcessorCount))
        let bnTexture = texture64

        out.withUnsafeMutableBufferPointer { outBuf in
            guard let outBaseSafe = outBuf.baseAddress else { return }
            img.pixels.withUnsafeBufferPointer { srcBuf in
                guard let srcBaseSafe = srcBuf.baseAddress else { return }
                lut.withUnsafeBufferPointer { lutBuf in
                    guard let lutBaseSafe = lutBuf.baseAddress else { return }
                    bnTexture.withUnsafeBufferPointer { bnBuf in
                        guard let bnBaseSafe = bnBuf.baseAddress else { return }
                        nonisolated(unsafe) let outBase = outBaseSafe
                        nonisolated(unsafe) let srcBase = srcBaseSafe
                        nonisolated(unsafe) let lutBase = lutBaseSafe
                        nonisolated(unsafe) let bnBase = bnBaseSafe
                        let bytesPerRow = img.bytesPerRow

                        DispatchQueue.concurrentPerform(iterations: nThreads) { t in
                            let yStart = t * h / nThreads
                            let yEnd = (t + 1) * h / nThreads
                            for y in yStart..<yEnd {
                                let yMod = (y & 63) << 6  // (y % 64) * 64
                                var p = srcBase + y * bytesPerRow
                                var o = outBase + y * w
                                for x in 0..<w {
                                    let threshold = bnBase[yMod + (x & 63)]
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
        }
        progress?(1.0)
        return out
    }
}
