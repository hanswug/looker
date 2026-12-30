// SPDX-License-Identifier: GPL-2.0-only
import Compression
import Foundation

/// Minimal in-memory ZIP writer for testing EpubArchive and EpubBook without touching disk.
struct TestZipBuilder {
    struct InputEntry {
        var name: String
        var data: Data
        var compress: Bool = false
        var useDataDescriptor: Bool = false
        var externalAttributes: UInt32 = 0
        var fakeUncompressedSize: UInt32? = nil
        var fakeLocalOffset: UInt32? = nil
    }

    var prefixJunk = Data()
    var suffixJunk = Data()
    var entries: [InputEntry] = []

    mutating func add(
        _ name: String,
        text: String,
        compress: Bool = false,
        useDataDescriptor: Bool = false,
        externalAttributes: UInt32 = 0
    ) {
        entries.append(InputEntry(
            name: name,
            data: Data(text.utf8),
            compress: compress,
            useDataDescriptor: useDataDescriptor,
            externalAttributes: externalAttributes
        ))
    }

    mutating func add(
        _ name: String,
        data: Data,
        compress: Bool = false,
        useDataDescriptor: Bool = false,
        externalAttributes: UInt32 = 0,
        fakeUncompressedSize: UInt32? = nil,
        fakeLocalOffset: UInt32? = nil
    ) {
        entries.append(InputEntry(
            name: name,
            data: data,
            compress: compress,
            useDataDescriptor: useDataDescriptor,
            externalAttributes: externalAttributes,
            fakeUncompressedSize: fakeUncompressedSize,
            fakeLocalOffset: fakeLocalOffset
        ))
    }

    func build() -> Data {
        var zip = Data()
        var centralDir = Data()

        for entry in entries {
            let localOffset = UInt32(zip.count)
            let nameBytes = Data(entry.name.utf8)
            let method: UInt16 = entry.compress ? 8 : 0
            let payload = entry.compress ? Self.rawDeflate(entry.data) : entry.data
            let flags: UInt16 = (entry.useDataDescriptor ? 0x0008 : 0) | 0x0800
            let crc = Self.crc32(entry.data)
            let compSize = UInt32(payload.count)
            let uncompSize = entry.fakeUncompressedSize ?? UInt32(entry.data.count)

            // Local file header
            appendUInt32(&zip, 0x0403_4b50)
            appendUInt16(&zip, 20)
            appendUInt16(&zip, flags)
            appendUInt16(&zip, method)
            appendUInt16(&zip, 0)
            appendUInt16(&zip, 0)
            appendUInt32(&zip, entry.useDataDescriptor ? 0 : crc)
            appendUInt32(&zip, entry.useDataDescriptor ? 0 : compSize)
            appendUInt32(&zip, entry.useDataDescriptor ? 0 : uncompSize)
            appendUInt16(&zip, UInt16(nameBytes.count))
            appendUInt16(&zip, 0)
            zip.append(nameBytes)
            zip.append(payload)

            if entry.useDataDescriptor {
                appendUInt32(&zip, 0x0807_4b50)
                appendUInt32(&zip, crc)
                appendUInt32(&zip, compSize)
                appendUInt32(&zip, uncompSize)
            }

            // Central directory header
            appendUInt32(&centralDir, 0x0201_4b50)
            appendUInt16(&centralDir, 20)
            appendUInt16(&centralDir, 20)
            appendUInt16(&centralDir, flags)
            appendUInt16(&centralDir, method)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt32(&centralDir, crc)
            appendUInt32(&centralDir, compSize)
            appendUInt32(&centralDir, uncompSize)
            appendUInt16(&centralDir, UInt16(nameBytes.count))
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt32(&centralDir, entry.externalAttributes)
            appendUInt32(&centralDir, entry.fakeLocalOffset ?? localOffset)
            centralDir.append(nameBytes)
        }

        let cdOffset = UInt32(zip.count)
        let cdSize = UInt32(centralDir.count)
        zip.append(centralDir)

        // End of central directory
        appendUInt32(&zip, 0x0605_4b50)
        appendUInt16(&zip, 0)
        appendUInt16(&zip, 0)
        appendUInt16(&zip, UInt16(entries.count))
        appendUInt16(&zip, UInt16(entries.count))
        appendUInt32(&zip, cdSize)
        appendUInt32(&zip, cdOffset)
        appendUInt16(&zip, 0)

        var full = Data()
        full.append(prefixJunk)
        full.append(zip)
        full.append(suffixJunk)
        return full
    }

    static func rawDeflate(_ source: Data) -> Data {
        if source.isEmpty { return Data([0x03, 0x00]) }
        let capacity = max(128, source.count * 2)
        var dst = Data(count: capacity)
        let written = dst.withUnsafeMutableBytes { dstBuf in
            source.withUnsafeBytes { srcBuf in
                compression_encode_buffer(
                    dstBuf.bindMemory(to: UInt8.self).baseAddress!,
                    capacity,
                    srcBuf.bindMemory(to: UInt8.self).baseAddress!,
                    source.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        return dst.prefix(written)
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : (crc >> 1)
            }
        }
        return ~crc
    }

    private func appendUInt16(_ data: inout Data, _ v: UInt16) {
        data.append(UInt8(v & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
    }

    private func appendUInt32(_ data: inout Data, _ v: UInt32) {
        data.append(UInt8(v & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
        data.append(UInt8((v >> 16) & 0xFF))
        data.append(UInt8((v >> 24) & 0xFF))
    }
}

enum TinyEpubFactory {
    static let minimalPNG = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
        0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
        0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
        0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
        0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
        0x44, 0xAE, 0x42, 0x60, 0x82,
    ])

    static func containerXML(opfPath: String = "OEBPS/content.opf") -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="\(opfPath)" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """
    }
}
