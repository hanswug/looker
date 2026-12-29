// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import PDFKit

/// A tab is plainly one of home, web, or document.
@MainActor
final class Tab: Identifiable {
    enum Kind {
        case home(NSView)
        case web(WebTab)
        case document(DocumentTab)
    }

    let id = UUID()
    let container = NSView()
    private(set) var kind: Kind

    init(kind: Kind) {
        self.kind = kind
        embed(Self.view(for: kind))
    }

    var isHome: Bool {
        if case .home = kind { return true }
        return false
    }

    var isDocument: Bool {
        if case .document = kind { return true }
        return false
    }

    var title: String {
        switch kind {
        case .home: "New Tab"
        case .web(let web): web.title
        case .document(let doc): doc.title
        }
    }

    var url: URL? {
        switch kind {
        case .home: nil
        case .web(let web): web.url
        case .document(let doc): doc.fileURL
        }
    }

    var canonicalFileURL: URL? {
        if case .document(let doc) = kind { return doc.canonicalURL }
        return nil
    }

    var isLoading: Bool {
        switch kind {
        case .home: false
        case .web(let web): web.isLoading
        case .document(let doc): doc.isLoading
        }
    }

    var canGoBack: Bool {
        if case .web(let web) = kind { return web.canGoBack }
        return false
    }

    var canGoForward: Bool {
        if case .web(let web) = kind { return web.canGoForward }
        return false
    }

    var isShowingError: Bool {
        switch kind {
        case .home: false
        case .web(let web): web.isShowingError
        case .document(let doc): doc.isShowingError
        }
    }

    var canStar: Bool {
        switch kind {
        case .home: false
        case .web(let web): !web.isShowingError && (web.url.map(Address.isWebURL) ?? false)
        case .document(let doc): !doc.isShowingError
        }
    }

    var canOpenExternally: Bool {
        switch kind {
        case .home: false
        case .web(let web): web.url.map(Address.isWebURL) ?? false
        case .document(let doc): !doc.isShowingError
        }
    }

    var canFind: Bool {
        switch kind {
        case .home: false
        case .web: true
        case .document(let doc): !doc.isShowingError && doc.pageStatus != nil
        }
    }

    var pageStatus: String? {
        if case .document(let doc) = kind { return doc.pageStatus }
        return nil
    }

    var outlineRoot: PDFOutline? {
        if case .document(let doc) = kind { return doc.outlineRoot }
        return nil
    }

    var firstResponderView: NSView? {
        switch kind {
        case .home: nil
        case .web(let web): web.webView
        case .document(let doc): doc.firstResponderView
        }
    }

    enum SidebarIcon {
        case home
        case web(favicon: NSImage?, title: String, url: URL?)
        case document(miniIcon: NSImage?, isPDF: Bool)
    }

    var sidebarIcon: SidebarIcon {
        switch kind {
        case .home: .home
        case .web(let web): .web(favicon: web.favicon, title: web.title, url: web.url)
        case .document(let doc): .document(miniIcon: doc.miniIcon, isPDF: SupportedFile.isPDF(doc.fileURL))
        }
    }

    var tooltipText: String {
        switch kind {
        case .home: "New Tab"
        case .web(let web):
            if let address = web.url?.absoluteString, !address.isEmpty, address != web.title {
                "\(web.title)\n\(address)"
            } else {
                web.title
            }
        case .document(let doc):
            "\(doc.title)\n\(doc.fileURL.path)"
        }
    }

    func displayAddress(editing: Bool) -> String {
        switch kind {
        case .home: ""
        case .web(let web): web.url?.absoluteString ?? ""
        case .document(let doc): editing ? doc.fileURL.path : doc.fileURL.lastPathComponent
        }
    }

    func replace(with newKind: Kind) {
        teardownContent()
        kind = newKind
        embed(Self.view(for: newKind))
    }

    func setActive(_ active: Bool) {
        container.isHidden = !active
        switch kind {
        case .home: break
        case .web(let web): web.setActive(active)
        case .document(let doc): if !active { doc.savePlaceNow() }
        }
    }

    func didHidePanel() {
        switch kind {
        case .home: break
        case .web(let web): web.pauseMedia()
        case .document(let doc): doc.savePlaceNow()
        }
    }

    func close() {
        teardownContent()
        container.removeFromSuperview()
    }

    func goBack() { if case .web(let web) = kind { web.goBack() } }
    func goForward() { if case .web(let web) = kind { web.goForward() } }

    func reloadOrStop() {
        switch kind {
        case .home: break
        case .web(let web): web.reloadOrStop()
        case .document(let doc): doc.reload()
        }
    }

    func reload() {
        switch kind {
        case .home: break
        case .web(let web): web.reload()
        case .document(let doc): doc.reload()
        }
    }

    func zoomIn() {
        switch kind {
        case .home: break
        case .web(let web): web.zoomIn()
        case .document(let doc): doc.zoomIn()
        }
    }

    func zoomOut() {
        switch kind {
        case .home: break
        case .web(let web): web.zoomOut()
        case .document(let doc): doc.zoomOut()
        }
    }

    func resetZoom() {
        switch kind {
        case .home: break
        case .web(let web): web.resetZoom()
        case .document(let doc): doc.resetZoom()
        }
    }

    func find(_ query: String, backwards: Bool) {
        switch kind {
        case .home: break
        case .web(let web): web.find(query, backwards: backwards)
        case .document(let doc): doc.find(query, backwards: backwards)
        }
    }

    func go(to outline: PDFOutline) {
        if case .document(let doc) = kind { doc.go(to: outline) }
    }

    private func teardownContent() {
        switch kind {
        case .home(let view): view.removeFromSuperview()
        case .web(let web): web.close()
        case .document(let doc): doc.close()
        }
    }

    private static func view(for kind: Kind) -> NSView {
        switch kind {
        case .home(let view): view
        case .web(let web): web.container
        case .document(let doc): doc.container
        }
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
}
