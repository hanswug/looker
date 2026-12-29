// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import Testing

@testable import Looker

@MainActor
@Test func thePanelFloatsAndOnlyBorrowsTheKeyboard() {
    _ = NSApplication.shared
    let panel = Panel()
    #expect(panel.level == .floating)
    #expect(panel.styleMask.contains(.nonactivatingPanel))
}
