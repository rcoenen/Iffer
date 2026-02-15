import Foundation

public enum Quantize {
    // Deterministic median-cut quantizer. Histogram building, LUT generation,
    // and palette mapping are parallelized across available cores.
    public static func quantize(
        _ img: BGRAImage,
        paletteSize: Int,
        dither: Bool,
        progress: (@Sendable (Double) -> Void)? = nil
    ) throws -> (palette: [RGB], indices: [UInt8]) {
        guard paletteSize >= 2, paletteSize <= 256, paletteSize.isPowerOfTwo else {
            throw ILBMError.invalidPaletteSize(paletteSize)
        }
        if dither {
            // v1: keep it simple; add Floyd–Steinberg after core path is proven.
            // We still accept the option but do not apply it yet.
        }

        progress?(0.0)

        // Phase 1: Build 5-bit histogram (parallel).
        let hist = buildHistogram(img)
        progress?(0.5)

        // Phase 2: Median-cut palette generation.
        let palette = medianCutPalette(fromHistogram: hist, targetCount: paletteSize)
        progress?(0.6)

        // Phase 3: Build LUT + map pixels to palette (parallel).
        let indices = mapToPalette(img, palette: palette, progress: { q in
            progress?(0.6 + 0.4 * q)
        })
        progress?(1.0)
        return (palette, indices)
    }

    // MARK: - Histogram (parallel)

    private static func buildHistogram(_ img: BGRAImage) -> [UInt32] {
        let w = img.width
        let h = img.height
        let bytesPerRow = img.bytesPerRow
        let binCount = 32 * 32 * 32
        let nThreads = max(1, min(h, ProcessInfo.processInfo.activeProcessorCount))

        // Per-thread histograms in a single flat allocation.
        let allHists = UnsafeMutablePointer<UInt32>.allocate(capacity: binCount * nThreads)
        allHists.initialize(repeating: 0, count: binCount * nThreads)
        defer { allHists.deallocate() }

        img.pixels.withUnsafeBufferPointer { srcBuf in
            nonisolated(unsafe) let src = srcBuf.baseAddress!
            nonisolated(unsafe) let histPtr = allHists
            DispatchQueue.concurrentPerform(iterations: nThreads) { t in
                let localHist = histPtr + t * binCount
                let yStart = t * h / nThreads
                let yEnd = (t + 1) * h / nThreads
                for y in yStart..<yEnd {
                    var p = src + y * bytesPerRow
                    for _ in 0..<w {
                        // BGRA layout: B=p[0] G=p[1] R=p[2] A=p[3].
                        // Premultiplied over black — RGB values are already final.
                        let bin = ((Int(p[2]) >> 3) << 10) | ((Int(p[1]) >> 3) << 5) | (Int(p[0]) >> 3)
                        localHist[bin] &+= 1
                        p += 4
                    }
                }
            }
        }

        // Merge per-thread histograms.
        var hist = [UInt32](repeating: 0, count: binCount)
        hist.withUnsafeMutableBufferPointer { hb in
            let dst = hb.baseAddress!
            for t in 0..<nThreads {
                let threadHist = allHists + t * binCount
                for i in 0..<binCount {
                    dst[i] &+= threadHist[i]
                }
            }
        }
        return hist
    }

    // MARK: - Median Cut

    private struct Box {
        var r0: Int, r1: Int
        var g0: Int, g1: Int
        var b0: Int, b1: Int
        var count: UInt32
    }

    private static func medianCutPalette(fromHistogram hist: [UInt32], targetCount: Int) -> [RGB] {
        func boxCount(_ box: Box) -> UInt32 {
            var c: UInt32 = 0
            for r in box.r0...box.r1 {
                for g in box.g0...box.g1 {
                    let base = (r << 10) | (g << 5)
                    for b in box.b0...box.b1 {
                        c &+= hist[base | b]
                    }
                }
            }
            return c
        }

        func shrink(_ box: inout Box) {
            var r0 = 31, r1 = 0, g0 = 31, g1 = 0, b0 = 31, b1 = 0
            var any = false
            for r in box.r0...box.r1 {
                for g in box.g0...box.g1 {
                    let base = (r << 10) | (g << 5)
                    for b in box.b0...box.b1 {
                        if hist[base | b] != 0 {
                            any = true
                            if r < r0 { r0 = r }
                            if r > r1 { r1 = r }
                            if g < g0 { g0 = g }
                            if g > g1 { g1 = g }
                            if b < b0 { b0 = b }
                            if b > b1 { b1 = b }
                        }
                    }
                }
            }
            if any {
                box.r0 = r0; box.r1 = r1
                box.g0 = g0; box.g1 = g1
                box.b0 = b0; box.b1 = b1
            }
        }

        func split(_ box: Box) -> (Box, Box)? {
            let rRange = box.r1 - box.r0
            let gRange = box.g1 - box.g0
            let bRange = box.b1 - box.b0

            enum Axis { case r, g, b }
            let axis: Axis = {
                if rRange >= gRange && rRange >= bRange { return .r }
                if gRange >= rRange && gRange >= bRange { return .g }
                return .b
            }()

            var totals = Array(repeating: UInt32(0), count: 32)
            switch axis {
            case .r:
                for r in box.r0...box.r1 {
                    var c: UInt32 = 0
                    for g in box.g0...box.g1 {
                        let base = (r << 10) | (g << 5)
                        for b in box.b0...box.b1 { c &+= hist[base | b] }
                    }
                    totals[r] = c
                }
            case .g:
                for g in box.g0...box.g1 {
                    var c: UInt32 = 0
                    for r in box.r0...box.r1 {
                        let base = (r << 10) | (g << 5)
                        for b in box.b0...box.b1 { c &+= hist[base | b] }
                    }
                    totals[g] = c
                }
            case .b:
                for b in box.b0...box.b1 {
                    var c: UInt32 = 0
                    for r in box.r0...box.r1 {
                        for g in box.g0...box.g1 {
                            c &+= hist[(r << 10) | (g << 5) | b]
                        }
                    }
                    totals[b] = c
                }
            }

            let total = box.count
            if total == 0 { return nil }

            // Returns (cutCoordinate, leftCount) so callers can derive child box
            // counts without re-scanning the histogram.
            func bestCut(low: Int, high: Int) -> (cut: Int, leftCount: UInt32)? {
                var acc: UInt32 = 0
                var best: Int?
                var bestAcc: UInt32 = 0
                var bestDiff: UInt32 = .max
                for c in low...high {
                    acc &+= totals[c]
                    if c == high { break }
                    let left = acc
                    let right = total &- left
                    if left == 0 || right == 0 { continue }
                    let diff = left > right ? (left &- right) : (right &- left)
                    if diff < bestDiff {
                        bestDiff = diff
                        best = c
                        bestAcc = acc
                        if diff == 0 { break }
                    }
                }
                guard let best else { return nil }
                return (best, bestAcc)
            }

            switch axis {
            case .r:
                guard let result = bestCut(low: box.r0, high: box.r1),
                      result.cut >= box.r0, result.cut < box.r1 else { return nil }
                var a = box; var b = box
                a.r1 = result.cut
                b.r0 = result.cut + 1
                a.count = result.leftCount
                b.count = total &- result.leftCount
                shrink(&a); shrink(&b)
                return (a, b)
            case .g:
                guard let result = bestCut(low: box.g0, high: box.g1),
                      result.cut >= box.g0, result.cut < box.g1 else { return nil }
                var a = box; var b = box
                a.g1 = result.cut
                b.g0 = result.cut + 1
                a.count = result.leftCount
                b.count = total &- result.leftCount
                shrink(&a); shrink(&b)
                return (a, b)
            case .b:
                guard let result = bestCut(low: box.b0, high: box.b1),
                      result.cut >= box.b0, result.cut < box.b1 else { return nil }
                var a = box; var b = box
                a.b1 = result.cut
                b.b0 = result.cut + 1
                a.count = result.leftCount
                b.count = total &- result.leftCount
                shrink(&a); shrink(&b)
                return (a, b)
            }
        }

        func averageColor(_ box: Box) -> RGB {
            var rSum: UInt64 = 0
            var gSum: UInt64 = 0
            var bSum: UInt64 = 0
            var total: UInt64 = 0
            for r in box.r0...box.r1 {
                for g in box.g0...box.g1 {
                    let base = (r << 10) | (g << 5)
                    for b in box.b0...box.b1 {
                        let c = UInt64(hist[base | b])
                        if c == 0 { continue }
                        let rr = UInt64((r << 3) | 0x04)
                        let gg = UInt64((g << 3) | 0x04)
                        let bb = UInt64((b << 3) | 0x04)
                        rSum += rr * c
                        gSum += gg * c
                        bSum += bb * c
                        total += c
                    }
                }
            }
            if total == 0 { return RGB(r: 0, g: 0, b: 0) }
            return RGB(
                r: UInt8(min(255, Int(rSum / total))),
                g: UInt8(min(255, Int(gSum / total))),
                b: UInt8(min(255, Int(bSum / total)))
            )
        }

        var root = Box(r0: 0, r1: 31, g0: 0, g1: 31, b0: 0, b1: 31, count: 0)
        root.count = boxCount(root)
        shrink(&root)

        var boxes: [Box] = [root]
        while boxes.count < targetCount {
            func score(_ box: Box) -> Double {
                let r = (box.r1 - box.r0) + 1
                let g = (box.g1 - box.g0) + 1
                let b = (box.b1 - box.b0) + 1
                let volume = Double(r * g * b)
                return Double(box.count) * volume
            }

            let sorted = boxes.enumerated().sorted(by: { score($0.element) > score($1.element) })
            var didSplit = false
            for (idx, candidate) in sorted {
                if candidate.count == 0 { continue }
                guard let (a, b) = split(candidate) else { continue }
                boxes.remove(at: idx)
                boxes.append(a)
                boxes.append(b)
                didSplit = true
                break
            }
            if !didSplit { break }
        }

        var palette: [RGB] = boxes.map(averageColor)
        if palette.count < targetCount {
            let fill = palette.last ?? RGB(r: 0, g: 0, b: 0)
            palette.append(contentsOf: Array(repeating: fill, count: targetCount - palette.count))
        } else if palette.count > targetCount {
            palette = Array(palette.prefix(targetCount))
        }
        return palette
    }

    // MARK: - Palette Mapping (parallel)

    private static func mapToPalette(
        _ img: BGRAImage,
        palette: [RGB],
        progress: (@Sendable (Double) -> Void)? = nil
    ) -> [UInt8] {
        let w = img.width
        let h = img.height

        // Build 15-bit LUT: bin -> nearest palette index (parallel).
        let lut = makeBinToPaletteLUT(palette: palette)
        progress?(0.5)

        var out = [UInt8](repeating: 0, count: w * h)
        let nThreads = max(1, min(h, ProcessInfo.processInfo.activeProcessorCount))

        out.withUnsafeMutableBufferPointer { outBuf in
            img.pixels.withUnsafeBufferPointer { srcBuf in
                lut.withUnsafeBufferPointer { lutBuf in
                    nonisolated(unsafe) let outBase = outBuf.baseAddress!
                    nonisolated(unsafe) let srcBase = srcBuf.baseAddress!
                    nonisolated(unsafe) let lutBase = lutBuf.baseAddress!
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

    private static func makeBinToPaletteLUT(palette: [RGB]) -> [UInt8] {
        let binCount = 32 * 32 * 32
        let palCount = palette.count

        // Flatten palette into SoA layout for cache-friendly distance calculations.
        let palR = UnsafeMutablePointer<Int>.allocate(capacity: palCount)
        let palG = UnsafeMutablePointer<Int>.allocate(capacity: palCount)
        let palB = UnsafeMutablePointer<Int>.allocate(capacity: palCount)
        defer { palR.deallocate(); palG.deallocate(); palB.deallocate() }
        for i in 0..<palCount {
            palR[i] = Int(palette[i].r)
            palG[i] = Int(palette[i].g)
            palB[i] = Int(palette[i].b)
        }

        var lut = [UInt8](repeating: 0, count: binCount)
        lut.withUnsafeMutableBufferPointer { lutBuf in
            nonisolated(unsafe) let lutBase = lutBuf.baseAddress!
            nonisolated(unsafe) let pR = palR
            nonisolated(unsafe) let pG = palG
            nonisolated(unsafe) let pB = palB

            // Parallelize over the 32 red-channel slices.
            DispatchQueue.concurrentPerform(iterations: 32) { r5 in
                let rr = (r5 << 3) | 0x04
                for g5 in 0..<32 {
                    let gg = (g5 << 3) | 0x04
                    let binBase = (r5 << 10) | (g5 << 5)
                    for b5 in 0..<32 {
                        let bb = (b5 << 3) | 0x04
                        var best = 0
                        var bestDist = Int.max
                        for i in 0..<palCount {
                            let dr = rr - pR[i]
                            let dg = gg - pG[i]
                            let db = bb - pB[i]
                            let d = dr * dr + dg * dg + db * db
                            if d < bestDist {
                                bestDist = d
                                best = i
                                if d == 0 { break }
                            }
                        }
                        lutBase[binBase | b5] = UInt8(best)
                    }
                }
            }
        }
        return lut
    }
}

private extension Int {
    var isPowerOfTwo: Bool {
        self > 0 && (self & (self - 1)) == 0
    }
}
