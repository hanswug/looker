// SPDX-License-Identifier: GPL-2.0-only
import Testing

@testable import Looker

@Test func searchSessionOwnsSingleHistoryEntryAndBackReturnsToStart() {
    let start = BookLocation(spineIndex: 2, scrollFraction: 0.3)
    var history = [start]
    var index = 0
    var session = BookSearchSession()

    session.beginIfNeeded(at: start)
    // Typing without jumping does not modify history.
    #expect(history == [start])
    #expect(index == 0)

    // First jump pushes one entry.
    let hit3 = BookLocation(spineIndex: 3, scrollFraction: 0.25)
    session.recordJump(to: hit3, in: &history, historyIndex: &index)
    #expect(history == [start, hit3])
    #expect(index == 1)

    // Subsequent jumps in the same session replace that one entry.
    let hit1 = BookLocation(spineIndex: 1, scrollFraction: 0.1)
    session.recordJump(to: hit1, in: &history, historyIndex: &index)
    #expect(history == [start, hit1])
    #expect(index == 1)

    // Closing the find bar ends the session; Back returns to start (chapter 2).
    session.end()
    #expect(history[index - 1] == start)
}

@Test func jumpingBackToExactStartDropsRedundantHistoryEntry() {
    let start = BookLocation(spineIndex: 1, scrollFraction: 0.2)
    var history = [start]
    var index = 0
    var session = BookSearchSession()

    session.beginIfNeeded(at: start)
    session.recordJump(to: BookLocation(spineIndex: 3, scrollFraction: 0.5), in: &history, historyIndex: &index)
    #expect(history.count == 2)

    session.recordJump(to: start, in: &history, historyIndex: &index)
    #expect(history == [start])
    #expect(index == 0)
}

@Test func escapeAndNewSessionStartsFreshFromCurrentSpot() {
    let start1 = BookLocation(spineIndex: 2, scrollFraction: 0.0)
    var history = [start1]
    var index = 0
    var session = BookSearchSession()

    session.beginIfNeeded(at: start1)
    let hit1 = BookLocation(spineIndex: 1, scrollFraction: 0.15)
    session.recordJump(to: hit1, in: &history, historyIndex: &index)
    session.end()

    session.beginIfNeeded(at: hit1)
    let hit2 = BookLocation(spineIndex: 4, scrollFraction: 0.4)
    session.recordJump(to: hit2, in: &history, historyIndex: &index)
    session.end()

    #expect(history == [start1, hit1, hit2])
    #expect(index == 2)
}
