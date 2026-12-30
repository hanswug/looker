// SPDX-License-Identifier: GPL-2.0-only
import Foundation
import Testing

@testable import Looker

@Test func archiveReadsStoredDeflatedDataDescriptorAndZeroAttributes() throws {
    var builder = TestZipBuilder()
    builder.add("mimetype", text: "application/epub+zip", compress: false, externalAttributes: 0)
    builder.add(
        "OEBPS/ch1.xhtml",
        text: String(repeating: "<p>Hello Looker</p>", count: 20),
        compress: true,
        useDataDescriptor: true,
        externalAttributes: 0o644 << 16 // permissions without file type bits
    )

    let archive = try EpubArchive(data: builder.build())
    #expect(archive.entries.count == 2)
    #expect(String(decoding: try archive.read(path: "mimetype"), as: UTF8.self) == "application/epub+zip")
    #expect(String(decoding: try archive.read(path: "OEBPS/ch1.xhtml"), as: UTF8.self)
        == String(repeating: "<p>Hello Looker</p>", count: 20))
}

@Test func archiveHandlesJunkBeforeAndAfterZip() throws {
    var builder = TestZipBuilder()
    builder.prefixJunk = Data("JUNK_BEFORE_ZIP_HEADER_1234567890".utf8)
    builder.suffixJunk = Data("TRAILING_GARBAGE_AFTER_EOCD".utf8)
    builder.add("a.txt", text: "alpha", compress: true)

    let archive = try EpubArchive(data: builder.build())
    #expect(String(decoding: try archive.read(path: "a.txt"), as: UTF8.self) == "alpha")
}

@Test func archiveRejectsTruncatedAndWrongOffsetAndLyingSize() throws {
    var builder = TestZipBuilder()
    builder.add("a.txt", text: "hello world", compress: true)
    let valid = builder.build()

    // Truncated
    let truncated = valid.prefix(valid.count / 2)
    #expect(throws: EpubError.damagedFile) {
        _ = try EpubArchive(data: Data(truncated))
    }

    // Wrong local offset
    var badOffset = TestZipBuilder()
    badOffset.add("a.txt", data: Data("hello".utf8), fakeLocalOffset: 999_999)
    let archiveBadOffset = try EpubArchive(data: badOffset.build())
    #expect(throws: EpubError.damagedFile) {
        _ = try archiveBadOffset.read(path: "a.txt")
    }

    // Lying about uncompressed size (deflated stream expands beyond stated size)
    var liar = TestZipBuilder()
    liar.add(
        "bomb.txt",
        data: Data(repeating: 0x41, count: 4096),
        compress: true,
        fakeUncompressedSize: 16
    )
    let archiveLiar = try EpubArchive(data: liar.build())
    #expect(throws: EpubError.damagedFile) {
        _ = try archiveLiar.read(path: "bomb.txt")
    }
}

@Test func archiveLookupSupportsExactPercentDecodedAndCaseInsensitive() throws {
    var builder = TestZipBuilder()
    builder.add("OEBPS/Chapter One.xhtml", text: "one")
    builder.add("OEBPS/Images/Cover.PNG", text: "img")

    let archive = try EpubArchive(data: builder.build())
    #expect(String(decoding: try archive.read(path: "OEBPS/Chapter One.xhtml"), as: UTF8.self) == "one")
    #expect(String(decoding: try archive.read(path: "OEBPS/Chapter%20One.xhtml"), as: UTF8.self) == "one")
    #expect(String(decoding: try archive.read(path: "oebps/images/cover.png"), as: UTF8.self) == "img")
    #expect(String(decoding: try archive.read(path: "oebps/chapter%20one.xhtml"), as: UTF8.self) == "one")
}

@Test func archivePreadFailsCleanlyWhenFileIsTruncatedWhileOpen() throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("looker-pread-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    var builder = TestZipBuilder()
    builder.add("first.txt", text: "hello", compress: false)
    builder.add("second.txt", text: String(repeating: "world ", count: 200), compress: true)

    let fileURL = dir.appendingPathComponent("book.epub")
    try builder.build().write(to: fileURL)

    let archive = try EpubArchive(url: fileURL)
    #expect(String(decoding: try archive.read(path: "first.txt"), as: UTF8.self) == "hello")

    // Truncate the underlying file while the archive fd is open; reading must throw, never SIGBUS.
    let handle = try FileHandle(forWritingTo: fileURL)
    try handle.truncate(atOffset: 10)
    try handle.close()

    #expect(throws: EpubError.damagedFile) {
        _ = try archive.read(path: "second.txt")
    }
}

@Test func archiveRejectsHostileZip64OffsetNearIntMaxWithoutOverflow() {
    for hostileOffset: UInt64 in [UInt64(Int.max) - 10, UInt64.max] {
        var bytes = Data()
        // Zip64 EOCD Locator (20 bytes)
        bytes.append(contentsOf: [0x50, 0x4b, 0x06, 0x07])
        bytes.append(contentsOf: [0, 0, 0, 0]) // disk of zip64 EOCD
        var off = hostileOffset.littleEndian
        withUnsafeBytes(of: &off) { bytes.append(contentsOf: $0) }
        bytes.append(contentsOf: [1, 0, 0, 0]) // total disks

        // EOCD (22 bytes) with 0xFFFF / 0xFFFFFFFF sentinels to trigger Zip64 parsing
        bytes.append(contentsOf: [0x50, 0x4b, 0x05, 0x06])
        bytes.append(contentsOf: [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
        bytes.append(contentsOf: [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
        bytes.append(contentsOf: [0, 0])

        #expect(throws: EpubError.damagedFile) {
            _ = try EpubArchive(data: bytes)
        }
    }
}
