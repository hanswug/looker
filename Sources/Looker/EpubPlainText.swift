// SPDX-License-Identifier: GPL-2.0-only
import Foundation

/// Fast UTF-8 byte-level plain-text extractor for EPUB chapters.
/// Drops head/script/style, turns block tags & br into a space, inline tags into nothing,
/// decodes HTML entities, and collapses whitespace without iterating Swift `Character`s.
enum EpubPlainText {
    private static let maxTagLength = 65_536

    private static let blockTags: Set<String> = [
        "address", "article", "aside", "blockquote", "br", "caption", "dd", "details",
        "dialog", "div", "dl", "dt", "fieldset", "figcaption", "figure", "footer", "form",
        "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup", "hr", "li", "main", "nav",
        "ol", "p", "pre", "section", "summary", "table", "tbody", "td", "tfoot", "th",
        "thead", "tr", "ul",
    ]

    static func extract(from data: Data) -> String {
        if let utf8Range = utf8FastPathRange(in: data) {
            return data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return "" }
                let buf = UnsafeBufferPointer(
                    start: base.advanced(by: utf8Range.lowerBound).assumingMemoryBound(to: UInt8.self),
                    count: utf8Range.count
                )
                return extract(fromUTF8: buf)
            }
        }
        return extract(from: EpubHTML.decodeText(data))
    }

    static func extract(from markup: String) -> String {
        var copy = markup
        return copy.withUTF8 { buf in
            extract(fromUTF8: buf)
        }
    }

    /// Uses raw bytes directly when data is plain UTF-8 (avoiding an intermediate String copy).
    private static func utf8FastPathRange(in data: Data) -> Range<Int>? {
        let count = data.count
        if count == 0 { return 0..<0 }
        let start: Int
        if count >= 3, data[data.startIndex] == 0xEF, data[data.startIndex + 1] == 0xBB, data[data.startIndex + 2] == 0xBF {
            start = 3
        } else if count >= 2,
                  (data[data.startIndex] == 0xFF && data[data.startIndex + 1] == 0xFE)
                  || (data[data.startIndex] == 0xFE && data[data.startIndex + 1] == 0xFF)
        {
            return nil
        } else if count >= 4,
                  (data[data.startIndex] == 0x3C && data[data.startIndex + 1] == 0x00 && data[data.startIndex + 3] == 0x00)
                  || (data[data.startIndex] == 0x00 && data[data.startIndex + 1] == 0x3C && data[data.startIndex + 2] == 0x00)
        {
            return nil
        } else {
            start = 0
        }

        if let declared = EpubHTML.declaredEncoding(in: data), declared != .utf8 && declared != .ascii {
            return nil
        }
        guard isValidUTF8(in: data, from: start) else { return nil }
        return start..<count
    }

    private static func isValidUTF8(in data: Data, from start: Int) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            let bytes = base.assumingMemoryBound(to: UInt8.self)
            let n = raw.count
            var i = start
            while i < n {
                let b = bytes[i]
                if b < 0x80 {
                    i += 1
                } else if b >= 0xC2 && b <= 0xDF {
                    guard i + 1 < n, (bytes[i + 1] & 0xC0) == 0x80 else { return false }
                    i += 2
                } else if b >= 0xE0 && b <= 0xEF {
                    guard i + 2 < n, (bytes[i + 1] & 0xC0) == 0x80, (bytes[i + 2] & 0xC0) == 0x80 else { return false }
                    i += 3
                } else if b >= 0xF0 && b <= 0xF4 {
                    guard i + 3 < n,
                          (bytes[i + 1] & 0xC0) == 0x80,
                          (bytes[i + 2] & 0xC0) == 0x80,
                          (bytes[i + 3] & 0xC0) == 0x80
                    else { return false }
                    i += 4
                } else {
                    return false
                }
            }
            return true
        }
    }

    private static func extract(fromUTF8 bytes: UnsafeBufferPointer<UInt8>) -> String {
        let n = bytes.count
        guard n > 0 else { return "" }

        var out: [UInt8] = []
        out.reserveCapacity(n / 2)
        var lastWasSpace = true
        var i = 0

        @inline(__always)
        func appendSpace() {
            if !lastWasSpace {
                out.append(0x20)
                lastWasSpace = true
            }
        }

        func appendText(from start: Int, to end: Int) {
            var j = start
            while j < end {
                let b = bytes[j]
                if b == 0x26 { // '&'
                    if let (scalar, afterSemi) = decodeEntity(in: bytes, ampersand: j, limit: end) {
                        if isCollapsibleWhitespace(scalar) {
                            appendSpace()
                        } else {
                            for u in scalar.utf8 { out.append(u) }
                            lastWasSpace = false
                        }
                        j = afterSemi
                        continue
                    }
                    out.append(b)
                    lastWasSpace = false
                    j += 1
                } else if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                    appendSpace()
                    j += 1
                } else if b == 0xC2 && j + 1 < end && bytes[j + 1] == 0xA0 {
                    // U+00A0 NBSP
                    appendSpace()
                    j += 2
                } else if b == 0xE2 && j + 2 < end && (
                    (bytes[j + 1] == 0x80 && ((bytes[j + 2] >= 0x82 && bytes[j + 2] <= 0x8A) || bytes[j + 2] == 0xAF))
                    || (bytes[j + 1] == 0x81 && bytes[j + 2] == 0x9F)
                ) {
                    // U+2002...U+200A, U+202F, U+205F
                    appendSpace()
                    j += 3
                } else if b == 0xE3 && j + 2 < end && bytes[j + 1] == 0x80 && bytes[j + 2] == 0x80 {
                    // U+3000 IDEOGRAPHIC SPACE
                    appendSpace()
                    j += 3
                } else {
                    out.append(b)
                    lastWasSpace = false
                    j += 1
                }
            }
        }

        while i < n {
            if bytes[i] == 0x3C { // '<'
                // Comment: <!-- ... -->
                if i + 3 < n && bytes[i + 1] == 0x21 && bytes[i + 2] == 0x2D && bytes[i + 3] == 0x2D {
                    if let close = findCommentEnd(in: bytes, from: i + 4) {
                        i = close
                        continue
                    }
                    break
                }
                // CDATA: <![CDATA[ ... ]]>
                if matchesCDATAStart(in: bytes, at: i) {
                    let contentStart = i + 9
                    if let close = findCDATAEnd(in: bytes, from: contentStart) {
                        appendText(from: contentStart, to: close)
                        i = close + 3
                        continue
                    }
                    break
                }
                // Tag: < ... >
                if startsTag(in: bytes, at: i), let tagEnd = findTagEnd(in: bytes, from: i) {
                    let next = tagEnd + 1
                    if let tag = parseTag(in: bytes, start: i, end: tagEnd) {
                        if !tag.isClosing && !tag.isSelfClosing && isSkippedTag(tag.lowerName) {
                            i = findClosingTag(named: tag.lowerName, in: bytes, from: next) ?? n
                            continue
                        }
                        if blockTags.contains(tag.lowerName) {
                            appendSpace()
                        }
                    }
                    i = next
                    continue
                }
                // Bare '<' not starting a valid tag.
                out.append(0x3C)
                lastWasSpace = false
                i += 1
            } else {
                var nextTag = i
                while nextTag < n && bytes[nextTag] != 0x3C { nextTag += 1 }
                appendText(from: i, to: nextTag)
                i = nextTag
            }
        }

        if out.last == 0x20 { out.removeLast() }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: - Byte Scanners

    private static func findCommentEnd(in bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        let n = bytes.count
        var i = start
        while i + 2 < n {
            if bytes[i] == 0x2D && bytes[i + 1] == 0x2D && bytes[i + 2] == 0x3E {
                return i + 3
            }
            i += 1
        }
        return nil
    }

    private static func matchesCDATAStart(in bytes: UnsafeBufferPointer<UInt8>, at i: Int) -> Bool {
        guard i + 8 < bytes.count else { return false }
        return bytes[i + 1] == 0x21 && bytes[i + 2] == 0x5B && bytes[i + 3] == 0x43
            && bytes[i + 4] == 0x44 && bytes[i + 5] == 0x41 && bytes[i + 6] == 0x54
            && bytes[i + 7] == 0x41 && bytes[i + 8] == 0x5B
    }

    private static func findCDATAEnd(in bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        let n = bytes.count
        var i = start
        while i + 2 < n {
            if bytes[i] == 0x5D && bytes[i + 1] == 0x5D && bytes[i + 2] == 0x3E {
                return i
            }
            i += 1
        }
        return nil
    }

    /// As in HTML, only a letter, "/", "!" or "?" after "<" makes a tag. The "<" in "1 < 2" is text.
    private static func startsTag(in bytes: UnsafeBufferPointer<UInt8>, at openBracket: Int) -> Bool {
        guard openBracket + 1 < bytes.count else { return false }
        switch bytes[openBracket + 1] {
        case 0x41...0x5A, 0x61...0x7A, 0x2F, 0x21, 0x3F: return true
        default: return false
        }
    }

    private static func findTagEnd(in bytes: UnsafeBufferPointer<UInt8>, from openBracket: Int) -> Int? {
        let limit = min(bytes.count, openBracket + 1 + maxTagLength)
        var i = openBracket + 1
        var quote: UInt8 = 0
        while i < limit {
            let b = bytes[i]
            if quote != 0 {
                if b == quote { quote = 0 }
            } else if b == 0x22 || b == 0x27 {
                quote = b
            } else if b == 0x3E {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func parseTag(
        in bytes: UnsafeBufferPointer<UInt8>,
        start: Int,
        end: Int
    ) -> (lowerName: String, isClosing: Bool, isSelfClosing: Bool)? {
        guard end - start >= 2 else { return nil }
        var p = start + 1
        let first = bytes[p]
        if first == 0x21 || first == 0x3F { return nil } // '!' or '?'
        let isClosing = first == 0x2F // '/'
        if isClosing { p += 1 }
        let isSelfClosing = !isClosing && bytes[end - 1] == 0x2F
        let nameStart = p
        while p < end {
            let b = bytes[p]
            if (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39)
                || b == 0x3A || b == 0x2D || b == 0x5F
            {
                p += 1
            } else {
                break
            }
        }
        let len = p - nameStart
        guard len > 0 else { return nil }
        var lowered: [UInt8] = []
        lowered.reserveCapacity(len)
        for k in nameStart..<p {
            let b = bytes[k]
            lowered.append((b >= 0x41 && b <= 0x5A) ? (b + 32) : b)
        }
        return (String(decoding: lowered, as: UTF8.self), isClosing, isSelfClosing)
    }

    private static func isSkippedTag(_ lower: String) -> Bool {
        lower == "head" || lower == "script" || lower == "style"
    }

    private static func findClosingTag(
        named lowerTag: String,
        in bytes: UnsafeBufferPointer<UInt8>,
        from start: Int
    ) -> Int? {
        let target = Array(lowerTag.utf8)
        let tLen = target.count
        let n = bytes.count
        var i = start
        while i + 2 + tLen < n {
            if bytes[i] == 0x3C && bytes[i + 1] == 0x2F {
                let nameStart = i + 2
                var matched = true
                for k in 0..<tLen {
                    let b = bytes[nameStart + k]
                    let lower = (b >= 0x41 && b <= 0x5A) ? (b + 32) : b
                    if lower != target[k] { matched = false; break }
                }
                if matched {
                    let afterName = nameStart + tLen
                    let nextByte = bytes[afterName]
                    let isNameChar = (nextByte >= 0x41 && nextByte <= 0x5A)
                        || (nextByte >= 0x61 && nextByte <= 0x7A)
                        || (nextByte >= 0x30 && nextByte <= 0x39)
                    if !isNameChar {
                        var gt = afterName
                        while gt < n && bytes[gt] != 0x3E { gt += 1 }
                        if gt < n { return gt + 1 }
                        return nil
                    }
                }
            }
            i += 1
        }
        return nil
    }

    private static func decodeEntity(
        in bytes: UnsafeBufferPointer<UInt8>,
        ampersand: Int,
        limit: Int
    ) -> (UnicodeScalar, Int)? {
        let start = ampersand + 1
        let maxEnd = min(limit, start + 16)
        var semi = -1
        var p = start
        while p < maxEnd {
            let b = bytes[p]
            if b == 0x3B { // ';'
                if p > start { semi = p }
                break
            }
            let valid = (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
                || (b >= 0x30 && b <= 0x39) || b == 0x23
            if !valid { break }
            p += 1
        }
        guard semi > start else { return nil }

        if bytes[start] == 0x23 { // '#'
            var numStart = start + 1
            guard numStart < semi else { return nil }
            let radix: UInt32
            if bytes[numStart] == 0x78 || bytes[numStart] == 0x58 { // 'x' or 'X'
                radix = 16
                numStart += 1
            } else {
                radix = 10
            }
            guard numStart < semi else { return nil }
            var value: UInt32 = 0
            for k in numStart..<semi {
                let b = bytes[k]
                let digit: UInt32
                if b >= 0x30 && b <= 0x39 {
                    digit = UInt32(b - 0x30)
                } else if radix == 16 && b >= 0x41 && b <= 0x46 {
                    digit = UInt32(b - 0x41 + 10)
                } else if radix == 16 && b >= 0x61 && b <= 0x66 {
                    digit = UInt32(b - 0x61 + 10)
                } else {
                    return nil
                }
                if value > 0x10_FFFF { return nil }
                value = value * radix + digit
            }
            guard let scalar = UnicodeScalar(value) else { return nil }
            return (scalar, semi + 1)
        }

        let name = String(decoding: UnsafeBufferPointer(start: bytes.baseAddress!.advanced(by: start), count: semi - start), as: UTF8.self)
        guard let code = EpubHTML.namedEntities[name], let scalar = UnicodeScalar(code) else { return nil }
        return (scalar, semi + 1)
    }

    private static func isCollapsibleWhitespace(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0xA0, 0x2002...0x200A, 0x202F, 0x205F, 0x3000:
            return true
        default:
            return false
        }
    }
}
