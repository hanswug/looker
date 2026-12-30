// SPDX-License-Identifier: GPL-2.0-only
import AppKit

/// Flipped container so the vertical tab stack starts at the top of the scroll view.
@MainActor
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Right-edge resize handle for the vertical tab strip: shows resize cursor, drags, and double-clicks.
@MainActor
private final class SidebarResizeHandle: NSView {
    var onDragDelta: ((CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    private var dragStartX: CGFloat = 0
    private(set) var isDragging = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        isDragging = true
        dragStartX = NSEvent.mouseLocation.x
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let delta = NSEvent.mouseLocation.x - dragStartX
        onDragDelta?(delta)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        onDragEnd?()
    }
}

/// Persistent row in the vertical tab strip, updated in place so loading never drops clicks.
@MainActor
private final class SidebarTabRow: NSView {
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    var onCloseOthers: (() -> Void)?
    var onHoverChange: ((Bool) -> Void)?

    private let background = NSBox()
    private let iconHolder = NSView()
    private let iconView = NSImageView()
    private let spinner = NSProgressIndicator()
    private let titleLabel = NSTextField(labelWithString: "")
    private let wideCloseButton = NSButton()
    private let compactCloseButton = NSButton()

    private var iconLeading: NSLayoutConstraint!
    private var iconCenterX: NSLayoutConstraint!
    private var isSelected = false
    private var isHovered = false
    private var showsTitles = false
    private var currentTitle = ""
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 32).isActive = true

        background.boxType = .custom
        background.borderType = .noBorder
        background.cornerRadius = 6
        background.contentViewMargins = .zero
        background.translatesAutoresizingMaskIntoConstraints = false
        addSubview(background)

        iconHolder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconHolder)

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconHolder.addSubview(iconView)

        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isHidden = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        iconHolder.addSubview(spinner)

        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(titleLabel)

        wideCloseButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")
        wideCloseButton.symbolConfiguration = .init(pointSize: 9, weight: .semibold)
        wideCloseButton.bezelStyle = .accessoryBarAction
        wideCloseButton.isBordered = false
        wideCloseButton.isHidden = true
        wideCloseButton.target = self
        wideCloseButton.action = #selector(closeAction)
        wideCloseButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(wideCloseButton)

        compactCloseButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close Tab")
        compactCloseButton.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        compactCloseButton.isBordered = false
        compactCloseButton.isHidden = true
        compactCloseButton.target = self
        compactCloseButton.action = #selector(closeAction)
        compactCloseButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(compactCloseButton)

        iconLeading = iconHolder.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8)
        iconCenterX = iconHolder.centerXAnchor.constraint(equalTo: centerXAnchor)

        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            background.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            background.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            background.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),

            iconHolder.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconHolder.widthAnchor.constraint(equalToConstant: 20),
            iconHolder.heightAnchor.constraint(equalToConstant: 20),

            iconView.centerXAnchor.constraint(equalTo: iconHolder.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconHolder.centerYAnchor),
            iconView.widthAnchor.constraint(lessThanOrEqualToConstant: 20),
            iconView.heightAnchor.constraint(lessThanOrEqualToConstant: 20),

            spinner.centerXAnchor.constraint(equalTo: iconHolder.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: iconHolder.centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: iconHolder.trailingAnchor, constant: 7),
            titleLabel.trailingAnchor.constraint(equalTo: wideCloseButton.leadingAnchor, constant: -4),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            wideCloseButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            wideCloseButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            wideCloseButton.widthAnchor.constraint(equalToConstant: 16),
            wideCloseButton.heightAnchor.constraint(equalToConstant: 16),

            // Corner badge in icons-only mode so clicking an unselected tab's icon never closes it by accident.
            compactCloseButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            compactCloseButton.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            compactCloseButton.widthAnchor.constraint(equalToConstant: 14),
            compactCloseButton.heightAnchor.constraint(equalToConstant: 14),
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// macOS asks the view that was hit whether it takes a first click, and an icon says no.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?()
        return true
    }

    override func isAccessibilitySelected() -> Bool {
        isSelected
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [NSAccessibilityCustomAction(name: "Close") { [weak self] in
            self?.onClose?()
            return true
        }]
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChange?(false)
    }

    func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?()
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 {
            onClose?()
        } else {
            super.otherMouseDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let closeItem = NSMenuItem(title: "Close Tab", action: #selector(closeAction), keyEquivalent: "")
        closeItem.target = self
        menu.addItem(closeItem)

        let othersItem = NSMenuItem(title: "Close Other Tabs", action: #selector(closeOthersAction), keyEquivalent: "")
        othersItem.target = self
        menu.addItem(othersItem)
        return menu
    }

    func update(tab: Tab, selected: Bool, showTitles: Bool) {
        self.isSelected = selected
        self.showsTitles = showTitles
        self.currentTitle = tab.title

        titleLabel.stringValue = tab.title
        titleLabel.isHidden = !showTitles
        if showTitles {
            iconCenterX.isActive = false
            iconLeading.isActive = true
        } else {
            iconLeading.isActive = false
            iconCenterX.isActive = true
        }

        toolTip = tab.tooltipText
        setAccessibilityLabel(tab.title)
        wideCloseButton.setAccessibilityLabel("Close \(tab.title)")
        compactCloseButton.setAccessibilityLabel("Close \(tab.title)")

        if tab.isLoading {
            iconView.isHidden = true
            spinner.isHidden = false
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            iconView.isHidden = false
            applyIcon(for: tab, selected: selected)
        }
        updateAppearance()
    }

    private func applyIcon(for tab: Tab, selected: Bool) {
        iconView.wantsLayer = false
        iconView.layer?.borderWidth = 0
        iconView.contentTintColor = nil

        switch tab.sidebarIcon {
        case .home:
            iconView.image = NSImage(systemSymbolName: "house", accessibilityDescription: nil)
            iconView.contentTintColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
        case .web(let favicon, let title, let url):
            if let favicon {
                iconView.image = favicon
            } else {
                iconView.image = SiteBadge.image(title: title, url: url, size: 18)
            }
        case .document(let miniIcon, let isPDF):
            if let miniIcon {
                iconView.image = miniIcon
                iconView.wantsLayer = true
                iconView.layer?.cornerRadius = 2
                iconView.layer?.masksToBounds = true
            } else {
                iconView.image = NSImage(
                    systemSymbolName: isPDF ? "doc.richtext" : "photo", accessibilityDescription: nil)
                iconView.contentTintColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
            }
        case .book(let miniIcon):
            if let miniIcon {
                iconView.image = miniIcon
                iconView.wantsLayer = true
                iconView.layer?.cornerRadius = 2
                iconView.layer?.masksToBounds = true
            } else {
                iconView.image = NSImage(systemSymbolName: "book.closed", accessibilityDescription: nil)
                iconView.contentTintColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
            }
        }
    }

    private func updateAppearance() {
        if isSelected {
            background.fillColor = .selectedContentBackgroundColor
            titleLabel.textColor = .alternateSelectedControlTextColor
            titleLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
            wideCloseButton.contentTintColor = .alternateSelectedControlTextColor
            compactCloseButton.contentTintColor = .alternateSelectedControlTextColor
        } else {
            background.fillColor = isHovered ? .quaternaryLabelColor : .clear
            titleLabel.textColor = .labelColor
            titleLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            wideCloseButton.contentTintColor = .secondaryLabelColor
            compactCloseButton.contentTintColor = .secondaryLabelColor
        }

        wideCloseButton.isHidden = !(showsTitles && isHovered)
        compactCloseButton.isHidden = !(!showsTitles && isHovered)
    }

    @objc private func closeAction() { onClose?() }
    @objc private func closeOthersAction() { onCloseOthers?() }
}

/// Native vertical tab strip on the left edge, below the top bar.
@MainActor
final class TabSidebar: NSVisualEffectView {
    private static let widthKey = "sidebarWidth"
    private static let lastWideKey = "sidebarLastWideWidth"

    var onSelectTab: ((UUID) -> Void)?
    var onCloseTab: ((UUID) -> Void)?
    var onCloseOtherTabs: ((UUID) -> Void)?
    var onDropFiles: (([URL]) -> Void)?
    var onLayoutChanged: (() -> Void)?

    private(set) var layout: SidebarLayout

    private let scrollView = NSScrollView()
    private let documentView = FlippedView()
    private let stack = NSStackView()
    private let separator = NSBox()
    private let resizeHandle = SidebarResizeHandle()

    private var rowIDs: [UUID] = []
    private var rows: [SidebarTabRow] = []
    private var hoveredID: UUID?
    private var dragStartWidth: CGFloat = SidebarLayout.compactWidth
    private var lastSelectedID: UUID?
    private var lastSelectedIndex = 0
    private var lastHeight: CGFloat = 0

    override init(frame frameRect: NSRect) {
        let defaults = UserDefaults.standard
        let savedWidth = defaults.object(forKey: Self.widthKey) as? Double
        let savedLastWide = defaults.object(forKey: Self.lastWideKey) as? Double
        self.layout = SidebarLayout(
            preferredWidth: CGFloat(savedWidth ?? Double(SidebarLayout.compactWidth)),
            lastWideWidth: CGFloat(savedLastWide ?? Double(SidebarLayout.defaultWideWidth))
        )
        super.init(frame: frameRect)

        material = .sidebar
        blendingMode = .withinWindow
        state = .followsWindowActiveState
        registerForDraggedTypes([.fileURL])

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollBoundsChanged),
            name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(sidebarFrameChanged),
            name: NSView.frameDidChangeNotification, object: self)

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stack)

        separator.boxType = .separator
        // A separator takes itself for a horizontal line, one point high, and would pull the window flat.
        separator.setContentHuggingPriority(.init(1), for: .vertical)
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(resizeHandle)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: separator.leadingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),

            stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -6),

            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.widthAnchor.constraint(equalToConstant: 1),

            resizeHandle.trailingAnchor.constraint(equalTo: trailingAnchor),
            resizeHandle.topAnchor.constraint(equalTo: topAnchor),
            resizeHandle.bottomAnchor.constraint(equalTo: bottomAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: 6),
        ])

        resizeHandle.onDragDelta = { [weak self] delta in
            guard let self else { return }
            self.layout.applyDrag(to: self.dragStartWidth + delta)
            self.onLayoutChanged?()
        }
        resizeHandle.onDragEnd = { [weak self] in
            guard let self else { return }
            self.dragStartWidth = self.bounds.width
            self.saveLayout()
        }
        resizeHandle.onDoubleClick = { [weak self] in
            guard let self else { return }
            self.layout.toggleDoubleClick()
            self.dragStartWidth = self.layout.preferredWidth
            self.saveLayout()
            self.onLayoutChanged?()
        }
        dragStartWidth = layout.preferredWidth
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func effectiveWidth(forPaneWidth paneWidth: CGFloat) -> CGFloat {
        let width = layout.effectiveWidth(forPaneWidth: paneWidth)
        if !resizeHandle.isDragging { dragStartWidth = width }
        return width
    }

    func update(tabs: [Tab], selectedIndex: Int, paneWidth: CGFloat) {
        let showTitles = layout.showsTitles(forPaneWidth: paneWidth)
        // Never lose width to a scroll bar in icons-only mode; wheel and trackpad still scroll.
        scrollView.hasVerticalScroller = showTitles

        let ids = tabs.map(\.id)
        let listChanged = ids != rowIDs
        if listChanged {
            for view in stack.arrangedSubviews {
                stack.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            rows = tabs.map { tab in
                let row = SidebarTabRow()
                let tabID = tab.id
                row.onSelect = { [weak self] in self?.onSelectTab?(tabID) }
                row.onClose = { [weak self] in self?.onCloseTab?(tabID) }
                row.onCloseOthers = { [weak self] in self?.onCloseOtherTabs?(tabID) }
                row.onHoverChange = { [weak self] entered in
                    self?.handleRowHover(tabID: tabID, entered: entered)
                }
                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                return row
            }
            rowIDs = ids
            hoveredID = nil
        }

        lastSelectedIndex = selectedIndex
        for (index, tab) in tabs.enumerated() {
            rows[index].update(tab: tab, selected: index == selectedIndex, showTitles: showTitles)
            rows[index].setHovered(tabs[index].id == hoveredID)
        }

        if listChanged {
            refreshHoverFromPointer()
        }

        if tabs.indices.contains(selectedIndex) {
            let selectedID = tabs[selectedIndex].id
            if selectedID != lastSelectedID || listChanged {
                lastSelectedID = selectedID
                scheduleScrollSelectedIntoView()
            }
        }
    }

    @objc private func scrollBoundsChanged() {
        refreshHoverFromPointer()
    }

    @objc private func sidebarFrameChanged() {
        if abs(bounds.height - lastHeight) > 0.5 {
            lastHeight = bounds.height
            scheduleScrollSelectedIntoView()
        }
    }

    private func scheduleScrollSelectedIntoView() {
        Task { @MainActor [weak self] in
            guard let self, self.rows.indices.contains(self.lastSelectedIndex) else { return }
            self.scrollView.layoutSubtreeIfNeeded()
            self.documentView.layoutSubtreeIfNeeded()
            let row = self.rows[self.lastSelectedIndex]
            let rect = self.documentView.convert(row.bounds, from: row)
            self.documentView.scrollToVisible(rect)
            self.refreshHoverFromPointer()
        }
    }

    private func handleRowHover(tabID: UUID, entered: Bool) {
        if entered {
            setHoveredRow(tabID)
        } else if hoveredID == tabID {
            setHoveredRow(nil)
        }
    }

    private func refreshHoverFromPointer() {
        guard let window, !isHidden else {
            setHoveredRow(nil)
            return
        }
        let pointInWindow = window.mouseLocationOutsideOfEventStream
        let pointInScroll = scrollView.convert(pointInWindow, from: nil)
        guard scrollView.bounds.contains(pointInScroll) else {
            setHoveredRow(nil)
            return
        }
        let pointInStack = stack.convert(pointInWindow, from: nil)
        let matchIndex = rows.firstIndex { $0.frame.contains(pointInStack) }
        setHoveredRow(matchIndex.map { rowIDs[$0] })
    }

    private func setHoveredRow(_ id: UUID?) {
        hoveredID = id
        for (index, row) in rows.enumerated() where index < rowIDs.count {
            row.setHovered(rowIDs[index] == id)
        }
    }

    private func saveLayout() {
        let defaults = UserDefaults.standard
        defaults.set(Double(layout.preferredWidth), forKey: Self.widthKey)
        defaults.set(Double(layout.lastWideWidth), forKey: Self.lastWideKey)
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
