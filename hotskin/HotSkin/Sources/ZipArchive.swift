//
//  ZipArchive.swift
//  HotSkin
//
//  A reader for the plain ZIPs a .passthm theme is made of: a central directory, local
//  headers, stored or deflated entries. No dependencies — libcompression does the inflate.
//
//  Deliberately not a general purpose zip library: no ZIP64, no encryption, no data
//  descriptors. A theme package is small and flat, and anything outside that range is
//  rejected with nil rather than half-parsed.
//

import Compression
import Foundation

enum ZipArchive {

    struct Entry {
        let name: String
        let data: Data
    }

    /// Every file in the archive, in central-directory order. Nil when the data is not a
    /// zip at all, or uses a feature this reader does not implement.
    static func read(_ data: Data) -> [Entry]? {
        guard let directory = centralDirectory(in: data) else { return nil }
        var entries: [Entry] = []
        entries.reserveCapacity(directory.count)
        for record in directory {
            // Directory entries carry no bytes; the paths we care about are files.
            if record.name.hasSuffix("/") { continue }
            guard let payload = payload(for: record, in: data) else { return nil }
            entries.append(Entry(name: record.name, data: payload))
        }
        return entries
    }

    // MARK: - central directory

    private struct Record {
        let name: String
        let method: Int
        let compressedSize: Int
        let uncompressedSize: Int
        let localOffset: Int
    }

    private static let eocdSignature: UInt32 = 0x0605_4b50
    private static let centralSignature: UInt32 = 0x0201_4b50
    private static let localSignature: UInt32 = 0x0403_4b50

    private static func centralDirectory(in data: Data) -> [Record]? {
        guard let eocd = findEndOfCentralDirectory(in: data) else { return nil }
        let count = u16(data, eocd + 10)
        let offset = u32(data, eocd + 16)
        guard count > 0, offset >= 0, offset < data.count else { return nil }

        var records: [Record] = []
        var cursor = offset
        for _ in 0..<count {
            guard cursor + 46 <= data.count, u32(data, cursor) == centralSignature else { return nil }
            let method = u16(data, cursor + 10)
            let compressed = u32(data, cursor + 20)
            let uncompressed = u32(data, cursor + 24)
            let nameLength = u16(data, cursor + 28)
            let extraLength = u16(data, cursor + 30)
            let commentLength = u16(data, cursor + 32)
            let localOffset = u32(data, cursor + 42)
            guard cursor + 46 + nameLength <= data.count else { return nil }
            let nameData = data.subdata(in: (cursor + 46)..<(cursor + 46 + nameLength))
            guard let name = String(data: nameData, encoding: .utf8) else { return nil }
            records.append(Record(name: name, method: method,
                                  compressedSize: compressed, uncompressedSize: uncompressed,
                                  localOffset: localOffset))
            cursor += 46 + nameLength + extraLength + commentLength
        }
        return records
    }

    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        // The record is 22 bytes plus a comment of up to 64 KB, so it must be near the end.
        let minimum = 22
        guard data.count >= minimum else { return nil }
        let lowest = max(0, data.count - minimum - 0xffff)
        var cursor = data.count - minimum
        while cursor >= lowest {
            if u32(data, cursor) == eocdSignature { return cursor }
            cursor -= 1
        }
        return nil
    }

    // MARK: - entry payload

    private static func payload(for record: Record, in data: Data) -> Data? {
        let header = record.localOffset
        guard header + 30 <= data.count, u32(data, header) == localSignature else { return nil }
        let nameLength = u16(data, header + 26)
        let extraLength = u16(data, header + 28)
        let start = header + 30 + nameLength + extraLength
        guard start + record.compressedSize <= data.count else { return nil }
        let raw = data.subdata(in: start..<(start + record.compressedSize))

        switch record.method {
        case 0:
            return raw
        case 8:
            return inflate(raw, expectedSize: record.uncompressedSize)
        default:
            return nil
        }
    }

    /// Raw deflate, which is what `COMPRESSION_ZLIB` decodes.
    private static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0 else { return Data() }
        var output = Data(count: expectedSize)
        let written: Int = output.withUnsafeMutableBytes { destination in
            guard let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return data.withUnsafeBytes { source in
                guard let sourceBase = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(destinationBase, expectedSize,
                                                 sourceBase, data.count,
                                                 nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { return nil }
        return output
    }

    // MARK: - little endian helpers

    private static func u16(_ data: Data, _ offset: Int) -> Int {
        guard offset >= 0, offset + 2 <= data.count else { return -1 }
        return Int(data[offset]) | (Int(data[offset + 1]) << 8)
    }

    private static func u32(_ data: Data, _ offset: Int) -> Int {
        guard offset >= 0, offset + 4 <= data.count else { return -1 }
        return Int(data[offset])
            | (Int(data[offset + 1]) << 8)
            | (Int(data[offset + 2]) << 16)
            | (Int(data[offset + 3]) << 24)
    }
}
