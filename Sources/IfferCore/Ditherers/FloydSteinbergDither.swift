/*
 *  FloydSteinbergDither.swift
 *
 *  Floyd-Steinberg error diffusion with serpentine (alternating left-right)
 *  scanning. Inherently sequential — each pixel depends on its predecessors'
 *  error contributions.
 *
 *  Error distribution pattern:
 *
 *            *    7/16
 *     3/16  5/16  1/16
 *
 *  Serpentine scanning alternates direction each row to avoid diagonal
 *  streak artifacts.
 */

import Foundation

enum FloydSteinbergDither: Ditherer {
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

        var out = [UInt8](repeating: 0, count: w * h)

        // Error buffers: two rows of 3-channel (R,G,B) error values.
        // Padded by 1 pixel on each side to avoid boundary checks.
        let errW = (w + 2) * 3
        var errCurr = [Int16](repeating: 0, count: errW)
        var errNext = [Int16](repeating: 0, count: errW)

        let pixels = img.pixels
        let bpr = img.bytesPerRow

        for y in 0..<h {
            let serpentine = (y & 1) != 0

            // Clear next-row error buffer.
            for i in 0..<errNext.count { errNext[i] = 0 }

            if !serpentine {
                // Left to right
                for x in 0..<w {
                    let srcOff = y * bpr + x * 4
                    let ex = (x + 1) * 3  // +1 for left padding

                    // Original pixel + accumulated error, clamped to [0, 255].
                    let r = max(0, min(255, Int(pixels[srcOff + 2]) + Int(errCurr[ex])))
                    let g = max(0, min(255, Int(pixels[srcOff + 1]) + Int(errCurr[ex + 1])))
                    let b = max(0, min(255, Int(pixels[srcOff])     + Int(errCurr[ex + 2])))

                    // Find nearest palette color via LUT.
                    let bin = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3)
                    let idx = lut[bin]
                    out[y * w + x] = idx

                    // Compute error against the actual palette color.
                    let pc = palette[Int(idx)]
                    let er = r - Int(pc.r)
                    let eg = g - Int(pc.g)
                    let eb = b - Int(pc.b)

                    // Distribute error to neighbors.
                    // Right: 7/16
                    let rx = (x + 2) * 3
                    errCurr[rx]     += Int16((er * 7) >> 4)
                    errCurr[rx + 1] += Int16((eg * 7) >> 4)
                    errCurr[rx + 2] += Int16((eb * 7) >> 4)
                    // Below-left: 3/16
                    let blx = x * 3
                    errNext[blx]     += Int16((er * 3) >> 4)
                    errNext[blx + 1] += Int16((eg * 3) >> 4)
                    errNext[blx + 2] += Int16((eb * 3) >> 4)
                    // Below: 5/16
                    let bx = (x + 1) * 3
                    errNext[bx]     += Int16((er * 5) >> 4)
                    errNext[bx + 1] += Int16((eg * 5) >> 4)
                    errNext[bx + 2] += Int16((eb * 5) >> 4)
                    // Below-right: 1/16
                    let brx = (x + 2) * 3
                    errNext[brx]     += Int16(er >> 4)
                    errNext[brx + 1] += Int16(eg >> 4)
                    errNext[brx + 2] += Int16(eb >> 4)
                }
            } else {
                // Right to left (serpentine)
                for x in stride(from: w - 1, through: 0, by: -1) {
                    let srcOff = y * bpr + x * 4
                    let ex = (x + 1) * 3

                    let r = max(0, min(255, Int(pixels[srcOff + 2]) + Int(errCurr[ex])))
                    let g = max(0, min(255, Int(pixels[srcOff + 1]) + Int(errCurr[ex + 1])))
                    let b = max(0, min(255, Int(pixels[srcOff])     + Int(errCurr[ex + 2])))

                    let bin = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3)
                    let idx = lut[bin]
                    out[y * w + x] = idx

                    let pc = palette[Int(idx)]
                    let er = r - Int(pc.r)
                    let eg = g - Int(pc.g)
                    let eb = b - Int(pc.b)

                    // Mirrored distribution for R→L scanning.
                    // Left: 7/16
                    let lx = x * 3
                    errCurr[lx]     += Int16((er * 7) >> 4)
                    errCurr[lx + 1] += Int16((eg * 7) >> 4)
                    errCurr[lx + 2] += Int16((eb * 7) >> 4)
                    // Below-right: 3/16
                    let brx = (x + 2) * 3
                    errNext[brx]     += Int16((er * 3) >> 4)
                    errNext[brx + 1] += Int16((eg * 3) >> 4)
                    errNext[brx + 2] += Int16((eb * 3) >> 4)
                    // Below: 5/16
                    let bx = (x + 1) * 3
                    errNext[bx]     += Int16((er * 5) >> 4)
                    errNext[bx + 1] += Int16((eg * 5) >> 4)
                    errNext[bx + 2] += Int16((eb * 5) >> 4)
                    // Below-left: 1/16
                    let blx = x * 3
                    errNext[blx]     += Int16(er >> 4)
                    errNext[blx + 1] += Int16(eg >> 4)
                    errNext[blx + 2] += Int16(eb >> 4)
                }
            }

            // Advance: next row's error becomes current row's error.
            swap(&errCurr, &errNext)

            if y & 15 == 0 {
                progress?(Double(y) / Double(h))
            }
        }

        progress?(1.0)
        return out
    }
}
