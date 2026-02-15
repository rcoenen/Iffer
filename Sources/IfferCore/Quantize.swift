/*
 *  Quantize.swift
 *
 *  Color quantization using the median-cut algorithm. Reduces a full-
 *  color image to a fixed palette (2–256 colors) and maps every pixel
 *  to its nearest palette entry via a precomputed 15-bit lookup table.
 *  Histogram building, LUT generation, and palette mapping are all
 *  parallelized across available CPU cores.
 */

import Foundation

/// Deterministic median-cut color quantizer.
///
/// Reduces a full-color BGRA image to a fixed-size palette (2–256 colors) and produces
/// a per-pixel index array mapping each pixel to its nearest palette entry.
///
/// ## Algorithm overview
///
///   1. **Histogram** — Pixels are binned into a reduced 15-bit color space (5 bits per
///      channel, 32^3 = 32768 bins). This compresses millions of unique colors into a
///      small, cache-friendly structure while preserving enough resolution for good splits.
///
///   2. **Median cut** — The 3D color cube is recursively split along the axis with the
///      widest range, choosing cut points that balance pixel count. Each split produces
///      two child boxes; the process repeats until we reach `paletteSize` boxes. The
///      final palette color for each box is the weighted average of its histogram bins.
///
///   3. **Palette mapping** — A 15-bit lookup table (LUT) maps every possible bin to its
///      nearest palette entry by squared Euclidean distance. Then each pixel is mapped in
///      O(1) via the LUT instead of O(paletteSize).
///
/// ## Parallelization
///
/// Phases 1 and 3 are embarrassingly parallel (each row is independent) and use
/// `DispatchQueue.concurrentPerform` across available CPU cores. The LUT build in
/// phase 3 parallelizes over the 32 red-channel slices. Phase 2 (median cut) is
/// sequential but operates on the small 32768-bin histogram, not on raw pixels.
public enum Quantize {

    /// Quantize `img` to `paletteSize` colors.
    ///
    /// - Parameters:
    ///   - img: Source image in BGRA8 premultiplied format.
    ///   - paletteSize: Must be a power of two in 2...256.
    ///   - dither: Reserved for Floyd-Steinberg dithering (not yet implemented).
    ///   - progress: Optional callback reporting 0.0→1.0 progress.
    /// - Returns: A palette of `paletteSize` RGB colors and a flat index array (width*height).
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

        // Hardening: treat empty images as a valid no-op conversion.
        if img.width <= 0 || img.height <= 0 {
            return (palette: Array(repeating: RGB(r: 0, g: 0, b: 0), count: paletteSize), indices: [])
        }

        // Phase 1: Build 5-bit-per-channel histogram (parallel over rows).
        let hist = buildHistogram(img)
        progress?(0.5)

        // Phase 2: Median-cut to derive the palette (sequential, operates on histogram bins only).
        let palette = medianCutPalette(fromHistogram: hist, targetCount: paletteSize)
        progress?(0.6)

        // Phase 3: Build LUT then map every pixel to its nearest palette entry (both parallel).
        let indices = mapToPalette(img, palette: palette, progress: { q in
            progress?(0.6 + 0.4 * q)
        })
        progress?(1.0)
        return (palette, indices)
    }

    // MARK: - Histogram (parallel)

    /// Build a 15-bit color histogram from the source image.
    ///
    /// Each pixel's RGB channels are quantized to 5 bits (0–31) and packed into a
    /// single index: `(R5 << 10) | (G5 << 5) | B5`. The result is a 32768-element
    /// array where `hist[bin]` is the number of pixels that fell into that bin.
    ///
    /// To parallelize without locks, each thread accumulates into its own private
    /// histogram (128 KB each). After all threads finish, the per-thread histograms
    /// are merged with a simple element-wise sum.
    ///
    /// The alpha channel is ignored — since the input is premultiplied over black,
    /// the stored RGB values are already the composited result.
    private static func buildHistogram(_ img: BGRAImage) -> [UInt32] {
        let w = img.width
        let h = img.height
        let bytesPerRow = img.bytesPerRow
        let binCount = 32 * 32 * 32
        if w <= 0 || h <= 0 {
            return [UInt32](repeating: 0, count: binCount)
        }
        let nThreads = max(1, min(h, ProcessInfo.processInfo.activeProcessorCount))

        // Flat allocation: nThreads histograms laid out contiguously.
        // Thread t writes to allHists[t * binCount ..< (t+1) * binCount].
        let allHists = UnsafeMutablePointer<UInt32>.allocate(capacity: binCount * nThreads)
        allHists.initialize(repeating: 0, count: binCount * nThreads)
        defer { allHists.deallocate() }

        img.pixels.withUnsafeBufferPointer { srcBuf in
            guard let srcBase = srcBuf.baseAddress else { return }
            // nonisolated(unsafe): safe because each thread reads from shared immutable
            // pixel data and writes to its own non-overlapping histogram slice.
            nonisolated(unsafe) let src = srcBase
            nonisolated(unsafe) let histPtr = allHists
            DispatchQueue.concurrentPerform(iterations: nThreads) { t in
                let localHist = histPtr + t * binCount
                let yStart = t * h / nThreads
                let yEnd = (t + 1) * h / nThreads
                for y in yStart..<yEnd {
                    var p = src + y * bytesPerRow
                    for _ in 0..<w {
                        // BGRA layout: B=p[0] G=p[1] R=p[2] A=p[3].
                        // Quantize each channel to 5 bits (>> 3) and pack into a 15-bit bin index.
                        let bin = ((Int(p[2]) >> 3) << 10) | ((Int(p[1]) >> 3) << 5) | (Int(p[0]) >> 3)
                        localHist[bin] &+= 1
                        p += 4
                    }
                }
            }
        }

        // Merge all per-thread histograms into one.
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

    /// A box in 5-bit RGB space used by the median-cut algorithm.
    /// Represents an axis-aligned region of the color cube with an associated pixel count.
    private struct Box {
        var r0: Int, r1: Int  // red range (inclusive), 0–31
        var g0: Int, g1: Int  // green range
        var b0: Int, b1: Int  // blue range
        var count: UInt32     // total pixels in this box
    }

    /// Run the median-cut algorithm on the histogram to produce `targetCount` palette colors.
    ///
    /// Starting from a single box spanning the entire color cube, repeatedly split the
    /// highest-scoring box until we reach `targetCount` boxes. Each box's final color is
    /// the pixel-count-weighted average of its histogram bins, expanded back to 8-bit RGB.
    private static func medianCutPalette(fromHistogram hist: [UInt32], targetCount: Int) -> [RGB] {

        /// Count the total pixels in a box by summing histogram bins within its bounds.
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

        /// Tighten a box's bounds to the smallest region that contains all non-empty bins.
        /// This improves split quality by removing empty margins.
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

        /// Try to split a box into two children along its widest axis.
        ///
        /// 1. Identify the axis (R, G, or B) with the largest coordinate range.
        /// 2. Project the box's histogram onto that axis to get per-coordinate totals.
        /// 3. Find the cut point that most evenly splits the pixel count.
        /// 4. `bestCut` returns both the cut coordinate and the left-side pixel count,
        ///    so we can set child box counts without re-scanning the histogram.
        /// 5. Shrink both children to remove empty margins.
        func split(_ box: Box) -> (Box, Box)? {
            let rRange = box.r1 - box.r0
            let gRange = box.g1 - box.g0
            let bRange = box.b1 - box.b0

            // Split along whichever axis has the widest range.
            enum Axis { case r, g, b }
            let axis: Axis = {
                if rRange >= gRange && rRange >= bRange { return .r }
                if gRange >= rRange && gRange >= bRange { return .g }
                return .b
            }()

            // Project the box onto the chosen axis: totals[coord] = pixel count at that coordinate.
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

            /// Walk the projection totals and find the cut point that most evenly
            /// divides pixel count into left and right halves. Returns both the cut
            /// coordinate and the accumulated left count, avoiding a re-scan.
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

            // Create two child boxes by splitting at the chosen coordinate.
            // Child counts are derived from bestCut's leftCount rather than re-scanning.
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

        /// Compute the weighted-average color of all histogram bins in a box.
        /// Bin centers are expanded back to 8-bit by `(coord << 3) | 0x04` (mid-bin value).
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

        // --- Main median-cut loop ---

        var root = Box(r0: 0, r1: 31, g0: 0, g1: 31, b0: 0, b1: 31, count: 0)
        root.count = boxCount(root)
        shrink(&root)

        var boxes: [Box] = [root]
        while boxes.count < targetCount {
            // Scoring: favor boxes that are both populous and span a large color volume.
            // This ensures small-but-vivid clusters (e.g. tiny UI accents) aren't averaged
            // away into grayscale by a single dominant background color.
            func score(_ box: Box) -> UInt64 {
                let r = (box.r1 - box.r0) + 1
                let g = (box.g1 - box.g0) + 1
                let b = (box.b1 - box.b0) + 1
                let volume = UInt64(r * g * b)
                return UInt64(box.count) * volume
            }

            // Pick the highest-scoring splittable box, split it, and replace it with the children.
            let sorted = boxes.enumerated().sorted { a, b in
                let sa = score(a.element)
                let sb = score(b.element)
                if sa != sb { return sa > sb }
                if a.element.count != b.element.count { return a.element.count > b.element.count }
                // Deterministic tie-breaker: prefer wider color ranges, then earlier index.
                let ra = a.element.r1 - a.element.r0
                let rb = b.element.r1 - b.element.r0
                if ra != rb { return ra > rb }
                let ga = a.element.g1 - a.element.g0
                let gb = b.element.g1 - b.element.g0
                if ga != gb { return ga > gb }
                let ba = a.element.b1 - a.element.b0
                let bb = b.element.b1 - b.element.b0
                if ba != bb { return ba > bb }
                return a.offset < b.offset
            }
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

        // Pad or trim to exactly targetCount entries.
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

    /// Map every pixel to its nearest palette entry using a precomputed 15-bit LUT.
    ///
    /// After building the LUT (which itself is parallelized), the per-pixel mapping is
    /// a simple table lookup — O(1) per pixel regardless of palette size. Rows are
    /// processed in parallel across available cores.
    private static func mapToPalette(
        _ img: BGRAImage,
        palette: [RGB],
        progress: (@Sendable (Double) -> Void)? = nil
    ) -> [UInt8] {
        let w = img.width
        let h = img.height

        if w <= 0 || h <= 0 {
            progress?(1.0)
            return []
        }

        // Build the LUT first (parallel over 32 red-channel slices).
        let lut = makeBinToPaletteLUT(palette: palette)
        progress?(0.5)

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
                                // Same 15-bit bin formula as buildHistogram.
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

    /// Build a 32768-entry lookup table mapping each 15-bit color bin to the index of
    /// the nearest palette color by squared Euclidean distance in RGB space.
    ///
    /// The palette is flattened into struct-of-arrays (separate R, G, B arrays) for
    /// cache-friendly sequential access during the distance scan. The 32 red-channel
    /// slices are processed in parallel — each slice is 1024 bins, giving good load
    /// balance with minimal synchronization.
    private static func makeBinToPaletteLUT(palette: [RGB]) -> [UInt8] {
        let binCount = 32 * 32 * 32
        let palCount = palette.count

        if palCount <= 0 {
            return [UInt8](repeating: 0, count: binCount)
        }

        // Struct-of-Arrays layout avoids strided access through [RGB].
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
            guard let lutBaseSafe = lutBuf.baseAddress else { return }
            nonisolated(unsafe) let lutBase = lutBaseSafe
            nonisolated(unsafe) let pR = palR
            nonisolated(unsafe) let pG = palG
            nonisolated(unsafe) let pB = palB

            DispatchQueue.concurrentPerform(iterations: 32) { r5 in
                // Expand 5-bit coordinate to 8-bit bin center (e.g. 0→4, 1→12, ..., 31→252).
                let rr = (r5 << 3) | 0x04
                for g5 in 0..<32 {
                    let gg = (g5 << 3) | 0x04
                    let binBase = (r5 << 10) | (g5 << 5)
                    for b5 in 0..<32 {
                        let bb = (b5 << 3) | 0x04

                        // Linear scan for nearest palette color (squared Euclidean distance).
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
