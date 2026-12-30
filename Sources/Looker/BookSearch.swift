// SPDX-License-Identifier: GPL-2.0-only
import Foundation

struct BookSearchHit: Equatable, Sendable {
    let spineIndex: Int
    let chapterTitle: String
    let matchIndexInChapter: Int
    let beforeText: String
    let matchText: String
    let afterText: String
    let contextBefore: String
    let contextAfter: String
    let approxFraction: Double
}

/// Pure, Sendable search engine for EPUB chapters.
/// Uses the exact same folding rule as the in-page DOM search: NFD without U+0300...U+036F, lowercased,
/// matching left-to-right without overlap.
enum BookSearch {
    static let maxHits = 1000
    private static let snippetRadius = 50
    private static let contextBytes = 32

    static func foldQuery(_ query: String) -> String {
        fold(EpubSearch.normalizedQuery(query))
    }

    static func fold(_ text: String) -> String {
        var copy = text
        let folded = copy.withUTF8 { foldUTF8($0) }
        return String(decoding: folded, as: UTF8.self)
    }

    /// Finds non-overlapping matches in a single chapter up to `limit`, returning whether more exist.
    static func searchChapter(
        text: String,
        foldedNeedle: [UInt8],
        spineIndex: Int,
        chapterTitle: String,
        limit: Int
    ) -> (hits: [BookSearchHit], hasMore: Bool) {
        guard !foldedNeedle.isEmpty, !text.isEmpty, limit >= 0 else { return ([], false) }

        var textCopy = text
        let (foldedBytes, matchRanges, hasMore): ([UInt8], [Range<Int>], Bool) = textCopy.withUTF8 { raw in
            let folded = foldUTF8(raw)
            let (ranges, more) = findNonOverlapping(needle: foldedNeedle, in: folded, limit: limit)
            return (folded, ranges, more)
        }

        guard !matchRanges.isEmpty else { return ([], hasMore) }

        let totalUTF8 = textCopy.utf8.count
        let origMap: [Int] = textCopy.withUTF8 { buildOrigByteMap($0, foldedCount: foldedBytes.count) }

        var hits: [BookSearchHit] = []
        hits.reserveCapacity(matchRanges.count)

        for (matchIdx, fRange) in matchRanges.enumerated() {
            let origStartByte = origMap[fRange.lowerBound]
            var origEndByte = origMap[fRange.upperBound]
            if origEndByte <= origStartByte {
                origEndByte = nextScalarBoundary(in: textCopy, afterUTF8Offset: origStartByte)
            }

            let startIndex = textCopy.utf8.index(textCopy.startIndex, offsetBy: origStartByte)
            let endIndex = textCopy.utf8.index(textCopy.startIndex, offsetBy: origEndByte)
            let (before, after) = makeSnippet(in: textCopy, matchStart: startIndex, matchEnd: endIndex)
            let matchText = String(textCopy[startIndex..<endIndex])

            let ctxBefore = utf8Slice(foldedBytes, from: max(0, fRange.lowerBound - contextBytes), to: fRange.lowerBound)
            let ctxAfter = utf8Slice(foldedBytes, from: fRange.upperBound, to: min(foldedBytes.count, fRange.upperBound + contextBytes))
            let approx = totalUTF8 > 0 ? Double(origStartByte) / Double(totalUTF8) : 0

            hits.append(BookSearchHit(
                spineIndex: spineIndex,
                chapterTitle: chapterTitle,
                matchIndexInChapter: matchIdx,
                beforeText: before,
                matchText: matchText,
                afterText: after,
                contextBefore: ctxBefore,
                contextAfter: ctxAfter,
                approxFraction: approx
            ))
        }
        return (hits, hasMore)
    }

    /// Returns the first hit at or after the reader's place, or `nil` if none has arrived yet.
    static func firstHitAtOrAfter(
        in hits: [BookSearchHit],
        spineIndex: Int,
        scrollFraction: Double
    ) -> Int? {
        hits.firstIndex(where: {
            $0.spineIndex > spineIndex
                || ($0.spineIndex == spineIndex && $0.approxFraction + 0.0001 >= scrollFraction)
        })
    }

    /// Picks the first hit at or after the reader's current chapter and scroll fraction, else 0.
    static func initialSelectedIndex(
        in hits: [BookSearchHit],
        spineIndex: Int,
        scrollFraction: Double
    ) -> Int? {
        guard !hits.isEmpty else { return nil }
        return firstHitAtOrAfter(in: hits, spineIndex: spineIndex, scrollFraction: scrollFraction) ?? 0
    }

    static func steppedIndex(from current: Int?, count: Int, backwards: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return backwards ? count - 1 : 0 }
        let delta = backwards ? -1 : 1
        return ((current + delta) % count + count) % count
    }

    static func searchStream(
        texts: [String],
        chapterTitles: [String],
        foldedNeedle: [UInt8],
        maxHits: Int = BookSearch.maxHits
    ) -> AsyncStream<(hits: [BookSearchHit], reachedLimit: Bool)> {
        AsyncStream { continuation in
            let worker = Task.detached(priority: .userInitiated) {
                var collected = 0
                var pending: [BookSearchHit] = []
                var lastFlush = ContinuousClock.now

                for spineIndex in 0..<texts.count {
                    if Task.isCancelled { break }
                    let remaining = maxHits - collected
                    let (hits, hasMore) = autoreleasepool {
                        BookSearch.searchChapter(
                            text: texts[spineIndex],
                            foldedNeedle: foldedNeedle,
                            spineIndex: spineIndex,
                            chapterTitle: chapterTitles[spineIndex],
                            limit: remaining
                        )
                    }
                    if !hits.isEmpty {
                        collected += hits.count
                        pending.append(contentsOf: hits)
                    }
                    let reachedLimit = hasMore
                    let elapsed = ContinuousClock.now - lastFlush
                    if reachedLimit || pending.count >= 16 || (!pending.isEmpty && elapsed >= .milliseconds(25)) {
                        if Task.isCancelled { break }
                        continuation.yield((pending, reachedLimit))
                        pending.removeAll(keepingCapacity: true)
                        lastFlush = ContinuousClock.now
                    }
                    if reachedLimit { break }
                }

                if !Task.isCancelled && !pending.isEmpty {
                    continuation.yield((pending, false))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in worker.cancel() }
        }
    }

    /// When the rendered page's match count differs from the list's, picks the candidate whose
    /// folded before/after context best matches, breaking ties by nearest index to `targetIndex`.
    static func chooseBestMatch(
        targetIndex: Int,
        contextBefore: String,
        contextAfter: String,
        candidates: [(before: String, after: String)]
    ) -> Int? {
        guard !candidates.isEmpty else { return nil }
        let wantBefore = Array(contextBefore.utf8)
        let wantAfter = Array(contextAfter.utf8)

        var bestIdx = 0
        var bestScore = -1
        var bestDist = Int.max

        for (i, cand) in candidates.enumerated() {
            let score = commonSuffixLength(Array(cand.before.utf8), wantBefore)
                + commonPrefixLength(Array(cand.after.utf8), wantAfter)
            let dist = abs(i - targetIndex)
            if score > bestScore || (score == bestScore && dist < bestDist) {
                bestScore = score
                bestDist = dist
                bestIdx = i
            }
        }
        return bestIdx
    }

    // MARK: - Folding & Byte Matching

    private static func foldUTF8(_ bytes: UnsafeBufferPointer<UInt8>) -> [UInt8] {
        let n = bytes.count
        var out: [UInt8] = []
        out.reserveCapacity(n)
        var i = 0
        while i < n {
            let b = bytes[i]
            if b < 0x80 {
                out.append((b >= 0x41 && b <= 0x5A) ? (b + 32) : b)
                i += 1
            } else {
                let (scalar, step) = decodeScalar(in: bytes, at: i)
                appendFoldedScalar(scalar, to: &out)
                i += step
            }
        }
        return out
    }

    private static func buildOrigByteMap(_ bytes: UnsafeBufferPointer<UInt8>, foldedCount: Int) -> [Int] {
        let n = bytes.count
        var map: [Int] = []
        map.reserveCapacity(foldedCount + 1)
        var scratch: [UInt8] = []
        scratch.reserveCapacity(12)
        var i = 0
        while i < n {
            let b = bytes[i]
            if b < 0x80 {
                map.append(i)
                i += 1
            } else {
                let (scalar, step) = decodeScalar(in: bytes, at: i)
                scratch.removeAll(keepingCapacity: true)
                appendFoldedScalar(scalar, to: &scratch)
                for _ in 0..<scratch.count {
                    map.append(i)
                }
                i += step
            }
        }
        map.append(n)
        return map
    }

    private static func decodeScalar(in bytes: UnsafeBufferPointer<UInt8>, at i: Int) -> (UnicodeScalar, Int) {
        let n = bytes.count
        let b0 = bytes[i]
        if b0 >= 0xC2 && b0 <= 0xDF && i + 1 < n {
            let cp = (UInt32(b0 & 0x1F) << 6) | UInt32(bytes[i + 1] & 0x3F)
            if let s = UnicodeScalar(cp) { return (s, 2) }
        } else if b0 >= 0xE0 && b0 <= 0xEF && i + 2 < n {
            let cp = (UInt32(b0 & 0x0F) << 12)
                | (UInt32(bytes[i + 1] & 0x3F) << 6)
                | UInt32(bytes[i + 2] & 0x3F)
            if let s = UnicodeScalar(cp) { return (s, 3) }
        } else if b0 >= 0xF0 && b0 <= 0xF4 && i + 3 < n {
            let cp = (UInt32(b0 & 0x07) << 18)
                | (UInt32(bytes[i + 1] & 0x3F) << 12)
                | (UInt32(bytes[i + 2] & 0x3F) << 6)
                | UInt32(bytes[i + 3] & 0x3F)
            if let s = UnicodeScalar(cp) { return (s, 4) }
        }
        return (UnicodeScalar(0xFFFD)!, 1)
    }

    private static let fastTableEnd: UInt32 = 0x3000

    /// Precomputed folded UTF-8 bytes for U+0080..<U+3000 (Latin accents, curly quotes, dashes, Greek, Cyrillic).
    private static let foldedTable: (bytes: [UInt8], offsets: [Int]) = {
        let count = Int(fastTableEnd - 0x80)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(count * 3)
        var offsets: [Int] = []
        offsets.reserveCapacity(count + 1)
        for v in UInt32(0x80)..<fastTableEnd {
            offsets.append(bytes.count)
            if let scalar = UnicodeScalar(v) {
                appendFoldedScalarSlow(scalar, to: &bytes)
            }
        }
        offsets.append(bytes.count)
        return (bytes, offsets)
    }()

    private static func appendFoldedScalar(_ scalar: UnicodeScalar, to out: inout [UInt8]) {
        let v = scalar.value
        if v >= 0x80 && v < fastTableEnd {
            let idx = Int(v - 0x80)
            let start = foldedTable.offsets[idx]
            let end = foldedTable.offsets[idx + 1]
            if start < end {
                out.append(contentsOf: foldedTable.bytes[start..<end])
            }
            return
        }
        appendFoldedScalarSlow(scalar, to: &out)
    }

    private static func appendFoldedScalarSlow(_ scalar: UnicodeScalar, to out: inout [UInt8]) {
        // Matches JS: s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase()
        let decomposed = String(scalar).decomposedStringWithCanonicalMapping
        var stripped = String.UnicodeScalarView()
        for s in decomposed.unicodeScalars where !(0x0300...0x036F).contains(s.value) {
            stripped.append(s)
        }
        let lowered = String(stripped).lowercased()
        for b in lowered.utf8 {
            out.append(b)
        }
    }

    private static func findNonOverlapping(
        needle: [UInt8],
        in haystack: [UInt8],
        limit: Int
    ) -> (ranges: [Range<Int>], hasMore: Bool) {
        let m = needle.count
        let n = haystack.count
        guard m > 0, n >= m else { return ([], false) }

        let first = needle[0]
        let lastLimit = n - m
        var ranges: [Range<Int>] = []
        var i = 0

        while i <= lastLimit {
            if haystack[i] == first {
                var matched = true
                var k = 1
                while k < m {
                    if haystack[i + k] != needle[k] {
                        matched = false
                        break
                    }
                    k += 1
                }
                if matched {
                    if ranges.count == limit {
                        return (ranges, true)
                    }
                    ranges.append(i..<(i + m))
                    i += m
                    continue
                }
            }
            i += 1
        }
        return (ranges, false)
    }

    // MARK: - Snippets & Context

    private static func makeSnippet(
        in text: String,
        matchStart: String.Index,
        matchEnd: String.Index
    ) -> (before: String, after: String) {
        var beforeStart = matchStart
        var steps = 0
        while beforeStart > text.startIndex && steps < snippetRadius {
            beforeStart = text.index(before: beforeStart)
            steps += 1
        }
        let cutStart = beforeStart > text.startIndex
        var beforeSlice = text[beforeStart..<matchStart]
        if cutStart, let space = beforeSlice.firstIndex(where: \.isWhitespace) {
            let trimmed = beforeSlice[space...].drop(while: \.isWhitespace)
            if !trimmed.isEmpty { beforeSlice = trimmed }
        }
        let beforeText = (cutStart ? "…" : "") + String(beforeSlice)

        var afterEnd = matchEnd
        steps = 0
        while afterEnd < text.endIndex && steps < snippetRadius {
            afterEnd = text.index(after: afterEnd)
            steps += 1
        }
        let cutEnd = afterEnd < text.endIndex
        var afterSlice = text[matchEnd..<afterEnd]
        if cutEnd, let space = afterSlice.lastIndex(where: \.isWhitespace) {
            let trimmed = afterSlice[..<space]
            if !trimmed.isEmpty { afterSlice = trimmed }
        }
        let afterText = String(afterSlice) + (cutEnd ? "…" : "")
        return (beforeText, afterText)
    }

    private static func nextScalarBoundary(in text: String, afterUTF8Offset offset: Int) -> Int {
        let idx = text.utf8.index(text.startIndex, offsetBy: offset)
        guard idx < text.endIndex else { return text.utf8.count }
        let next = text.unicodeScalars.index(after: idx)
        return text.utf8.distance(from: text.startIndex, to: next)
    }

    private static func utf8Slice(_ bytes: [UInt8], from start: Int, to end: Int) -> String {
        guard start < end else { return "" }
        var s = start
        while s < end && (bytes[s] & 0xC0) == 0x80 { s += 1 }
        var e = end
        while e > s && e < bytes.count && (bytes[e] & 0xC0) == 0x80 { e -= 1 }
        guard s < e else { return "" }
        return String(decoding: bytes[s..<e], as: UTF8.self)
    }

    private static func commonPrefixLength(_ a: [UInt8], _ b: [UInt8]) -> Int {
        let n = min(a.count, b.count)
        var k = 0
        while k < n && a[k] == b[k] { k += 1 }
        return k
    }

    private static func commonSuffixLength(_ a: [UInt8], _ b: [UInt8]) -> Int {
        let n = min(a.count, b.count)
        var k = 0
        while k < n && a[a.count - 1 - k] == b[b.count - 1 - k] { k += 1 }
        return k
    }
}
