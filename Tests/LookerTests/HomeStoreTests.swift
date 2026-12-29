// SPDX-License-Identifier: GPL-2.0-only
import CoreGraphics
import Foundation
import Testing

@testable import Looker

private func makeTempFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("looker-test-\(UUID().uuidString)", isDirectory: true)
}

private func writeTinyPDF(to url: URL) throws {
    var box = CGRect(x: 0, y: 0, width: 100, height: 100)
    guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    ctx.beginPDFPage(nil)
    ctx.endPDFPage()
    ctx.closePDF()
}

@MainActor
@Test func missingFolderStartsEmptyAndCreatesOnSave() throws {
    let folder = makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = HomeStore(folder: folder)
    #expect(store.sites.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: folder.path))

    let url = try #require(URL(string: "https://swift.org"))
    store.add(title: "Swift", url: url)
    #expect(FileManager.default.fileExists(atPath: store.fileURL.path))
}

@MainActor
@Test func addTwiceDoesNotDuplicate() throws {
    let folder = makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = HomeStore(folder: folder)
    let url = try #require(URL(string: "https://example.com"))
    store.add(title: "Example", url: url)
    store.add(title: "Example Again", url: url)
    #expect(store.sites.count == 1)
    #expect(store.sites[0].title == "Example")
}

@MainActor
@Test func renameRemoveAndReloadFromDisk() throws {
    let folder = makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let first = try #require(URL(string: "https://example.com"))
    let second = try #require(URL(string: "https://swift.org"))

    let store = HomeStore(folder: folder)
    store.add(title: "Example", url: first)
    store.add(title: "Swift", url: second)
    store.rename(id: store.sites[0].id, to: "Docs")
    store.remove(url: second)

    let reloaded = HomeStore(folder: folder)
    #expect(reloaded.sites.count == 1)
    #expect(reloaded.sites[0].title == "Docs")
    #expect(reloaded.sites[0].url == first)
}

@MainActor
@Test func oldHomeJsonFormatLoadsUnchanged() throws {
    let folder = makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    let id = UUID()
    let legacyJSON = """
    [
      {
        "id": "\(id.uuidString)",
        "title": "Swift",
        "url": "https://swift.org"
      }
    ]
    """
    try Data(legacyJSON.utf8).write(to: folder.appendingPathComponent("home.json"))

    let store = HomeStore(folder: folder)
    #expect(store.sites.count == 1)
    #expect(store.sites[0].id == id)
    #expect(store.sites[0].title == "Swift")
    #expect(store.sites[0].url.absoluteString == "https://swift.org")
    #expect(store.sites[0].bookmark == nil)
}

@MainActor
@Test func homeJsonWithFilesFollowsRenameAndDetectsMissing() async throws {
    let folder = makeTempFolder()
    let docs = makeTempFolder()
    defer {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: docs)
    }
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)

    let original = docs.appendingPathComponent("manual.pdf")
    try writeTinyPDF(to: original)

    let store = HomeStore(folder: folder)
    store.add(title: "Manual", url: original)
    #expect(store.sites.count == 1)
    #expect(store.sites[0].isFile)
    #expect(store.sites[0].bookmark != nil)

    // Thumbnail is generated off the main thread into Looker's own folder.
    let generated = await Thumbnails.generate(for: original, id: store.sites[0].id, in: folder)
    #expect(generated)
    #expect(FileManager.default.fileExists(atPath: store.thumbnailURL(for: store.sites[0].id).path))

    // Reload from disk, move/rename the file, and verify bookmark resolves it.
    let moved = docs.appendingPathComponent("manual-v2.pdf")
    try FileManager.default.moveItem(at: original, to: moved)

    let reloaded = HomeStore(folder: folder)
    let resolved = reloaded.resolveFile(for: reloaded.sites[0])
    #expect(resolved.map { SupportedFile.canonical($0.url) } == SupportedFile.canonical(moved))
    #expect(resolved?.movedFrom.map(SupportedFile.canonical) == SupportedFile.canonical(original))

    // Delete the file and verify resolveFile reports it missing.
    try FileManager.default.removeItem(at: moved)
    #expect(reloaded.resolveFile(for: reloaded.sites[0]) == nil)
}

@MainActor
@Test func damagedFileIsPreservedAndNeverOverwritten() throws {
    let folder = makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    let corrupt = Data("{not valid json".utf8)
    let fileURL = folder.appendingPathComponent("home.json")
    try corrupt.write(to: fileURL)

    let store = HomeStore(folder: folder)
    #expect(store.sites.isEmpty)
    #expect(try Data(contentsOf: store.damagedURL) == corrupt)

    let url = try #require(URL(string: "https://example.com"))
    store.add(title: "Example", url: url)
    #expect(try Data(contentsOf: store.damagedURL) == corrupt)
    #expect(HomeStore(folder: folder).sites.count == 1)
}

@MainActor
@Test func secondDamagedFileIsNumberedWithoutDeletingFirst() throws {
    let folder = makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    let firstCorrupt = Data("first-corrupt".utf8)
    let secondCorrupt = Data("second-corrupt".utf8)
    let fileURL = folder.appendingPathComponent("home.json")

    try firstCorrupt.write(to: fileURL)
    let firstStore = HomeStore(folder: folder)
    #expect(firstStore.sites.isEmpty)

    try secondCorrupt.write(to: fileURL)
    let secondStore = HomeStore(folder: folder)
    #expect(secondStore.sites.isEmpty)

    let secondDamaged = folder.appendingPathComponent("home.json.damaged.2")
    #expect(try Data(contentsOf: firstStore.damagedURL) == firstCorrupt)
    #expect(try Data(contentsOf: secondDamaged) == secondCorrupt)
}
