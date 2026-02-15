import XCTest
@testable import IfferCore

final class ILBMBodyTests: XCTestCase {
    func testPlanarPacking1BitWordAligned() {
        // width=9 => bytesPerPlaneRow = ((9+15)/16)*2 = 2
        // Set pixels at x=0 and x=8 to 1.
        let width = 9
        let height = 1
        let indices: [UInt8] = [1, 0, 0, 0, 0, 0, 0, 0, 1]
        let palette = [RGB(r: 0, g: 0, b: 0), RGB(r: 255, g: 255, b: 255)]
        let ilbm = ILBMFile(width: width, height: height, nPlanes: 1, palette: palette, indices: indices)

        let data = ilbm.encodeILBM(deluxePaintCompatible: true)

        // Find BODY chunk and read its payload.
        guard let bodyRange = findChunk(id: "BODY", in: data) else {
            XCTFail("BODY chunk not found")
            return
        }
        let body = data.subdata(in: bodyRange)
        XCTAssertEqual(body.count, 2)
        XCTAssertEqual(body[0], 0x80) // x=0
        XCTAssertEqual(body[1], 0x80) // x=8
    }

    private func findChunk(id: String, in data: Data) -> Range<Int>? {
        // FORM header: 12 bytes (FORM + size + type)
        var i = 12
        while i + 8 <= data.count {
            let chunkId = String(bytes: data[i..<i + 4], encoding: .utf8)
            let lenBE = data[i + 4..<i + 8]
            let len = lenBE.reduce(Int(0)) { ($0 << 8) | Int($1) }
            let payloadStart = i + 8
            let payloadEnd = payloadStart + len
            if chunkId == id {
                return payloadStart..<payloadEnd
            }
            let paddedLen = len + (len % 2) // pad to even
            i = payloadStart + paddedLen
        }
        return nil
    }
}

