// SPDX-License-Identifier: GPL-2.0-only
import Compression
import Darwin
import Foundation

enum EpubError: Error, Equatable, Sendable {
    case missingFile
    case isDirectory
    case damagedFile
    case notABook
    case copyProtected
    case entryTooLarge
    case unsupportedCompression
    case entryNotFound

    var userMessage: String {
        switch self {
        case .missingFile: "This file could not be found."
        case .isDirectory: "This EPUB is a folder and cannot be opened here."
        case .damagedFile: "This book is damaged or cannot be read."
        case .notABook: "This file is not a valid EPUB book."
        case .copyProtected: "This book is copy-protected and can't be opened here."
        case .entryTooLarge: "A part of this book is too large to open."
        case .unsupportedCompression: "This book uses an unsupported compression format."
        case .entryNotFound: "A required part of this book is missing."
        }
    }

    var errorKind: String {
        switch self {
        case .missingFile: "missingFile"
        case .isDirectory: "isDirectory"
        case .damagedFile: "damagedFile"
        case .notABook: "notABook"
        case .copyProtected: "copyProtected"
        case .entryTooLarge: "entryTooLarge"
        case .unsupportedCompression: "unsupportedCompression"
        case .entryNotFound: "entryNotFound"
        }
    }
}

/// Read-only random-access byte source backed either by a POSIX file descriptor (`pread`) or in-memory `Data`.
private final class ArchiveByteSource: @unchecked Sendable {
    private enum Storage {
        case fd(Int32)
        case memory(Data)
    }

    let count: Int
    private let storage: Storage

    init(url: URL) throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw EpubError.missingFile
        }
        if isDir.boolValue {
            throw EpubError.isDirectory
        }
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else {
            throw errno == ENOENT ? EpubError.missingFile : EpubError.damagedFile
        }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_size >= 0, let size = Int(exactly: st.st_size) else {
            close(fd)
            throw EpubError.damagedFile
        }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            close(fd)
            throw EpubError.isDirectory
        }
        self.count = size
        self.storage = .fd(fd)
    }

    init(data: Data) {
        self.count = data.count
        self.storage = .memory(data)
    }

    deinit {
        if case .fd(let fd) = storage {
            close(fd)
        }
    }

    func read(offset: Int, length: Int) throws -> Data {
        guard offset >= 0, length >= 0 else { throw EpubError.damagedFile }
        let (end, ov) = offset.addingReportingOverflow(length)
        guard !ov, end <= count else { throw EpubError.damagedFile }
        if length == 0 { return Data() }

        switch storage {
        case .memory(let data):
            let start = data.startIndex + offset
            return Data(data[start..<(start + length)])
        case .fd(let fd):
            var buffer = Data(count: length)
            try buffer.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { throw EpubError.damagedFile }
                var totalRead = 0
                while totalRead < length {
                    let n = pread(fd, base.advanced(by: totalRead), length - totalRead, off_t(offset + totalRead))
                    if n > 0 {
                        totalRead += n
                    } else if n == 0 {
                        // Short read (file was truncated or evicted while open).
                        throw EpubError.damagedFile
                    } else if errno == EINTR {
                        continue
                    } else {
                        throw EpubError.damagedFile
                    }
                }
            }
            return buffer
        }
    }
}

/// Read-only ZIP reader backed by `pread` (or in-memory Data for tests) via the central directory.
/// Never unpacks to disk, never maps the file, and ignores external file attributes.
final class EpubArchive: Sendable {
    static let maxUncompressedSize = 256 * 1024 * 1024
    private static let maxCentralDirectorySize = 64 * 1024 * 1024

    struct Entry: Sendable, Equatable {
        let name: String
        let compressionMethod: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    let entries: [Entry]

    private let source: ArchiveByteSource
    private let baseOffset: Int
    private let exactIndex: [String: Int]
    private let lowerIndex: [String: Int]

    convenience init(url: URL) throws {
        try self.init(source: try ArchiveByteSource(url: url))
    }

    convenience init(data: Data) throws {
        try self.init(source: ArchiveByteSource(data: data))
    }

    private init(source: ArchiveByteSource) throws {
        guard source.count >= 22 else { throw EpubError.damagedFile }
        self.source = source

        let layout = try Self.locateCentralDirectory(in: source)
        self.baseOffset = layout.baseOffset

        guard layout.cdSize <= Self.maxCentralDirectorySize else { throw EpubError.damagedFile }
        let cdData = try source.read(offset: layout.cdOffset, length: layout.cdSize)
        let parsed = try Self.parseCentralDirectory(in: cdData, entryCount: layout.entryCount)
        self.entries = parsed

        var exact: [String: Int] = [:]
        var lower: [String: Int] = [:]
        exact.reserveCapacity(parsed.count)
        lower.reserveCapacity(parsed.count)
        for (i, entry) in parsed.enumerated() {
            if exact[entry.name] == nil { exact[entry.name] = i }
            let slashNormalized = entry.name.replacingOccurrences(of: "\\", with: "/")
            if slashNormalized != entry.name, exact[slashNormalized] == nil {
                exact[slashNormalized] = i
            }
            let folded = slashNormalized.lowercased()
            if lower[folded] == nil { lower[folded] = i }
        }
        self.exactIndex = exact
        self.lowerIndex = lower
    }

    func entry(named path: String) -> Entry? {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if let idx = exactIndex[trimmed] { return entries[idx] }
        if let idx = exactIndex[path] { return entries[idx] }

        let decoded = trimmed.removingPercentEncoding
        if let decoded, decoded != trimmed, let idx = exactIndex[decoded] {
            return entries[idx]
        }

        if let idx = lowerIndex[trimmed.lowercased()] { return entries[idx] }
        if let decoded, let idx = lowerIndex[decoded.lowercased()] { return entries[idx] }
        return nil
    }

    func read(path: String) throws -> Data {
        guard let entry = entry(named: path) else { throw EpubError.entryNotFound }
        return try read(entry)
    }

    func read(_ entry: Entry) throws -> Data {
        guard entry.uncompressedSize >= 0, entry.compressedSize >= 0 else {
            throw EpubError.damagedFile
        }
        guard entry.uncompressedSize <= Self.maxUncompressedSize else {
            throw EpubError.entryTooLarge
        }

        let (localOffset, ov0) = baseOffset.addingReportingOverflow(entry.localHeaderOffset)
        guard !ov0, localOffset >= 0 else { throw EpubError.damagedFile }
        let localHeader = try source.read(offset: localOffset, length: 30)
        guard Self.uint32(in: localHeader, at: 0) == 0x0403_4b50 else {
            throw EpubError.damagedFile
        }
        let nameLen = Int(Self.uint16(in: localHeader, at: 26))
        let extraLen = Int(Self.uint16(in: localHeader, at: 28))

        let (afterHeader, ov1) = localOffset.addingReportingOverflow(30)
        let (afterName, ov2) = afterHeader.addingReportingOverflow(nameLen)
        let (dataStart, ov3) = afterName.addingReportingOverflow(extraLen)
        let (dataEnd, ov4) = dataStart.addingReportingOverflow(entry.compressedSize)
        guard !ov1, !ov2, !ov3, !ov4, dataStart >= afterHeader, dataEnd <= source.count else {
            throw EpubError.damagedFile
        }

        switch entry.compressionMethod {
        case 0:
            guard entry.compressedSize == entry.uncompressedSize else {
                throw EpubError.damagedFile
            }
            return try source.read(offset: dataStart, length: entry.compressedSize)
        case 8:
            return try Self.inflateRawDeflate(
                from: source,
                start: dataStart,
                compressedSize: entry.compressedSize,
                expectedSize: entry.uncompressedSize
            )
        default:
            throw EpubError.unsupportedCompression
        }
    }

    // MARK: - Central Directory Parsing

    private struct DirectoryLayout {
        let baseOffset: Int
        let cdOffset: Int
        let cdSize: Int
        let entryCount: Int
    }

    private static func locateCentralDirectory(in source: ArchiveByteSource) throws -> DirectoryLayout {
        let tailLen = min(source.count, 262_144)
        let tailStart = source.count - tailLen
        let tail = try source.read(offset: tailStart, length: tailLen)

        var localPos = tail.count - 22
        while localPos >= 0 {
            if uint32(in: tail, at: localPos) == 0x0605_4b50 {
                if let layout = parseEOCD(in: source, tail: tail, tailStart: tailStart, eocdLocalPos: localPos) {
                    return layout
                }
            }
            localPos -= 1
        }
        throw EpubError.damagedFile
    }

    private static func parseEOCD(
        in source: ArchiveByteSource,
        tail: Data,
        tailStart: Int,
        eocdLocalPos: Int
    ) -> DirectoryLayout? {
        let eocdPos = tailStart + eocdLocalPos
        let diskNumber = uint16(in: tail, at: eocdLocalPos + 4)
        let cdDisk = uint16(in: tail, at: eocdLocalPos + 6)
        let diskEntries = uint16(in: tail, at: eocdLocalPos + 8)
        let totalEntries16 = uint16(in: tail, at: eocdLocalPos + 10)
        let cdSize32 = uint32(in: tail, at: eocdLocalPos + 12)
        let cdOffset32 = uint32(in: tail, at: eocdLocalPos + 16)

        let needsZip64 = diskNumber == 0xFFFF || cdDisk == 0xFFFF
            || diskEntries == 0xFFFF || totalEntries16 == 0xFFFF
            || cdSize32 == 0xFFFF_FFFF || cdOffset32 == 0xFFFF_FFFF

        let entryCount: Int
        let cdSize: Int
        let cdOffset: Int
        let endOfCD: Int

        if needsZip64 {
            guard eocdPos >= 20 else { return nil }
            let locatorPos = eocdPos - 20
            guard let locator = try? source.read(offset: locatorPos, length: 20),
                  uint32(in: locator, at: 0) == 0x0706_4b50
            else { return nil }

            let zip64EocdOffset64 = uint64(in: locator, at: 8)
            let totalDisks = uint32(in: locator, at: 16)
            guard totalDisks <= 1,
                  let declaredZip64Pos = Int(exactly: zip64EocdOffset64),
                  declaredZip64Pos >= 0
            else { return nil }

            let zip64Pos: Int
            let (declaredEnd, ovDecl) = declaredZip64Pos.addingReportingOverflow(56)
            if !ovDecl, declaredEnd <= locatorPos,
               let hdr = try? source.read(offset: declaredZip64Pos, length: 4),
               uint32(in: hdr, at: 0) == 0x0606_4b50
            {
                zip64Pos = declaredZip64Pos
            } else if locatorPos >= 56,
                      let hdr = try? source.read(offset: locatorPos - 56, length: 4),
                      uint32(in: hdr, at: 0) == 0x0606_4b50
            {
                zip64Pos = locatorPos - 56
            } else {
                return nil
            }

            guard let z64 = try? source.read(offset: zip64Pos, length: 56) else { return nil }
            let z64Disk = uint32(in: z64, at: 16)
            let z64CDDisk = uint32(in: z64, at: 20)
            let z64Entries = uint64(in: z64, at: 32)
            let z64CDSize = uint64(in: z64, at: 40)
            let z64CDOffset = uint64(in: z64, at: 48)
            guard z64Disk == z64CDDisk,
                  let count = Int(exactly: z64Entries),
                  let size = Int(exactly: z64CDSize),
                  let offset = Int(exactly: z64CDOffset),
                  count >= 0, size >= 0, offset >= 0
            else { return nil }

            entryCount = count
            cdSize = size
            cdOffset = offset
            endOfCD = zip64Pos
        } else {
            guard diskNumber == cdDisk else { return nil }
            entryCount = Int(totalEntries16)
            cdSize = Int(cdSize32)
            cdOffset = Int(cdOffset32)
            endOfCD = eocdPos
        }

        guard cdSize <= endOfCD else { return nil }
        let expectedActualCD = endOfCD - cdSize
        let (expectedEnd, ovExp) = expectedActualCD.addingReportingOverflow(cdSize)

        if !ovExp, expectedActualCD >= cdOffset, expectedEnd <= source.count {
            let candidateBase = expectedActualCD - cdOffset
            if entryCount == 0 || hasCDSignature(in: source, at: expectedActualCD) {
                return DirectoryLayout(baseOffset: candidateBase, cdOffset: expectedActualCD, cdSize: cdSize, entryCount: entryCount)
            }
        }

        let (fallbackEnd, ovFallback) = cdOffset.addingReportingOverflow(cdSize)
        if !ovFallback, cdOffset >= 0, fallbackEnd <= endOfCD,
           (entryCount == 0 || hasCDSignature(in: source, at: cdOffset))
        {
            return DirectoryLayout(baseOffset: 0, cdOffset: cdOffset, cdSize: cdSize, entryCount: entryCount)
        }

        return nil
    }

    private static func hasCDSignature(in source: ArchiveByteSource, at offset: Int) -> Bool {
        guard let sig = try? source.read(offset: offset, length: 4) else { return false }
        return uint32(in: sig, at: 0) == 0x0201_4b50
    }

    private static func parseCentralDirectory(in cdData: Data, entryCount: Int) throws -> [Entry] {
        var entries: [Entry] = []
        entries.reserveCapacity(min(entryCount, 4096))

        let cdEnd = cdData.count
        var cursor = 0

        for _ in 0..<entryCount {
            let (fixedEnd, ov0) = cursor.addingReportingOverflow(46)
            guard !ov0, fixedEnd <= cdEnd else { throw EpubError.damagedFile }
            guard uint32(in: cdData, at: cursor) == 0x0201_4b50 else { throw EpubError.damagedFile }

            let flags = uint16(in: cdData, at: cursor + 8)
            let method = uint16(in: cdData, at: cursor + 10)
            let comp32 = uint32(in: cdData, at: cursor + 20)
            let uncomp32 = uint32(in: cdData, at: cursor + 24)
            let nameLen = Int(uint16(in: cdData, at: cursor + 28))
            let extraLen = Int(uint16(in: cdData, at: cursor + 30))
            let commentLen = Int(uint16(in: cdData, at: cursor + 32))
            let localOff32 = uint32(in: cdData, at: cursor + 42)

            let (nameEnd, ov1) = fixedEnd.addingReportingOverflow(nameLen)
            let (extraEnd, ov2) = nameEnd.addingReportingOverflow(extraLen)
            let (nextCursor, ov3) = extraEnd.addingReportingOverflow(commentLen)
            guard !ov1, !ov2, !ov3, nextCursor <= cdEnd else { throw EpubError.damagedFile }

            let name = decodeEntryName(cdData[fixedEnd..<nameEnd], utf8Flag: (flags & 0x0800) != 0)

            var uncompressedSize = UInt64(uncomp32)
            var compressedSize = UInt64(comp32)
            var localOffset = UInt64(localOff32)

            if uncomp32 == 0xFFFF_FFFF || comp32 == 0xFFFF_FFFF || localOff32 == 0xFFFF_FFFF {
                let extra = try parseZip64Extra(
                    in: cdData,
                    start: nameEnd,
                    end: extraEnd,
                    needUncomp: uncomp32 == 0xFFFF_FFFF,
                    needComp: comp32 == 0xFFFF_FFFF,
                    needOffset: localOff32 == 0xFFFF_FFFF
                )
                if let u = extra.uncomp { uncompressedSize = u }
                if let c = extra.comp { compressedSize = c }
                if let o = extra.offset { localOffset = o }
            }

            guard let uInt = Int(exactly: uncompressedSize),
                  let cInt = Int(exactly: compressedSize),
                  let oInt = Int(exactly: localOffset)
            else {
                throw EpubError.damagedFile
            }

            entries.append(Entry(
                name: name,
                compressionMethod: method,
                compressedSize: cInt,
                uncompressedSize: uInt,
                localHeaderOffset: oInt
            ))
            cursor = nextCursor
        }
        return entries
    }

    private static func parseZip64Extra(
        in data: Data,
        start: Int,
        end: Int,
        needUncomp: Bool,
        needComp: Bool,
        needOffset: Bool
    ) throws -> (uncomp: UInt64?, comp: UInt64?, offset: UInt64?) {
        var cursor = start
        while true {
            let (headerEnd, ovH) = cursor.addingReportingOverflow(4)
            guard !ovH, headerEnd <= end else { break }
            let headerID = uint16(in: data, at: cursor)
            let fieldSize = Int(uint16(in: data, at: cursor + 2))
            let (fieldEnd, ovF) = headerEnd.addingReportingOverflow(fieldSize)
            guard !ovF, fieldEnd <= end else { throw EpubError.damagedFile }

            if headerID == 0x0001 {
                var p = headerEnd
                var u: UInt64?
                var c: UInt64?
                var o: UInt64?
                if needUncomp {
                    let (next, ov) = p.addingReportingOverflow(8)
                    guard !ov, next <= fieldEnd else { throw EpubError.damagedFile }
                    u = uint64(in: data, at: p); p = next
                }
                if needComp {
                    let (next, ov) = p.addingReportingOverflow(8)
                    guard !ov, next <= fieldEnd else { throw EpubError.damagedFile }
                    c = uint64(in: data, at: p); p = next
                }
                if needOffset {
                    let (next, ov) = p.addingReportingOverflow(8)
                    guard !ov, next <= fieldEnd else { throw EpubError.damagedFile }
                    o = uint64(in: data, at: p); p = next
                }
                return (u, c, o)
            }
            cursor = fieldEnd
        }
        throw EpubError.damagedFile
    }

    // MARK: - Deflate

    private static func inflateRawDeflate(
        from source: ArchiveByteSource,
        start: Int,
        compressedSize: Int,
        expectedSize: Int
    ) throws -> Data {
        if compressedSize == 0 {
            guard expectedSize == 0 else { throw EpubError.damagedFile }
            return Data()
        }

        let streamPtr = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPtr.deallocate() }
        guard compression_stream_init(streamPtr, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw EpubError.damagedFile
        }
        defer { compression_stream_destroy(streamPtr) }

        let chunkSize = 65_536
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        output.reserveCapacity(min(expectedSize, 1_048_576))

        var remaining = compressedSize
        var fileCursor = start

        while true {
            let toRead = min(remaining, chunkSize)
            let srcChunk = toRead > 0 ? try source.read(offset: fileCursor, length: toRead) : Data()
            fileCursor += toRead
            remaining -= toRead

            let finished: Bool = try srcChunk.withUnsafeBytes { rawBuffer in
                if let base = rawBuffer.baseAddress, !srcChunk.isEmpty {
                    streamPtr.pointee.src_ptr = base.assumingMemoryBound(to: UInt8.self)
                    streamPtr.pointee.src_size = srcChunk.count
                } else {
                    streamPtr.pointee.src_size = 0
                }

                while true {
                    streamPtr.pointee.dst_ptr = dstBuffer
                    streamPtr.pointee.dst_size = chunkSize
                    let flags = (remaining == 0 && streamPtr.pointee.src_size == 0)
                        ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
                        : 0
                    let prevSrc = streamPtr.pointee.src_size
                    let status = compression_stream_process(streamPtr, flags)
                    let written = chunkSize - streamPtr.pointee.dst_size

                    if written > 0 {
                        let (newCount, ov) = output.count.addingReportingOverflow(written)
                        guard !ov, newCount <= expectedSize, newCount <= maxUncompressedSize else {
                            throw EpubError.damagedFile
                        }
                        output.append(dstBuffer, count: written)
                    }

                    switch status {
                    case COMPRESSION_STATUS_OK:
                        if streamPtr.pointee.src_size == 0 {
                            if remaining > 0 { return false }
                            if written == 0 && flags != 0 { throw EpubError.damagedFile }
                        } else if written == 0 && streamPtr.pointee.src_size == prevSrc {
                            throw EpubError.damagedFile
                        }
                    case COMPRESSION_STATUS_END:
                        return true
                    default:
                        throw EpubError.damagedFile
                    }
                }
            }

            if finished {
                guard output.count == expectedSize else { throw EpubError.damagedFile }
                return output
            }
        }
    }

    // MARK: - Byte Reading & Encoding

    private static func uint16(in data: Data, at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    private static func uint32(in data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }

    private static func uint64(in data: Data, at offset: Int) -> UInt64 {
        UInt64(uint32(in: data, at: offset)) | (UInt64(uint32(in: data, at: offset + 4)) << 32)
    }

    private static func decodeEntryName(_ bytes: Data, utf8Flag: Bool) -> String {
        if let utf8 = String(data: bytes, encoding: .utf8) {
            return utf8
        }
        if utf8Flag {
            return String(decoding: bytes, as: UTF8.self)
        }
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(bytes.count)
        for byte in bytes {
            if byte < 0x80 {
                scalars.append(UnicodeScalar(byte))
            } else {
                scalars.append(cp437High[Int(byte - 0x80)])
            }
        }
        return String(scalars)
    }

    // CP437 high-byte table (0x80...0xFF) for legacy ZIP archives without UTF-8 names.
    private static let cp437High: [UnicodeScalar] = [
        "\u{00C7}", "\u{00FC}", "\u{00E9}", "\u{00E2}", "\u{00E4}", "\u{00E0}", "\u{00E5}", "\u{00E7}",
        "\u{00EA}", "\u{00EB}", "\u{00E8}", "\u{00EF}", "\u{00EE}", "\u{00EC}", "\u{00C4}", "\u{00C5}",
        "\u{00C9}", "\u{00E6}", "\u{00C6}", "\u{00F4}", "\u{00F6}", "\u{00F2}", "\u{00FB}", "\u{00F9}",
        "\u{00FF}", "\u{00D6}", "\u{00DC}", "\u{00A2}", "\u{00A3}", "\u{00A5}", "\u{20A7}", "\u{0192}",
        "\u{00E1}", "\u{00ED}", "\u{00F3}", "\u{00FA}", "\u{00F1}", "\u{00D1}", "\u{00AA}", "\u{00BA}",
        "\u{00BF}", "\u{2310}", "\u{00AC}", "\u{00BD}", "\u{00BC}", "\u{00A1}", "\u{00AB}", "\u{00BB}",
        "\u{2591}", "\u{2592}", "\u{2593}", "\u{2502}", "\u{2524}", "\u{2561}", "\u{2562}", "\u{2556}",
        "\u{2555}", "\u{2563}", "\u{2551}", "\u{2557}", "\u{255D}", "\u{255C}", "\u{255B}", "\u{2510}",
        "\u{2514}", "\u{2534}", "\u{252C}", "\u{251C}", "\u{2500}", "\u{253C}", "\u{255E}", "\u{255F}",
        "\u{255A}", "\u{2554}", "\u{2569}", "\u{2566}", "\u{2560}", "\u{2550}", "\u{256C}", "\u{2567}",
        "\u{2568}", "\u{2564}", "\u{2565}", "\u{2559}", "\u{2558}", "\u{2552}", "\u{2553}", "\u{256B}",
        "\u{256A}", "\u{2518}", "\u{250C}", "\u{2588}", "\u{2584}", "\u{258C}", "\u{2590}", "\u{2580}",
        "\u{03B1}", "\u{00DF}", "\u{0393}", "\u{03C0}", "\u{03A3}", "\u{03C3}", "\u{00B5}", "\u{03C4}",
        "\u{03A6}", "\u{0398}", "\u{03A9}", "\u{03B4}", "\u{221E}", "\u{03C6}", "\u{03B5}", "\u{2229}",
        "\u{2261}", "\u{00B1}", "\u{2265}", "\u{2264}", "\u{2320}", "\u{2321}", "\u{00F7}", "\u{2248}",
        "\u{00B0}", "\u{2219}", "\u{00B7}", "\u{221A}", "\u{207F}", "\u{00B2}", "\u{25A0}", "\u{00A0}",
    ]
}
