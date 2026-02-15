import Foundation

public struct ILBMOptions: Sendable {
    public var paletteSize: Int // 2,4,8,...,256
    public var dither: Bool
    public var deluxePaintCompatible: Bool

    public init(paletteSize: Int = 32, dither: Bool = false, deluxePaintCompatible: Bool = true) {
        self.paletteSize = paletteSize
        self.dither = dither
        self.deluxePaintCompatible = deluxePaintCompatible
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

public struct ILBMFile {
    public var width: Int
    public var height: Int
    public var nPlanes: Int
    public var palette: [RGB] // length == 2^nPlanes
    public var indices: [UInt8] // width*height, each in 0..<palette.count

    public init(width: Int, height: Int, nPlanes: Int, palette: [RGB], indices: [UInt8]) {
        self.width = width
        self.height = height
        self.nPlanes = nPlanes
        self.palette = palette
        self.indices = indices
    }

    public func encodeILBM(
        deluxePaintCompatible: Bool,
        progress: (@Sendable (Double) -> Void)? = nil
    ) -> Data {
        progress?(0.0)
        let bmhd = encodeBMHD(deluxePaintCompatible: deluxePaintCompatible)
        progress?(0.1)
        let cmap = encodeCMAP(deluxePaintCompatible: deluxePaintCompatible)
        progress?(0.2)
        let body = encodeBODY(progress: { q in
            // BODY is the bulk of work here.
            progress?(0.2 + 0.8 * q)
        })
        progress?(1.0)
        return IFF.makeFORM(formType: "ILBM", chunks: [
            IFF.makeChunk(id: "BMHD", payload: bmhd),
            IFF.makeChunk(id: "CMAP", payload: cmap),
            IFF.makeChunk(id: "BODY", payload: body),
        ])
    }

    private func encodeBMHD(deluxePaintCompatible: Bool) -> Data {
        // ILBM BMHD is 20 bytes.
        // Ref: Amiga ILBM bitmap header.
        var w = DataWriter()
        w.writeUInt16BE(UInt16(width))
        w.writeUInt16BE(UInt16(height))
        w.writeInt16BE(0) // x
        w.writeInt16BE(0) // y
        w.writeUInt8(UInt8(nPlanes))
        w.writeUInt8(deluxePaintCompatible ? 0 : 0) // masking: 0 = none (v1 always none)
        w.writeUInt8(deluxePaintCompatible ? 0 : 0) // compression: 0 = none (v1 always none)
        w.writeUInt8(0) // pad1
        w.writeUInt16BE(0) // transparentColor
        w.writeUInt8(1) // xAspect (unknown; 1 is safe)
        w.writeUInt8(1) // yAspect
        w.writeInt16BE(Int16(width)) // pageWidth
        w.writeInt16BE(Int16(height)) // pageHeight
        return w.data
    }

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

    private func encodeBODY(progress: (@Sendable (Double) -> Void)? = nil) -> Data {
        precondition(indices.count == width * height)
        let bytesPerPlaneRow = ((width + 15) / 16) * 2

        var out = Data(count: height * nPlanes * bytesPerPlaneRow)
        out.withUnsafeMutableBytes { raw in
            guard let dst = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for y in 0..<height {
                let rowBase = y * nPlanes * bytesPerPlaneRow
                memset(dst.advanced(by: rowBase), 0, nPlanes * bytesPerPlaneRow)

                for x in 0..<width {
                    let idx = Int(indices[y * width + x])
                    let byteIndex = x >> 3
                    let bitMask = UInt8(1 << (7 - (x & 7)))
                    let pixelBase = rowBase + byteIndex

                    // Write all planes for this pixel.
                    // This is still O(nPlanes) but avoids per-plane memset and reduces pointer arithmetic.
                    for plane in 0..<nPlanes {
                        if ((idx >> plane) & 1) != 0 {
                            dst[pixelBase + plane * bytesPerPlaneRow] |= bitMask
                        }
                    }
                }
                if (y & 7) == 0 || y == (height - 1) {
                    progress?(Double(y + 1) / Double(max(1, height)))
                }
            }
        }
        return out
    }
}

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
