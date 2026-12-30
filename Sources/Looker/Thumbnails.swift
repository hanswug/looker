// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

private struct MiniIconBox: @unchecked Sendable {
    let image: NSImage
}

/// Creates small PNG thumbnails for starred files off the main thread and keeps them in Looker's folder.
enum Thumbnails {
    private static let maxPixels = 224

    static func url(for id: UUID, in folder: URL) -> URL {
        folder
            .appendingPathComponent("thumbnails", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).png")
    }

    static func remove(for id: UUID, in folder: URL) {
        try? FileManager.default.removeItem(at: url(for: id, in: folder))
    }

    /// Generates an in-memory proportional mini icon for the vertical tab strip off the main thread.
    static func miniIcon(for fileURL: URL) async -> NSImage? {
        await Task.detached(priority: .utility) { () -> MiniIconBox? in
            guard let cg = render(fileURL: fileURL, maxSize: 48) else { return nil }
            let size = NSSize(width: cg.width, height: cg.height)
            return MiniIconBox(image: NSImage(cgImage: cg, size: size))
        }.value?.image
    }

    /// Generates an in-memory mini icon from an EPUB's cover completely off the main thread.
    static func miniIcon(for book: EpubBook) async -> NSImage? {
        await Task.detached(priority: .utility) { () -> MiniIconBox? in
            guard let data = book.coverImageData(),
                  let cg = renderImageThumbnail(from: data, maxSize: 48)
            else { return nil }
            let size = NSSize(width: cg.width, height: cg.height)
            return MiniIconBox(image: NSImage(cgImage: cg, size: size))
        }.value?.image
    }

    /// Generates a thumbnail off the main thread. Never called at launch so macOS never prompts unexpectedly.
    static func generate(for fileURL: URL, id: UUID, in folder: URL) async -> Bool {
        let destination = url(for: id, in: folder)
        return await Task.detached(priority: .utility) {
            guard let cgImage = render(fileURL: fileURL, maxSize: maxPixels) else { return false }
            do {
                try FileManager.default.createDirectory(
                    at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = NSMutableData()
                guard let dest = CGImageDestinationCreateWithData(
                    data, UTType.png.identifier as CFString, 1, nil
                ) else { return false }
                CGImageDestinationAddImage(dest, cgImage, nil)
                guard CGImageDestinationFinalize(dest) else { return false }
                try (data as Data).write(to: destination, options: .atomic)
                return true
            } catch {
                return false
            }
        }.value
    }

    private static func render(fileURL: URL, maxSize: Int) -> CGImage? {
        if SupportedFile.isPDF(fileURL) {
            return renderPDFPage(fileURL: fileURL, maxSize: maxSize)
        }
        if SupportedFile.isEPUB(fileURL) {
            guard let book = try? EpubBook(url: fileURL),
                  let data = book.coverImageData()
            else { return nil }
            return renderImageThumbnail(from: data, maxSize: maxSize)
        }
        return renderImageThumbnail(fileURL: fileURL, maxSize: maxSize)
    }

    private static func renderPDFPage(fileURL: URL, maxSize: Int) -> CGImage? {
        guard let doc = CGPDFDocument(fileURL as CFURL),
              !doc.isEncrypted || doc.isUnlocked,
              let page = doc.page(at: 1)
        else { return nil }

        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = CGFloat(maxSize) / max(box.width, box.height)
        let width = max(1, Int((box.width * scale).rounded()))
        let height = max(1, Int((box.height * scale).rounded()))

        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let transform = page.getDrawingTransform(
            .mediaBox, rect: CGRect(x: 0, y: 0, width: width, height: height), rotate: 0, preserveAspectRatio: true)
        ctx.concatenate(transform)
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }

    private static func renderImageThumbnail(fileURL: URL, maxSize: Int) -> CGImage? {
        if SVGPicture.isSVG(fileURL) {
            return (try? Data(contentsOf: fileURL)).flatMap { SVGPicture.thumbnail(from: $0, maxSize: maxSize) }
        }
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else { return nil }
        return thumbnail(from: source, maxSize: maxSize)
    }

    private static func renderImageThumbnail(from data: Data, maxSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(from: source, maxSize: maxSize)
    }

    private static func thumbnail(from source: CGImageSource, maxSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
