// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import CoreGraphics
import Foundation
import ImageIO

/// Decides off the main thread whether an image is dark ink on a transparent background
/// (and therefore vanishes in dark mode unless given a pale backing).
enum BookImageBacking {
    // Thin writing fades to nothing in a very small sample, so this is large enough to keep it.
    private static let sampleMaxPixels = 320

    static func needsDarkBacking(data: Data, path: String, mediaType: String? = nil) -> Bool {
        let isSVG = mediaType?.lowercased() == "image/svg+xml"
            || (path as NSString).pathExtension.lowercased() == "svg"
        if isSVG {
            return analyzeSVG(data: data)
        }
        return analyzeRaster(data: data)
    }

    static func needsDarkBacking(cgImage: CGImage) -> Bool {
        // Fast reject: images without an alpha channel (e.g. JPEG photos) are always opaque.
        switch cgImage.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            break
        }

        let width = max(1, min(cgImage.width, sampleMaxPixels))
        let height = max(1, min(cgImage.height, sampleMaxPixels))
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)

        let rendered: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return false }
            ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return false }

        let totalPixels = Double(width * height)
        var transparentCount = 0.0
        var visibleWeight = 0.0
        var darkWeight = 0.0
        var luminanceSum = 0.0

        var idx = 0
        let count = pixels.count
        while idx < count {
            let r = Double(pixels[idx])
            let g = Double(pixels[idx + 1])
            let b = Double(pixels[idx + 2])
            let a = Double(pixels[idx + 3])
            idx += 4

            if a < 26 { // alpha < ~0.10
                transparentCount += 1
            }
            if a >= 8 {
                let alpha = a / 255.0
                // Unpremultiply to recover true RGB luminance of semi-transparent ink.
                let nr = min(1.0, r / a)
                let ng = min(1.0, g / a)
                let nb = min(1.0, b / a)
                let lum = 0.2126 * nr + 0.7152 * ng + 0.0722 * nb
                visibleWeight += alpha
                luminanceSum += alpha * lum
                if lum < 0.45 {
                    darkWeight += alpha
                }
            }
        }

        let transparentRatio = transparentCount / totalPixels
        guard transparentRatio >= 0.15 else { return false }
        guard visibleWeight / totalPixels >= 0.0002 else { return false }

        let avgLuminance = luminanceSum / visibleWeight
        let darkRatio = darkWeight / visibleWeight
        // Soft edges of thin black writing count as grey, so half dark is enough.
        return avgLuminance < 0.45 && darkRatio >= 0.5
    }

    private static func analyzeRaster(data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: sampleMaxPixels,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return false
        }
        return needsDarkBacking(cgImage: thumb)
    }

    private static func analyzeSVG(data: Data) -> Bool {
        guard let image = NSImage(data: data) else { return false }
        let srcSize = image.size
        let w: Int
        let h: Int
        if srcSize.width > 0 && srcSize.height > 0 {
            let scale = CGFloat(sampleMaxPixels) / max(srcSize.width, srcSize.height)
            w = max(1, min(sampleMaxPixels, Int((srcSize.width * scale).rounded())))
            h = max(1, min(sampleMaxPixels, Int((srcSize.height * scale).rounded())))
        } else {
            w = sampleMaxPixels
            h = sampleMaxPixels
        }

        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }

        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(
            in: NSRect(x: 0, y: 0, width: w, height: h),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()

        guard let cg = ctx.makeImage() else { return false }
        return needsDarkBacking(cgImage: cg)
    }
}
