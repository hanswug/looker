// SPDX-License-Identifier: GPL-2.0-only
import Foundation

/// Pure HTML/XHTML utilities for EPUB chapters: encoding detection, XHTML-to-HTML fallback,
/// plain-text extraction for search, and relative archive path resolution.
enum EpubHTML {
    private static let xmlBuiltins: Set<String> = ["amp", "lt", "gt", "quot", "apos"]

    private static let htmlVoidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input",
        "link", "meta", "param", "source", "track", "wbr",
    ]

    // MARK: - Path Resolution

    /// Resolves `href` relative to `basePath` inside the archive, handling `./`, `../`, percent escapes, and `#fragment`.
    static func resolvePath(_ href: String, relativeTo basePath: String) -> (path: String, fragment: String?) {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPath: String
        let fragment: String?
        if let hash = trimmed.firstIndex(of: "#") {
            rawPath = String(trimmed[..<hash])
            let rawFrag = String(trimmed[trimmed.index(after: hash)...])
            fragment = rawFrag.isEmpty ? nil : (rawFrag.removingPercentEncoding ?? rawFrag)
        } else {
            rawPath = trimmed
            fragment = nil
        }

        // Strip query string if any.
        let pathOnly = rawPath.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? rawPath
        if pathOnly.isEmpty {
            return (normalizeSegments(basePath.split(separator: "/").map(String.init)), fragment)
        }

        let decodedPath = pathOnly.removingPercentEncoding ?? pathOnly
        let combined: [String]
        if decodedPath.hasPrefix("/") {
            combined = decodedPath.split(separator: "/").map(String.init)
        } else {
            var baseSegments = basePath.split(separator: "/").map(String.init)
            if !baseSegments.isEmpty && !basePath.hasSuffix("/") {
                baseSegments.removeLast()
            }
            combined = baseSegments + decodedPath.split(separator: "/").map(String.init)
        }
        return (normalizeSegments(combined), fragment)
    }

    private static func normalizeSegments(_ segments: [String]) -> String {
        var out: [String] = []
        for seg in segments {
            if seg.isEmpty || seg == "." { continue }
            if seg == ".." {
                if !out.isEmpty { out.removeLast() }
            } else {
                out.append(seg)
            }
        }
        return out.joined(separator: "/")
    }

    // MARK: - Encoding Detection

    static func decodeText(_ data: Data) -> String {
        guard !data.isEmpty else { return "" }
        let bytes = [UInt8](data.prefix(4))

        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            return String(decoding: data.dropFirst(3), as: UTF8.self)
        }
        if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xFE {
            if let s = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) { return s }
        }
        if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
            if let s = String(data: data.dropFirst(2), encoding: .utf16BigEndian) { return s }
        }
        // BOM-less UTF-16 starting with '<'.
        if bytes.count >= 4, bytes[0] == 0x3C, bytes[1] == 0x00, bytes[3] == 0x00 {
            if let s = String(data: data, encoding: .utf16LittleEndian) { return s }
        }
        if bytes.count >= 4, bytes[0] == 0x00, bytes[1] == 0x3C, bytes[2] == 0x00 {
            if let s = String(data: data, encoding: .utf16BigEndian) { return s }
        }

        if let declared = declaredEncoding(in: data), let decoded = String(data: data, encoding: declared) {
            return decoded
        }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let win = String(data: data, encoding: .windowsCP1252) { return win }
        if let latin1 = String(data: data, encoding: .isoLatin1) { return latin1 }
        return String(decoding: data, as: UTF8.self)
    }

    static func declaredEncoding(in data: Data) -> String.Encoding? {
        let head = String(decoding: data.prefix(1024), as: UTF8.self)
        let patterns = [
            #"<\?xml[^>]*encoding\s*=\s*["']([^"']+)["']"#,
            #"<meta[^>]*charset\s*=\s*["']?\s*([A-Za-z0-9._-]+)"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
               let match = regex.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)),
               let range = Range(match.range(at: 1), in: head)
            {
                if let enc = stringEncoding(named: String(head[range])) {
                    return enc
                }
            }
        }
        return nil
    }

    private static func stringEncoding(named name: String) -> String.Encoding? {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "utf-8", "utf8": .utf8
        case "utf-16", "utf16": .utf16
        case "utf-16le", "utf16le": .utf16LittleEndian
        case "utf-16be", "utf16be": .utf16BigEndian
        case "iso-8859-1", "iso_8859-1", "latin1", "latin-1": .isoLatin1
        case "windows-1252", "cp1252", "win-1252": .windowsCP1252
        case "us-ascii", "ascii": .ascii
        case "macintosh", "macroman": .macOSRoman
        default: nil
        }
    }

    // MARK: - Chapter Preparation (XHTML -> HTML Fallback)

    /// Prepares a chapter for WKWebView: normalizes encoding to UTF-8, turns named HTML entities into
    /// numeric XML entities, and falls back to `text/html` with expanded self-closing non-void tags
    /// when the document is not well-formed XML.
    static func prepareChapter(_ data: Data) -> (data: Data, mimeType: String) {
        var text = decodeText(data)
        text = normalizeDeclaredEncodingToUTF8(text)
        text = replaceNamedEntitiesForXML(text)

        let xhtmlData = Data(text.utf8)
        if isWellFormedXML(xhtmlData) {
            return (xhtmlData, "application/xhtml+xml")
        }

        let html = expandSelfClosingNonVoidTags(stripXMLDeclaration(text))
        return (Data(html.utf8), "text/html")
    }

    static func replaceNamedEntitiesForXML(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        out.reserveCapacity(text.count)
        var i = text.startIndex
        while i < text.endIndex {
            let ch = text[i]
            if ch == "&" {
                if let semi = findEntityEnd(in: text, from: text.index(after: i)) {
                    let name = String(text[text.index(after: i)..<semi])
                    if !xmlBuiltins.contains(name), let code = namedEntities[name] {
                        out.append("&#\(code);")
                        i = text.index(after: semi)
                        continue
                    }
                }
            }
            out.append(ch)
            i = text.index(after: i)
        }
        return out
    }

    private static func normalizeDeclaredEncodingToUTF8(_ text: String) -> String {
        var result = text
        if let regex = try? NSRegularExpression(
            pattern: #"(<\?xml[^>]*encoding\s*=\s*["'])([^"']+)(["'])"#, options: .caseInsensitive)
        {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1UTF-8$3")
        }
        if let regex = try? NSRegularExpression(
            pattern: #"(<meta[^>]*charset\s*=\s*["']?)([A-Za-z0-9._-]+)"#, options: .caseInsensitive)
        {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1utf-8")
        }
        return result
    }

    private static func stripXMLDeclaration(_ text: String) -> String {
        let trimmed = text.drop(while: { $0 == "\u{FEFF}" || $0.isWhitespace })
        guard trimmed.hasPrefix("<?xml"), let end = trimmed.range(of: "?>") else { return text }
        return String(trimmed[end.upperBound...])
    }

    private static func isWellFormedXML(_ data: Data) -> Bool {
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        return parser.parse()
    }

    /// Expands `<title/>`, `<a id="x"/>`, `<div/>`, `<script/>` etc. into `<tag ...></tag>` for HTML5 parsing,
    /// leaving void HTML elements and elements inside `<svg>` / `<math>` untouched.
    static func expandSelfClosingNonVoidTags(_ html: String) -> String {
        var out = ""
        out.reserveCapacity(html.count + 64)
        var i = html.startIndex
        var foreignDepth = 0

        while i < html.endIndex {
            if html[i] == "<" {
                if html[i...].hasPrefix("<!--"), let close = html.range(of: "-->", range: i..<html.endIndex) {
                    out.append(contentsOf: html[i..<close.upperBound])
                    i = close.upperBound
                    continue
                }
                if let tagEnd = findTagEnd(in: html, from: i) {
                    let raw = String(html[i...tagEnd])
                    if let info = parseTagHeader(raw) {
                        let lower = info.name.lowercased()
                        if lower == "svg" || lower == "math" {
                            if info.isClosing {
                                foreignDepth = max(0, foreignDepth - 1)
                            } else if !info.isSelfClosing {
                                foreignDepth += 1
                            }
                        }
                        if info.isSelfClosing, !info.isClosing, foreignDepth == 0, !htmlVoidTags.contains(lower) {
                            let withoutSlash = raw.dropLast(2)
                            out.append(contentsOf: withoutSlash)
                            out.append("></")
                            out.append(info.name)
                            out.append(">")
                            i = html.index(after: tagEnd)
                            continue
                        }
                    }
                    out.append(raw)
                    i = html.index(after: tagEnd)
                    continue
                }
            }
            out.append(html[i])
            i = html.index(after: i)
        }
        return out
    }

    // MARK: - Plain Text Extraction

    /// Extracts searchable plain text: drops head/script/style, turns block tags & br into a space,
    /// inline tags into nothing, decodes entities, and collapses whitespace.
    static func plainText(from data: Data) -> String {
        EpubPlainText.extract(from: data)
    }

    static func plainText(from markup: String) -> String {
        EpubPlainText.extract(from: markup)
    }

    private static func findEntityEnd<S: StringProtocol>(in text: S, from start: S.Index) -> S.Index? {
        var cursor = start
        var steps = 0
        while cursor < text.endIndex && steps < 16 {
            let ch = text[cursor]
            if ch == ";" { return cursor > start ? cursor : nil }
            if !(ch.isASCII && (ch.isLetter || ch.isNumber || ch == "#")) { return nil }
            cursor = text.index(after: cursor)
            steps += 1
        }
        return nil
    }

    private static let maxTagLength = 65_536

    private static func findTagEnd(in text: String, from openBracket: String.Index) -> String.Index? {
        var i = text.index(after: openBracket)
        var quote: Character?
        var scanned = 0
        while i < text.endIndex && scanned < maxTagLength {
            let ch = text[i]
            if let q = quote {
                if ch == q { quote = nil }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == ">" {
                return i
            }
            i = text.index(after: i)
            scanned += 1
        }
        return nil
    }

    private static func parseTagHeader(_ raw: String) -> (name: String, isClosing: Bool, isSelfClosing: Bool)? {
        guard raw.count >= 3, raw.first == "<", raw.last == ">" else { return nil }
        var inner = raw.dropFirst().dropLast()
        if inner.first == "!" || inner.first == "?" { return nil }
        let isClosing = inner.first == "/"
        if isClosing { inner = inner.dropFirst() }
        let isSelfClosing = !isClosing && inner.last == "/"
        let name = inner.prefix(while: { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ":" || $0 == "-" || $0 == "_") })
        guard !name.isEmpty else { return nil }
        return (String(name), isClosing, isSelfClosing)
    }

    // Named HTML entities commonly found in EPUB books (plus the 5 XML built-ins for plainText).
    static let namedEntities: [String: UInt32] = [
        "amp": 38, "lt": 60, "gt": 62, "quot": 34, "apos": 39,
        "nbsp": 160, "iexcl": 161, "cent": 162, "pound": 163, "curren": 164, "yen": 165,
        "brvbar": 166, "sect": 167, "uml": 168, "copy": 169, "ordf": 170, "laquo": 171,
        "not": 172, "shy": 173, "reg": 174, "macr": 175, "deg": 176, "plusmn": 177,
        "sup2": 178, "sup3": 179, "acute": 180, "micro": 181, "para": 182, "middot": 183,
        "cedil": 184, "sup1": 185, "ordm": 186, "raquo": 187, "frac14": 188, "frac12": 189,
        "frac34": 190, "iquest": 191,
        "Agrave": 192, "Aacute": 193, "Acirc": 194, "Atilde": 195, "Auml": 196, "Aring": 197,
        "AElig": 198, "Ccedil": 199, "Egrave": 200, "Eacute": 201, "Ecirc": 202, "Euml": 203,
        "Igrave": 204, "Iacute": 205, "Icirc": 206, "Iuml": 207, "ETH": 208, "Ntilde": 209,
        "Ograve": 210, "Oacute": 211, "Ocirc": 212, "Otilde": 213, "Ouml": 214, "times": 215,
        "Oslash": 216, "Ugrave": 217, "Uacute": 218, "Ucirc": 219, "Uuml": 220, "Yacute": 221,
        "THORN": 222, "szlig": 223,
        "agrave": 224, "aacute": 225, "acirc": 226, "atilde": 227, "auml": 228, "aring": 229,
        "aelig": 230, "ccedil": 231, "egrave": 232, "eacute": 233, "ecirc": 234, "euml": 235,
        "igrave": 236, "iacute": 237, "icirc": 238, "iuml": 239, "eth": 240, "ntilde": 241,
        "ograve": 242, "oacute": 243, "ocirc": 244, "otilde": 245, "ouml": 246, "divide": 247,
        "oslash": 248, "ugrave": 249, "uacute": 250, "ucirc": 251, "uuml": 252, "yacute": 253,
        "thorn": 254, "yuml": 255,
        "OElig": 338, "oelig": 339, "Scaron": 352, "scaron": 353, "Yuml": 376,
        "circ": 710, "tilde": 732,
        "ensp": 8194, "emsp": 8195, "thinsp": 8201, "zwnj": 8204, "zwj": 8205,
        "ndash": 8211, "mdash": 8212, "lsquo": 8216, "rsquo": 8217, "sbquo": 8218,
        "ldquo": 8220, "rdquo": 8221, "bdquo": 8222, "dagger": 8224, "Dagger": 8225,
        "bull": 8226, "hellip": 8230, "permil": 8240, "prime": 8242, "Prime": 8243,
        "lsaquo": 8249, "rsaquo": 8250, "oline": 8254, "frasl": 8260, "euro": 8364,
        "trade": 8482, "larr": 8592, "uarr": 8593, "rarr": 8594, "darr": 8595, "harr": 8596,
        "minus": 8722, "lowast": 8727, "radic": 8730, "infin": 8734, "asymp": 8776,
        "ne": 8800, "le": 8804, "ge": 8805, "loz": 9674,
        "Alpha": 913, "Beta": 914, "Gamma": 915, "Delta": 916, "Epsilon": 917, "Theta": 920,
        "Lambda": 923, "Pi": 928, "Sigma": 931, "Phi": 934, "Psi": 936, "Omega": 937,
        "alpha": 945, "beta": 946, "gamma": 947, "delta": 948, "epsilon": 949, "theta": 952,
        "lambda": 955, "mu": 956, "pi": 960, "sigma": 963, "tau": 964, "phi": 966,
        "psi": 968, "omega": 969,
    ]
}

/// Pure chapter search helper: finds the next chapter containing `query` (ignoring case and accents),
/// wrapping once around the book.
enum EpubSearch {
    /// Normalizes a query the same way `plainText` and the in-page DOM search do:
    /// collapses whitespace runs (including NBSP) to a single space and trims ends.
    static func normalizedQuery(_ query: String) -> String {
        query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func nextMatchingChapter(
        query: String,
        texts: [String],
        fromIndex: Int,
        backwards: Bool,
        includeStart: Bool = true
    ) -> Int? {
        let needle = normalizedQuery(query)
        guard !needle.isEmpty, !texts.isEmpty else { return nil }
        let count = texts.count
        let start = max(0, min(fromIndex, count - 1))
        let step = backwards ? -1 : 1
        let maxOffset = includeStart ? count : max(0, count - 1)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

        guard maxOffset > 0 else { return nil }
        for offset in 1...maxOffset {
            let candidate = ((start + offset * step) % count + count) % count
            if texts[candidate].range(of: needle, options: options) != nil {
                return candidate
            }
        }
        return nil
    }
}
