// SPDX-License-Identifier: GPL-2.0-only
// The idea of "did he move on himself" is from noot (kai, MIT); the signs for
// "interrupted or left on purpose" are from OmniPages.

/// What happened since the panel last had the keyboard, and whether to take it back.
/// The panel only borrows the keyboard, so closing needs nothing from here: macOS
/// hands it back by itself. A dialog that comes to the front ends the loan.
struct Loan {
    /// The app the panel floats over. It stays the front app while the loan holds.
    private(set) var underneath: Int32?
    /// Everyone without a Dock icon who came to the front meanwhile. More than one,
    /// because `loginwindow` can pass through right after a dialog.
    private var interrupters: Set<Int32> = []
    private var wentElsewhere = false

    mutating func panelBecameKey(frontmost: Int32?) {
        underneath = frontmost
        interrupters = []
        wentElsewhere = false
    }

    /// A click outside our own windows. `owner` is whose window it landed on, if known.
    mutating func clicked(owner: Int32?) {
        if owner.map(interrupters.contains) != true { wentElsewhere = true }
    }

    /// An app came to the front while the panel is up without the keyboard.
    /// True means: take the keyboard back, now and only now.
    /// - Parameters:
    ///   - isRegular: has a Dock icon. He can switch to such an app himself, and
    ///     its windows stay after a dialog, so it is never a mere interruption.
    ///   - hasWindows: whether that process still has a window on screen.
    mutating func cameToFront(_ pid: Int32, isRegular: Bool, hasWindows: (Int32) -> Bool) -> Bool {
        if pid == underneath {
            guard !interrupters.isEmpty else { return false }
            let gone = interrupters
            interrupters = []
            // A window of theirs still being there means he walked away from the dialog.
            return !wentElsewhere && !gone.contains(where: hasWindows)
        }
        if isRegular {
            wentElsewhere = true
        } else {
            interrupters.insert(pid)
        }
        return false
    }
}
