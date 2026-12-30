// SPDX-License-Identifier: GPL-2.0-only
import Foundation
import Testing

@testable import Looker

@Test func snippetsCutAtWordsAtStartEndAndMiddle() {
    // At very start: no leading ellipsis.
    let startText = "Anchor word followed by " + String(repeating: "padding ", count: 12) + "end."
    let startHits = BookSearch.searchChapter(
        text: startText, foldedNeedle: Array("anchor".utf8), spineIndex: 0, chapterTitle: "Ch 1", limit: 10
    ).hits
    #expect(startHits.count == 1)
    #expect(startHits[0].beforeText == "")
    #expect(startHits[0].matchText == "Anchor")
    #expect(startHits[0].afterText.hasSuffix("…"))
    #expect(!startHits[0].afterText.hasSuffix(" …"))

    // At very end: no trailing ellipsis.
    let endText = "Start " + String(repeating: "padding ", count: 12) + "final target"
    let endHits = BookSearch.searchChapter(
        text: endText, foldedNeedle: Array("target".utf8), spineIndex: 0, chapterTitle: "Ch 1", limit: 10
    ).hits
    #expect(endHits.count == 1)
    #expect(endHits[0].beforeText.hasPrefix("…"))
    #expect(endHits[0].matchText == "target")
    #expect(endHits[0].afterText == "")

    // Match longer than the 50-char snippet window is preserved intact.
    let longMatch = String(repeating: "longword ", count: 10).trimmingCharacters(in: .whitespaces)
    let longText = "Intro before " + longMatch + " outro after."
    let longHits = BookSearch.searchChapter(
        text: longText, foldedNeedle: Array(BookSearch.fold(longMatch).utf8), spineIndex: 0, chapterTitle: "Ch 1", limit: 10
    ).hits
    #expect(longHits.count == 1)
    #expect(longHits[0].matchText == longMatch)
}

@Test func snippetsPreserveAccentsLigaturesAndDottedI() {
    let text = "In \u{0130}stanbul a \u{FB01}ne caf\u{00E9} served e\u{0301}clairs."

    let istanbul = BookSearch.searchChapter(
        text: text, foldedNeedle: Array(BookSearch.fold("istanbul").utf8), spineIndex: 0, chapterTitle: "Ch 1", limit: 10
    ).hits
    #expect(istanbul.count == 1)
    #expect(istanbul[0].matchText == "\u{0130}stanbul")

    let cafe = BookSearch.searchChapter(
        text: text, foldedNeedle: Array(BookSearch.fold("cafe").utf8), spineIndex: 0, chapterTitle: "Ch 1", limit: 10
    ).hits
    #expect(cafe.count == 1)
    #expect(cafe[0].matchText == "caf\u{00E9}")
    #expect(cafe[0].beforeText.contains("\u{FB01}ne"))

    let eclairs = BookSearch.searchChapter(
        text: text, foldedNeedle: Array(BookSearch.fold("eclairs").utf8), spineIndex: 0, chapterTitle: "Ch 1", limit: 10
    ).hits
    #expect(eclairs.count == 1)
    #expect(eclairs[0].matchText == "e\u{0301}clairs")
}

@Test func nonOverlappingMatchesAnd1000Limit() {
    let nonOverlap = BookSearch.searchChapter(
        text: "aaaa", foldedNeedle: Array("aa".utf8), spineIndex: 0, chapterTitle: "Ch 1", limit: 10
    )
    #expect(nonOverlap.hits.count == 2)
    #expect(!nonOverlap.hasMore)

    let many = String(repeating: "x ", count: 1200)
    let capped = BookSearch.searchChapter(
        text: many, foldedNeedle: Array("x".utf8), spineIndex: 0, chapterTitle: "Ch 1", limit: BookSearch.maxHits
    )
    #expect(capped.hits.count == BookSearch.maxHits)
    #expect(capped.hasMore == true)
}

@Test func countsOrderInitialSelectionAndSteppingRoundBook() {
    let chapters = ["alpha beta", "gamma", "beta delta beta"]
    var allHits: [BookSearchHit] = []
    for (i, text) in chapters.enumerated() {
        let res = BookSearch.searchChapter(
            text: text, foldedNeedle: Array("beta".utf8), spineIndex: i, chapterTitle: "Chapter \(i + 1)", limit: 100
        )
        allHits.append(contentsOf: res.hits)
    }
    #expect(allHits.map(\.spineIndex) == [0, 2, 2])
    #expect(allHits.map(\.matchIndexInChapter) == [0, 0, 1])

    // Reader at start of chapter 1 -> first hit at or after is index 1 (chapter 2, match 0).
    #expect(BookSearch.initialSelectedIndex(in: allHits, spineIndex: 1, scrollFraction: 0.0) == 1)
    // Reader past all hits -> falls back to first hit (0).
    #expect(BookSearch.initialSelectedIndex(in: allHits, spineIndex: 2, scrollFraction: 0.99) == 0)

    // Stepping forwards and backwards wraps around the book.
    #expect(BookSearch.steppedIndex(from: 2, count: 3, backwards: false) == 0)
    #expect(BookSearch.steppedIndex(from: 0, count: 3, backwards: true) == 2)
}

@Test func contextDisambiguationWhenPageCountsDiffer() {
    let candidates = [
        (before: "the red ", after: " sat quietly"),
        (before: "a blue ", after: " ran fast"),
        (before: "a blue ", after: " ran fast"),
    ]
    // Context picks candidate 1 or 2 over 0; tie-breaker picks nearest to targetIndex.
    #expect(BookSearch.chooseBestMatch(
        targetIndex: 2, contextBefore: "a blue ", contextAfter: " ran fast", candidates: candidates
    ) == 2)
    #expect(BookSearch.chooseBestMatch(
        targetIndex: 0, contextBefore: "a blue ", contextAfter: " ran fast", candidates: candidates
    ) == 1)
}

@Test func cancelledSearchStreamDeliversNothingAfterCancel() async {
    let chapters = Array(repeating: String(repeating: "needle ", count: 20), count: 80)
    let titles = chapters.indices.map { "Chapter \($0 + 1)" }
    let stream = BookSearch.searchStream(
        texts: chapters, chapterTitles: titles, foldedNeedle: Array("needle".utf8), maxHits: 1000
    )

    let task = Task {
        var batches = 0
        for await _ in stream {
            batches += 1
            if batches == 1 { break }
        }
        return batches
    }
    #expect(await task.value == 1)

    let cancelledTask = Task { () -> Int in
        var late = 0
        let s = BookSearch.searchStream(
            texts: chapters, chapterTitles: titles, foldedNeedle: Array("needle".utf8), maxHits: 1000
        )
        for await _ in s {
            if Task.isCancelled { late += 1 }
        }
        return late
    }
    cancelledTask.cancel()
    #expect(await cancelledTask.value == 0)
}
