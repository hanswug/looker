// SPDX-License-Identifier: GPL-2.0-only
import Testing

@testable import Looker

private struct StubTab: Identifiable, Equatable, ExpressibleByStringLiteral {
    let id: String
    init(stringLiteral value: String) { self.id = value }
}

@Test func tabStripShowsOnlyWithTwoOrMoreTabs() {
    var list = TabList<StubTab>(initial: "home")
    #expect(!list.showsTabStrip)
    list.appendAndSelect("second")
    #expect(list.showsTabStrip)
    #expect(list.selected == "second")
}

@Test func closingLastTabLeavesOneHomeTab() {
    var list = TabList<StubTab>(initial: "page")
    list.closeSelected { "home" }
    #expect(list.items == ["home"])
    #expect(list.selectedIndex == 0)
    #expect(!list.showsTabStrip)
}

@Test func closingSelectedSelectsRightElseLeft() {
    var list = TabList<StubTab>(initial: "a")
    list.appendAndSelect("b")
    list.appendAndSelect("c")
    list.select(at: 1)

    // Closing middle selects the one to its right ("c").
    list.closeSelected { "home" }
    #expect(list.items == ["a", "c"])
    #expect(list.selected == "c")

    // Closing rightmost selects the one to its left ("a").
    list.closeSelected { "home" }
    #expect(list.items == ["a"])
    #expect(list.selected == "a")
}

@Test func closingTabBeforeSelectedKeepsSelection() {
    var list = TabList<StubTab>(initial: "a")
    list.appendAndSelect("b")
    list.appendAndSelect("c")
    list.close(at: 0) { "home" }
    #expect(list.items == ["b", "c"])
    #expect(list.selected == "c")
}

@Test func insertAfterSelectedPlacesNewTabNextToCurrent() {
    var list = TabList<StubTab>(initial: "a")
    list.appendAndSelect("b")
    list.select(at: 0)
    list.insertAfterSelected("popup", fromOpener: true)
    #expect(list.items == ["a", "popup", "b"])
    #expect(list.selected == "popup")
}

@Test func closingTabOpenedFromAnotherReturnsToOpener() {
    var list = TabList<StubTab>(initial: "a")
    list.appendAndSelect("b")
    list.select(at: 0)
    list.insertAfterSelected("child", fromOpener: true)
    // "b" is to the right of "child", yet closing "child" returns to its opener "a".
    list.closeSelected { "home" }
    #expect(list.items == ["a", "b"])
    #expect(list.selected == "a")
}

@Test func closingTabWhoseOpenerAlreadyClosedFallsBackToRightElseLeft() {
    var list = TabList<StubTab>(initial: "a")
    list.appendAndSelect("b")
    list.select(at: 0)
    list.insertAfterSelected("child", fromOpener: true)
    list.close(at: 0) { "home" } // closes opener "a"
    #expect(list.selected == "child")

    list.closeSelected { "home" }
    #expect(list.items == ["b"])
    #expect(list.selected == "b")
}

@Test func closingHomepageOpenedTabFollowsRightElseLeft() {
    var list = TabList<StubTab>(initial: "home")
    list.appendAndSelect("b")
    list.select(at: 0)
    list.insertAfterSelected("fromHome", fromOpener: false)
    list.closeSelected { "home" }
    #expect(list.items == ["home", "b"])
    #expect(list.selected == "b")
}

@Test func shortcutsSelectOneBasedAndNineIsLast() {
    var list = TabList<StubTab>(initial: "a")
    list.appendAndSelect("b")
    list.appendAndSelect("c")

    list.selectByShortcut(1)
    #expect(list.selected == "a")

    list.selectByShortcut(9)
    #expect(list.selected == "c")

    list.selectByShortcut(5)
    #expect(list.selected == "c")
}

@Test func selectingAlreadyOpenFileReusesExistingTab() {
    var list = TabList<StubTab>(initial: "file:/tmp/a.pdf")
    list.appendAndSelect("file:/tmp/b.pdf")
    #expect(list.selected == "file:/tmp/b.pdf")

    let reused = list.select { $0.id == "file:/tmp/a.pdf" }
    #expect(reused)
    #expect(list.selected == "file:/tmp/a.pdf")
    #expect(list.count == 2)

    let missing = list.select { $0.id == "file:/tmp/c.pdf" }
    #expect(!missing)
    #expect(list.selected == "file:/tmp/a.pdf")
}

@Test func closeOthersKeepsOnlyChosenTab() {
    var list = TabList<StubTab>(initial: "a")
    list.appendAndSelect("b")
    list.appendAndSelect("c")

    let removed = list.closeOthers(keepingAt: 1)
    #expect(removed == ["a", "c"])
    #expect(list.items == ["b"])
    #expect(list.selected == "b")
    #expect(!list.showsTabStrip)
}

@Test func steppingGoesInOrderAndRoundAtTheEnds() {
    var list = TabList<StubTab>(initial: "a")
    list.appendAndSelect("b")
    list.appendAndSelect("c")
    list.step(by: 1)
    #expect(list.selected == "a")
    list.step(by: 1)
    #expect(list.selected == "b")
    list.step(by: -1)
    list.step(by: -1)
    #expect(list.selected == "c")
}
