// SPDX-License-Identifier: GPL-2.0-only
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Looker

private func makeTempFolder() -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("looker-addr-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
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

private func writeTinyPNG(to url: URL) throws {
    guard let ctx = CGContext(
        data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ), let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

@Test func bareDomainGetsHttps() {
    #expect(Address.resolve("example.com")?.absoluteString == "https://example.com")
    #expect(Address.resolve("docs.swift.org/swift-book")?.absoluteString == "https://docs.swift.org/swift-book")
}

@Test func localhostAndIPsGetHttp() {
    #expect(Address.resolve("localhost:3000")?.absoluteString == "http://localhost:3000")
    #expect(Address.resolve("localhost")?.absoluteString == "http://localhost")
    #expect(Address.resolve("127.0.0.1/x")?.absoluteString == "http://127.0.0.1/x")
}

@Test func explicitHttpAndHttpsStayAsGiven() {
    #expect(Address.resolve("https://example.com/a?b=1")?.absoluteString == "https://example.com/a?b=1")
    #expect(Address.resolve("http://example.com")?.absoluteString == "http://example.com")
}

@Test func duckDuckGoIsDefaultAndGoogleWorksToo() {
    #expect(Address.resolve("swift actor")?.absoluteString == "https://duckduckgo.com/?q=swift%20actor")
    #expect(Address.resolve("what is 3.5 inches")?.absoluteString == "https://duckduckgo.com/?q=what%20is%203.5%20inches")
    #expect(Address.resolve("node.js tutorial")?.absoluteString == "https://duckduckgo.com/?q=node.js%20tutorial")
    #expect(Address.resolve("swift")?.absoluteString == "https://duckduckgo.com/?q=swift")

    #expect(Address.resolve("swift actor", engine: .google)?.absoluteString == "https://www.google.com/search?q=swift%20actor")
    #expect(Address.resolve("swift", engine: .google)?.absoluteString == "https://www.google.com/search?q=swift")
}

@Test func specialCharactersAreEncodedForBothEngines() {
    for engine in SearchEngine.allCases {
        let prefix = engine == .duckDuckGo ? "https://duckduckgo.com/?q=" : "https://www.google.com/search?q="
        #expect(Address.resolve("c++", engine: engine)?.absoluteString == "\(prefix)c%2B%2B")
        #expect(Address.resolve("a&b", engine: engine)?.absoluteString == "\(prefix)a%26b")
        #expect(Address.resolve("ü", engine: engine)?.absoluteString == "\(prefix)%C3%BC")
    }
}

@Test func nonWebSchemesAreTreatedAsSearchText() {
    for input in ["javascript:alert(1)", "file:///etc/passwd", "data:text/html,hi"] {
        let resolved = Address.resolve(input)
        #expect(resolved?.host == "duckduckgo.com")
    }
}

@Test func blankInputResolvesToNil() {
    #expect(Address.resolve("") == nil)
    #expect(Address.resolve("   \n\t ") == nil)
    #expect(Address.resolveTarget("   ") == nil)
}

@Test func addressFieldOpensExistingPDFAndPicturePathsOnly() throws {
    let folder = makeTempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let pdf = folder.appendingPathComponent("manual.pdf")
    let png = folder.appendingPathComponent("diagram.png")
    let txt = folder.appendingPathComponent("notes.txt")
    try writeTinyPDF(to: pdf)
    try writeTinyPNG(to: png)
    try Data("hi".utf8).write(to: txt)

    #expect(Address.resolveTarget(pdf.path) == .file(pdf.standardizedFileURL))
    #expect(Address.resolveTarget(png.absoluteString) == .file(png.standardizedFileURL))

    // Unsupported extension and missing files stay searches.
    if case .web(let url) = Address.resolveTarget(txt.path) {
        #expect(url.host == "duckduckgo.com")
    } else {
        Issue.record("Expected .txt path to stay a search")
    }

    let missing = folder.appendingPathComponent("missing.pdf").path
    if case .web(let url) = Address.resolveTarget(missing) {
        #expect(url.host == "duckduckgo.com")
    } else {
        Issue.record("Expected missing PDF path to stay a search")
    }

    // Tilde path expansion works via injected fileExists check without touching real home dir.
    let expanded = ("~/guide.pdf" as NSString).expandingTildeInPath
    let tildeTarget = Address.resolveTarget("~/guide.pdf") { $0.path == expanded }
    #expect(tildeTarget == .file(URL(fileURLWithPath: expanded).standardizedFileURL))
}

@Test func webPagesCanNeverOpenLocalFileURLs() throws {
    let fileURL = try #require(URL(string: "file:///etc/passwd"))
    #expect(Address.webNavigationDecision(
        url: fileURL, isMainFrame: true, isLinkActivated: false, isCommandClick: false, shouldDownload: false
    ) == .cancel)
    #expect(Address.webNavigationDecision(
        url: fileURL, isMainFrame: true, isLinkActivated: true, isCommandClick: false, shouldDownload: false
    ) == .cancel)
    #expect(Address.webNavigationDecision(
        url: fileURL, isMainFrame: true, isLinkActivated: true, isCommandClick: true, shouldDownload: false
    ) == .cancel)
    #expect(Address.webNavigationDecision(
        url: fileURL, isMainFrame: false, isLinkActivated: false, isCommandClick: false, shouldDownload: false
    ) == .cancel)
}
