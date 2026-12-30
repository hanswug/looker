// SPDX-License-Identifier: GPL-2.0-only
import AppKit

/// After a click the list has the keyboard, so Escape has to work here as in the find field.
@MainActor
private final class HitTableView: NSTableView {
    var onCancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() } else { super.keyDown(with: event) }
    }
}

/// Native grouped table of in-book search hits shown between the find bar and the chapter page.
@MainActor
final class BookSearchResultsView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private enum Row {
        case header(title: String)
        case hit(Int)
    }

    var onSelectHit: ((Int) -> Void)?
    var onCancel: (() -> Void)?

    private let scrollView = NSScrollView()
    private let tableView = HitTableView()
    private let separator = NSBox()

    private var hits: [BookSearchHit] = []
    private var rows: [Row] = []
    private var rowForHitIndex: [Int] = []
    private var lastHeaderSpineIndex: Int?
    private var isProgrammaticSelection = false

    private let headerRowHeight: CGFloat = 22
    private let hitRowHeight: CGFloat = 24

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("hit"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
        tableView.selectionHighlightStyle = .regular
        tableView.allowsEmptySelection = true
        tableView.allowsMultipleSelection = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.onCancel = { [weak self] in self?.onCancel?() }

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .controlBackgroundColor
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: separator.topAnchor),

            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var isEmpty: Bool { hits.isEmpty }

    func reset() {
        hits.removeAll(keepingCapacity: true)
        rows.removeAll(keepingCapacity: true)
        rowForHitIndex.removeAll(keepingCapacity: true)
        lastHeaderSpineIndex = nil
        tableView.reloadData()
    }

    /// Replaces all rows in one step without collapsing height to zero between queries.
    func replaceHits(_ newHits: [BookSearchHit]) {
        hits.removeAll(keepingCapacity: true)
        rows.removeAll(keepingCapacity: true)
        rowForHitIndex.removeAll(keepingCapacity: true)
        lastHeaderSpineIndex = nil
        for hit in newHits {
            if lastHeaderSpineIndex != hit.spineIndex {
                rows.append(.header(title: hit.chapterTitle))
                lastHeaderSpineIndex = hit.spineIndex
            }
            let hitIndex = hits.count
            hits.append(hit)
            rowForHitIndex.append(rows.count)
            rows.append(.hit(hitIndex))
        }
        tableView.reloadData()
    }

    /// Appends a batch of hits incrementally without reloading existing rows.
    func appendHits(_ newHits: [BookSearchHit]) {
        guard !newHits.isEmpty else { return }
        let startRow = rows.count

        for hit in newHits {
            if lastHeaderSpineIndex != hit.spineIndex {
                rows.append(.header(title: hit.chapterTitle))
                lastHeaderSpineIndex = hit.spineIndex
            }
            let hitIndex = hits.count
            hits.append(hit)
            rowForHitIndex.append(rows.count)
            rows.append(.hit(hitIndex))
        }

        let inserted = IndexSet(integersIn: startRow..<rows.count)
        tableView.insertRows(at: inserted, withAnimation: [])
    }

    func selectHit(at hitIndex: Int?) {
        isProgrammaticSelection = true
        defer { isProgrammaticSelection = false }

        guard let hitIndex, rowForHitIndex.indices.contains(hitIndex) else {
            tableView.deselectAll(nil)
            return
        }
        let row = rowForHitIndex[hitIndex]
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    func desiredHeight(maxPaneHeight: CGFloat) -> CGFloat {
        guard !rows.isEmpty else { return 0 }
        var total: CGFloat = 2
        for row in rows {
            switch row {
            case .header: total += headerRowHeight + 1
            case .hit: total += hitRowHeight + 1
            }
        }
        let maxAllowed = max(72, floor(maxPaneHeight * 0.35))
        return min(total, maxAllowed)
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard rows.indices.contains(row), case .hit(let hitIndex) = rows[row] else { return }
        onSelectHit?(hitIndex)
    }

    // MARK: - NSTableViewDataSource & NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .hit = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .header: headerRowHeight
        case .hit: hitRowHeight
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isProgrammaticSelection, tableView.clickedRow < 0 else { return }
        let row = tableView.selectedRow
        guard rows.indices.contains(row), case .hit(let hitIndex) = rows[row] else { return }
        onSelectHit?(hitIndex)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let title):
            let id = NSUserInterfaceItemIdentifier("header")
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? makeCell(
                identifier: id, font: .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
                color: .secondaryLabelColor, leading: 10
            )
            cell.textField?.stringValue = title
            cell.setAccessibilityElement(true)
            cell.setAccessibilityLabel(title)
            return cell

        case .hit(let hitIndex):
            let hit = hits[hitIndex]
            let id = NSUserInterfaceItemIdentifier("hit")
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? makeCell(
                identifier: id, font: .systemFont(ofSize: NSFont.smallSystemFontSize),
                color: .labelColor, leading: 18
            )
            cell.textField?.attributedStringValue = attributedSnippet(for: hit)
            cell.setAccessibilityElement(true)
            cell.setAccessibilityLabel("\(hit.chapterTitle). \(hit.beforeText)\(hit.matchText)\(hit.afterText)")
            return cell
        }
    }

    private func makeCell(
        identifier: NSUserInterfaceItemIdentifier,
        font: NSFont,
        color: NSColor,
        leading: CGFloat
    ) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier
        let tf = NSTextField(labelWithString: "")
        tf.font = font
        tf.textColor = color
        tf.lineBreakMode = .byTruncatingTail
        tf.maximumNumberOfLines = 1
        tf.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(tf)
        cell.textField = tf
        NSLayoutConstraint.activate([
            tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading),
            tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    private func attributedSnippet(for hit: BookSearchHit) -> NSAttributedString {
        let size = NSFont.smallSystemFontSize
        let regular: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ]
        let bold: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: .bold),
            .foregroundColor: NSColor.labelColor,
        ]
        let out = NSMutableAttributedString()
        if !hit.beforeText.isEmpty {
            out.append(NSAttributedString(string: hit.beforeText, attributes: regular))
        }
        out.append(NSAttributedString(string: hit.matchText, attributes: bold))
        if !hit.afterText.isEmpty {
            out.append(NSAttributedString(string: hit.afterText, attributes: regular))
        }
        return out
    }
}
