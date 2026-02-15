import Foundation

public enum IfferConverter {
    public static func convertImage(
        at inputURL: URL,
        options: ILBMOptions,
        progress: (@Sendable (Double) -> Void)? = nil
    ) throws -> Data {
        progress?(0.0)
        let img = try ImageDecode.decodeBGRA8(from: inputURL)
        progress?(0.1)
        let (palette, indices) = try Quantize.quantize(
            img,
            paletteSize: options.paletteSize,
            dither: options.dither,
            progress: { q in
                // Quantize phase: 0.1 -> 0.8
                progress?(0.1 + 0.7 * q)
            }
        )
        progress?(0.8)
        let nPlanes = options.paletteSize.trailingZeroBitCount
        let ilbm = ILBMFile(width: img.width, height: img.height, nPlanes: nPlanes, palette: palette, indices: indices)
        let data = ilbm.encodeILBM(deluxePaintCompatible: options.deluxePaintCompatible, progress: { q in
            // Encode phase: 0.8 -> 0.99
            progress?(0.8 + 0.19 * q)
        })
        progress?(0.99)
        return data
    }
}
