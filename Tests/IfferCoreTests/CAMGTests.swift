import XCTest
@testable import IfferCore

final class CAMGTests: XCTestCase {
    func testCAMGChunkWrittenWithExpectedBits() {
        let width = 8
        let height = 1
        let indices: [UInt8] = Array(repeating: 0, count: width * height)
        let palette = [RGB(r: 0, g: 0, b: 0), RGB(r: 255, g: 255, b: 255)]
        let ilbm = ILBMFile(width: width, height: height, nPlanes: 1, palette: palette, indices: indices)

        let data = ilbm.encodeILBM(deluxePaintCompatible: true, camgViewModes: AmigaDisplayMode.hiresInterlace.camgViewModes)
        guard let camgPayload = chunkPayload(id: "CAMG", in: data) else {
            XCTFail("CAMG chunk not found")
            return
        }
        XCTAssertEqual(camgPayload.count, 4)
        let v = camgPayload.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        XCTAssertEqual(v, 0x8004) // HIRES|LACE
    }

    private func chunkPayload(id: String, in data: Data) -> Data? {
        var i = 12 // FORM header
        while i + 8 <= data.count {
            let chunkId = String(bytes: data[i..<i + 4], encoding: .utf8)
            let lenBE = data[i + 4..<i + 8]
            let len = lenBE.reduce(Int(0)) { ($0 << 8) | Int($1) }
            let payloadStart = i + 8
            let payloadEnd = payloadStart + len
            if chunkId == id, payloadEnd <= data.count {
                return data.subdata(in: payloadStart..<payloadEnd)
            }
            let paddedLen = len + (len % 2)
            i = payloadStart + paddedLen
        }
        return nil
    }
}

