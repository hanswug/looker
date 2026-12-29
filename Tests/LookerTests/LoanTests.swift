// SPDX-License-Identifier: GPL-2.0-only
import Testing

@testable import Looker

private let terminal: Int32 = 100
private let helper: Int32 = 200
private let browser: Int32 = 300

/// A class, so that `#expect` can call what changes the loan.
private final class Desk {
    var loan = Loan()

    init() { loan.panelBecameKey(frontmost: terminal) }

    /// The app underneath comes back, after the dialog's window is gone or not.
    func underneathReturns(dialogStillThere: Bool = false) -> Bool {
        loan.cameToFront(terminal, isRegular: true) { _ in dialogStillThere }
    }

    @discardableResult
    func arrives(_ pid: Int32, isRegular: Bool = false) -> Bool {
        loan.cameToFront(pid, isRegular: isRegular) { _ in false }
    }

    func clicked(_ owner: Int32?) { loan.clicked(owner: owner) }
}

@Test func takesTheKeyboardBackAfterADialog() {
    let desk = Desk()
    #expect(!desk.arrives(helper))
    #expect(desk.underneathReturns())
}

@Test func triesOnlyOnce() {
    let desk = Desk()
    desk.arrives(helper)
    #expect(desk.underneathReturns())
    #expect(!desk.underneathReturns())
}

@Test func clickingTheDialogsButtonIsNotLeaving() {
    let desk = Desk()
    desk.arrives(helper)
    desk.clicked(helper)
    #expect(desk.underneathReturns())
}

@Test func leavesItWhenTheDialogIsStillThere() {
    let desk = Desk()
    desk.arrives(helper)
    #expect(!desk.underneathReturns(dialogStillThere: true))
}

@Test func leavesItWhenHeClickedElsewhereBefore() {
    let desk = Desk()
    desk.clicked(terminal)
    desk.arrives(helper)
    #expect(!desk.underneathReturns())
}

@Test func leavesItWhenHeClickedElsewhereDuringTheDialog() {
    let desk = Desk()
    desk.arrives(helper)
    desk.clicked(browser)
    #expect(!desk.underneathReturns())
}

@Test func leavesItWhenTheClickCannotBePlaced() {
    let desk = Desk()
    desk.arrives(helper)
    desk.clicked(nil)
    #expect(!desk.underneathReturns())
}

@Test func leavesItWhenHeSwitchedToAnotherAppAndBack() {
    let desk = Desk()
    desk.arrives(browser, isRegular: true)
    #expect(!desk.underneathReturns())
    desk.arrives(helper)
    #expect(!desk.underneathReturns())
}

@Test func nothingToTakeBackWithoutAnInterruption() {
    let desk = Desk()
    #expect(!desk.underneathReturns())
}

@Test func aClickBackIntoThePanelStartsAFreshLoan() {
    let desk = Desk()
    desk.clicked(browser)
    desk.loan.panelBecameKey(frontmost: terminal)
    desk.arrives(helper)
    #expect(desk.underneathReturns())
}

/// Seen in the scene: macOS's `loginwindow` comes to the front for a moment.
@Test func aPassingHelperDoesNotHideThatTheDialogIsStillThere() {
    let desk = Desk()
    let passing: Int32 = 400
    desk.arrives(helper)
    desk.arrives(passing)
    #expect(!desk.loan.cameToFront(terminal, isRegular: true) { $0 == helper })
}

@Test func takesItBackWhenAHelperPassedThroughAfterTheDialog() {
    let desk = Desk()
    desk.arrives(helper)
    desk.clicked(helper)
    desk.arrives(400)
    #expect(desk.underneathReturns())
}
