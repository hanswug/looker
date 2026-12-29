// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import WebKit

/// WKWebView subclass that lets dropped PDF/image files open as Looker tabs instead of being swallowed.
@MainActor
private final class DropAwareWebView: WKWebView {
    var onDropFiles: (([URL]) -> Void)?

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        DropFiles.supportedURLs(from: sender).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        DropFiles.supportedURLs(from: sender).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        DropFiles.supportedURLs(from: sender).isEmpty ? super.prepareForDragOperation(sender) : true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = DropFiles.supportedURLs(from: sender)
        guard !urls.isEmpty else { return super.performDragOperation(sender) }
        onDropFiles?(urls)
        return true
    }
}

/// One web tab owning a WKWebView, its delegates, and its native failure view.
@MainActor
final class WebTab: NSObject, WKNavigationDelegate, WKUIDelegate {
    let container = NSView()
    let webView: WKWebView

    private(set) var title = "New Tab"
    private(set) var url: URL?
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isShowingError = false
    private(set) var favicon: NSImage?

    var onChange: (() -> Void)?
    var onCreateTab: ((WKWebViewConfiguration) -> WebTab)?
    var onOpenInNewTab: ((URL) -> Void)?
    var onDidClose: (() -> Void)?
    var onDropFiles: (([URL]) -> Void)?
    var panelProvider: (() -> NSWindow?)?

    private var observations: [NSKeyValueObservation] = []
    private var errorOverlay: NSBox?
    private var errorLabel: NSTextField?
    private var failedURL: URL?
    private var reloadedAfterCrash = false
    private var faviconTask: Task<Void, Never>?
    private var faviconHost: String?

    private static let zoomSteps: [CGFloat] = [
        0.5, 0.67, 0.75, 0.85, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0,
    ]

    init(configuration: WKWebViewConfiguration? = nil) {
        let config = configuration ?? {
            let c = WKWebViewConfiguration()
            c.websiteDataStore = .default()
            return c
        }()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.preferences.inactiveSchedulingPolicy = .suspend

        let view = DropAwareWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        self.webView = view
        super.init()

        view.navigationDelegate = self
        view.uiDelegate = self
        view.onDropFiles = { [weak self] urls in self?.onDropFiles?(urls) }
        embed(view)
        observe(view)
    }

    func load(_ url: URL) {
        hideError()
        reloadedAfterCrash = false
        failedURL = url
        if url.host?.lowercased() != faviconHost {
            favicon = nil
            faviconHost = nil
            faviconTask?.cancel()
        }
        self.url = url
        webView.load(URLRequest(url: url))
        onChange?()
    }

    func goBack() {
        if isShowingError {
            let previousLoaded = webView.url != nil && webView.url != failedURL
            hideError()
            if previousLoaded {
                syncFromWebView()
                return
            }
        }
        webView.goBack()
    }

    func goForward() {
        hideError()
        webView.goForward()
    }

    func reloadOrStop() {
        if webView.isLoading {
            webView.stopLoading()
        } else if let failedURL, isShowingError {
            load(failedURL)
        } else {
            hideError()
            webView.reload()
        }
    }

    func reload() {
        if let failedURL, isShowingError {
            load(failedURL)
        } else {
            hideError()
            webView.reload()
        }
    }

    func setActive(_ active: Bool) {
        webView.setAllMediaPlaybackSuspended(!active, completionHandler: nil)
    }

    func pauseMedia() {
        webView.pauseAllMediaPlayback(completionHandler: nil)
        webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
    }

    func close() {
        faviconTask?.cancel()
        faviconTask = nil
        observations.removeAll()
        webView.stopLoading()
        pauseMedia()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.loadHTMLString("", baseURL: nil)
        container.removeFromSuperview()
    }

    func zoomIn() {
        if let next = Self.zoomSteps.first(where: { $0 > webView.pageZoom + 0.01 }) {
            webView.pageZoom = next
        }
    }

    func zoomOut() {
        if let prev = Self.zoomSteps.last(where: { $0 < webView.pageZoom - 0.01 }) {
            webView.pageZoom = prev
        }
    }

    func resetZoom() {
        webView.pageZoom = 1.0
    }

    func find(_ query: String, backwards: Bool) {
        let config = WKFindConfiguration()
        config.backwards = backwards
        config.wraps = true
        config.caseSensitive = false
        webView.find(query, configuration: config) { _ in }
    }

    private func observe(_ view: WKWebView) {
        observations = [
            view.observe(\.title, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.syncFromWebView() }
            },
            view.observe(\.url, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.syncFromWebView() }
            },
            view.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.syncFromWebView() }
            },
            view.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.syncFromWebView() }
            },
            view.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.syncFromWebView() }
            },
        ]
    }

    private func syncFromWebView() {
        if isShowingError {
            url = failedURL
            title = failedURL?.host ?? failedURL?.absoluteString ?? title
            isLoading = false
            canGoBack = (webView.url != nil && webView.url != failedURL) || webView.canGoBack
            canGoForward = webView.canGoForward
            onChange?()
            return
        }
        if let webURL = webView.url, webURL.absoluteString.lowercased() != "about:blank" {
            url = webURL
        }
        let rawTitle = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        title = rawTitle.isEmpty ? (url?.host ?? "New Tab") : rawTitle
        isLoading = webView.isLoading
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        onChange?()
    }

    private func embed(_ child: NSView) {
        child.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(child)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            child.topAnchor.constraint(equalTo: container.topAnchor),
            child.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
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
            embed(overlay)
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

    @objc private func retryAction() {
        reload()
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        let decision = Address.webNavigationDecision(
            url: url,
            isMainFrame: navigationAction.targetFrame?.isMainFrame ?? true,
            isLinkActivated: navigationAction.navigationType == .linkActivated,
            isCommandClick: navigationAction.modifierFlags.contains(.command),
            shouldDownload: navigationAction.shouldPerformDownload
        )
        switch decision {
        case .allow:
            return .allow
        case .openInNewTab(let target):
            onOpenInNewTab?(target)
            return .cancel
        case .openExternally(let target):
            NSWorkspace.shared.open(target)
            return .cancel
        case .cancel:
            return .cancel
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        if navigationResponse.isForMainFrame && !navigationResponse.canShowMIMEType {
            if let url = navigationResponse.response.url, Address.isWebURL(url) {
                NSWorkspace.shared.open(url)
            }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        reloadedAfterCrash = false
        hideError()
        if webView.url?.host?.lowercased() != faviconHost {
            favicon = nil
            faviconHost = nil
            faviconTask?.cancel()
        }
        syncFromWebView()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        syncFromWebView()
        refreshFavicon()
    }

    private func refreshFavicon() {
        guard let pageURL = webView.url, Address.isWebURL(pageURL) else { return }
        faviconTask?.cancel()
        let script = """
        Array.from(document.querySelectorAll('link[rel]'))
          .filter(l => /\\bicon\\b|apple-touch-icon/i.test(l.rel))
          .map(l => ({ rel: l.rel, href: l.getAttribute('href') || '', sizes: l.getAttribute('sizes') || '' }))
        """
        faviconTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let raw = try? await self.webView.evaluateJavaScript(script)
            guard !Task.isCancelled else { return }
            let dicts = raw as? [[String: Any]] ?? []
            let candidates = dicts.compactMap { d -> IconCandidate? in
                guard let rel = d["rel"] as? String, let href = d["href"] as? String else { return nil }
                return IconCandidate(rel: rel, href: href, sizes: d["sizes"] as? String)
            }
            guard let iconURL = Favicon.chooseIconURL(candidates: candidates, pageURL: pageURL) else { return }
            let image = await FaviconCache.shared.fetch(iconURL: iconURL, for: pageURL)
            guard !Task.isCancelled, self.webView.url?.host?.lowercased() == pageURL.host?.lowercased() else { return }
            self.favicon = image
            self.faviconHost = pageURL.host?.lowercased()
            self.onChange?()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        handleNavigationError(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        handleNavigationError(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if !reloadedAfterCrash {
            reloadedAfterCrash = true
            webView.reload()
        } else {
            showError("The web page stopped responding.")
        }
    }

    private func handleNavigationError(_ error: any Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return }
        if let failing = nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL {
            failedURL = failing
        }
        showError(error.localizedDescription)
        syncFromWebView()
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        onCreateTab?(configuration).webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        onDidClose?()
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        guard let panel = panelProvider?(), panel.isVisible else { return }
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host ?? "Page Message"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        _ = await alert.beginSheetModal(for: panel)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        guard let panel = panelProvider?(), panel.isVisible else { return false }
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host ?? "Confirm"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        return await alert.beginSheetModal(for: panel) == .alertFirstButtonReturn
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        guard let panel = panelProvider?(), panel.isVisible else { return nil }
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host ?? "Prompt"
        alert.informativeText = prompt
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        let response = await alert.beginSheetModal(for: panel)
        return response == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo
    ) async -> [URL]? {
        guard let panel = panelProvider?(), panel.isVisible else { return nil }
        let openPanel = NSOpenPanel()
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = parameters.allowsDirectories
        openPanel.allowsMultipleSelection = parameters.allowsMultipleSelection
        return await openPanel.beginSheetModal(for: panel) == .OK ? openPanel.urls : nil
    }

    func webView(
        _ webView: WKWebView,
        decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo,
        type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        .deny
    }
}
