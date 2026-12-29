// SPDX-License-Identifier: GPL-2.0-only
import CoreGraphics
import Testing

@testable import Looker

@Test func snappingCollapsesBelowThresholdAndClampsWideRange() {
    #expect(SidebarLayout.snap(30) == SidebarLayout.compactWidth)
    #expect(SidebarLayout.snap(81) == SidebarLayout.compactWidth)
    #expect(SidebarLayout.snap(82) == SidebarLayout.minWideWidth)
    #expect(SidebarLayout.snap(160) == 160)
    #expect(SidebarLayout.snap(320) == SidebarLayout.maxWideWidth)
}

@Test func autoCollapsesWhenPaneIsNarrowAndRestoresWithoutForgettingWidth() {
    let layout = SidebarLayout(preferredWidth: 200)
    #expect(layout.effectiveWidth(forPaneWidth: 860) == 200)
    #expect(layout.showsTitles(forPaneWidth: 860))

    // Narrower pane clamps wide width while keeping content readable.
    #expect(layout.effectiveWidth(forPaneWidth: 600) == 160)
    #expect(layout.showsTitles(forPaneWidth: 600))

    // Too narrow for minWideWidth -> collapses to icons-only.
    #expect(layout.effectiveWidth(forPaneWidth: 500) == SidebarLayout.compactWidth)
    #expect(!layout.showsTitles(forPaneWidth: 500))

    // Widening again brings back the user's remembered 200 pt width.
    #expect(layout.effectiveWidth(forPaneWidth: 860) == 200)
    #expect(layout.preferredWidth == 200)
}

@Test func compactPreferenceStaysCompactAtAnyPaneWidth() {
    let layout = SidebarLayout(preferredWidth: SidebarLayout.compactWidth)
    #expect(layout.effectiveWidth(forPaneWidth: 1200) == SidebarLayout.compactWidth)
    #expect(!layout.showsTitles(forPaneWidth: 1200))
}

@Test func doubleClickTogglesBetweenCompactAndLastWideWidth() {
    var layout = SidebarLayout()
    #expect(layout.preferredWidth == SidebarLayout.compactWidth)

    layout.toggleDoubleClick()
    #expect(layout.preferredWidth == SidebarLayout.defaultWideWidth)

    layout.applyDrag(to: 195)
    #expect(layout.preferredWidth == 195)

    layout.toggleDoubleClick()
    #expect(layout.preferredWidth == SidebarLayout.compactWidth)

    layout.toggleDoubleClick()
    #expect(layout.preferredWidth == 195)
}
