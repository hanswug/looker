// SPDX-License-Identifier: GPL-2.0-only
import Foundation

struct BookLocation: Equatable, Sendable {
    var spineIndex: Int
    var scrollFraction: Double
    var fragment: String? = nil
}

/// Pure bookkeeping for one in-book find session (from opening/first query until cleared/closed).
/// Typing does not move the page; from the first jump onward, the session owns at most one history
/// entry so Back always returns to where the reader was before the search.
struct BookSearchSession: Sendable {
    private(set) var isActive = false
    private(set) var start: BookLocation?
    private(set) var ownedHistoryIndex: Int?

    mutating func beginIfNeeded(at location: BookLocation) {
        guard !isActive else { return }
        isActive = true
        start = location
        ownedHistoryIndex = nil
    }

    /// Records a jump to a search hit. Pushes once on the first jump away from `start`,
    /// then updates that single history entry for all subsequent jumps in the same session.
    mutating func recordJump(
        to location: BookLocation,
        in history: inout [BookLocation],
        historyIndex: inout Int
    ) {
        guard isActive else { return }

        if let owned = ownedHistoryIndex, history.indices.contains(owned) {
            if let start, isSameSpot(location, start), owned > 0 {
                history.remove(at: owned)
                historyIndex = owned - 1
                ownedHistoryIndex = nil
            } else {
                history[owned] = location
                historyIndex = owned
            }
            return
        }

        if let start, isSameSpot(location, start) {
            return
        }

        if let start, history.indices.contains(historyIndex) {
            history[historyIndex].scrollFraction = start.scrollFraction
        }
        if historyIndex + 1 < history.count {
            history.removeSubrange((historyIndex + 1)...)
        }
        history.append(location)
        historyIndex = history.count - 1
        ownedHistoryIndex = historyIndex
    }

    mutating func end() {
        isActive = false
        start = nil
        ownedHistoryIndex = nil
    }

    private func isSameSpot(_ a: BookLocation, _ b: BookLocation) -> Bool {
        a.spineIndex == b.spineIndex && abs(a.scrollFraction - b.scrollFraction) < 0.005
    }
}
