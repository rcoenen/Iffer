import Foundation

public enum Quantize {
    // Deterministic median-cut quantizer on a reduced-color histogram for speed and stability.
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

        // Composite alpha over black (ignore transparency).
        let w = img.width
        let h = img.height
        let src = img.pixels

        // 5-bit per channel histogram (32*32*32 = 32768 bins).
        var hist = [UInt32](repeating: 0, count: 32 * 32 * 32)
        hist.withUnsafeMutableBufferPointer { hb in
            for y in 0..<h {
                let row = y * img.bytesPerRow
                for x in 0..<w {
                    let i = row + x * 4
                    let b = src[i]
                    let g = src[i + 1]
                    let r = src[i + 2]
                    let a = src[i + 3]
                    let (rr, gg, bb) = compositeOverBlack(r: r, g: g, b: b, a: a)
                    let bin = binIndex(r: rr, g: gg, b: bb)
                    hb[bin] &+= 1
                }
                if (y & 7) == 0 || y == (h - 1) {
                    progress?(0.55 * (Double(y + 1) / Double(max(1, h))))
                }
            }
        }

        progress?(0.6)
        let palette = medianCutPalette(fromHistogram: hist, targetCount: paletteSize)
        let indices = mapToPalette(img, palette: palette, progress: { q in
            // Map palette phase: 0.6 -> 1.0
            progress?(0.6 + 0.4 * q)
        })
        progress?(1.0)
        return (palette, indices)
    }

    private static func compositeOverBlack(r: UInt8, g: UInt8, b: UInt8, a: UInt8) -> (UInt8, UInt8, UInt8) {
        if a == 255 { return (r, g, b) }
        if a == 0 { return (0, 0, 0) }
        // Decoder produces premultiplied pixels. Since we composite over black, premultiplied values
        // are already correct for a black background.
        return (r, g, b)
    }

    private static func binIndex(r: UInt8, g: UInt8, b: UInt8) -> Int {
        let rr = Int(r) >> 3
        let gg = Int(g) >> 3
        let bb = Int(b) >> 3
        return (rr << 10) | (gg << 5) | bb
    }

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

            // Build list of (coord, count) along axis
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
            func bestCut(low: Int, high: Int) -> Int? {
                var acc: UInt32 = 0
                var best: Int?
                var bestDiff: UInt32 = .max
                for c in low...high {
                    acc &+= totals[c]
                    if c == high { break } // can't cut after the max coordinate
                    let left = acc
                    let right = total &- left
                    if left == 0 || right == 0 { continue }
                    let diff = left > right ? (left &- right) : (right &- left)
                    if diff < bestDiff {
                        bestDiff = diff
                        best = c
                        if diff == 0 { break }
                    }
                }
                return best
            }

            var cut: Int?
            switch axis {
            case .r:
                cut = bestCut(low: box.r0, high: box.r1)
                guard let cut, cut >= box.r0, cut < box.r1 else { return nil }
                var a = box; var b = box
                a.r1 = cut
                b.r0 = cut + 1
                a.count = boxCount(a)
                b.count = boxCount(b)
                shrink(&a); shrink(&b)
                return (a, b)
            case .g:
                cut = bestCut(low: box.g0, high: box.g1)
                guard let cut, cut >= box.g0, cut < box.g1 else { return nil }
                var a = box; var b = box
                a.g1 = cut
                b.g0 = cut + 1
                a.count = boxCount(a)
                b.count = boxCount(b)
                shrink(&a); shrink(&b)
                return (a, b)
            case .b:
                cut = bestCut(low: box.b0, high: box.b1)
                guard let cut, cut >= box.b0, cut < box.b1 else { return nil }
                var a = box; var b = box
                a.b1 = cut
                b.b0 = cut + 1
                a.count = boxCount(a)
                b.count = boxCount(b)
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
                        // Use bin center expanded to 8-bit.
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
                // Favor boxes that both contain many pixels and span a large color volume, so small-but-vivid
                // clusters (e.g. tiny UI accents) are less likely to be averaged away into grayscale.
                let r = (box.r1 - box.r0) + 1
                let g = (box.g1 - box.g0) + 1
                let b = (box.b1 - box.b0) + 1
                let volume = Double(r * g * b)
                return Double(box.count) * volume
            }

            // Try to split the best-scoring splittable box.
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

        // If we couldn't reach targetCount, pad with black.
        var palette: [RGB] = boxes.map(averageColor)
        if palette.count < targetCount {
            let fill = palette.last ?? RGB(r: 0, g: 0, b: 0)
            palette.append(contentsOf: Array(repeating: fill, count: targetCount - palette.count))
        } else if palette.count > targetCount {
            palette = Array(palette.prefix(targetCount))
        }
        return palette
    }

    private static func mapToPalette(
        _ img: BGRAImage,
        palette: [RGB],
        progress: (@Sendable (Double) -> Void)? = nil
    ) -> [UInt8] {
        let w = img.width
        let h = img.height
        var out = [UInt8](repeating: 0, count: w * h)
        let src = img.pixels

        // Fast path: precompute a 15-bit (5/5/5) lookup table mapping bin -> nearest palette index.
        // This turns the mapping from O(pixels * palette) into O(pixels) after a small fixed prepass.
        let lut = makeBinToPaletteLUT(palette: palette)

        for y in 0..<h {
            let row = y * img.bytesPerRow
            for x in 0..<w {
                let i = row + x * 4
                let b = src[i]
                let g = src[i + 1]
                let r = src[i + 2]
                let a = src[i + 3]
                let (rr, gg, bb) = compositeOverBlack(r: r, g: g, b: b, a: a)
                let bin = binIndex(r: rr, g: gg, b: bb)
                out[y * w + x] = lut[bin]
            }
            if (y & 7) == 0 || y == (h - 1) {
                progress?(Double(y + 1) / Double(max(1, h)))
            }
        }
        return out
    }

    private static func makeBinToPaletteLUT(palette: [RGB]) -> [UInt8] {
        var lut = [UInt8](repeating: 0, count: 32 * 32 * 32)
        for r5 in 0..<32 {
            for g5 in 0..<32 {
                for b5 in 0..<32 {
                    let bin = (r5 << 10) | (g5 << 5) | b5
                    let r = UInt8((r5 << 3) | 0x04)
                    let g = UInt8((g5 << 3) | 0x04)
                    let b = UInt8((b5 << 3) | 0x04)
                    lut[bin] = nearestColorIndex(r: r, g: g, b: b, palette: palette)
                }
            }
        }
        return lut
    }

    private static func nearestColorIndex(r: UInt8, g: UInt8, b: UInt8, palette: [RGB]) -> UInt8 {
        var best: Int = 0
        var bestDist: Int = Int.max
        let rr = Int(r), gg = Int(g), bb = Int(b)
        for (i, c) in palette.enumerated() {
            let dr = rr - Int(c.r)
            let dg = gg - Int(c.g)
            let db = bb - Int(c.b)
            let d = dr * dr + dg * dg + db * db
            if d < bestDist {
                bestDist = d
                best = i
                if d == 0 { break }
            }
        }
        return UInt8(best)
    }
}

private extension Int {
    var isPowerOfTwo: Bool {
        self > 0 && (self & (self - 1)) == 0
    }
}
