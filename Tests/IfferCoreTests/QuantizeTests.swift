import XCTest
@testable import IfferCore

final class QuantizeTests: XCTestCase {
    func testQuantizerPreservesSmallVividAccent() throws {
        // Large white background with a tiny red accent should still yield a palette containing red-ish.
        let w = 200
        let h = 120
        let bytesPerRow = w * 4
        var pixels = [UInt8](repeating: 0, count: h * bytesPerRow)

        func setPixel(x: Int, y: Int, b: UInt8, g: UInt8, r: UInt8, a: UInt8) {
            let i = y * bytesPerRow + x * 4
            pixels[i] = b
            pixels[i + 1] = g
            pixels[i + 2] = r
            pixels[i + 3] = a
        }

        // White background.
        for y in 0..<h {
            for x in 0..<w {
                setPixel(x: x, y: y, b: 255, g: 255, r: 255, a: 255)
            }
        }
        // Tiny vivid accent (a few red pixels).
        for y in 0..<3 {
            for x in 0..<3 {
                setPixel(x: 10 + x, y: 10 + y, b: 0, g: 0, r: 255, a: 255)
            }
        }

        let img = BGRAImage(width: w, height: h, bytesPerRow: bytesPerRow, pixels: pixels)
        let (palette, _) = try Quantize.quantize(img, paletteSize: 16, dither: .none)

        let hasRed = palette.contains { c in
            c.r > 200 && c.g < 80 && c.b < 80
        }
        XCTAssertTrue(hasRed, "Expected palette to include a red-ish color; got: \(palette)")
    }
}

