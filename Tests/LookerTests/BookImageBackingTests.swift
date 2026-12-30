// SPDX-License-Identifier: GPL-2.0-only
import CoreGraphics
import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Looker

private func makePNG(
    width: Int = 32,
    height: Int = 32,
    background: (CGFloat, CGFloat, CGFloat, CGFloat),
    foreground: (CGFloat, CGFloat, CGFloat, CGFloat),
    fgRect: CGRect = CGRect(x: 8, y: 8, width: 16, height: 16)
) throws -> Data {
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { throw CocoaError(.fileWriteUnknown) }

    ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
    if background.3 > 0 {
        ctx.setFillColor(red: background.0, green: background.1, blue: background.2, alpha: background.3)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
    ctx.setFillColor(red: foreground.0, green: foreground.1, blue: foreground.2, alpha: foreground.3)
    ctx.fill(fgRect)

    guard let cg = ctx.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(dest, cg, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    return out as Data
}

@Test func blackOnClearNeedsBacking() throws {
    let png = try makePNG(background: (0, 0, 0, 0), foreground: (0, 0, 0, 1))
    #expect(BookImageBacking.needsDarkBacking(data: png, path: "diagram.png") == true)
}

@Test func opaquePhotoDoesNotNeedBacking() throws {
    let png = try makePNG(background: (0.2, 0.2, 0.2, 1), foreground: (0.05, 0.05, 0.05, 1))
    #expect(BookImageBacking.needsDarkBacking(data: png, path: "photo.png") == false)
}

@Test func whiteOnClearDoesNotNeedBacking() throws {
    let png = try makePNG(background: (0, 0, 0, 0), foreground: (1, 1, 1, 1))
    #expect(BookImageBacking.needsDarkBacking(data: png, path: "logo.png") == false)
}

@Test func halfTransparentGreyBehavesSensibly() throws {
    // Half-transparent dark grey ink on clear vanishes on dark -> needs backing.
    let darkGrey = try makePNG(background: (0, 0, 0, 0), foreground: (0.15, 0.15, 0.15, 0.5))
    #expect(BookImageBacking.needsDarkBacking(data: darkGrey, path: "sketch.png") == true)

    // Half-transparent light grey on clear remains legible on dark -> no backing.
    let lightGrey = try makePNG(background: (0, 0, 0, 0), foreground: (0.85, 0.85, 0.85, 0.5))
    #expect(BookImageBacking.needsDarkBacking(data: lightGrey, path: "watermark.png") == false)
}

@Test func svgFileDarkVsLightOnClear() {
    let darkSVG = Data("""
    <svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">
      <rect x="16" y="16" width="32" height="32" fill="#000000"/>
    </svg>
    """.utf8)
    #expect(BookImageBacking.needsDarkBacking(data: darkSVG, path: "fig.svg", mediaType: "image/svg+xml") == true)

    let lightSVG = Data("""
    <svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">
      <rect x="16" y="16" width="32" height="32" fill="#ffffff"/>
    </svg>
    """.utf8)
    #expect(BookImageBacking.needsDarkBacking(data: lightSVG, path: "light.svg", mediaType: "image/svg+xml") == false)
}

@Test func thinWritingOnClearGroundIsStillSeen() throws {
    let ctx = try #require(CGContext(
        data: nil, width: 654, height: 201, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    ctx.setLineWidth(1)
    for y in stride(from: 20.5, to: 190, by: 24) {
        for x in stride(from: 20.0, to: 220, by: 9) {
            ctx.move(to: CGPoint(x: x, y: y)); ctx.addLine(to: CGPoint(x: x + 5, y: y + 6))
        }
    }
    ctx.strokePath()
    let rep = NSBitmapImageRep(cgImage: try #require(ctx.makeImage()))
    let png = try #require(rep.representation(using: .png, properties: [:]))
    #expect(BookImageBacking.needsDarkBacking(data: png, path: "proof.png"))
}

@Test func aSingleShortLineOfWritingIsEnough() throws {
    let ctx = try #require(CGContext(
        data: nil, width: 654, height: 110, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    ctx.setLineWidth(1)
    for x in stride(from: 30.0, to: 110, by: 9) {
        ctx.move(to: CGPoint(x: x, y: 40.5)); ctx.addLine(to: CGPoint(x: x + 5, y: 46.5))
    }
    ctx.strokePath()
    let rep = NSBitmapImageRep(cgImage: try #require(ctx.makeImage()))
    let png = try #require(rep.representation(using: .png, properties: [:]))
    #expect(BookImageBacking.needsDarkBacking(data: png, path: "line.png"))
}

@Test func blackWritingWithSoftGreyEdgesIsSeen() throws {
    let ctx = try #require(CGContext(
        data: nil, width: 300, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 20, y: 40, width: 120, height: 4))
    ctx.setFillColor(CGColor(red: 0.85, green: 0.85, blue: 0.85, alpha: 1))
    ctx.fill(CGRect(x: 20, y: 44, width: 120, height: 3))
    #expect(BookImageBacking.needsDarkBacking(cgImage: try #require(ctx.makeImage())))
}
