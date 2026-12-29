// SPDX-License-Identifier: GPL-2.0-only
import Testing

@testable import Looker

private let looker: Int32 = 10
private let safari: Int32 = 20
private let helper: Int32 = 30

@Test func unpinnedHidesOnClickInRegularApp() {
    let policy = PinPolicy(isPinned: false)
    #expect(policy.shouldHideOnClick(ownerPID: safari, ownPID: looker, isRegularApp: true, isMenuBar: false))
}

@Test func pinnedNeverHidesOnClick() {
    let policy = PinPolicy(isPinned: true)
    #expect(!policy.shouldHideOnClick(ownerPID: safari, ownPID: looker, isRegularApp: true, isMenuBar: false))
}

@Test func clickInOwnWindowNeverHides() {
    let policy = PinPolicy(isPinned: false)
    #expect(!policy.shouldHideOnClick(ownerPID: looker, ownPID: looker, isRegularApp: true, isMenuBar: false))
}

@Test func clickInAccessoryOrDialogNeverHides() {
    let policy = PinPolicy(isPinned: false)
    #expect(!policy.shouldHideOnClick(ownerPID: helper, ownPID: looker, isRegularApp: false, isMenuBar: false))
}

@Test func clickInMenuBarNeverHides() {
    let policy = PinPolicy(isPinned: false)
    #expect(!policy.shouldHideOnClick(ownerPID: safari, ownPID: looker, isRegularApp: true, isMenuBar: true))
}

@Test func clickWithUnknownOwnerNeverHides() {
    let policy = PinPolicy(isPinned: false)
    #expect(!policy.shouldHideOnClick(ownerPID: nil, ownPID: looker, isRegularApp: true, isMenuBar: false))
}

@Test func dragFromFinderOntoPanelKeepsPanelOpen() {
    var policy = PinPolicy(isPinned: false)
    policy.mouseDownOutside(ownerPID: safari, ownPID: looker, isRegularApp: true, isMenuBar: false)
    #expect(policy.pendingHide)
    policy.droppedOnPanel()
    #expect(!policy.pendingHide)
    let hides1 = policy.mouseReleased(inPanel: true)
    #expect(!hides1)
}

@Test func releaseInsidePanelDoesNotHideEvenWithoutDropCallback() {
    var policy = PinPolicy(isPinned: false)
    policy.mouseDownOutside(ownerPID: safari, ownPID: looker, isRegularApp: true, isMenuBar: false)
    let hides2 = policy.mouseReleased(inPanel: true)
    #expect(!hides2)
    #expect(!policy.pendingHide)
}

@Test func clickOrDragEndingOutsidePanelHidesOnRelease() {
    var policy = PinPolicy(isPinned: false)
    policy.mouseDownOutside(ownerPID: safari, ownPID: looker, isRegularApp: true, isMenuBar: false)
    let hides3 = policy.mouseReleased(inPanel: false)
    #expect(hides3)
    let hides4 = policy.mouseReleased(inPanel: false)
    #expect(!hides4)
}

@Test func dragFromAccessoryNeverQueuesHide() {
    var policy = PinPolicy(isPinned: false)
    policy.mouseDownOutside(ownerPID: helper, ownPID: looker, isRegularApp: false, isMenuBar: false)
    #expect(!policy.pendingHide)
    let hides5 = policy.mouseReleased(inPanel: false)
    #expect(!hides5)
}
