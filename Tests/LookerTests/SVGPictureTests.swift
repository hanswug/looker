// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import PDFKit
import Testing
@testable import Looker

private let drawing = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 200">
<rect x="0" y="0" width="200" height="200" fill="#000"/><text x="240" y="100" font-size="20">Drawing</text></svg>
"""

@Test func svgBecomesAPageOfItsOwnSize() throws {
    let doc = try #require(SVGPicture.document(from: Data(drawing.utf8)))
    let page = try #require(doc.page(at: 0))
    #expect(doc.pageCount == 1)
    #expect(page.bounds(for: .mediaBox).size == CGSize(width: 400, height: 200))
    let shot = page.thumbnail(of: CGSize(width: 400, height: 200), for: .mediaBox)
    let rep = try #require(shot.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
    let dark = try #require(rep.colorAt(x: rep.pixelsWide / 4, y: rep.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
    #expect(dark.brightnessComponent < 0.2)
}

@Test func svgThumbnailHasALightGround() throws {
    let cg = try #require(SVGPicture.thumbnail(from: Data(drawing.utf8), maxSize: 100))
    #expect(cg.width == 100 && cg.height == 50)
    let light = try #require(NSBitmapImageRep(cgImage: cg).colorAt(x: 95, y: 5)?.usingColorSpace(.deviceRGB))
    #expect(light.brightnessComponent > 0.9)
}

@Test func brokenSVGIsRefusedNotShownEmpty() {
    #expect(SVGPicture.document(from: Data("not a drawing".utf8)) == nil)
}
