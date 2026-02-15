/*
 *  ILBM.swift
 *
 *  Amiga ILBM (Interleaved Bitmap) encoder. Takes a palette and an
 *  array of per-pixel palette indices and packs them into the classic
 *  IFF/ILBM format — BMHD header, CMAP color map, and a BODY chunk
 *  of interleaved bitplane data. Also defines ILBMOptions, ILBMError,
 *  and the RGB type used throughout IfferCore.
 */

import Foundation

/// Target Amiga chipset/profile for compatibility constraints.
public enum AmigaChipset: String, CaseIterable, Sendable {
    case ecsOcs = "ECS/OCS"
    case aga = "AGA"

    /// Maximum palette size (colors) supported for the given display mode, assuming classic bitplane screens.
    public func maxPaletteSize(for mode: AmigaDisplayMode) -> Int {
        switch self {
        case .aga:
            return 256
        case .ecsOcs:
            // Classic constraints: lores up to 6 planes (64 colors), hires up to 4 planes (16 colors).
            switch mode {
            case .lores, .loresInterlace:
                return 64
            case .hires, .hiresInterlace:
                return 16
            }
        }
    }
}

/// Display mode bits written to the CAMG chunk (classic viewport mode flags).
public enum AmigaDisplayMode: String, CaseIterable, Sendable {
    case lores = "Low Res"
    case hires = "High Res"
    case loresInterlace = "Low Res Interlace"
    case hiresInterlace = "High Res Interlace"

    /// Human-readable label including typical classic Amiga screen dimensions.
    ///
    /// Note: ILBM images can be any size; these are the conventional screen sizes.
    public var label: String {
        switch self {
        case .lores:
            return "Low Res (320x256 PAL / 320x200 NTSC)"
        case .hires:
            return "High Res (640x256 PAL / 640x200 NTSC)"
        case .loresInterlace:
            return "Low Res Interlace (320x512 PAL / 320x400 NTSC)"
        case .hiresInterlace:
            return "High Res Interlace (640x512 PAL / 640x400 NTSC)"
        }
    }

    // Classic ViewPort->Modes flags stored in CAMG for ILBM.
    // HIRES = 0x8000, LACE = 0x0004 (standard Amiga conventions).
    public var camgViewModes: UInt32 {
        switch self {
        case .lores:
            return 0x0000
        case .hires:
            return 0x8000
        case .loresInterlace:
            return 0x0004
        case .hiresInterlace:
            return 0x8000 | 0x0004
        }
    }

    public func typicalDimensions(standard: AmigaVideoStandard) -> (width: Int, height: Int) {
        switch (self, standard) {
        case (.lores, .pal):
            return (320, 256)
        case (.lores, .ntsc):
            return (320, 200)
        case (.hires, .pal):
            return (640, 256)
        case (.hires, .ntsc):
            return (640, 200)
        case (.loresInterlace, .pal):
            return (320, 512)
        case (.loresInterlace, .ntsc):
            return (320, 400)
        case (.hiresInterlace, .pal):
            return (640, 512)
        case (.hiresInterlace, .ntsc):
            return (640, 400)
        }
    }
}

public enum AmigaVideoStandard: String, CaseIterable, Sendable {
    case pal = "PAL"
    case ntsc = "NTSC"
}

public enum AmigaResizeMode: String, CaseIterable, Sendable {
    case fit = "Fit"
    case fill = "Fill"
    case stretch = "Stretch"
}

/// Dithering method applied during color quantization.
public enum DitherMode: String, CaseIterable, Sendable {
    case none = "None"
    case floydSteinberg = "Floyd-Steinberg"
    case bayer = "Bayer 8×8"
    case blueNoise = "Blue Noise"
}

/// Options controlling how the ILBM file is produced.
public struct ILBMOptions: Sendable {
    /// Number of palette entries. Must be a power of two in 2...256.
    /// Determines the bitplane count: `nPlanes = paletteSize.trailingZeroBitCount`.
    public var paletteSize: Int

    /// Dithering method to apply during quantization.
    public var dither: DitherMode

    /// When true, ensures the output is compatible with Deluxe Paint (no compression,
    /// palette padded to exactly 2^nPlanes entries, etc.).
    public var deluxePaintCompatible: Bool

    /// Chipset/profile constraints used to clamp palette sizes for classic compatibility.
    public var chipset: AmigaChipset

    /// Display mode flags written as a CAMG chunk (helps Amiga tools/viewers choose the right mode).
    public var displayMode: AmigaDisplayMode

    public var videoStandard: AmigaVideoStandard

    /// If true, resizes the decoded image to the selected mode's typical dimensions before quantization.
    public var resizeToScreen: Bool

    /// Resizing strategy when `resizeToScreen` is enabled.
    public var resizeMode: AmigaResizeMode

    /// If true, writes BMHD pageWidth/pageHeight using the selected mode's typical dimensions.
    /// This can help some Amiga tools/viewers even when the image itself is not resized.
    public var useStandardPageSize: Bool

    /// Whether to write the CAMG chunk at all.
    public var writeCAMG: Bool

    public init(
        paletteSize: Int = 32,
        dither: DitherMode = .none,
        deluxePaintCompatible: Bool = true,
        chipset: AmigaChipset = .aga,
        displayMode: AmigaDisplayMode = .lores,
        videoStandard: AmigaVideoStandard = .pal,
        resizeToScreen: Bool = false,
        resizeMode: AmigaResizeMode = .fit,
        useStandardPageSize: Bool = true,
        writeCAMG: Bool = true
    ) {
        self.paletteSize = paletteSize
        self.dither = dither
        self.deluxePaintCompatible = deluxePaintCompatible
        self.chipset = chipset
        self.displayMode = displayMode
        self.videoStandard = videoStandard
        self.resizeToScreen = resizeToScreen
        self.resizeMode = resizeMode
        self.useStandardPageSize = useStandardPageSize
        self.writeCAMG = writeCAMG
    }
}

public enum ILBMError: Error, CustomStringConvertible {
    case invalidPaletteSize(Int)
    case imageDecodeFailed
    case unsupportedImage(String)

    public var description: String {
        switch self {
        case .invalidPaletteSize(let n): return "Invalid palette size: \(n). Must be 2..256 and a power of two."
        case .imageDecodeFailed: return "Failed to decode image."
        case .unsupportedImage(let s): return s
        }
    }
}

/// Represents the data needed to produce an ILBM (Interleaved Bitmap) file.
///
/// ILBM is the standard Amiga image format, stored inside an IFF container.
/// An ILBM file contains:
///   - **BMHD** — Bitmap header (dimensions, bitplane count, compression, aspect ratio)
///   - **CMAP** — Color map (the RGB palette, 3 bytes per entry)
///   - **BODY** — Pixel data in interleaved bitplane format
///
/// ## Bitplane encoding
///
/// Unlike chunky formats (1 byte per pixel), ILBM stores pixels as *bitplanes*.
/// Each bitplane is a 1-bit-per-pixel bitmap holding one bit of the palette index.
/// For `nPlanes` bitplanes, each pixel's palette index is reconstructed by reading
/// bit N from plane N. The planes for each scanline are interleaved in the BODY:
///
///   ```
///   row 0, plane 0  |  row 0, plane 1  |  ...  |  row 0, plane N-1
///   row 1, plane 0  |  row 1, plane 1  |  ...  |  row 1, plane N-1
///   ...
///   ```
///
/// Each plane row is word-aligned (padded to an even number of bytes).
public struct ILBMFile {
    public var width: Int
    public var height: Int
    public var nPlanes: Int
    public var palette: [RGB]    // length == 2^nPlanes
    public var indices: [UInt8]  // width*height, each in 0..<palette.count

    public init(width: Int, height: Int, nPlanes: Int, palette: [RGB], indices: [UInt8]) {
        self.width = width
        self.height = height
        self.nPlanes = nPlanes
        self.palette = palette
        self.indices = indices
    }

    /// Encode the image as a complete IFF FORM "ILBM" blob, ready to write to disk.
    public func encodeILBM(
        deluxePaintCompatible: Bool,
        camgViewModes: UInt32? = nil,
        pageWidth: Int? = nil,
        pageHeight: Int? = nil,
        progress: (@Sendable (Double) -> Void)? = nil
    ) -> Data {
        progress?(0.0)
        let bmhd = encodeBMHD(deluxePaintCompatible: deluxePaintCompatible, pageWidth: pageWidth, pageHeight: pageHeight)
        progress?(0.1)
        let camg = camgViewModes.map(encodeCAMG(viewModes:))
        let cmap = encodeCMAP(deluxePaintCompatible: deluxePaintCompatible)
        progress?(0.2)
        let body = encodeBODY(progress: { q in
            // BODY is the bulk of work here.
            progress?(0.2 + 0.8 * q)
        })
        progress?(1.0)
        var chunks: [Data] = [
            IFF.makeChunk(id: "BMHD", payload: bmhd),
        ]
        if let camg {
            chunks.append(IFF.makeChunk(id: "CAMG", payload: camg))
        }
        chunks.append(IFF.makeChunk(id: "CMAP", payload: cmap))
        chunks.append(IFF.makeChunk(id: "BODY", payload: body))
        return IFF.makeFORM(formType: "ILBM", chunks: chunks)
    }

    /// Encode the CAMG chunk payload (4-byte big-endian viewport mode flags).
    private func encodeCAMG(viewModes: UInt32) -> Data {
        var w = DataWriter()
        w.writeUInt32BE(viewModes)
        return w.data
    }

    /// Encode the 20-byte BMHD (bitmap header) chunk payload.
    /// See Amiga ROM Kernel Reference Manual for the field layout.
    private func encodeBMHD(deluxePaintCompatible: Bool, pageWidth: Int?, pageHeight: Int?) -> Data {
        var w = DataWriter()
        w.writeUInt16BE(UInt16(width))   // w
        w.writeUInt16BE(UInt16(height))  // h
        w.writeInt16BE(0)                // x origin
        w.writeInt16BE(0)                // y origin
        w.writeUInt8(UInt8(nPlanes))     // nPlanes
        w.writeUInt8(0)                  // masking: none
        w.writeUInt8(0)                  // compression: none (uncompressed)
        w.writeUInt8(0)                  // pad
        w.writeUInt16BE(0)               // transparentColor
        w.writeUInt8(1)                  // xAspect
        w.writeUInt8(1)                  // yAspect
        w.writeInt16BE(Int16(pageWidth ?? width))     // pageWidth
        w.writeInt16BE(Int16(pageHeight ?? height))    // pageHeight
        return w.data
    }

    /// Encode the CMAP (color map) chunk payload: 3 bytes (R, G, B) per palette entry.
    /// In Deluxe Paint mode, pads or truncates the palette to exactly 2^nPlanes entries.
    private func encodeCMAP(deluxePaintCompatible: Bool) -> Data {
        let expectedCount = 1 << nPlanes
        var pal = palette
        if deluxePaintCompatible && pal.count != expectedCount {
            if pal.count > expectedCount {
                pal = Array(pal.prefix(expectedCount))
            } else {
                pal.append(contentsOf: Array(repeating: pal.last ?? RGB(r: 0, g: 0, b: 0), count: expectedCount - pal.count))
            }
        }

        var w = DataWriter()
        for c in pal {
            w.writeUInt8(c.r)
            w.writeUInt8(c.g)
            w.writeUInt8(c.b)
        }
        return w.data
    }

    /// Encode the BODY chunk: convert chunky palette indices into interleaved bitplane data.
    ///
    /// ## Layout
    ///
    /// Each scanline produces `nPlanes` bitplane rows, each `bytesPerPlaneRow` bytes wide.
    /// `bytesPerPlaneRow` is word-aligned: `((width + 15) / 16) * 2`.
    ///
    /// ## Parallelization
    ///
    /// Rows are independent — each thread processes a contiguous range of scanlines,
    /// writing to non-overlapping slices of the output buffer.
    ///
    /// ## 8-pixel batching
    ///
    /// Since each byte in a bitplane row packs 8 horizontal pixels, we process pixels
    /// in groups of 8. For each group, we gather 8 palette indices and extract the
    /// relevant bit for each plane using arithmetic shifts — no conditional branches
    /// in the inner loop.
    private func encodeBODY(progress: (@Sendable (Double) -> Void)? = nil) -> Data {
        precondition(indices.count == width * height)

        if width <= 0 || height <= 0 {
            progress?(1.0)
            return Data()
        }

        // Each bitplane row is word-aligned (even byte count).
        let bytesPerPlaneRow = ((width + 15) / 16) * 2

        // Total bytes per scanline across all planes.
        let rowStride = nPlanes * bytesPerPlaneRow

        // Copy struct fields into locals so the concurrent closure doesn't capture `self`.
        let w = width
        let h = height
        let nP = nPlanes
        let bppr = bytesPerPlaneRow
        let localIndices = indices

        var out = Data(count: h * rowStride)
        out.withUnsafeMutableBytes { raw in
            guard let dst = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            memset(dst, 0, h * rowStride)

            localIndices.withUnsafeBufferPointer { idxBuf in
                // nonisolated(unsafe): pointers are safe here because each thread writes
                // to disjoint row ranges and reads from shared immutable data.
                nonisolated(unsafe) let dstPtr = dst
                guard let idxBaseSafe = idxBuf.baseAddress else { return }
                nonisolated(unsafe) let idxBase = idxBaseSafe
                let nThreads = max(1, min(h, ProcessInfo.processInfo.activeProcessorCount))

                DispatchQueue.concurrentPerform(iterations: nThreads) { t in
                    let yStart = t * h / nThreads
                    let yEnd = (t + 1) * h / nThreads

                    for y in yStart..<yEnd {
                        let rowBase = y * nP * bppr
                        let rowIndices = idxBase + y * w
                        let fullBytes = w / 8
                        let remainder = w & 7

                        // Main loop: process 8 pixels → 1 byte per plane.
                        // For each group of 8 palette indices, extract bit `plane` from
                        // each index and pack them MSB-first into a single byte.
                        for xByte in 0..<fullBytes {
                            let xBase = xByte * 8
                            let i0 = Int(rowIndices[xBase])
                            let i1 = Int(rowIndices[xBase + 1])
                            let i2 = Int(rowIndices[xBase + 2])
                            let i3 = Int(rowIndices[xBase + 3])
                            let i4 = Int(rowIndices[xBase + 4])
                            let i5 = Int(rowIndices[xBase + 5])
                            let i6 = Int(rowIndices[xBase + 6])
                            let i7 = Int(rowIndices[xBase + 7])

                            for plane in 0..<nP {
                                var byte: UInt8 = 0
                                byte |= UInt8((i0 >> plane) & 1) << 7
                                byte |= UInt8((i1 >> plane) & 1) << 6
                                byte |= UInt8((i2 >> plane) & 1) << 5
                                byte |= UInt8((i3 >> plane) & 1) << 4
                                byte |= UInt8((i4 >> plane) & 1) << 3
                                byte |= UInt8((i5 >> plane) & 1) << 2
                                byte |= UInt8((i6 >> plane) & 1) << 1
                                byte |= UInt8((i7 >> plane) & 1)
                                dstPtr[rowBase + plane * bppr + xByte] = byte
                            }
                        }

                        // Tail: handle the last 1–7 pixels if width isn't a multiple of 8.
                        if remainder > 0 {
                            let xBase = fullBytes * 8
                            for plane in 0..<nP {
                                var byte: UInt8 = 0
                                for bit in 0..<remainder {
                                    if (Int(rowIndices[xBase + bit]) >> plane) & 1 != 0 {
                                        byte |= UInt8(1 << (7 - bit))
                                    }
                                }
                                dstPtr[rowBase + plane * bppr + fullBytes] = byte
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

/// A simple RGB triplet (8 bits per channel, no alpha).
public struct RGB: Equatable, Sendable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8
    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }
}
