// SPDX-License-Identifier: GPL-2.0-only
import Foundation

/// XML parsers for EPUB container, encryption, OPF, cover image, EPUB 3 nav, and EPUB 2 NCX.
/// All parsers disable external entity resolution.
enum EpubParsers {
    struct OPFData {
        var title: String?
        var authors: [String] = []
        var language: String?
        var coverMeta: String?
        var manifestItems: [EpubBook.ManifestItem] = []
        var spineRefs: [(idref: String, linear: Bool)] = []
        var spineTocID: String?
    }

    static func parseRootfilePath(from data: Data) -> String? {
        ContainerParser.parseRootfilePath(from: data)
    }

    static func parseEncryptedURIs(from data: Data) -> [String] {
        EncryptionParser.parseEncryptedURIs(from: data)
    }

    static func parseOPF(data: Data, opfPath: String) -> OPFData? {
        OPFParser.parse(data: data, opfPath: opfPath)
    }

    static func firstImageHref(in data: Data) -> String? {
        FirstImageParser.firstImageHref(in: data)
    }

    static func parseNav(
        data: Data, navPath: String, lookupSpine: @escaping (String) -> Int?
    ) -> [EpubBook.TocItem] {
        NavParser.parse(data: data, navPath: navPath, lookupSpine: lookupSpine)
    }

    static func parseNCX(
        data: Data, ncxPath: String, lookupSpine: @escaping (String) -> Int?
    ) -> [EpubBook.TocItem] {
        NCXParser.parse(data: data, ncxPath: ncxPath, lookupSpine: lookupSpine)
    }
}

private func makeSafeXMLParser(data: Data, normalizeEntities: Bool = false) -> XMLParser {
    let payload: Data
    if normalizeEntities {
        let decoded = EpubHTML.decodeText(data)
        let normalized = EpubHTML.replaceNamedEntitiesForXML(decoded)
        payload = Data(normalized.utf8)
    } else {
        payload = data
    }
    let parser = XMLParser(data: payload)
    parser.shouldProcessNamespaces = true
    parser.shouldResolveExternalEntities = false
    parser.externalEntityResolvingPolicy = .never
    return parser
}

private func attr(_ attributes: [String: String], localName: String) -> String? {
    if let direct = attributes[localName] { return direct }
    let target = localName.lowercased()
    for (key, value) in attributes {
        let local = key.split(separator: ":").last.map(String.init) ?? key
        if local.lowercased() == target { return value }
    }
    return nil
}

private final class ContainerParser: NSObject, XMLParserDelegate {
    private var rootfilePath: String?

    static func parseRootfilePath(from data: Data) -> String? {
        let parser = makeSafeXMLParser(data: data)
        let delegate = ContainerParser()
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.rootfilePath
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        if rootfilePath == nil, elementName.lowercased() == "rootfile",
           let path = attr(attributeDict, localName: "full-path"), !path.isEmpty
        {
            rootfilePath = path
        }
    }
}

private final class EncryptionParser: NSObject, XMLParserDelegate {
    private var uris: [String] = []

    static func parseEncryptedURIs(from data: Data) -> [String] {
        let parser = makeSafeXMLParser(data: data)
        let delegate = EncryptionParser()
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.uris
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        if elementName.lowercased() == "cipherreference",
           let uri = attr(attributeDict, localName: "URI"), !uri.isEmpty
        {
            uris.append(uri)
        }
    }
}

private final class OPFParser: NSObject, XMLParserDelegate {
    private let opfPath: String
    private var data = EpubParsers.OPFData()
    private var inMetadata = false
    private var inManifest = false
    private var inSpine = false
    private var currentTextElement: String?
    private var buffer = ""

    private init(opfPath: String) {
        self.opfPath = opfPath
    }

    static func parse(data: Data, opfPath: String) -> EpubParsers.OPFData? {
        let parser = makeSafeXMLParser(data: data, normalizeEntities: true)
        let delegate = OPFParser(opfPath: opfPath)
        parser.delegate = delegate
        guard parser.parse() || !delegate.data.spineRefs.isEmpty else { return nil }
        return delegate.data
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        let name = elementName.lowercased()
        switch name {
        case "metadata":
            inMetadata = true
        case "manifest":
            inManifest = true
        case "spine":
            inSpine = true
            data.spineTocID = attr(attributeDict, localName: "toc")
        case "title", "creator", "language":
            guard inMetadata else { break }
            currentTextElement = name
            buffer = ""
        case "meta" where inMetadata:
            if attr(attributeDict, localName: "name")?.lowercased() == "cover",
               let content = attr(attributeDict, localName: "content")
            {
                data.coverMeta = content
            }
        case "item" where inManifest:
            if let id = attr(attributeDict, localName: "id"),
               let rawHref = attr(attributeDict, localName: "href")
            {
                let resolved = EpubHTML.resolvePath(rawHref, relativeTo: opfPath).path
                let mediaType = attr(attributeDict, localName: "media-type") ?? ""
                let props = Set(
                    (attr(attributeDict, localName: "properties") ?? "")
                        .split(whereSeparator: \.isWhitespace)
                        .map(String.init)
                )
                data.manifestItems.append(EpubBook.ManifestItem(
                    id: id, href: resolved, mediaType: mediaType, properties: props))
            }
        case "itemref" where inSpine:
            if let idref = attr(attributeDict, localName: "idref") {
                let linear = attr(attributeDict, localName: "linear")?.lowercased() != "no"
                data.spineRefs.append((idref, linear))
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentTextElement != nil { buffer.append(string) }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()
        switch name {
        case "metadata": inMetadata = false
        case "manifest": inManifest = false
        case "spine": inSpine = false
        default:
            if name == currentTextElement {
                let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    switch name {
                    case "title": if data.title == nil { data.title = text }
                    case "creator": data.authors.append(text)
                    case "language": if data.language == nil { data.language = text }
                    default: break
                    }
                }
                currentTextElement = nil
                buffer = ""
            }
        }
    }
}

private final class FirstImageParser: NSObject, XMLParserDelegate {
    private var found: String?

    static func firstImageHref(in data: Data) -> String? {
        let parser = makeSafeXMLParser(data: data, normalizeEntities: true)
        let delegate = FirstImageParser()
        parser.delegate = delegate
        _ = parser.parse()
        if let found = delegate.found { return found }

        // Regex fallback for non-XML HTML cover pages.
        let text = EpubHTML.decodeText(data)
        let patterns = [
            #"<img\b[^>]*\bsrc\s*=\s*["']([^"']+)["']"#,
            #"<image\b[^>]*\b(?:xlink:)?href\s*=\s*["']([^"']+)["']"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let range = Range(match.range(at: 1), in: text)
            {
                return String(text[range])
            }
        }
        return nil
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        guard found == nil else { return }
        let name = elementName.lowercased()
        if name == "img", let src = attr(attributeDict, localName: "src"), !src.isEmpty {
            found = src
            parser.abortParsing()
        } else if name == "image", let href = attr(attributeDict, localName: "href"), !href.isEmpty {
            found = href
            parser.abortParsing()
        }
    }
}

private final class NavParser: NSObject, XMLParserDelegate {
    private final class Builder {
        var title = ""
        var href: String?
        var children: [Builder] = []
    }

    private let navPath: String
    private let lookupSpine: (String) -> Int?
    private var tocNavDepth = 0
    private var foundTocNav = false
    private var stack: [Builder] = []
    private var roots: [Builder] = []
    private var labelDepth = 0

    private init(navPath: String, lookupSpine: @escaping (String) -> Int?) {
        self.navPath = navPath
        self.lookupSpine = lookupSpine
    }

    static func parse(data: Data, navPath: String, lookupSpine: @escaping (String) -> Int?) -> [EpubBook.TocItem] {
        let parser = makeSafeXMLParser(data: data, normalizeEntities: true)
        let delegate = NavParser(navPath: navPath, lookupSpine: lookupSpine)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.roots.compactMap { delegate.buildItem($0) }
    }

    private func buildItem(_ b: Builder) -> EpubBook.TocItem? {
        let title = b.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let children = b.children.compactMap { buildItem($0) }
        var spineIndex: Int?
        var fragment: String?
        if let href = b.href, !href.isEmpty {
            let resolved = EpubHTML.resolvePath(href, relativeTo: navPath)
            spineIndex = lookupSpine(resolved.path)
            fragment = resolved.fragment
        }
        if title.isEmpty && children.isEmpty { return nil }
        return EpubBook.TocItem(
            title: title.isEmpty ? "Section" : title,
            spineIndex: spineIndex,
            fragment: fragment,
            children: children
        )
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        let name = elementName.lowercased()
        if name == "nav" {
            if tocNavDepth > 0 {
                tocNavDepth += 1
            } else if !foundTocNav {
                let epubType = (attr(attributeDict, localName: "type") ?? "").lowercased()
                let role = (attr(attributeDict, localName: "role") ?? "").lowercased()
                let tokens = epubType.split(whereSeparator: \.isWhitespace).map(String.init)
                if tokens.contains("toc") || role == "doc-toc" {
                    tocNavDepth = 1
                    foundTocNav = true
                }
            }
            return
        }
        guard tocNavDepth > 0 else { return }

        if name == "li" {
            let node = Builder()
            if let parent = stack.last {
                parent.children.append(node)
            } else {
                roots.append(node)
            }
            stack.append(node)
        } else if (name == "a" || name == "span"), let current = stack.last, (labelDepth > 0 || current.title.isEmpty) {
            if name == "a", current.href == nil {
                current.href = attr(attributeDict, localName: "href")
            }
            labelDepth += 1
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if tocNavDepth > 0, labelDepth > 0, let current = stack.last {
            current.title.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()
        if name == "nav" && tocNavDepth > 0 {
            tocNavDepth -= 1
            return
        }
        guard tocNavDepth > 0 else { return }
        if (name == "a" || name == "span") && labelDepth > 0 {
            labelDepth -= 1
        } else if name == "li" && !stack.isEmpty {
            labelDepth = 0
            stack.removeLast()
        }
    }
}

private final class NCXParser: NSObject, XMLParserDelegate {
    private final class Builder {
        var title = ""
        var src: String?
        var children: [Builder] = []
    }

    private let ncxPath: String
    private let lookupSpine: (String) -> Int?
    private var inNavMap = false
    private var inLabelText = false
    private var stack: [Builder] = []
    private var roots: [Builder] = []

    private init(ncxPath: String, lookupSpine: @escaping (String) -> Int?) {
        self.ncxPath = ncxPath
        self.lookupSpine = lookupSpine
    }

    static func parse(data: Data, ncxPath: String, lookupSpine: @escaping (String) -> Int?) -> [EpubBook.TocItem] {
        let parser = makeSafeXMLParser(data: data, normalizeEntities: true)
        let delegate = NCXParser(ncxPath: ncxPath, lookupSpine: lookupSpine)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.roots.compactMap { delegate.buildItem($0) }
    }

    private func buildItem(_ b: Builder) -> EpubBook.TocItem? {
        let title = b.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let children = b.children.compactMap { buildItem($0) }
        var spineIndex: Int?
        var fragment: String?
        if let src = b.src, !src.isEmpty {
            let resolved = EpubHTML.resolvePath(src, relativeTo: ncxPath)
            spineIndex = lookupSpine(resolved.path)
            fragment = resolved.fragment
        }
        if title.isEmpty && children.isEmpty { return nil }
        return EpubBook.TocItem(
            title: title.isEmpty ? "Section" : title,
            spineIndex: spineIndex,
            fragment: fragment,
            children: children
        )
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        let name = elementName.lowercased()
        if name == "navmap" {
            inNavMap = true
            return
        }
        guard inNavMap else { return }

        switch name {
        case "navpoint":
            let node = Builder()
            if let parent = stack.last {
                parent.children.append(node)
            } else {
                roots.append(node)
            }
            stack.append(node)
        case "text":
            inLabelText = true
        case "content":
            if let current = stack.last, current.src == nil {
                current.src = attr(attributeDict, localName: "src")
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inNavMap, inLabelText, let current = stack.last {
            current.title.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()
        if name == "navmap" {
            inNavMap = false
            return
        }
        guard inNavMap else { return }
        switch name {
        case "text": inLabelText = false
        case "navpoint": if !stack.isEmpty { stack.removeLast() }
        default: break
        }
    }
}
