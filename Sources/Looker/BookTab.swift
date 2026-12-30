// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import WebKit

/// One EPUB book tab backed by a sandboxed WKWebView and an in-memory EpubArchive.
@MainActor
final class BookTab: NSObject, WKNavigationDelegate {
    enum PendingScroll {
        case top
        case bottom
        case fraction(Double)
        case fragment(String)
    }

    enum HistoryMode {
        case none
        case push
    }

    private static let zoomSteps: [CGFloat] = [
        0.5, 0.67, 0.75, 0.85, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0,
    ]

    let fileURL: URL
    let canonicalURL: URL
    let container = NSView()

    private(set) var title: String
    private(set) var authors: [String] = []
    private(set) var isLoading = true
    private(set) var isShowingError = false
    private(set) var pageStatus: String?
    private(set) var miniIcon: NSImage?
    private(set) var outlineRoot: OutlineNode?
    var findStatus: String?

    var canGoBack: Bool { historyIndex > 0 }
    var canGoForward: Bool { historyIndex >= 0 && historyIndex + 1 < history.count }
    var firstResponderView: NSView { webView }

    var onChange: (() -> Void)?
    var onOpenWebLink: ((URL) -> Void)?
    var onDropFiles: (([URL]) -> Void)?
    var onRequestFocus: ((NSView) -> Void)?

    private let placeStore: PlaceStore
    let schemeHandler = BookSchemeHandler()
    let scriptWorld = WKContentWorld.world(name: "looker-book-reader")
    let webView: WKWebView
    let resultsView = BookSearchResultsView()
    private var resultsHeightConstraint: NSLayoutConstraint!
    private let spinner = NSProgressIndicator()

    var book: EpubBook?
    var currentSpineIndex = 0
    var currentScrollFraction = 0.0
    var currentLoadID: UInt64 = 0
    var hasLoadedChapter = false
    private(set) var hasSettled = false
    private var pendingScroll: PendingScroll?
    private var requestFocusOnReady = false
    var history: [BookLocation] = []
    var historyIndex = -1

    private var loadTask: Task<Void, Never>?
    private var iconTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    var findTask: Task<Void, Never>?
    var jumpTask: Task<Void, Never>?
    var imageBackingTask: Task<Void, Never>?
    var findGeneration: UInt64 = 0
    var chapterTexts: [String]?
    var chapterTextsTask: Task<[String]?, Never>?
    var searchSession = BookSearchSession()
    var searchHits: [BookSearchHit] = []
    var searchReachedLimit = false
    var selectedHitIndex: Int?
    var activeSearchQuery = ""
    var hasJumpedToSelectedHit = false
    var pendingReturnJump = false
    var imageBackingCache: [String: Bool] = [:]
    private var chapterReadyContinuation: CheckedContinuation<Bool, Never>?

    private var errorOverlay: NSBox?
    private var errorLabel: NSTextField?

    init(fileURL: URL, placeStore: PlaceStore) {
        self.fileURL = fileURL
        self.canonicalURL = SupportedFile.canonical(fileURL)
        self.title = fileURL.deletingPathExtension().lastPathComponent
        self.placeStore = placeStore

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.setURLSchemeHandler(schemeHandler, forURLScheme: BookSchemeHandler.scheme)

        let view = BookWebView(frame: .zero, configuration: config)
        view.underPageBackgroundColor = .windowBackgroundColor
        view.isHidden = true
        self.webView = view
        super.init()

        let isDark = Self.isDarkAppearance(container.effectiveAppearance)
        config.userContentController.addUserScript(WKUserScript(
            source: BookReaderAssets.documentStartScriptSource(isDark: isDark),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: scriptWorld
        ))
        config.userContentController.addUserScript(WKUserScript(
            source: BookReaderScript.documentEndSource,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: scriptWorld
        ))
        config.userContentController.addUserScript(WKUserScript(
            source: BookReaderExtrasScript.source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: scriptWorld
        ))
        config.userContentController.add(
            WeakScriptMessageProxy(target: self),
            contentWorld: scriptWorld,
            name: BookReaderAssets.messageHandlerName
        )

        view.navigationDelegate = self
        view.onDropFiles = { [weak self] urls in self?.onDropFiles?(urls) }
        view.onAppearanceChange = { [weak self] in self?.applyDarkMode() }

        resultsView.isHidden = true
        resultsView.translatesAutoresizingMaskIntoConstraints = false
        resultsView.onSelectHit = { [weak self] idx in self?.jumpToHit(at: idx) }
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(resultsView)
        container.addSubview(view)
        resultsHeightConstraint = resultsView.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            resultsView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            resultsView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            resultsView.topAnchor.constraint(equalTo: container.topAnchor),
            resultsHeightConstraint,
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: resultsView.bottomAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        container.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(containerFrameChanged),
            name: NSView.frameDidChangeNotification, object: container)

        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])

        startLoading()
    }

    // MARK: - Lifecycle

    func reload() { startLoading() }

    func savePlaceNow() {
        saveTask?.cancel()
        saveTask = nil
        persistPlace()
    }

    func close() {
        savePlaceNow()
        NotificationCenter.default.removeObserver(self)
        loadTask?.cancel()
        iconTask?.cancel()
        findTask?.cancel()
        jumpTask?.cancel()
        imageBackingTask?.cancel()
        chapterTextsTask?.cancel()
        chapterTextsTask = nil
        resumeChapterReady(succeeded: false)
        schemeHandler.cancelAll()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: BookReaderAssets.messageHandlerName, contentWorld: scriptWorld)
        webView.loadHTMLString("", baseURL: nil)
        container.removeFromSuperview()
    }

    @objc private func containerFrameChanged() {
        updateResultsHeight()
    }

    func updateResultsHeight() {
        let h = resultsView.desiredHeight(maxPaneHeight: max(320, container.bounds.height))
        resultsHeightConstraint.constant = h
        resultsView.isHidden = h <= 0
    }

    // MARK: - Navigation & Zoom

    func goBack() {
        guard canGoBack else { return }
        searchSession.end()
        saveCurrentFractionIntoHistory()
        historyIndex -= 1
        let target = history[historyIndex]
        let scroll: PendingScroll = target.scrollFraction > 0.001
            ? .fraction(target.scrollFraction)
            : (target.fragment.map(PendingScroll.fragment) ?? .top)
        loadChapter(target.spineIndex, scroll: scroll, historyMode: .none)
    }

    func goForward() {
        guard canGoForward else { return }
        searchSession.end()
        saveCurrentFractionIntoHistory()
        historyIndex += 1
        let target = history[historyIndex]
        let scroll: PendingScroll = target.scrollFraction > 0.001
            ? .fraction(target.scrollFraction)
            : (target.fragment.map(PendingScroll.fragment) ?? .top)
        loadChapter(target.spineIndex, scroll: scroll, historyMode: .none)
    }

    func go(to node: OutlineNode) {
        guard case .epub(let spineIndex, let fragment) = node.target else { return }
        searchSession.end()
        let scroll: PendingScroll = fragment.map(PendingScroll.fragment) ?? .top
        loadChapter(spineIndex, scroll: scroll, fragment: fragment, historyMode: .push)
    }

    func zoomIn() {
        guard book != nil, !isShowingError else { return }
        if let next = Self.zoomSteps.first(where: { $0 > webView.pageZoom + 0.01 }) { applyPageZoom(next) }
    }

    func zoomOut() {
        guard book != nil, !isShowingError else { return }
        if let prev = Self.zoomSteps.last(where: { $0 < webView.pageZoom - 0.01 }) { applyPageZoom(prev) }
    }

    func resetZoom() {
        guard book != nil, !isShowingError else { return }
        applyPageZoom(1.0)
    }

    private func applyPageZoom(_ zoom: CGFloat) {
        webView.pageZoom = zoom
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            self?.evaluateReaderJS("window.__looker && window.__looker.restoreAnchor()")
        }
        scheduleSave()
    }

    // MARK: - Loading

    private func startLoading() {
        loadTask?.cancel()
        findTask?.cancel()
        jumpTask?.cancel()
        imageBackingTask?.cancel()
        chapterTextsTask?.cancel()
        chapterTextsTask = nil
        resumeChapterReady(succeeded: false)
        hideError()
        webView.isHidden = true
        isLoading = true
        hasLoadedChapter = false
        hasSettled = false
        chapterTexts = nil
        imageBackingCache.removeAll()
        clearSearchState()
        spinner.isHidden = false
        spinner.startAnimation(nil)
        onChange?()

        let url = fileURL
        loadTask = Task { [weak self] in
            let result = await Self.loadInBackground(url: url)
            guard !Task.isCancelled, let self else { return }
            self.finishLoading(result)
        }
    }

    private func finishLoading(_ result: Result<EpubBook, EpubError>) {
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        isLoading = false

        switch result {
        case .failure(let error):
            book = nil
            schemeHandler.book = nil
            outlineRoot = nil
            pageStatus = nil
            showError(error.userMessage)
        case .success(let loaded):
            book = loaded
            schemeHandler.book = loaded
            title = loaded.title
            authors = loaded.authors
            outlineRoot = OutlineNode.from(epubContents: loaded.contents)
            loadMiniIconIfNeeded(for: loaded)

            let saved = placeStore.place(for: canonicalURL)
            webView.pageZoom = saved.map { CGFloat(max(0.5, min(3.0, $0.scaleFactor))) } ?? 1.0

            let startIndex: Int
            let startScroll: PendingScroll
            if let saved, loaded.spine.indices.contains(saved.pageIndex) {
                startIndex = saved.pageIndex
                let fraction = min(1.0, max(0.0, saved.pointY))
                startScroll = .fraction(fraction)
                currentScrollFraction = fraction
            } else {
                startIndex = loaded.linearSpineIndices.first ?? 0
                startScroll = .top
                currentScrollFraction = 0
            }

            history = [BookLocation(spineIndex: startIndex, scrollFraction: currentScrollFraction, fragment: nil)]
            historyIndex = 0
            webView.isHidden = false
            requestFocusOnReady = true
            loadChapter(startIndex, scroll: startScroll, historyMode: .none)
        }
        onChange?()
    }

    private nonisolated static func loadInBackground(url: URL) async -> Result<EpubBook, EpubError> {
        await Task.detached(priority: .userInitiated) {
            var coordError: NSError?
            var outcome: Result<EpubBook, EpubError> = .failure(.missingFile)
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { readURL in
                do {
                    outcome = .success(try EpubBook(url: readURL))
                } catch let error as EpubError {
                    outcome = .failure(error)
                } catch {
                    outcome = .failure(.damagedFile)
                }
            }
            if coordError != nil {
                var isDir: ObjCBool = false
                if !FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
                    return .failure(.missingFile)
                }
                return isDir.boolValue ? .failure(.isDirectory) : .failure(.damagedFile)
            }
            return outcome
        }.value
    }

    private func loadMiniIconIfNeeded(for loadedBook: EpubBook) {
        guard miniIcon == nil, iconTask == nil else { return }
        iconTask = Task { @MainActor [weak self] in
            let image = await Thumbnails.miniIcon(for: loadedBook)
            guard !Task.isCancelled, let self else { return }
            self.miniIcon = image
            self.onChange?()
        }
    }

    // MARK: - Chapter Loading & Script Bridge

    func loadChapter(
        _ index: Int,
        scroll: PendingScroll,
        fragment: String? = nil,
        historyMode: HistoryMode
    ) {
        guard let book, book.spine.indices.contains(index) else { return }
        hideError()
        let initialFraction: Double = switch scroll {
        case .bottom: 1.0
        case .fraction(let f): f
        case .top, .fragment: 0.0
        }

        if historyMode == .push {
            searchSession.end()
            saveCurrentFractionIntoHistory()
            if historyIndex + 1 < history.count {
                history.removeSubrange((historyIndex + 1)...)
            }
            history.append(BookLocation(spineIndex: index, scrollFraction: initialFraction, fragment: fragment))
            historyIndex = history.count - 1
        }

        if hasLoadedChapter && index == currentSpineIndex {
            applyScroll(scroll)
            updatePageStatus()
            onChange?()
            scheduleSave()
            return
        }

        hasSettled = false
        currentSpineIndex = index
        currentLoadID &+= 1
        pendingScroll = scroll
        updatePageStatus()
        onChange?()

        if let url = schemeHandler.url(forArchivePath: book.spine[index].href, loadID: currentLoadID) {
            webView.load(URLRequest(url: url))
        }
    }

    func waitForChapterReady() async -> Bool {
        resumeChapterReady(succeeded: false)
        return await withCheckedContinuation { self.chapterReadyContinuation = $0 }
    }

    private func resumeChapterReady(succeeded: Bool) {
        let cont = chapterReadyContinuation
        chapterReadyContinuation = nil
        cont?.resume(returning: succeeded)
    }

    private func updatePageStatus() {
        guard let book else { pageStatus = nil; return }
        let total = book.linearSpineIndices.count
        if total > 0, let pos = book.linearPosition(ofSpineIndex: currentSpineIndex) {
            pageStatus = "Chapter \(pos + 1) of \(total)"
        } else {
            pageStatus = nil
        }
    }

    func handleScriptMessage(_ message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any],
              let type = dict["type"] as? String,
              let rawLoadID = dict["loadId"] as? NSNumber,
              rawLoadID.uint64Value == currentLoadID
        else { return }

        switch type {
        case "ready":
            handleChapterReady()
        case "scroll":
            guard hasSettled else { return }
            if let fraction = (dict["fraction"] as? NSNumber)?.doubleValue {
                currentScrollFraction = min(1.0, max(0.0, fraction))
                scheduleSave()
            }
        case "nav":
            guard let book, let dir = (dict["dir"] as? NSNumber)?.intValue else { return }
            let edge = dict["edge"] as? String
            if dir > 0, let next = book.nextLinearSpineIndex(after: currentSpineIndex) {
                loadChapter(next, scroll: .top, historyMode: .push)
            } else if dir < 0, let prev = book.previousLinearSpineIndex(before: currentSpineIndex) {
                loadChapter(prev, scroll: edge == "bottom" ? .bottom : .top, historyMode: .push)
            }
        case "checkImages":
            if let urls = dict["urls"] as? [String] {
                handleCheckImages(urls: urls, loadID: currentLoadID)
            }
        default:
            break
        }
    }

    private func handleChapterReady() {
        let loadID = currentLoadID
        hasLoadedChapter = true
        applyDarkMode()
        applyChapterNavLinks()
        if !activeSearchQuery.isEmpty {
            evaluateReaderJS("window.__looker && window.__looker.setHighlights(\(jsString(activeSearchQuery)))")
        }

        if let pending = pendingScroll {
            pendingScroll = nil
            applyScroll(pending)
        }

        // Brief settle window so the initial restore scroll event never overwrites the saved place.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard let self, self.currentLoadID == loadID else { return }
            self.hasSettled = true
            self.evaluateReaderJS("window.__looker && window.__looker.markSettled()")
            if let f = await self.readScrollFraction() { self.currentScrollFraction = f }
            if self.requestFocusOnReady {
                self.requestFocusOnReady = false
                self.onRequestFocus?(self.webView)
            }
            self.resumeChapterReady(succeeded: true)
            self.scheduleSave()
        }
    }

    private func applyScroll(_ scroll: PendingScroll) {
        switch scroll {
        case .top:
            currentScrollFraction = 0
            evaluateReaderJS("window.__looker && window.__looker.scrollToFraction(0)")
        case .bottom:
            currentScrollFraction = 1
            evaluateReaderJS("window.__looker && window.__looker.scrollToFraction(1)")
        case .fraction(let f):
            currentScrollFraction = min(1.0, max(0.0, f))
            evaluateReaderJS("window.__looker && window.__looker.scrollToFraction(\(currentScrollFraction))")
        case .fragment(let frag):
            evaluateReaderJS("window.__looker && window.__looker.scrollToFragment(\(jsString(frag)))")
        }
    }

    private func applyDarkMode() {
        let dark = Self.isDarkAppearance(webView.effectiveAppearance)
        evaluateReaderJS("window.__looker ? window.__looker.setDark(\(dark ? "true" : "false")) : (window.__lookerSetDark && window.__lookerSetDark(\(dark ? "true" : "false")))")
    }

    private func applyChapterNavLinks() {
        guard let book else { return }
        let prevLabel: String? = book.previousLinearSpineIndex(before: currentSpineIndex) != nil ? "Previous" : nil
        let nextLabel: String? = book.nextLinearSpineIndex(after: currentSpineIndex).map { nextIndex in
            book.explicitChapterTitle(forSpineIndex: nextIndex).map { "Next: \($0)" } ?? "Next"
        }
        let prevArg = prevLabel.map(jsString) ?? "null"
        let nextArg = nextLabel.map(jsString) ?? "null"
        evaluateReaderJS("window.__looker && window.__looker.setNav(\(prevArg), \(nextArg))")
    }

    func evaluateReaderJS(_ source: String) {
        webView.evaluateJavaScript(source, in: nil, in: scriptWorld, completionHandler: nil)
    }

    func readScrollFraction() async -> Double? {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(
                "window.__looker ? window.__looker.scrollFraction() : 0",
                in: nil, in: scriptWorld
            ) { result in
                if case .success(let value) = result, let num = value as? NSNumber {
                    continuation.resume(returning: min(1.0, max(0.0, num.doubleValue)))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func saveCurrentFractionIntoHistory() {
        guard history.indices.contains(historyIndex) else { return }
        history[historyIndex].scrollFraction = currentScrollFraction
    }

    func jsString(_ string: String) -> String {
        guard let data = try? JSONEncoder().encode(string),
              let encoded = String(data: data, encoding: .utf8)
        else { return "\"\"" }
        return encoded
    }

    private static func isDarkAppearance(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    // MARK: - Place Persistence

    private func scheduleSave() {
        guard hasSettled, book != nil else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.persistPlace()
        }
    }

    private func persistPlace() {
        guard hasSettled, book != nil, !isShowingError else { return }
        placeStore.save(DocumentPlace(
            path: canonicalURL.path,
            pageIndex: currentSpineIndex,
            pointX: 0,
            pointY: currentScrollFraction,
            scaleFactor: Double(webView.pageZoom),
            autoScales: false,
            updatedAt: Date()
        ))
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        if navigationAction.navigationType == .linkActivated {
            if let path = schemeHandler.archivePath(from: url), let book, let targetIndex = book.spineIndex(forPath: path) {
                let fragment = url.fragment?.removingPercentEncoding ?? url.fragment
                loadChapter(targetIndex, scroll: fragment.map(PendingScroll.fragment) ?? .top, fragment: fragment, historyMode: .push)
                return .cancel
            }
            if Address.isWebURL(url) { onOpenWebLink?(url) }
            return .cancel
        }
        if url.scheme?.lowercased() == BookSchemeHandler.scheme, url.host?.lowercased() == schemeHandler.tabToken {
            return .allow
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        handleChapterLoadError(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        handleChapterLoadError(error)
    }

    private func handleChapterLoadError(_ error: any Error) {
        resumeChapterReady(succeeded: false)
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return }
        showError((error as? EpubError)?.userMessage ?? EpubError.damagedFile.userMessage)
        onChange?()
    }

    private func showError(_ message: String) {
        if errorOverlay == nil {
            let overlay = NSBox()
            overlay.boxType = .custom
            overlay.borderType = .noBorder
            overlay.fillColor = .windowBackgroundColor
            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            icon.symbolConfiguration = .init(pointSize: 32, weight: .regular)
            icon.contentTintColor = .secondaryLabelColor
            let label = NSTextField(wrappingLabelWithString: message)
            label.alignment = .center
            label.font = .systemFont(ofSize: NSFont.systemFontSize)
            label.textColor = .secondaryLabelColor
            label.maximumNumberOfLines = 4
            label.preferredMaxLayoutWidth = 360
            let button = NSButton(title: "Try Again", target: self, action: #selector(retryAction))
            button.bezelStyle = .push
            let stack = NSStackView(views: [icon, label, button])
            stack.orientation = .vertical
            stack.alignment = .centerX
            stack.spacing = 12
            stack.translatesAutoresizingMaskIntoConstraints = false
            overlay.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
                stack.leadingAnchor.constraint(greaterThanOrEqualTo: overlay.leadingAnchor, constant: 24),
                stack.trailingAnchor.constraint(lessThanOrEqualTo: overlay.trailingAnchor, constant: -24),
            ])
            overlay.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(overlay)
            NSLayoutConstraint.activate([
                overlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                overlay.topAnchor.constraint(equalTo: container.topAnchor),
                overlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
            errorOverlay = overlay
            errorLabel = label
        }
        errorLabel?.stringValue = message
        errorOverlay?.isHidden = false
        isShowingError = true
    }

    private func hideError() {
        errorOverlay?.isHidden = true
        isShowingError = false
    }

    @objc private func retryAction() { startLoading() }
}
