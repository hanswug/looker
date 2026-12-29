// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import SwiftUI

/// Shared deterministic letter and system colour for a website, used by both homepage and tab strip.
enum SiteBadge {
    private static let swiftUIPalette: [Color] = [
        .blue, .indigo, .purple, .pink, .red, .orange, .teal, .green,
    ]
    private static let nsPalette: [NSColor] = [
        .systemBlue, .systemIndigo, .systemPurple, .systemPink,
        .systemRed, .systemOrange, .systemTeal, .systemGreen,
    ]

    static func initial(title: String, url: URL?) -> String {
        let source = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(source.first ?? url?.host?.first ?? "?").uppercased()
    }

    static func colorIndex(title: String, url: URL?) -> Int {
        let key = (url?.host ?? title).lowercased()
        let sum = key.utf8.reduce(0) { ($0 &+ Int($1)) & 0x7FFF_FFFF }
        return sum % nsPalette.count
    }

    static func swiftUIColor(title: String, url: URL?) -> Color {
        swiftUIPalette[colorIndex(title: title, url: url)]
    }

    static func nsColor(title: String, url: URL?) -> NSColor {
        nsPalette[colorIndex(title: title, url: url)]
    }

    @MainActor
    static func image(title: String, url: URL?, size: CGFloat = 18) -> NSImage {
        let letter = initial(title: title, url: url)
        let bg = nsColor(title: title, url: url)
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect, xRadius: size * 0.24, yRadius: size * 0.24)
            bg.setFill()
            path.fill()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size * 0.58, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let str = NSAttributedString(string: letter, attributes: attrs)
            let textSize = str.size()
            let origin = NSPoint(
                x: (rect.width - textSize.width) / 2,
                y: (rect.height - textSize.height) / 2)
            str.draw(at: origin)
            return true
        }
    }
}
