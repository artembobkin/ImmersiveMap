// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The protobuf wire format, read as far as the .imstyle schema needs it:
/// varints, doubles, and length-delimited bytes, every other wire type
/// skipped.
struct StyleFileWireReader {
    enum WireType: Int {
        case varint = 0
        case fixed64 = 1
        case lengthDelimited = 2
        case fixed32 = 5
    }

    struct Damaged: Error {
        let reason: String
    }

    private let bytes: ArraySlice<UInt8>
    private var offset: Int

    init(_ bytes: ArraySlice<UInt8>) {
        self.bytes = bytes
        offset = bytes.startIndex
    }

    var isAtEnd: Bool { offset >= bytes.endIndex }

    /// The next field's number and wire type.
    mutating func tag() throws -> (number: Int, wireType: Int) {
        let key = try varint()
        let number = key >> 3
        guard number > 0, number <= UInt64(Int32.max) else {
            throw Damaged(reason: "a field number out of range")
        }
        return (Int(number), Int(key & 7))
    }

    mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            guard offset < bytes.endIndex else { throw Damaged(reason: "a varint runs past the end") }
            let byte = bytes[offset]
            offset += 1
            guard shift < 64 else { throw Damaged(reason: "a varint longer than ten bytes") }
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 {
                return result
            }
            shift += 7
        }
    }

    mutating func double() throws -> Double {
        guard bytes.endIndex - offset >= 8 else { throw Damaged(reason: "a double runs past the end") }
        var bits: UInt64 = 0
        for index in 0..<8 {
            bits |= UInt64(bytes[offset + index]) << (8 * UInt64(index))
        }
        offset += 8
        return Double(bitPattern: bits)
    }

    mutating func delimited() throws -> ArraySlice<UInt8> {
        let length = try varint()
        guard length <= UInt64(bytes.endIndex - offset) else {
            throw Damaged(reason: "a length runs past the end")
        }
        let start = offset
        offset += Int(length)
        return bytes[start..<offset]
    }

    mutating func string() throws -> String {
        String(decoding: try delimited(), as: UTF8.self)
    }

    mutating func skip(_ wireType: Int) throws {
        switch WireType(rawValue: wireType) {
        case .varint:
            _ = try varint()
        case .fixed64:
            try advance(by: 8)
        case .lengthDelimited:
            _ = try delimited()
        case .fixed32:
            try advance(by: 4)
        case nil:
            throw Damaged(reason: "wire type \(wireType) is not one this reader knows")
        }
    }

    private mutating func advance(by count: Int) throws {
        guard bytes.endIndex - offset >= count else { throw Damaged(reason: "a value runs past the end") }
        offset += count
    }
}
