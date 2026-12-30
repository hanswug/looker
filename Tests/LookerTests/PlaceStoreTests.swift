// SPDX-License-Identifier: GPL-2.0-only
import Foundation
import Testing

@testable import Looker

private func makeTempFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("looker-places-\(UUID().uuidString)", isDirectory: true)
}

@MainActor
@Test func placeIsSavedAndReloadedFromDisk() {
    let folder = makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let file = folder.appendingPathComponent("manual.pdf")
    let store = PlaceStore(folder: folder)
    let saved = DocumentPlace(
        path: file.path, pageIndex: 11, pointX: 12.5, pointY: 640.0,
        scaleFactor: 1.4, autoScales: false, updatedAt: Date(timeIntervalSince1970: 1000))
    store.save(saved)

    let reloaded = PlaceStore(folder: folder)
    let loaded = reloaded.place(for: file)
    #expect(loaded?.pageIndex == 11)
    #expect(loaded?.pointX == 12.5)
    #expect(loaded?.pointY == 640.0)
    #expect(loaded?.scaleFactor == 1.4)
    #expect(loaded?.autoScales == false)
}

@MainActor
@Test func placeStoreKeepsOnlyLast200Files() {
    let folder = makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = PlaceStore(folder: folder)
    for i in 0..<205 {
        let path = folder.appendingPathComponent("doc-\(i).pdf").path
        store.save(DocumentPlace(
            path: path, pageIndex: i, pointX: 0, pointY: 0,
            scaleFactor: 1.0, autoScales: true,
            updatedAt: Date(timeIntervalSince1970: Double(i))))
    }

    let reloaded = PlaceStore(folder: folder)
    #expect(reloaded.count == PlaceStore.limit)
    #expect(reloaded.place(for: folder.appendingPathComponent("doc-0.pdf")) == nil)
    #expect(reloaded.place(for: folder.appendingPathComponent("doc-4.pdf")) == nil)
    #expect(reloaded.place(for: folder.appendingPathComponent("doc-5.pdf"))?.pageIndex == 5)
    #expect(reloaded.place(for: folder.appendingPathComponent("doc-204.pdf"))?.pageIndex == 204)
}

@MainActor
@Test func damagedPlacesFileIsPreservedAndNumbered() throws {
    let folder = makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    let firstCorrupt = Data("bad-1".utf8)
    let secondCorrupt = Data("bad-2".utf8)
    let fileURL = folder.appendingPathComponent("places.json")

    try firstCorrupt.write(to: fileURL)
    let s1 = PlaceStore(folder: folder)
    #expect(s1.count == 0)

    try secondCorrupt.write(to: fileURL)
    let s2 = PlaceStore(folder: folder)
    #expect(s2.count == 0)

    #expect(try Data(contentsOf: s1.damagedURL) == firstCorrupt)
    #expect(try Data(contentsOf: folder.appendingPathComponent("places.json.damaged.2")) == secondCorrupt)
}

@MainActor
@Test func movingAFileMovesItsRememberedPlace() {
    let folder = makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let oldURL = folder.appendingPathComponent("old.pdf")
    let newURL = folder.appendingPathComponent("renamed.pdf")
    let store = PlaceStore(folder: folder)
    store.save(DocumentPlace(
        path: oldURL.path, pageIndex: 17, pointX: 4, pointY: 500,
        scaleFactor: 1.25, autoScales: false, updatedAt: Date(timeIntervalSince1970: 2000)))

    store.move(from: oldURL, to: newURL)

    let reloaded = PlaceStore(folder: folder)
    #expect(reloaded.place(for: oldURL) == nil)
    #expect(reloaded.place(for: newURL)?.pageIndex == 17)
    #expect(reloaded.place(for: newURL)?.scaleFactor == 1.25)
}

@MainActor
@Test func bookPlaceRoundTripAndOldPlacesJsonStillLoads() throws {
    let folder = makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    let pdfPath = folder.appendingPathComponent("old.pdf").path
    let oldJSON = """
    [
      {
        "autoScales": true,
        "pageIndex": 4,
        "path": "\(pdfPath)",
        "pointX": 0,
        "pointY": 720,
        "scaleFactor": 1,
        "updatedAt": 1000
      }
    ]
    """
    try Data(oldJSON.utf8).write(to: folder.appendingPathComponent("places.json"))

    let store = PlaceStore(folder: folder)
    let legacy = store.place(for: URL(fileURLWithPath: pdfPath))
    #expect(legacy?.pageIndex == 4)
    #expect(legacy?.autoScales == true)

    let bookURL = folder.appendingPathComponent("novel.epub")
    store.save(DocumentPlace(
        path: bookURL.path, pageIndex: 7, pointX: 0, pointY: 0.42,
        scaleFactor: 1.25, autoScales: false, updatedAt: Date(timeIntervalSince1970: 3000)))

    let reloaded = PlaceStore(folder: folder)
    let loadedBook = reloaded.place(for: bookURL)
    #expect(loadedBook?.pageIndex == 7)
    #expect(loadedBook?.pointY == 0.42)
    #expect(loadedBook?.scaleFactor == 1.25)
    #expect(reloaded.place(for: URL(fileURLWithPath: pdfPath))?.pageIndex == 4)
}
