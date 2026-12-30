// SPDX-License-Identifier: GPL-2.0-only
import AppKit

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

@MainActor
private final class OutlineView: NSOutlineView {
    var onActivateSelected: (() -> Void)?
    var onCancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: // Return, Keypad Enter
            onActivateSelected?()
        case 53: // Escape
            onCancel?()
        default:
            super.keyDown(with: event)
        }
    }
}

/// Native outline popover for a PDF's or EPUB's table of contents.
@MainActor
final class OutlinePopover: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private let popover = NSPopover()
    private let scrollView = NSScrollView()
    private let outlineView = OutlineView()
    private var root: OutlineNode?
    private var onSelect: ((OutlineNode) -> Void)?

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
        outlineView.onActivateSelected = { [weak self] in self?.activateSelectedRow() }
        outlineView.onCancel = { [weak self] in self?.close() }

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let vc = NSViewController()
        vc.view = scrollView
        popover.contentViewController = vc
        popover.behavior = .transient
    }

    func toggle(root: OutlineNode, relativeTo view: NSView, onSelect: @escaping (OutlineNode) -> Void) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        self.root = root
        self.onSelect = onSelect

        outlineView.deselectAll(nil)
        outlineView.reloadData()

        // Expand the first level if all resulting rows fit comfortably inside the popover limit.
        let topCount = root.children.count
        var expandedTotal = topCount
        for child in root.children {
            expandedTotal += child.children.count
        }
        if expandedTotal <= 18 {
            for child in root.children where !child.children.isEmpty {
                outlineView.expandItem(child)
            }
        }

        let rows = outlineView.numberOfRows
        let contentHeight: CGFloat
        if rows == 0 {
            contentHeight = 40
        } else if rows <= 30 {
            outlineView.layoutSubtreeIfNeeded()
            contentHeight = outlineView.rect(ofRow: rows - 1).maxY + 8
        } else {
            contentHeight = CGFloat(rows) * (outlineView.rowHeight + outlineView.intercellSpacing.height) + 8
        }
        let maxHeight = min(440, max(200, (view.window?.frame.height ?? 500) - 80))
        popover.contentSize = NSSize(width: 300, height: min(maxHeight, max(40, contentHeight)))

        // Reset scroll geometry so clicks hit the row under the pointer on subsequent opens.
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)

        // NSButton is flipped, so maxY is its bottom edge (opens below the button, inside the pane).
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
        outlineView.window?.makeFirstResponder(outlineView)
    }

    func close() {
        if popover.isShown { popover.performClose(nil) }
    }

    @objc private func rowClicked() {
        activate(row: outlineView.clickedRow)
    }

    private func activateSelectedRow() {
        activate(row: outlineView.selectedRow)
    }

    private func activate(row: Int) {
        guard row >= 0, let item = outlineView.item(atRow: row) as? OutlineNode else { return }
        if case .none = item.target, !item.children.isEmpty {
            if outlineView.isItemExpanded(item) {
                outlineView.collapseItem(item)
            } else {
                outlineView.expandItem(item)
            }
            return
        }
        onSelect?(item)
        popover.performClose(nil)
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        let node = (item as? OutlineNode) ?? root
        return node?.children.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        let node = (item as? OutlineNode) ?? root
        return node?.children[index] as Any
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !((item as? OutlineNode)?.children.isEmpty ?? true)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let outline = item as? OutlineNode else { return nil }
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
        cell.textField?.stringValue = outline.title
        return cell
    }
}
