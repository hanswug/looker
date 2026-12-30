// SPDX-License-Identifier: GPL-2.0-only
import Foundation
import Testing

@testable import Looker

@Test func opfWithPrefixesSingleQuotesAndRelativeDotDotHrefs() throws {
    var zip = TestZipBuilder()
    zip.add("META-INF/container.xml", text: TinyEpubFactory.containerXML(opfPath: "OPS/meta/book.opf"))
    zip.add("OPS/meta/book.opf", text: """
    <?xml version='1.0' encoding='utf-8'?>
    <opf:package xmlns:opf='http://www.idpf.org/2007/opf' xmlns:dc='http://purl.org/dc/elements/1.1/' version='3.0'>
      <opf:metadata>
        <dc:title>Prefixed Book</dc:title>
        <dc:creator>Ada Lovelace</dc:creator>
        <dc:creator>Charles Babbage</dc:creator>
        <dc:language>en</dc:language>
      </opf:metadata>
      <opf:manifest>
        <opf:item id='nav' href='../nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>
        <opf:item id='c1' href='../text/ch%201.xhtml' media-type='application/xhtml+xml'/>
        <opf:item id='notes' href='../text/notes.xhtml' media-type='application/xhtml+xml'/>
        <opf:item id='c2' href='../text/ch2.xhtml' media-type='application/xhtml+xml'/>
      </opf:manifest>
      <opf:spine>
        <opf:itemref idref='c1'/>
        <opf:itemref idref='notes' linear='no'/>
        <opf:itemref idref='c2'/>
      </opf:spine>
    </opf:package>
    """)
    zip.add("OPS/nav.xhtml", text: """
    <?xml version="1.0" encoding="utf-8"?>
    <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
      <body>
        <nav epub:type="toc">
          <ol>
            <li><a href="text/ch%201.xhtml#start">Part I</a>
              <ol>
                <li><a href="text/ch2.xhtml">Chapter Two</a></li>
              </ol>
            </li>
          </ol>
        </nav>
      </body>
    </html>
    """)
    zip.add("OPS/text/ch 1.xhtml", text: "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>One</p></body></html>")
    zip.add("OPS/text/notes.xhtml", text: "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>Note</p></body></html>")
    zip.add("OPS/text/ch2.xhtml", text: "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>Two</p></body></html>")

    let book = try EpubBook(data: zip.build())
    #expect(book.title == "Prefixed Book")
    #expect(book.authors == ["Ada Lovelace", "Charles Babbage"])
    #expect(book.language == "en")
    #expect(book.spine.count == 3)
    #expect(book.spine[0].href == "OPS/text/ch 1.xhtml")
    #expect(book.spine[1].linear == false)
    #expect(book.linearSpineIndices == [0, 2])
    #expect(book.nextLinearSpineIndex(after: 0) == 2)
    #expect(book.previousLinearSpineIndex(before: 2) == 0)

    #expect(book.contents.count == 1)
    #expect(book.contents[0].title == "Part I")
    #expect(book.contents[0].spineIndex == 0)
    #expect(book.contents[0].fragment == "start")
    #expect(book.contents[0].children.count == 1)
    #expect(book.contents[0].children[0].title == "Chapter Two")
    #expect(book.contents[0].children[0].spineIndex == 2)
}

@Test func epub2WithNestedNCXContents() throws {
    var zip = TestZipBuilder()
    zip.add("META-INF/container.xml", text: TinyEpubFactory.containerXML())
    zip.add("OEBPS/content.opf", text: """
    <?xml version="1.0" encoding="utf-8"?>
    <package xmlns="http://www.idpf.org/2007/opf" version="2.0">
      <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:title>EPUB 2 Sample</dc:title>
      </metadata>
      <manifest>
        <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
        <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
        <item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml"/>
      </manifest>
      <spine toc="ncx">
        <itemref idref="ch1"/>
        <itemref idref="ch2"/>
      </spine>
    </package>
    """)
    zip.add("OEBPS/toc.ncx", text: """
    <?xml version="1.0" encoding="utf-8"?>
    <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/">
      <navMap>
        <navPoint id="p1" playOrder="1">
          <navLabel><text>Book One</text></navLabel>
          <content src="ch1.xhtml"/>
          <navPoint id="p1a" playOrder="2">
            <navLabel><text>Section 1.1</text></navLabel>
            <content src="ch1.xhtml#s1"/>
          </navPoint>
        </navPoint>
        <navPoint id="p2" playOrder="3">
          <navLabel><text>Book Two</text></navLabel>
          <content src="ch2.xhtml"/>
        </navPoint>
      </navMap>
    </ncx>
    """)
    zip.add("OEBPS/ch1.xhtml", text: "<html><body><p>A</p></body></html>")
    zip.add("OEBPS/ch2.xhtml", text: "<html><body><p>B</p></body></html>")

    let book = try EpubBook(data: zip.build())
    #expect(book.contents.count == 2)
    #expect(book.contents[0].title == "Book One")
    #expect(book.contents[0].children.count == 1)
    #expect(book.contents[0].children[0].title == "Section 1.1")
    #expect(book.contents[0].children[0].fragment == "s1")
    #expect(book.contents[1].spineIndex == 1)
}

@Test func coverResolutionAllThreeWays() throws {
    // 1. manifest properties="cover-image"
    var z1 = TestZipBuilder()
    z1.add("META-INF/container.xml", text: TinyEpubFactory.containerXML())
    z1.add("OEBPS/content.opf", text: """
    <package xmlns="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>C1</dc:title></metadata>
    <manifest><item id="img" href="cover.png" media-type="image/png" properties="cover-image"/><item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/></manifest>
    <spine><itemref idref="c1"/></spine></package>
    """)
    z1.add("OEBPS/cover.png", data: TinyEpubFactory.minimalPNG)
    z1.add("OEBPS/c1.xhtml", text: "<html><body>hi</body></html>")
    #expect(try EpubBook(data: z1.build()).coverPath == "OEBPS/cover.png")

    // 2a. <meta name="cover" content="id"/>
    var z2a = TestZipBuilder()
    z2a.add("META-INF/container.xml", text: TinyEpubFactory.containerXML())
    z2a.add("OEBPS/content.opf", text: """
    <package xmlns="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>C2a</dc:title><meta name="cover" content="cov-id"/></metadata>
    <manifest><item id="cov-id" href="img/front.png" media-type="image/png"/><item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/></manifest>
    <spine><itemref idref="c1"/></spine></package>
    """)
    z2a.add("OEBPS/img/front.png", data: TinyEpubFactory.minimalPNG)
    z2a.add("OEBPS/c1.xhtml", text: "<html><body>hi</body></html>")
    #expect(try EpubBook(data: z2a.build()).coverPath == "OEBPS/img/front.png")

    // 2b. <meta name="cover" content="href"/> (wrongly gives href instead of id)
    var z2b = TestZipBuilder()
    z2b.add("META-INF/container.xml", text: TinyEpubFactory.containerXML())
    z2b.add("OEBPS/content.opf", text: """
    <package xmlns="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>C2b</dc:title><meta name="cover" content="img/front.png"/></metadata>
    <manifest><item id="other" href="img/front.png" media-type="image/png"/><item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/></manifest>
    <spine><itemref idref="c1"/></spine></package>
    """)
    z2b.add("OEBPS/img/front.png", data: TinyEpubFactory.minimalPNG)
    z2b.add("OEBPS/c1.xhtml", text: "<html><body>hi</body></html>")
    #expect(try EpubBook(data: z2b.build()).coverPath == "OEBPS/img/front.png")

    // 3. First image in first spine document
    var z3 = TestZipBuilder()
    z3.add("META-INF/container.xml", text: TinyEpubFactory.containerXML())
    z3.add("OEBPS/content.opf", text: """
    <package xmlns="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>C3</dc:title></metadata>
    <manifest><item id="c1" href="text/title.xhtml" media-type="application/xhtml+xml"/></manifest>
    <spine><itemref idref="c1"/></spine></package>
    """)
    z3.add("OEBPS/text/title.xhtml", text: "<html><body><img src='../art/jacket.png'/></body></html>")
    z3.add("OEBPS/art/jacket.png", data: TinyEpubFactory.minimalPNG)
    #expect(try EpubBook(data: z3.build()).coverPath == "OEBPS/art/jacket.png")
}

@Test func encryptionSkipsFontsOnlyButRejectsProtectedChapter() throws {
    func makeBook(encryptedURI: String) -> Data {
        var zip = TestZipBuilder()
        zip.add("META-INF/container.xml", text: TinyEpubFactory.containerXML())
        zip.add("META-INF/encryption.xml", text: """
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
          <enc:EncryptedData><enc:CipherData><enc:CipherReference URI="\(encryptedURI)"/></enc:CipherData></enc:EncryptedData>
        </encryption>
        """)
        zip.add("OEBPS/content.opf", text: """
        <package xmlns="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Enc</dc:title></metadata>
        <manifest>
          <item id="f1" href="fonts/serif.otf" media-type="font/otf"/>
          <item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
        </manifest>
        <spine><itemref idref="c1"/></spine></package>
        """)
        zip.add("OEBPS/fonts/serif.otf", text: "obfuscated")
        zip.add("OEBPS/ch1.xhtml", text: "<html><body><p>Readable</p></body></html>")
        return zip.build()
    }

    let fontOnly = try EpubBook(data: makeBook(encryptedURI: "OEBPS/fonts/serif.otf"))
    #expect(fontOnly.isEncryptedFont(path: "OEBPS/fonts/serif.otf"))

    #expect(throws: EpubError.copyProtected) {
        _ = try EpubBook(data: makeBook(encryptedURI: "OEBPS/ch1.xhtml"))
    }
    #expect(EpubError.copyProtected.userMessage == "This book is copy-protected and can't be opened here.")
}

@Test func plainTextHandlesBlocksInlineEntitiesAndSkipsHeadScriptStyle() {
    let html = """
    <html>
      <head><title>Ignored Title</title><style>p { color: red; }</style></head>
      <body>
        <script>var ignored = 1;</script>
        <h1>Chap<span>ter</span>&nbsp;1</h1>
        <p>Caf&eacute;&mdash;a <em>fine</em><b>word</b><br/>next&#x20;line &#38; &#169;.</p>
      </body>
    </html>
    """
    let text = EpubHTML.plainText(from: html)
    #expect(text == "Chapter 1 Café—a fineword next line & ©.")
}

@Test func xhtmlToHTMLFallbackAndEncoding() {
    // Well-formed XHTML with named entity -> application/xhtml+xml with numeric entity.
    let validXHTML = Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>A&nbsp;B</p></body></html>".utf8)
    let preparedValid = EpubHTML.prepareChapter(validXHTML)
    #expect(preparedValid.mimeType == "application/xhtml+xml")
    #expect(String(decoding: preparedValid.data, as: UTF8.self).contains("&#160;"))

    // Malformed XML with self-closing non-void tags -> text/html with expanded tags.
    let broken = Data("<?xml version=\"1.0\"?><html><head><title/><script src=\"x.js\"/></head><body><a id=\"top\"/><div/><br/><p>Unclosed</body></html>".utf8)
    let preparedBroken = EpubHTML.prepareChapter(broken)
    let out = String(decoding: preparedBroken.data, as: UTF8.self)
    #expect(preparedBroken.mimeType == "text/html")
    #expect(out.contains("<title></title>"))
    #expect(out.contains("<script src=\"x.js\"></script>"))
    #expect(out.contains("<a id=\"top\"></a>"))
    #expect(out.contains("<div></div>"))
    #expect(out.contains("<br/>"))

    // UTF-16LE with BOM is decoded cleanly to UTF-8.
    var utf16 = Data([0xFF, 0xFE])
    utf16.append("<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>UTF16</p></body></html>".data(using: .utf16LittleEndian)!)
    let preparedUTF16 = EpubHTML.prepareChapter(utf16)
    #expect(preparedUTF16.mimeType == "application/xhtml+xml")
    #expect(String(decoding: preparedUTF16.data, as: UTF8.self).contains("UTF16"))
}

@Test func nextMatchingChapterForwardsBackwardsAndWrap() {
    let chapters = [
        "Introduction to sailing",
        "A café by the harbor",
        "Storms at midnight",
        "Back to the cafe at dawn",
    ]
    #expect(EpubSearch.nextMatchingChapter(query: "cafe", texts: chapters, fromIndex: 0, backwards: false) == 1)
    #expect(EpubSearch.nextMatchingChapter(query: "cafe", texts: chapters, fromIndex: 1, backwards: false) == 3)
    #expect(EpubSearch.nextMatchingChapter(query: "cafe", texts: chapters, fromIndex: 3, backwards: false) == 1)
    #expect(EpubSearch.nextMatchingChapter(query: "cafe", texts: chapters, fromIndex: 3, backwards: true) == 1)
    #expect(EpubSearch.nextMatchingChapter(query: "cafe", texts: chapters, fromIndex: 1, backwards: true) == 3)
    #expect(EpubSearch.nextMatchingChapter(query: "harbor", texts: chapters, fromIndex: 1, backwards: false) == 1)
    #expect(EpubSearch.nextMatchingChapter(query: "missing", texts: chapters, fromIndex: 0, backwards: false) == nil)
    #expect(EpubSearch.nextMatchingChapter(query: "a\u{00A0}  cafe", texts: chapters, fromIndex: 0, backwards: false) == 1)
}

@Test func explicitChapterTitleIsNilWhenOmittedFromContents() throws {
    var zip = TestZipBuilder()
    zip.add("META-INF/container.xml", text: TinyEpubFactory.containerXML())
    zip.add("OEBPS/content.opf", text: """
    <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
      <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Book</dc:title></metadata>
      <manifest>
        <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
        <item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/>
        <item id="c2" href="c2.xhtml" media-type="application/xhtml+xml"/>
      </manifest>
      <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
    </package>
    """)
    zip.add("OEBPS/nav.xhtml", text: """
    <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
      <body><nav epub:type="toc"><ol><li><a href="c1.xhtml">First</a></li></ol></nav></body>
    </html>
    """)
    zip.add("OEBPS/c1.xhtml", text: "<html><body><p>1</p></body></html>")
    zip.add("OEBPS/c2.xhtml", text: "<html><body><p>2</p></body></html>")

    let book = try EpubBook(data: zip.build())
    #expect(book.explicitChapterTitle(forSpineIndex: 0) == "First")
    #expect(book.explicitChapterTitle(forSpineIndex: 1) == nil)
}

@Test func plainTextHandlesManyBareOpenBracketsWithUnclosedQuotes() {
    let hostile = String(repeating: "<\" ", count: 200) + "<p>tail</p>"
    let result = EpubHTML.plainText(from: hostile)
    #expect(result.hasSuffix("tail"))
}

@Test func plainTextUTF8ScannerMatchesAllTrickyCases() {
    // Combining accents, literal NBSP & &nbsp;, numeric/named/unknown entities, comments, CDATA, bare '<', and block/inline mix.
    let markup = """
    <html>
      <head><title>Hidden</title><style>.x{color:red}</style></head>
      <body>
        <!-- ignored comment -->
        <p>Cafe\u{0301}\u{00A0}\u{2003}and&nbsp;<em>na&iuml;ve</em>&#x20;&#38; &unknown;</p>
        <p><![CDATA[a &amp;  b]]> 1 < 2</p>
        <script>alert("nope")</script>
        <div>end<br/>line</div>
      </body>
    </html>
    """
    let expected = "Cafe\u{0301} and naïve & &unknown; a & b 1 < 2 end line"
    #expect(EpubHTML.plainText(from: markup) == expected)
    #expect(EpubHTML.plainText(from: Data(markup.utf8)) == expected)

    // UTF-16LE with BOM produces the exact same plain text.
    var utf16 = Data([0xFF, 0xFE])
    utf16.append(markup.data(using: .utf16LittleEndian)!)
    #expect(EpubHTML.plainText(from: utf16) == expected)
}

@Test func clearErrorsForMissingFolderAndNotABook() throws {
    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("looker-epub-err-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    #expect(throws: EpubError.missingFile) {
        _ = try EpubBook(url: tmp.appendingPathComponent("nope.epub"))
    }

    let folderEpub = tmp.appendingPathComponent("unpacked.epub", isDirectory: true)
    try FileManager.default.createDirectory(at: folderEpub, withIntermediateDirectories: true)
    #expect(throws: EpubError.isDirectory) {
        _ = try EpubBook(url: folderEpub)
    }

    // Valid zip without container.xml -> notABook
    var noContainer = TestZipBuilder()
    noContainer.add("hello.txt", text: "not an epub")
    #expect(throws: EpubError.notABook) {
        _ = try EpubBook(data: noContainer.build())
    }

    // Empty spine -> notABook
    var emptySpine = TestZipBuilder()
    emptySpine.add("META-INF/container.xml", text: TinyEpubFactory.containerXML())
    emptySpine.add("OEBPS/content.opf", text: """
    <package xmlns="http://www.idpf.org/2007/opf"><metadata/><manifest/><spine/></package>
    """)
    #expect(throws: EpubError.notABook) {
        _ = try EpubBook(data: emptySpine.build())
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKER_BOOKS"].map { !$0.isEmpty } ?? false))
func corpusSmokeTest() throws {
    guard let folderPath = ProcessInfo.processInfo.environment["LOOKER_BOOKS"] else { return }
    let root = URL(fileURLWithPath: folderPath, isDirectory: true)
    let enumerator = FileManager.default.enumerator(
        at: root,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    )

    var total = 0
    var opened = 0
    var withCover = 0
    var totalChapters = 0
    var errorCounts: [String: Int] = [:]

    while let url = enumerator?.nextObject() as? URL {
        guard url.pathExtension.lowercased() == "epub" else { continue }
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            enumerator?.skipDescendants()
        }
        total += 1
        do {
            let book = try EpubBook(url: url)
            opened += 1
            if book.coverImageData() != nil { withCover += 1 }
            _ = book.contents
            for i in 0..<book.spine.count {
                _ = book.plainText(ofSpineItem: i)
            }
            totalChapters += book.spine.count
        } catch let error as EpubError {
            errorCounts[error.errorKind, default: 0] += 1
        } catch {
            errorCounts["unknown", default: 0] += 1
        }
    }

    let summary = errorCounts.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
    print("LOOKER_BOOKS: total=\(total) opened=\(opened) covers=\(withCover) chapters=\(totalChapters) errors=[\(summary)]")
    #expect(total >= 0)
}
