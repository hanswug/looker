// SPDX-License-Identifier: GPL-2.0-only
import AppKit

/// A panel over everything. It only borrows the keyboard (non-activating): the app
/// underneath stays the front app. Really activating was tried and was no better.
final class Panel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 640),
            styleMask: [.titled, .resizable, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: false)
        title = "Looker"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        animationBehavior = .none
        isReleasedWhenClosed = false
        isRestorable = false
        contentMinSize = NSSize(width: 420, height: 320)
        // The key is the way in and out, so no traffic lights.
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        // He moves and resizes it by hand, and it comes back the way he left it.
        if !setFrameUsingName("Looker") { center() }
        setFrameAutosaveName("Looker")
    }

    override var canBecomeKey: Bool { true }
}
