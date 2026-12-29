// SPDX-License-Identifier: GPL-2.0-only
import Foundation
import Observation

struct HomeSite: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var title: String
    var url: URL
    var bookmark: Data?

    var isFile: Bool { url.isFileURL }

    init(id: UUID = UUID(), title: String, url: URL, bookmark: Data? = nil) {
        self.id = id
        self.title = title
        self.url = url
        self.bookmark = bookmark
    }
}

/// Persists his homepage sites and files as readable JSON. Never overwrites a file it could not read.
@MainActor
@Observable
final class HomeStore {
    private(set) var sites: [HomeSite] = []
    private(set) var thumbnailVersion = 0
    let folder: URL
    private var canWrite = true

    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Looker", isDirectory: true)
    }

    var fileURL: URL { folder.appendingPathComponent("home.json") }
    var damagedURL: URL { folder.appendingPathComponent("home.json.damaged") }

    init(folder: URL = HomeStore.defaultFolder) {
        self.folder = folder
        load()
    }

    func thumbnailURL(for id: UUID) -> URL {
        Thumbnails.url(for: id, in: folder)
    }

    func contains(url: URL) -> Bool {
        let target = normalized(url)
        return sites.contains { normalized($0.url) == target }
    }

    func add(title: String, url: URL) {
        let cleanURL = normalized(url)
        guard !contains(url: cleanURL) else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = cleanURL.isFileURL ? cleanURL.lastPathComponent : (cleanURL.host ?? cleanURL.absoluteString)
        let name = cleanTitle.isEmpty ? fallback : cleanTitle
        let bookmark = cleanURL.isFileURL
            ? (try? cleanURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
            : nil
        let site = HomeSite(title: name, url: cleanURL, bookmark: bookmark)
        sites.append(site)
        save()
        if cleanURL.isFileURL {
            generateThumbnail(for: cleanURL, id: site.id)
        }
    }

    func remove(url: URL) {
        let target = normalized(url)
        let removed = sites.filter { normalized($0.url) == target }
        guard !removed.isEmpty else { return }
        sites.removeAll { normalized($0.url) == target }
        for site in removed { Thumbnails.remove(for: site.id, in: folder) }
        save()
    }

    func remove(id: UUID) {
        let before = sites.count
        sites.removeAll { $0.id == id }
        if sites.count != before {
            Thumbnails.remove(for: id, in: folder)
            save()
        }
    }

    func rename(id: UUID, to newTitle: String) {
        let clean = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = sites.firstIndex(where: { $0.id == id }) else { return }
        sites[index].title = clean
        save()
    }

    func toggle(title: String, url: URL) {
        if contains(url: url) {
            remove(url: url)
        } else {
            add(title: title, url: url)
        }
    }

    /// Resolves a starred file only when he opens it, following moves and renames via bookmark data.
    /// Returns the resolved URL and, if it moved, the previous URL so reading place can follow.
    func resolveFile(for site: HomeSite) -> (url: URL, movedFrom: URL?)? {
        guard site.isFile else { return (site.url, nil) }
        var resolved: URL?
        var movedFrom: URL?
        if let bookmark = site.bookmark {
            var isStale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmark, options: [.withoutUI],
                relativeTo: nil, bookmarkDataIsStale: &isStale
            ), FileManager.default.fileExists(atPath: url.path) {
                resolved = url
                let newCanon = normalized(url)
                let oldCanon = normalized(site.url)
                if newCanon != oldCanon {
                    movedFrom = oldCanon
                }
                if isStale || newCanon != oldCanon,
                   let index = sites.firstIndex(where: { $0.id == site.id }) {
                    sites[index].url = newCanon
                    sites[index].bookmark = try? url.bookmarkData(
                        options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
                    save()
                }
            }
        }
        if resolved == nil, FileManager.default.fileExists(atPath: site.url.path) {
            resolved = site.url
        }
        guard let resolved else { return nil }
        if !FileManager.default.fileExists(atPath: thumbnailURL(for: site.id).path) {
            generateThumbnail(for: resolved, id: site.id)
        }
        return (resolved, movedFrom)
    }

    private func generateThumbnail(for fileURL: URL, id: UUID) {
        let folder = self.folder
        Task { @MainActor [weak self] in
            if await Thumbnails.generate(for: fileURL, id: id, in: folder) {
                self?.thumbnailVersion += 1
            }
        }
    }

    private func normalized(_ url: URL) -> URL {
        url.isFileURL ? SupportedFile.canonical(url) : url
    }

    private func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            sites = []
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            sites = try JSONDecoder().decode([HomeSite].self, from: data)
        } catch {
            // Preserve unreadable data beside home.json; refuse to overwrite if moving fails.
            sites = []
            do {
                try fm.moveItem(at: fileURL, to: nextDamagedURL())
            } catch {
                canWrite = false
            }
        }
    }

    private func nextDamagedURL() -> URL {
        let fm = FileManager.default
        if !fm.fileExists(atPath: damagedURL.path) { return damagedURL }
        var n = 2
        while true {
            let candidate = folder.appendingPathComponent("home.json.damaged.\(n)")
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }

    private func save() {
        guard canWrite else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(sites)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Best-effort persistence; nothing sensitive is logged.
        }
    }
}
