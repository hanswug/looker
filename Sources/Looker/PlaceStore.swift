// SPDX-License-Identifier: GPL-2.0-only
import Foundation

/// Saved reading place for a local file.
/// For PDFs: `pageIndex` is the 0-based page, `pointX`/`pointY` the top-left point in page space, `scaleFactor` the zoom.
/// For EPUBs: `pageIndex` is the spine index, `pointY` is the scroll fraction within the chapter (0...1), `scaleFactor` is `pageZoom`.
struct DocumentPlace: Codable, Equatable, Sendable {
    var path: String
    var pageIndex: Int
    var pointX: Double
    var pointY: Double
    var scaleFactor: Double
    var autoScales: Bool
    var updatedAt: Date
}

/// Remembers reading position and zoom per file across restarts (last 200 files).
@MainActor
final class PlaceStore {
    static let limit = 200

    let folder: URL
    private var entries: [DocumentPlace] = []
    private var canWrite = true

    var fileURL: URL { folder.appendingPathComponent("places.json") }
    var damagedURL: URL { folder.appendingPathComponent("places.json.damaged") }
    var count: Int { entries.count }

    init(folder: URL = HomeStore.defaultFolder) {
        self.folder = folder
        load()
    }

    func place(for url: URL) -> DocumentPlace? {
        let path = SupportedFile.canonical(url).path
        return entries.first { $0.path == path }
    }

    func save(_ place: DocumentPlace) {
        var updated = place
        updated.path = SupportedFile.canonical(URL(fileURLWithPath: place.path)).path
        entries.removeAll { $0.path == updated.path }
        entries.append(updated)
        if entries.count > Self.limit {
            entries.sort { $0.updatedAt < $1.updatedAt }
            entries.removeFirst(entries.count - Self.limit)
        }
        persist()
    }

    /// Moves a remembered place when a starred file is renamed or relocated.
    func move(from oldURL: URL, to newURL: URL) {
        let oldPath = SupportedFile.canonical(oldURL).path
        let newPath = SupportedFile.canonical(newURL).path
        guard oldPath != newPath, let index = entries.firstIndex(where: { $0.path == oldPath }) else { return }
        var moved = entries.remove(at: index)
        moved.path = newPath
        entries.removeAll { $0.path == newPath }
        entries.append(moved)
        persist()
    }

    private func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            entries = []
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            entries = try JSONDecoder().decode([DocumentPlace].self, from: data)
        } catch {
            entries = []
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
            let candidate = folder.appendingPathComponent("places.json.damaged.\(n)")
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }

    private func persist() {
        guard canWrite else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(entries)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Best-effort persistence; nothing sensitive is logged.
        }
    }
}
