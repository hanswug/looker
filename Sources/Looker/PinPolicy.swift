// SPDX-License-Identifier: GPL-2.0-only

/// Decides whether an outside click or drag should hide the panel.
/// Hides on release outside the panel, never on mouse-down, so dragging from Finder works.
struct PinPolicy: Sendable {
    var isPinned = false
    private(set) var pendingHide = false

    func shouldHideOnClick(
        ownerPID: Int32?,
        ownPID: Int32,
        isRegularApp: Bool,
        isMenuBar: Bool
    ) -> Bool {
        guard !isPinned else { return false }
        guard let ownerPID, ownerPID != ownPID else { return false }
        guard !isMenuBar else { return false }
        return isRegularApp
    }

    mutating func mouseDownOutside(
        ownerPID: Int32?,
        ownPID: Int32,
        isRegularApp: Bool,
        isMenuBar: Bool
    ) {
        if shouldHideOnClick(ownerPID: ownerPID, ownPID: ownPID, isRegularApp: isRegularApp, isMenuBar: isMenuBar) {
            pendingHide = true
        }
    }

    mutating func droppedOnPanel() {
        pendingHide = false
    }

    /// Returns true if the panel should hide now that the mouse button was released.
    mutating func mouseReleased(inPanel: Bool) -> Bool {
        guard pendingHide else { return false }
        pendingHide = false
        guard !isPinned else { return false }
        return !inPanel
    }

    mutating func reset() {
        pendingHide = false
    }
}
