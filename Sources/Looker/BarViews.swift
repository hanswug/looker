// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import PDFKit

enum DropFiles {
    static func supportedURLs(from info: any NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        return urls.filter(SupportedFile.existsAsSupportedFile)
    }
}

/// Root view that handles Looker's shortcuts, Edit menu fallthrough, and file drops anywhere on the pane.
@MainActor
final class RootView: NSView {
    var onKeyEquivalent: ((NSEvent) -> Bool)?
    var onDropFiles: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onKeyEquivalent?(event) == true { return true }
        if super.performKeyEquivalent(with: event) { return true }
        return NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        DropFiles.supportedURLs(from: sender).isEmpty ? [] : .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        DropFiles.supportedURLs(from: sender).isEmpty ? [] : .copy
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        !DropFiles.supportedURLs(from: sender).isEmpty
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = DropFiles.supportedURLs(from: sender)
        guard !urls.isEmpty else { return false }
        onDropFiles?(urls)
        return true
    }
}

/// Header bar in the titlebar's place: drags the window on empty areas while controls stay clickable.
@MainActor
final class TitleBarView: NSVisualEffectView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

/// Native outline popover for a PDF's table of contents.
@MainActor
final class OutlinePopover: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private let popover = NSPopover()
    private let scrollView = NSScrollView()
    private let outlineView = NSOutlineView()
    private var root: PDFOutline?
    private var onSelect: ((PDFOutline) -> Void)?

    override init() {
        super.init()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("title"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.rowSizeStyle = .small
        outlineView.style = .plain
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.action = #selector(rowClicked)

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let vc = NSViewController()
        vc.view = scrollView
        popover.contentViewController = vc
        popover.behavior = .transient
    }

    func toggle(root: PDFOutline, relativeTo view: NSView, onSelect: @escaping (PDFOutline) -> Void) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        self.root = root
        self.onSelect = onSelect

        outlineView.deselectAll(nil)
        outlineView.reloadData()

        // Expand the first level if all resulting rows fit comfortably inside the popover limit.
        let topCount = root.numberOfChildren
        var expandedTotal = topCount
        for i in 0..<topCount {
            expandedTotal += root.child(at: i)?.numberOfChildren ?? 0
        }
        if expandedTotal <= 16 {
            for i in 0..<topCount {
                if let child = root.child(at: i) {
                    outlineView.expandItem(child)
                }
            }
        }

        outlineView.layoutSubtreeIfNeeded()
        let rows = outlineView.numberOfRows
        let contentHeight: CGFloat = rows > 0
            ? outlineView.rect(ofRow: rows - 1).maxY + 8
            : 40
        popover.contentSize = NSSize(width: 280, height: min(360, max(40, contentHeight)))

        // Reset scroll geometry so clicks hit the row under the pointer on subsequent opens.
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)

        // NSButton is flipped, so maxY is its bottom edge (opens below the button, inside the pane).
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    func close() {
        if popover.isShown { popover.performClose(nil) }
    }

    @objc private func rowClicked() {
        let row = outlineView.clickedRow
        guard row >= 0, let item = outlineView.item(atRow: row) as? PDFOutline else { return }
        onSelect?(item)
        popover.performClose(nil)
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        let node = (item as? PDFOutline) ?? root
        return node?.numberOfChildren ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        let node = (item as? PDFOutline) ?? root
        return node?.child(at: index) as Any
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? PDFOutline)?.numberOfChildren ?? 0 > 0
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let outline = item as? PDFOutline else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? {
            let v = NSTableCellView()
            v.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingTail
            tf.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            tf.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(tf)
            v.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 2),
                tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            ])
            return v
        }()
        cell.textField?.stringValue = outline.label ?? ""
        return cell
    }
}
