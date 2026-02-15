/*
 *  DataWriter.swift
 *
 *  Tiny append-only binary writer used to build IFF chunks and headers.
 *  Writes big-endian integers and four-character codes (FourCC) into a
 *  Data buffer — just enough to produce correct IFF byte streams.
 */

import Foundation

struct DataWriter {
    private(set) var data = Data()

    mutating func writeFourCC(_ s: String) {
        precondition(s.utf8.count == 4, "FourCC must be 4 ASCII bytes")
        data.append(contentsOf: s.utf8)
    }

    mutating func writeUInt8(_ v: UInt8) {
        data.append(v)
    }

    mutating func writeUInt16BE(_ v: UInt16) {
        let be = v.bigEndian
        withUnsafeBytes(of: be) { data.append(contentsOf: $0) }
    }

    mutating func writeInt16BE(_ v: Int16) {
        writeUInt16BE(UInt16(bitPattern: v))
    }

    mutating func writeUInt32BE(_ v: UInt32) {
        let be = v.bigEndian
        withUnsafeBytes(of: be) { data.append(contentsOf: $0) }
    }

    mutating func writeData(_ other: Data) {
        data.append(other)
    }

    mutating func writeBytes(_ bytes: [UInt8]) {
        data.append(contentsOf: bytes)
    }
}

