// SPDX-License-Identifier: GPL-2.0-only
// Looker's icon: a pane with a magnifying glass in it. A dark tile and one colour, like
// OmniPages' and Quick Term's. This file is the only source. Edit it, then
//   xcrun swift make-icon.swift Resources/AppIcon.icns [preview.png]
import AppKit

let tile = CGColor(srgbRed: 0x26 / 255, green: 0x26 / 255, blue: 0x27 / 255, alpha: 1)
let amber = CGColor(srgbRed: 0xFF / 255, green: 0xB3 / 255, blue: 0x2E / 255, alpha: 1)

func canvas(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func icon(_ pixels: Int) -> CGImage {
    let context = canvas(pixels, pixels)
    // Up to 32 pixels on a grid of 16, so every edge is a whole pixel. Above that Apple's
    // grid: an 824 tile on 1024.
    let small = pixels <= 32
    let scale = CGFloat(pixels) / (small ? 16 : 1024)
    context.scaleBy(x: scale, y: scale)
    let box = small ? CGRect(x: 1, y: 1, width: 14, height: 14) : CGRect(x: 100, y: 100, width: 824, height: 824)
    let corner: CGFloat = small ? 3.5 : 186
    context.addPath(CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil))
    context.clip()
    context.setFillColor(tile)
    context.fill(box)

    // The pane floats in the middle, as Looker does over the work.
    let pane = small ? CGRect(x: 3, y: 3, width: 10, height: 10) : CGRect(x: 238, y: 238, width: 548, height: 548)
    let paneCorner: CGFloat = small ? 1.5 : 72
    context.addPath(CGPath(roundedRect: pane, cornerWidth: paneCorner, cornerHeight: paneCorner, transform: nil))
    context.setFillColor(amber)
    context.fillPath()

    // The magnifying glass: a ring, and a handle that starts at its edge.
    context.setStrokeColor(tile)
    context.setLineCap(small ? .butt : .round)
    context.setLineWidth(small ? 1.25 : 54)
    let ring = small ? CGRect(x: 4.75, y: 6.25, width: 5, height: 5) : CGRect(x: 360, y: 432, width: 232, height: 232)
    context.strokeEllipse(in: ring)
    let handle = small
        ? [CGPoint(x: 9, y: 7), CGPoint(x: 11.4, y: 4.6)]
        : [CGPoint(x: 560, y: 464), CGPoint(x: 664, y: 360)]
    if small { context.setLineWidth(1.6) }
    context.addLines(between: handle)
    context.strokePath()
    return context.makeImage()!
}

func write(_ image: CGImage, _ url: URL) throws {
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: url)
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let set = FileManager.default.temporaryDirectory.appendingPathComponent("looker-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try write(icon(points), set.appendingPathComponent("icon_\(points)x\(points).png"))
    try write(icon(points * 2), set.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
let iconutil = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", "-o", out.path, set.path])
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: set)
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }

if CommandLine.arguments.count > 2 {
    let sheet = canvas(1000, 540)
    sheet.setFillColor(CGColor(gray: 0.82, alpha: 1))
    sheet.fill(CGRect(x: 0, y: 0, width: 1000, height: 540))
    sheet.interpolationQuality = .none
    sheet.draw(icon(512), in: CGRect(x: 10, y: 14, width: 512, height: 512))
    sheet.draw(icon(32), in: CGRect(x: 560, y: 320, width: 192, height: 192))
    sheet.draw(icon(16), in: CGRect(x: 780, y: 320, width: 192, height: 192))
    var x = 560
    for size in [128, 64, 32, 16] { sheet.draw(icon(size), in: CGRect(x: x, y: 120, width: size, height: size)); x += size + 24 }
    try write(sheet.makeImage()!, URL(fileURLWithPath: CommandLine.arguments[2]))
}
