// SPDX-License-Identifier: GPL-2.0-only
import Foundation

/// Parsed EPUB metadata, manifest, spine, table of contents, and cover locator.
final class EpubBook: Sendable {
    struct ManifestItem: Sendable, Equatable {
        let id: String
        let href: String
        let mediaType: String
        let properties: Set<String>
    }

    struct SpineItem: Sendable, Equatable {
        let idref: String
        let href: String
        let mediaType: String
        let linear: Bool
    }

    struct TocItem: Sendable, Equatable {
        let title: String
        let spineIndex: Int?
        let fragment: String?
        let children: [TocItem]
    }

    let archive: EpubArchive
    let title: String
    let authors: [String]
    let language: String?
    let manifest: [String: ManifestItem]
    let spine: [SpineItem]
    let linearSpineIndices: [Int]
    let coverPath: String?
    let contents: [TocItem]
    let encryptedFontPaths: Set<String>

    private let spineIndexByPath: [String: Int]
    private let spineIndexByLowerPath: [String: Int]
    private let manifestByPath: [String: ManifestItem]
    private let manifestByLowerPath: [String: ManifestItem]
    private let encryptedFontLowerPaths: Set<String>
    private let titlesBySpineIndex: [Int: String]

    convenience init(url: URL) throws {
        let archive = try EpubArchive(url: url)
        try self.init(archive: archive, fallbackTitle: url.deletingPathExtension().lastPathComponent)
    }

    convenience init(data: Data, fallbackTitle: String = "Book") throws {
        let archive = try EpubArchive(data: data)
        try self.init(archive: archive, fallbackTitle: fallbackTitle)
    }

    init(archive: EpubArchive, fallbackTitle: String = "Book") throws {
        self.archive = archive

        guard let containerEntry = archive.entry(named: "META-INF/container.xml") else {
            throw EpubError.notABook
        }
        let containerData = try archive.read(containerEntry)
        guard let opfRawPath = EpubParsers.parseRootfilePath(from: containerData) else {
            throw EpubError.notABook
        }
        let opfPath = EpubHTML.resolvePath(opfRawPath, relativeTo: "").path
        guard let opfEntry = archive.entry(named: opfPath) else {
            throw EpubError.notABook
        }
        let opfData = try archive.read(opfEntry)
        guard let opf = EpubParsers.parseOPF(data: opfData, opfPath: opfPath) else {
            throw EpubError.notABook
        }

        var manifestMap: [String: ManifestItem] = [:]
        var byPath: [String: ManifestItem] = [:]
        var byLower: [String: ManifestItem] = [:]
        for item in opf.manifestItems {
            manifestMap[item.id] = item
            if byPath[item.href] == nil { byPath[item.href] = item }
            let lower = item.href.lowercased()
            if byLower[lower] == nil { byLower[lower] = item }
        }

        var spineList: [SpineItem] = []
        var spineByPath: [String: Int] = [:]
        var spineByLower: [String: Int] = [:]
        for ref in opf.spineRefs {
            guard let item = manifestMap[ref.idref] else { continue }
            let idx = spineList.count
            spineList.append(SpineItem(
                idref: ref.idref,
                href: item.href,
                mediaType: item.mediaType,
                linear: ref.linear
            ))
            if spineByPath[item.href] == nil { spineByPath[item.href] = idx }
            let lower = item.href.lowercased()
            if spineByLower[lower] == nil { spineByLower[lower] = idx }
        }
        guard !spineList.isEmpty else { throw EpubError.notABook }

        // Check encryption.xml: reject copy-protected spine items, skip encrypted fonts.
        var skippedFonts: Set<String> = []
        var skippedFontsLower: Set<String> = []
        if let encEntry = archive.entry(named: "META-INF/encryption.xml"),
           let encData = try? archive.read(encEntry)
        {
            let encryptedURIs = EpubParsers.parseEncryptedURIs(from: encData)
            for uri in encryptedURIs {
                let resolved = EpubHTML.resolvePath(uri, relativeTo: "").path
                let lower = resolved.lowercased()
                if spineByPath[resolved] != nil || spineByLower[lower] != nil {
                    throw EpubError.copyProtected
                }
                let mediaType = (byPath[resolved] ?? byLower[lower])?.mediaType ?? ""
                if Self.isFontResource(path: resolved, mediaType: mediaType) {
                    skippedFonts.insert(resolved)
                    skippedFontsLower.insert(lower)
                }
            }
        }

        self.manifest = manifestMap
        self.manifestByPath = byPath
        self.manifestByLowerPath = byLower
        self.spine = spineList
        self.spineIndexByPath = spineByPath
        self.spineIndexByLowerPath = spineByLower
        self.linearSpineIndices = spineList.enumerated().compactMap { $0.element.linear ? $0.offset : nil }
        self.encryptedFontPaths = skippedFonts
        self.encryptedFontLowerPaths = skippedFontsLower

        let cleanTitle = opf.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.title = cleanTitle.isEmpty ? fallbackTitle : cleanTitle
        self.authors = opf.authors
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.language = opf.language?.trimmingCharacters(in: .whitespacesAndNewlines)

        self.coverPath = Self.resolveCoverPath(
            opf: opf,
            opfPath: opfPath,
            manifest: manifestMap,
            manifestByPath: byPath,
            manifestByLower: byLower,
            spine: spineList,
            archive: archive
        )

        let lookupSpine: (String) -> Int? = { path in
            if let idx = spineByPath[path] { return idx }
            if let decoded = path.removingPercentEncoding, let idx = spineByPath[decoded] { return idx }
            if let idx = spineByLower[path.lowercased()] { return idx }
            if let decoded = path.removingPercentEncoding, let idx = spineByLower[decoded.lowercased()] { return idx }
            return nil
        }

        let resolvedContents = Self.resolveContents(
            opf: opf,
            manifest: manifestMap,
            spine: spineList,
            archive: archive,
            lookupSpine: lookupSpine
        )
        self.contents = resolvedContents

        var titleMap: [Int: String] = [:]
        Self.collectSpineTitles(from: resolvedContents, into: &titleMap)
        self.titlesBySpineIndex = titleMap
    }

    // MARK: - Queries

    func plainText(ofSpineItem index: Int) -> String {
        guard spine.indices.contains(index) else { return "" }
        guard let data = try? archive.read(path: spine[index].href) else { return "" }
        return EpubHTML.plainText(from: data)
    }

    func coverImageData() -> Data? {
        guard let coverPath else { return nil }
        return try? archive.read(path: coverPath)
    }

    func spineIndex(forPath path: String) -> Int? {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if let idx = spineIndexByPath[trimmed] { return idx }
        if let decoded = trimmed.removingPercentEncoding, let idx = spineIndexByPath[decoded] { return idx }
        if let idx = spineIndexByLowerPath[trimmed.lowercased()] { return idx }
        if let decoded = trimmed.removingPercentEncoding, let idx = spineIndexByLowerPath[decoded.lowercased()] {
            return idx
        }
        return nil
    }

    func manifestItem(forPath path: String) -> ManifestItem? {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if let item = manifestByPath[trimmed] { return item }
        if let decoded = trimmed.removingPercentEncoding, let item = manifestByPath[decoded] { return item }
        if let item = manifestByLowerPath[trimmed.lowercased()] { return item }
        if let decoded = trimmed.removingPercentEncoding, let item = manifestByLowerPath[decoded.lowercased()] {
            return item
        }
        return nil
    }

    func isEncryptedFont(path: String) -> Bool {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if encryptedFontPaths.contains(trimmed) { return true }
        if encryptedFontLowerPaths.contains(trimmed.lowercased()) { return true }
        if let decoded = trimmed.removingPercentEncoding {
            if encryptedFontPaths.contains(decoded) || encryptedFontLowerPaths.contains(decoded.lowercased()) {
                return true
            }
        }
        return false
    }

    func linearPosition(ofSpineIndex index: Int) -> Int? {
        linearSpineIndices.firstIndex(of: index)
    }

    func nextLinearSpineIndex(after index: Int) -> Int? {
        linearSpineIndices.first(where: { $0 > index })
    }

    func previousLinearSpineIndex(before index: Int) -> Int? {
        linearSpineIndices.last(where: { $0 < index })
    }

    func chapterTitle(forSpineIndex index: Int) -> String {
        if let titled = explicitChapterTitle(forSpineIndex: index) { return titled }
        if let pos = linearPosition(ofSpineIndex: index) {
            return "Chapter \(pos + 1)"
        }
        return "Chapter \(index + 1)"
    }

    func explicitChapterTitle(forSpineIndex index: Int) -> String? {
        guard let titled = titlesBySpineIndex[index], !titled.isEmpty else { return nil }
        return titled
    }

    // MARK: - Cover & Contents Resolution

    private static func isFontResource(path: String, mediaType: String) -> Bool {
        let mt = mediaType.lowercased()
        if mt.hasPrefix("font/") || mt.contains("font") || mt.contains("opentype") || mt.contains("truetype") {
            return true
        }
        let ext = (path as NSString).pathExtension.lowercased()
        return ["ttf", "otf", "woff", "woff2", "eot"].contains(ext)
    }

    private static func resolveCoverPath(
        opf: EpubParsers.OPFData,
        opfPath: String,
        manifest: [String: ManifestItem],
        manifestByPath: [String: ManifestItem],
        manifestByLower: [String: ManifestItem],
        spine: [SpineItem],
        archive: EpubArchive
    ) -> String? {
        if let coverItem = opf.manifestItems.first(where: { $0.properties.contains("cover-image") }),
           archive.entry(named: coverItem.href) != nil
        {
            return coverItem.href
        }

        if let coverMeta = opf.coverMeta?.trimmingCharacters(in: .whitespacesAndNewlines), !coverMeta.isEmpty {
            if let byID = manifest[coverMeta], archive.entry(named: byID.href) != nil {
                return byID.href
            }
            let resolved = EpubHTML.resolvePath(coverMeta, relativeTo: opfPath).path
            if let byHref = manifestByPath[resolved] ?? manifestByLower[resolved.lowercased()],
               archive.entry(named: byHref.href) != nil
            {
                return byHref.href
            }
            if let entry = archive.entry(named: resolved) { return entry.name }
            if let entry = archive.entry(named: coverMeta) { return entry.name }
        }

        if let firstSpine = spine.first,
           let data = try? archive.read(path: firstSpine.href),
           let imgHref = EpubParsers.firstImageHref(in: data)
        {
            let resolved = EpubHTML.resolvePath(imgHref, relativeTo: firstSpine.href).path
            if let entry = archive.entry(named: resolved) { return entry.name }
        }
        return nil
    }

    private static func resolveContents(
        opf: EpubParsers.OPFData,
        manifest: [String: ManifestItem],
        spine: [SpineItem],
        archive: EpubArchive,
        lookupSpine: @escaping (String) -> Int?
    ) -> [TocItem] {
        if let navItem = opf.manifestItems.first(where: { $0.properties.contains("nav") }),
           let navData = try? archive.read(path: navItem.href)
        {
            let items = EpubParsers.parseNav(data: navData, navPath: navItem.href, lookupSpine: lookupSpine)
            if !items.isEmpty { return items }
        }

        let ncxItem = opf.spineTocID.flatMap { manifest[$0] }
            ?? opf.manifestItems.first(where: { $0.mediaType.lowercased() == "application/x-dtbncx+xml" })
        if let ncxItem, let ncxData = try? archive.read(path: ncxItem.href) {
            let items = EpubParsers.parseNCX(data: ncxData, ncxPath: ncxItem.href, lookupSpine: lookupSpine)
            if !items.isEmpty { return items }
        }

        let indices = spine.enumerated().compactMap { $0.element.linear ? $0.offset : nil }
        let chosen = indices.isEmpty ? Array(spine.indices) : indices
        return chosen.enumerated().map { pos, spineIndex in
            TocItem(title: "Chapter \(pos + 1)", spineIndex: spineIndex, fragment: nil, children: [])
        }
    }

    private static func collectSpineTitles(from items: [TocItem], into map: inout [Int: String]) {
        for item in items {
            if let idx = item.spineIndex, map[idx] == nil, !item.title.isEmpty {
                map[idx] = item.title
            }
            collectSpineTitles(from: item.children, into: &map)
        }
    }
}
