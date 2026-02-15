/*
 *  IFF.swift
 *
 *  Low-level helpers for building IFF (Interchange File Format) files.
 *  Provides makeChunk (type ID + length-prefixed payload with even-byte
 *  padding) and makeFORM (the top-level FORM container that wraps one
 *  or more chunks under a four-character type like "ILBM").
 */

import Foundation

enum IFF {
    static func makeChunk(id: String, payload: Data) -> Data {
        var w = DataWriter()
        w.writeFourCC(id)
        w.writeUInt32BE(UInt32(payload.count))
        w.writeData(payload)
        if (payload.count % 2) != 0 {
            w.writeUInt8(0) // IFF chunks are padded to even size
        }
        return w.data
    }

    static func makeFORM(formType: String, chunks: [Data]) -> Data {
        precondition(formType.utf8.count == 4, "FORM type must be 4 ASCII bytes")
        let bodyLen = 4 + chunks.reduce(0) { $0 + $1.count }

        var w = DataWriter()
        w.writeFourCC("FORM")
        w.writeUInt32BE(UInt32(bodyLen))
        w.writeFourCC(formType)
        for c in chunks { w.writeData(c) }
        return w.data
    }
}

