// SPDX-License-Identifier: GPL-2.0-only
import Foundation
import WebKit

extension BookTab {
    func clearSearchState() {
        findTask?.cancel()
        findTask = nil
        jumpTask?.cancel()
        jumpTask = nil
        searchSession.end()
        activeSearchQuery = ""
        searchHits.removeAll(keepingCapacity: true)
        searchReachedLimit = false
        selectedHitIndex = nil
        hasJumpedToSelectedHit = false
        pendingReturnJump = false
        findStatus = nil
        resultsView.reset()
        updateResultsHeight()
    }

    func find(_ query: String, backwards: Bool, incremental: Bool = false) {
        guard let book, !isShowingError else { return }
        let normalized = EpubSearch.normalizedQuery(query)
        if normalized.isEmpty {
            findGeneration &+= 1
            clearSearchState()
            evaluateReaderJS("window.__looker && window.__looker.clearSelection()")
            onChange?()
            return
        }

        if incremental {
            guard normalized != activeSearchQuery else { return }
            startBookSearch(query: normalized, book: book)
            return
        }

        if normalized != activeSearchQuery {
            startBookSearch(query: normalized, book: book)
            if !backwards { pendingReturnJump = true }
            return
        }

        if !hasJumpedToSelectedHit, !backwards {
            if let current = selectedHitIndex {
                jumpToHit(at: current)
            } else if findTask != nil {
                pendingReturnJump = true
            }
            return
        }

        guard !searchHits.isEmpty else { return }
        if let next = BookSearch.steppedIndex(from: selectedHitIndex, count: searchHits.count, backwards: backwards) {
            jumpToHit(at: next)
        }
    }

    func moveFindSelection(backwards: Bool) -> Bool {
        guard !searchHits.isEmpty else { return false }
        if !hasJumpedToSelectedHit, let current = selectedHitIndex {
            jumpToHit(at: current)
            return true
        }
        guard let next = BookSearch.steppedIndex(from: selectedHitIndex, count: searchHits.count, backwards: backwards) else {
            return false
        }
        jumpToHit(at: next)
        return true
    }

    func jumpToHit(at hitIndex: Int) {
        guard searchHits.indices.contains(hitIndex), let book else { return }
        selectedHitIndex = hitIndex
        hasJumpedToSelectedHit = true
        resultsView.selectHit(at: hitIndex)
        updateFindStatus()
        onChange?()

        let hit = searchHits[hitIndex]
        let query = activeSearchQuery
        let expectedCount = searchHits.count(where: { $0.spineIndex == hit.spineIndex })
        jumpTask?.cancel()
        jumpTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if self.currentSpineIndex != hit.spineIndex || !self.hasLoadedChapter {
                self.loadChapter(hit.spineIndex, scroll: .top, historyMode: .none)
                let loaded = await self.waitForChapterReady()
                guard !Task.isCancelled, loaded else { return }
            }
            guard self.book === book else { return }
            _ = await self.selectMatchOnPage(
                query: query,
                targetIndex: hit.matchIndexInChapter,
                expectedCount: expectedCount,
                contextBefore: hit.contextBefore,
                contextAfter: hit.contextAfter
            )
            guard !Task.isCancelled else { return }
            let fraction = await self.readScrollFraction() ?? self.currentScrollFraction
            guard !Task.isCancelled else { return }
            self.currentScrollFraction = fraction
            self.searchSession.recordJump(
                to: BookLocation(spineIndex: hit.spineIndex, scrollFraction: fraction),
                in: &self.history,
                historyIndex: &self.historyIndex
            )
            self.onChange?()
        }
    }

    // MARK: - Streaming Chapter Search

    private func startBookSearch(query: String, book: EpubBook) {
        findGeneration &+= 1
        let generation = findGeneration
        findTask?.cancel()
        findTask = nil
        jumpTask?.cancel()
        jumpTask = nil

        searchSession.beginIfNeeded(at: BookLocation(spineIndex: currentSpineIndex, scrollFraction: currentScrollFraction))
        activeSearchQuery = query
        searchHits.removeAll(keepingCapacity: true)
        searchReachedLimit = false
        selectedHitIndex = nil
        hasJumpedToSelectedHit = false
        pendingReturnJump = false
        findStatus = nil

        // Mark all hits on the current page immediately without moving the scroll position.
        evaluateReaderJS("window.__looker && window.__looker.setHighlights(\(jsString(query)))")

        let originSpine = currentSpineIndex
        let originFraction = currentScrollFraction
        let chapterTitles = (0..<book.spine.count).map { book.chapterTitle(forSpineIndex: $0) }
        let foldedNeedle = Array(BookSearch.fold(query).utf8)

        findTask = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let texts = await self.loadAllChapterTexts(for: book) else { return }
            guard !Task.isCancelled, self.findGeneration == generation else { return }

            let stream = BookSearch.searchStream(
                texts: texts,
                chapterTitles: chapterTitles,
                foldedNeedle: foldedNeedle,
                maxHits: BookSearch.maxHits
            )

            // Keep previous rows and height until the first batch arrives or the search finishes empty.
            var awaitingFirstBatch = true

            for await batch in stream {
                guard !Task.isCancelled, self.findGeneration == generation else { return }
                if !batch.hits.isEmpty {
                    self.searchHits.append(contentsOf: batch.hits)
                    if awaitingFirstBatch {
                        self.resultsView.replaceHits(batch.hits)
                        awaitingFirstBatch = false
                    } else {
                        self.resultsView.appendHits(batch.hits)
                    }
                }
                if batch.reachedLimit {
                    self.searchReachedLimit = true
                }
                if !self.hasJumpedToSelectedHit, self.selectedHitIndex == nil {
                    if let certain = BookSearch.firstHitAtOrAfter(
                        in: self.searchHits, spineIndex: originSpine, scrollFraction: originFraction)
                    {
                        self.selectedHitIndex = certain
                        self.resultsView.selectHit(at: certain)
                        if self.pendingReturnJump {
                            self.pendingReturnJump = false
                            self.jumpToHit(at: certain)
                        }
                    } else {
                        self.resultsView.selectHit(at: nil)
                    }
                }
                self.updateFindStatus()
                self.updateResultsHeight()
                self.onChange?()
            }

            guard !Task.isCancelled, self.findGeneration == generation else { return }
            self.findTask = nil
            if awaitingFirstBatch {
                self.resultsView.reset()
            } else if !self.hasJumpedToSelectedHit, self.selectedHitIndex == nil, !self.searchHits.isEmpty {
                self.selectedHitIndex = 0
                self.resultsView.selectHit(at: 0)
                if self.pendingReturnJump {
                    self.pendingReturnJump = false
                    self.jumpToHit(at: 0)
                }
            }
            self.pendingReturnJump = false
            self.updateFindStatus(finished: true)
            self.updateResultsHeight()
            self.onChange?()
        }
    }

    private func updateFindStatus(finished: Bool = false) {
        guard !activeSearchQuery.isEmpty else { findStatus = nil; return }
        if searchHits.isEmpty {
            findStatus = finished ? "No matches" : nil
            return
        }
        let countText = searchReachedLimit
            ? "\(BookSearch.maxHits.formatted())+"
            : searchHits.count.formatted()
        if hasJumpedToSelectedHit, let idx = selectedHitIndex {
            findStatus = "\((idx + 1).formatted()) of \(countText)"
        } else if searchReachedLimit {
            findStatus = countText
        } else {
            findStatus = searchHits.count == 1 ? "1 match" : "\(countText) matches"
        }
    }

    private func selectMatchOnPage(
        query: String,
        targetIndex: Int,
        expectedCount: Int,
        contextBefore: String,
        contextAfter: String
    ) async -> Bool {
        let js = """
        window.__looker ? window.__looker.selectMatch(\(jsString(query)), \(targetIndex), \(expectedCount), \(jsString(contextBefore)), \(jsString(contextAfter))) : false
        """
        return await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(js, in: nil, in: scriptWorld) { result in
                if case .success(let value) = result, let ok = value as? Bool {
                    continuation.resume(returning: ok)
                } else {
                    continuation.resume(returning: false)
                }
            }
        }
    }

    // MARK: - Shared Chapter Plain-Text Extraction

    private func loadAllChapterTexts(for book: EpubBook) async -> [String]? {
        if let cached = chapterTexts { return cached }
        let task: Task<[String]?, Never>
        if let existing = chapterTextsTask {
            task = existing
        } else {
            let created = Task.detached(priority: .userInitiated) { () -> [String]? in
                let total = book.spine.count
                guard total > 0 else { return [] }
                let maxConcurrent = min(4, total)
                var results = Array(repeating: "", count: total)

                await withTaskGroup(of: (Int, String)?.self) { group in
                    var nextIndex = 0
                    for _ in 0..<maxConcurrent {
                        let idx = nextIndex
                        nextIndex += 1
                        group.addTask {
                            guard !Task.isCancelled else { return nil }
                            return (idx, autoreleasepool { book.plainText(ofSpineItem: idx) })
                        }
                    }

                    while let item = await group.next() {
                        if let (idx, text) = item { results[idx] = text }
                        if Task.isCancelled { group.cancelAll(); break }
                        if nextIndex < total {
                            let idx = nextIndex
                            nextIndex += 1
                            group.addTask {
                                guard !Task.isCancelled else { return nil }
                                return (idx, autoreleasepool { book.plainText(ofSpineItem: idx) })
                            }
                        }
                    }
                }
                return Task.isCancelled ? nil : results
            }
            chapterTextsTask = created
            task = created
        }

        let texts = await task.value
        if self.book === book, let texts {
            self.chapterTexts = texts
            self.chapterTextsTask = nil
        }
        return texts
    }

    // MARK: - Dark-Mode Image Backing

    func handleCheckImages(urls: [String], loadID: UInt64) {
        guard let book else { return }
        var resolvedResults: [String: Bool] = [:]
        var toAnalyze: [(urlString: String, path: String, mediaType: String?)] = []

        for urlString in urls {
            guard let url = URL(string: urlString),
                  let path = schemeHandler.archivePath(from: url)
            else { continue }
            if let cached = imageBackingCache[path] {
                resolvedResults[urlString] = cached
            } else {
                toAnalyze.append((urlString, path, book.manifestItem(forPath: path)?.mediaType))
            }
        }

        if toAnalyze.isEmpty {
            applyImageBackingResults(resolvedResults, loadID: loadID)
            return
        }

        let open = toAnalyze
        let known = resolvedResults
        imageBackingTask?.cancel()
        imageBackingTask = Task { @MainActor [weak self] in
            let analyzed = await Task.detached(priority: .utility) { () -> [(String, String, Bool)] in
                var out: [(String, String, Bool)] = []
                out.reserveCapacity(open.count)
                for item in open {
                    if Task.isCancelled { break }
                    let needs: Bool = autoreleasepool {
                        guard let data = try? book.archive.read(path: item.path) else { return false }
                        return BookImageBacking.needsDarkBacking(data: data, path: item.path, mediaType: item.mediaType)
                    }
                    out.append((item.urlString, item.path, needs))
                }
                return out
            }.value

            guard let self, !Task.isCancelled, self.book === book else { return }
            var results = known
            for (urlString, path, needs) in analyzed {
                self.imageBackingCache[path] = needs
                results[urlString] = needs
            }
            self.applyImageBackingResults(results, loadID: loadID)
        }
    }

    private func applyImageBackingResults(_ results: [String: Bool], loadID: UInt64) {
        guard currentLoadID == loadID, !results.isEmpty,
              let data = try? JSONEncoder().encode(results),
              let json = String(data: data, encoding: .utf8)
        else { return }
        evaluateReaderJS("window.__looker && window.__looker.applyImageBacking(\(json))")
    }
}
