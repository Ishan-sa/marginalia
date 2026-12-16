import Compression
import Foundation

/// Minimal read-only ZIP reader, enough to open Office files (.docx, .pptx),
/// which are ZIP archives of XML. Supports stored and deflated entries.
struct ZipArchive {
    enum ZipError: Error {
        case notAZip
        case unsupportedCompression(UInt16)
        case corrupt
    }

    private struct Entry {
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private let data: Data
    private let entries: [String: Entry]

    var paths: [String] { Array(entries.keys) }

    init(data: Data) throws {
        self.data = data
        // The end-of-central-directory record sits in the last 64 KB + 22 bytes.
        let eocdSignature: UInt32 = 0x0605_4b50
        let searchStart = max(0, data.count - 22 - 65_535)
        var eocd: Int?
        var i = data.count - 22
        while i >= searchStart {
            if data.uint32(at: i) == eocdSignature { eocd = i; break }
            i -= 1
        }
        guard let eocd else { throw ZipError.notAZip }

        let count = Int(data.uint16(at: eocd + 10))
        var offset = Int(data.uint32(at: eocd + 16))
        var entries: [String: Entry] = [:]
        for _ in 0..<count {
            guard offset + 46 <= data.count, data.uint32(at: offset) == 0x0201_4b50 else { throw ZipError.corrupt }
            let method = data.uint16(at: offset + 10)
            let compressed = Int(data.uint32(at: offset + 20))
            let uncompressed = Int(data.uint32(at: offset + 24))
            let nameLength = Int(data.uint16(at: offset + 28))
            let extraLength = Int(data.uint16(at: offset + 30))
            let commentLength = Int(data.uint16(at: offset + 32))
            let localOffset = Int(data.uint32(at: offset + 42))
            let nameRange = (offset + 46)..<(offset + 46 + nameLength)
            guard nameRange.upperBound <= data.count else { throw ZipError.corrupt }
            let name = String(decoding: data[nameRange], as: UTF8.self)
            entries[name] = Entry(method: method, compressedSize: compressed,
                                  uncompressedSize: uncompressed, localHeaderOffset: localOffset)
            offset = nameRange.upperBound + extraLength + commentLength
        }
        self.entries = entries
    }

    /// The uncompressed contents of `path`, or nil if it isn't in the archive.
    func contents(of path: String) throws -> Data? {
        guard let entry = entries[path] else { return nil }
        let header = entry.localHeaderOffset
        guard header + 30 <= data.count, data.uint32(at: header) == 0x0403_4b50 else { throw ZipError.corrupt }
        let start = header + 30 + Int(data.uint16(at: header + 26)) + Int(data.uint16(at: header + 28))
        let end = start + entry.compressedSize
        guard end <= data.count else { throw ZipError.corrupt }
        let body = data.subdata(in: start..<end)

        switch entry.method {
        case 0:
            return body
        case 8:
            return try Self.inflate(body, expectedSize: entry.uncompressedSize)
        default:
            throw ZipError.unsupportedCompression(entry.method)
        }
    }

    /// Raw DEFLATE (RFC 1951), which is what Apple's `COMPRESSION_ZLIB` decodes.
    private static func inflate(_ input: Data, expectedSize: Int) throws -> Data {
        guard expectedSize > 0 else { return Data() }
        var output = Data(count: expectedSize)
        let written = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, expectedSize,
                                          src.bindMemory(to: UInt8.self).baseAddress!, input.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { throw ZipError.corrupt }
        return output
    }
}

private extension Data {
    func uint16(at offset: Int) -> UInt16 {
        UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8
    }

    func uint32(at offset: Int) -> UInt32 {
        UInt32(uint16(at: offset)) | UInt32(uint16(at: offset + 2)) << 16
    }
}
