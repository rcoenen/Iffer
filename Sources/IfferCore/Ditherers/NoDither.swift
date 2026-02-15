/*
 *  NoDither.swift
 *
 *  Direct palette mapping with no dithering — each pixel is mapped to its
 *  nearest palette entry via the precomputed 15-bit LUT in O(1). Rows are
 *  processed in parallel across available CPU cores.
 */

import Foundation

enum NoDither: Ditherer {
    static func mapPixels(
        _ img: BGRAImage,
        palette: [RGB],
        paletteSize: Int,
        lut: [UInt8],
        progress: (@Sendable (Double) -> Void)?
    ) -> [UInt8] {
        let w = img.width
        let h = img.height

        if w <= 0 || h <= 0 {
            progress?(1.0)
            return []
        }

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
                            var p = srcBase + y * bytesPerRow
                            var o = outBase + y * w
                            for _ in 0..<w {
                                let bin = ((Int(p[2]) >> 3) << 10) | ((Int(p[1]) >> 3) << 5) | (Int(p[0]) >> 3)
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
