import XCTest
@testable import IfferCore

final class IFFTests: XCTestCase {
    func testChunkPadsToEven() {
        let payload = Data([0xAA])
        let chunk = IFF.makeChunk(id: "TEST", payload: payload)

        XCTAssertEqual(chunk.count, 8 + 1 + 1) // header + payload + pad
        XCTAssertEqual(String(bytes: chunk[0..<4], encoding: .utf8), "TEST")

        let lenBE = chunk[4..<8]
        let len = lenBE.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        XCTAssertEqual(len, 1)
        XCTAssertEqual(chunk[8], 0xAA)
        XCTAssertEqual(chunk[9], 0x00)
    }

    func testFormSizeFieldCountsBodyOnly() {
        let chunk = IFF.makeChunk(id: "ABCD", payload: Data([0x01, 0x02]))
        let form = IFF.makeFORM(formType: "WXYZ", chunks: [chunk])

        XCTAssertEqual(String(bytes: form[0..<4], encoding: .utf8), "FORM")
        XCTAssertEqual(String(bytes: form[8..<12], encoding: .utf8), "WXYZ")

        let sizeBE = form[4..<8]
        let size = sizeBE.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        XCTAssertEqual(Int(size), form.count - 8)
    }
}

