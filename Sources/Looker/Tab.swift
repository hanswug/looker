// SPDX-License-Identifier: GPL-2.0-only
import AppKit

/// A tab is plainly one of home, web, document, or book.
@MainActor
final class Tab: Identifiable {
    enum Kind {
        case home(NSView)
        case web(WebTab)
        case document(DocumentTab)
        case book(BookTab)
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
        switch kind {
        case .document, .book: true
        case .home, .web: false
        }
    }

    var title: String {
        switch kind {
        case .home: "New Tab"
        case .web(let web): web.title
        case .document(let doc): doc.title
        case .book(let book): book.title
        }
    }

    var url: URL? {
        switch kind {
        case .home: nil
        case .web(let web): web.url
        case .document(let doc): doc.fileURL
        case .book(let book): book.fileURL
        }
    }

    var canonicalFileURL: URL? {
        switch kind {
        case .document(let doc): doc.canonicalURL
        case .book(let book): book.canonicalURL
        case .home, .web: nil
        }
    }

    var isLoading: Bool {
        switch kind {
        case .home: false
        case .web(let web): web.isLoading
        case .document(let doc): doc.isLoading
        case .book(let book): book.isLoading
        }
    }

    var canGoBack: Bool {
        switch kind {
        case .web(let web): web.canGoBack
        case .book(let book): book.canGoBack
        case .home, .document: false
        }
    }

    var canGoForward: Bool {
        switch kind {
        case .web(let web): web.canGoForward
        case .book(let book): book.canGoForward
        case .home, .document: false
        }
    }

    var isShowingError: Bool {
        switch kind {
        case .home: false
        case .web(let web): web.isShowingError
        case .document(let doc): doc.isShowingError
        case .book(let book): book.isShowingError
        }
    }

    var canStar: Bool {
        switch kind {
        case .home: false
        case .web(let web): !web.isShowingError && (web.url.map(Address.isWebURL) ?? false)
        case .document(let doc): !doc.isShowingError
        case .book(let book): !book.isShowingError
        }
    }

    var canOpenExternally: Bool {
        switch kind {
        case .home: false
        case .web(let web): web.url.map(Address.isWebURL) ?? false
        case .document(let doc): !doc.isShowingError
        case .book(let book): !book.isShowingError
        }
    }

    var canFind: Bool {
        switch kind {
        case .home: false
        case .web: true
        case .document(let doc): !doc.isShowingError && doc.pageStatus != nil
        case .book(let book): !book.isShowingError
        }
    }

    var pageStatus: String? {
        switch kind {
        case .document(let doc): doc.pageStatus
        case .book(let book): book.pageStatus
        case .home, .web: nil
        }
    }

    var findStatus: String? {
        if case .book(let book) = kind { return book.findStatus }
        return nil
    }

    var outlineRoot: OutlineNode? {
        switch kind {
        case .document(let doc): doc.outlineRoot
        case .book(let book): book.outlineRoot
        case .home, .web: nil
        }
    }

    var firstResponderView: NSView? {
        switch kind {
        case .home: nil
        case .web(let web): web.webView
        case .document(let doc): doc.firstResponderView
        case .book(let book): book.firstResponderView
        }
    }

    enum SidebarIcon {
        case home
        case web(favicon: NSImage?, title: String, url: URL?)
        case document(miniIcon: NSImage?, isPDF: Bool)
        case book(miniIcon: NSImage?)
    }

    var sidebarIcon: SidebarIcon {
        switch kind {
        case .home: .home
        case .web(let web): .web(favicon: web.favicon, title: web.title, url: web.url)
        case .document(let doc): .document(miniIcon: doc.miniIcon, isPDF: SupportedFile.isPDF(doc.fileURL))
        case .book(let book): .book(miniIcon: book.miniIcon)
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
        case .book(let book):
            if book.authors.isEmpty {
                "\(book.title)\n\(book.fileURL.path)"
            } else {
                "\(book.title)\n\(book.authors.joined(separator: ", "))\n\(book.fileURL.path)"
            }
        }
    }

    func displayAddress(editing: Bool) -> String {
        switch kind {
        case .home: ""
        case .web(let web): web.url?.absoluteString ?? ""
        case .document(let doc): editing ? doc.fileURL.path : doc.fileURL.lastPathComponent
        case .book(let book): editing ? book.fileURL.path : book.title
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
        case .book(let book): if !active { book.savePlaceNow() }
        }
    }

    func didHidePanel() {
        switch kind {
        case .home: break
        case .web(let web): web.pauseMedia()
        case .document(let doc): doc.savePlaceNow()
        case .book(let book): book.savePlaceNow()
        }
    }

    func close() {
        teardownContent()
        container.removeFromSuperview()
    }

    func goBack() {
        switch kind {
        case .web(let web): web.goBack()
        case .book(let book): book.goBack()
        case .home, .document: break
        }
    }

    func goForward() {
        switch kind {
        case .web(let web): web.goForward()
        case .book(let book): book.goForward()
        case .home, .document: break
        }
    }

    func reloadOrStop() {
        switch kind {
        case .home: break
        case .web(let web): web.reloadOrStop()
        case .document(let doc): doc.reload()
        case .book(let book): book.reload()
        }
    }

    func reload() {
        switch kind {
        case .home: break
        case .web(let web): web.reload()
        case .document(let doc): doc.reload()
        case .book(let book): book.reload()
        }
    }

    func zoomIn() {
        switch kind {
        case .home: break
        case .web(let web): web.zoomIn()
        case .document(let doc): doc.zoomIn()
        case .book(let book): book.zoomIn()
        }
    }

    func zoomOut() {
        switch kind {
        case .home: break
        case .web(let web): web.zoomOut()
        case .document(let doc): doc.zoomOut()
        case .book(let book): book.zoomOut()
        }
    }

    func resetZoom() {
        switch kind {
        case .home: break
        case .web(let web): web.resetZoom()
        case .document(let doc): doc.resetZoom()
        case .book(let book): book.resetZoom()
        }
    }

    func find(_ query: String, backwards: Bool, incremental: Bool = false) {
        switch kind {
        case .home: break
        case .web(let web): web.find(query, backwards: backwards)
        case .document(let doc): doc.find(query, backwards: backwards)
        case .book(let book): book.find(query, backwards: backwards, incremental: incremental)
        }
    }

    func moveFindSelection(backwards: Bool) -> Bool {
        if case .book(let book) = kind { return book.moveFindSelection(backwards: backwards) }
        return false
    }

    func go(to outline: OutlineNode) {
        switch kind {
        case .document(let doc): doc.go(to: outline)
        case .book(let book): book.go(to: outline)
        case .home, .web: break
        }
    }

    private func teardownContent() {
        switch kind {
        case .home(let view): view.removeFromSuperview()
        case .web(let web): web.close()
        case .document(let doc): doc.close()
        case .book(let book): book.close()
        }
    }

    private static func view(for kind: Kind) -> NSView {
        switch kind {
        case .home(let view): view
        case .web(let web): web.container
        case .document(let doc): doc.container
        case .book(let book): book.container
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
