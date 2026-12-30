// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import PDFKit

/// ImageIO can't read SVG, though macOS counts it as a picture. AppKit can, and drawn into a PDF page
/// the lines stay lines, so they are sharp at every size.
enum SVGPicture {
    static func isSVG(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "svg"
    }

    static func document(from data: Data) -> PDFDocument? {
        guard let image = NSImage(data: data), image.isValid else { return nil }
        var box = CGRect(origin: .zero, size: pageSize(for: image.size))
        let out = NSMutableData()
        guard let consumer = CGDataConsumer(data: out as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { return nil }
        ctx.beginPDFPage(nil)
        draw(image, in: ctx, rect: box)
        ctx.endPDFPage()
        ctx.closePDF()
        return PDFDocument(data: out as Data)
    }

    static func thumbnail(from data: Data, maxSize: Int) -> CGImage? {
        guard let image = NSImage(data: data), image.isValid else { return nil }
        let size = pageSize(for: image.size)
        let scale = CGFloat(maxSize) / max(size.width, size.height)
        let width = max(1, Int((size.width * scale).rounded()))
        let height = max(1, Int((size.height * scale).rounded()))
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        // Black lines on a clear ground would vanish on the dark homepage.
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.fill(rect)
        draw(image, in: ctx, rect: rect)
        return ctx.makeImage()
    }

    /// Some files name no size or a silly one.
    private static func pageSize(for size: CGSize) -> CGSize {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return CGSize(width: 600, height: 600)
        }
        let longest = max(size.width, size.height)
        let scale = longest > 4000 ? 4000 / longest : longest < 200 ? 200 / longest : 1
        return CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
    }

    private static func draw(_ image: NSImage, in ctx: CGContext, rect: CGRect) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
    }
}
