import AppKit
import PDFKit
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
func page(_ n: Int) -> PDFPage {
    let d = NSMutableData(), c = CGDataConsumer(data: d)!; var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    let g = CGContext(consumer: c, mediaBox: &box, nil)!; g.beginPDFPage(nil); NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
    ("Chapter \((n - 1) / 10 + 1), page \(n)" as NSString).draw(at: CGPoint(x: 60, y: 760), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 24)])
    for l in 0..<40 { ("Line \(l + 1) of page \(n): an actor protects its state" + (n == 23 && l == 20 ? " and here is the zebra" : "") as NSString).draw(at: CGPoint(x: 60, y: 720 - CGFloat(l) * 16), withAttributes: [.font: NSFont.systemFont(ofSize: 11)]) }
    g.endPDFPage(); g.closePDF(); return PDFDocument(data: d as Data)!.page(at: 0)!
}
let doc = PDFDocument(); for n in 1...40 { doc.insert(page(n), at: n - 1) }
let root = PDFOutline(); for ch in 0..<4 { let o = PDFOutline(); o.label = "Chapter \(ch + 1)"; o.destination = PDFDestination(page: doc.page(at: ch * 10)!, at: CGPoint(x: 0, y: 842)); root.insertChild(o, at: ch); let s = PDFOutline(); s.label = "Section \(ch + 1).1"; s.destination = PDFDestination(page: doc.page(at: ch * 10 + 4)!, at: CGPoint(x: 0, y: 842)); o.insertChild(s, at: 0) }
doc.outlineRoot = root; doc.write(to: dir.appendingPathComponent("Manual.pdf"))
doc.write(to: dir.appendingPathComponent("Locked.pdf"), withOptions: [.userPasswordOption: "test", .ownerPasswordOption: "test"])
try! Data("%PDF-1.4 nonsense".utf8).write(to: dir.appendingPathComponent("Broken.pdf"))
func pic(_ w: Int, _ h: Int, _ name: String, _ props: [CFString: Any], _ type: String) {
    let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.setFillColor(NSColor.systemTeal.cgColor); g.fill(CGRect(x: 0, y: 0, width: w, height: h)); g.setFillColor(NSColor.systemOrange.cgColor); g.fill(CGRect(x: 0, y: h * 3 / 4, width: w, height: h / 4))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false); ("TOP \(w)x\(h)" as NSString).draw(at: CGPoint(x: 10, y: h * 3 / 4 + 5), withAttributes: [.font: NSFont.boldSystemFont(ofSize: CGFloat(h) / 8)])
    let o = CGImageDestinationCreateWithURL(dir.appendingPathComponent(name) as CFURL, type as CFString, 1, nil)!; CGImageDestinationAddImage(o, g.makeImage()!, props as CFDictionary); CGImageDestinationFinalize(o)
}
pic(3000, 2000, "Big photo.heic", [:], "public.heic"); pic(200, 120, "Small.png", [:], "public.png"); pic(1600, 1000, "Turned.jpg", [kCGImagePropertyOrientation: 6], "public.jpeg")
