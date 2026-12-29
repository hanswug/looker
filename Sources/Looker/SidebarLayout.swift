// SPDX-License-Identifier: GPL-2.0-only
import CoreGraphics

/// Pure width, snapping, and auto-collapse rules for the vertical tab strip.
struct SidebarLayout: Equatable, Sendable {
    static let compactWidth: CGFloat = 44
    static let minWideWidth: CGFloat = 120
    static let maxWideWidth: CGFloat = 240
    static let defaultWideWidth: CGFloat = 172
    static let snapThreshold: CGFloat = 82
    static let minContentWidthForWide: CGFloat = 440

    private(set) var preferredWidth: CGFloat
    private(set) var lastWideWidth: CGFloat

    init(preferredWidth: CGFloat = compactWidth, lastWideWidth: CGFloat = defaultWideWidth) {
        self.lastWideWidth = Self.clampWide(lastWideWidth)
        self.preferredWidth = Self.snap(preferredWidth)
        if self.preferredWidth >= Self.minWideWidth {
            self.lastWideWidth = self.preferredWidth
        }
    }

    static func snap(_ raw: CGFloat) -> CGFloat {
        raw < snapThreshold ? compactWidth : clampWide(raw)
    }

    static func clampWide(_ raw: CGFloat) -> CGFloat {
        min(maxWideWidth, max(minWideWidth, raw))
    }

    /// Actual strip width for the current pane width. Collapses to icons-only when the pane is
    /// too narrow for a wide strip, without forgetting his preferred width.
    func effectiveWidth(forPaneWidth paneWidth: CGFloat) -> CGFloat {
        guard preferredWidth >= Self.minWideWidth else { return Self.compactWidth }
        let available = paneWidth - Self.minContentWidthForWide
        guard available >= Self.minWideWidth else { return Self.compactWidth }
        return min(preferredWidth, available)
    }

    func showsTitles(forPaneWidth paneWidth: CGFloat) -> Bool {
        effectiveWidth(forPaneWidth: paneWidth) >= Self.minWideWidth
    }

    mutating func applyDrag(to rawWidth: CGFloat) {
        let snapped = Self.snap(rawWidth)
        preferredWidth = snapped
        if snapped >= Self.minWideWidth {
            lastWideWidth = snapped
        }
    }

    mutating func toggleDoubleClick() {
        if preferredWidth >= Self.minWideWidth {
            lastWideWidth = preferredWidth
            preferredWidth = Self.compactWidth
        } else {
            preferredWidth = lastWideWidth
        }
    }
}
