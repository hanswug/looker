// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers
import WebKit

@MainActor
final class BrowserController: NSObject, NSSearchFieldDelegate {
    private static let searchEngineKey = "searchEngine"

    let rootView = RootView()
    let homeStore = HomeStore()
    let placeStore = PlaceStore()

    var onHide: (() -> Void)?
    var onHideIfUnpinned: (() -> Void)?
    var onTogglePin: (() -> Void)?
    /// ⌘, and ⌘⇧, as in Quick Term.
    var onOpenConfiguration: (() -> Void)?
    var onReadConfiguration: (() -> Void)?
    var onDropOnPanel: (() -> Void)?
    var onTakeKeyboard: (() -> Void)?

    private weak var panel: NSWindow?
    private var tabs: TabList<Tab>!
    private var isPinned = false
    private var isEditingAddress = false
    private var searchEngine: SearchEngine

    private let backButton = NSButton()
    private let forwardButton = NSButton()
    private let reloadButton = NSButton()
    private let outlineButton = NSButton()
    private let searchEngineButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private let addressField = NSTextField()
    private let pageStatusLabel = NSTextField(labelWithString: "")
    private let openExternalButton = NSButton()
    private let starButton = NSButton()
    private let newTabButton = NSButton()
    private let pinButton = NSButton()
    private let outlinePopover = OutlinePopover()

    private let sidebar = TabSidebar()
    private var sidebarWidthConstraint: NSLayoutConstraint!

    private let findBar = NSView()
    private let findField = NSSearchField()
    private let findCountLabel = NSTextField(labelWithString: "")
    private let contentContainer = NSView()

    init(panel: NSWindow, isPinned: Bool) {
        self.panel = panel
        self.isPinned = isPinned
        let savedEngine = UserDefaults.standard.string(forKey: Self.searchEngineKey)
        self.searchEngine = savedEngine.flatMap(SearchEngine.init(rawValue:)) ?? .duckDuckGo
        super.init()

        let initial = makeHomeTab()
        tabs = TabList(initial: initial)
        buildLayout()
        mount(tab: initial)
        selectCurrentTab(focus: false)

        rootView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(rootFrameChanged),
            name: NSView.frameDidChangeNotification, object: rootView)
        rootView.onKeyEquivalent = { [weak self] event in
            self?.handleKeyEquivalent(event) ?? false
        }
        rootView.onDropFiles = { [weak self] urls in
            self?.handleDroppedFiles(urls)
        }
    }

    func setPinned(_ pinned: Bool) {
        isPinned = pinned
        updatePinButton()
    }

    func didShow() {
        tabs.selected.setActive(true)
        if tabs.selected.isHome {
            focusAddressField()
        } else if let target = tabs.selected.firstResponderView {
            panel?.makeFirstResponder(target)
        }
    }

    func didHide() {
        outlinePopover.close()
        for tab in tabs.items { tab.didHidePanel() }
    }

    func focusSelectedTab() {
        if tabs.selected.isHome {
            focusAddressField()
        } else if let target = tabs.selected.firstResponderView {
            panel?.makeFirstResponder(target)
        }
    }

    func openFiles(_ urls: [URL]) {
        let supported = urls.filter(SupportedFile.existsAsSupportedFile)
        guard !supported.isEmpty else { return }
        for url in supported {
            openFile(url, inNewTab: false)
        }
        onTakeKeyboard?()
        focusSelectedTab()
    }

    private func handleDroppedFiles(_ urls: [URL]) {
        onDropOnPanel?()
        openFiles(urls)
    }

    // MARK: - Layout

    private func buildLayout() {
        let topBar = buildTopBar()
        let topSeparator = makeSeparator()
        buildFindBar()
        wireSidebar()

        let rightStack = NSStackView(views: [findBar, contentContainer])
        rightStack.orientation = .vertical
        rightStack.distribution = .fill
        rightStack.spacing = 0
        rightStack.alignment = .leading
        rightStack.translatesAutoresizingMaskIntoConstraints = false

        let body = NSView()
        body.translatesAutoresizingMaskIntoConstraints = false
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(sidebar)
        body.addSubview(rightStack)

        sidebarWidthConstraint = sidebar.widthAnchor.constraint(equalToConstant: 0)

        let rootStack = NSStackView(views: [topBar, topSeparator, body])
        rootStack.orientation = .vertical
        rootStack.distribution = .fill
        rootStack.spacing = 0
        rootStack.alignment = .leading
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: rootView.topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            // The bars have a height of their own; everything else goes to the page and the strip.
            topBar.heightAnchor.constraint(equalToConstant: 38),
            findBar.heightAnchor.constraint(equalToConstant: 36),
            topBar.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            topSeparator.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            body.widthAnchor.constraint(equalTo: rootStack.widthAnchor),

            sidebar.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: body.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            sidebarWidthConstraint,

            rightStack.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            rightStack.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            rightStack.topAnchor.constraint(equalTo: body.topAnchor),
            rightStack.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            findBar.widthAnchor.constraint(equalTo: rightStack.widthAnchor),
            contentContainer.widthAnchor.constraint(equalTo: rightStack.widthAnchor),
        ])
        topBar.setContentHuggingPriority(.required, for: .vertical)
        findBar.setContentHuggingPriority(.required, for: .vertical)
        body.setContentHuggingPriority(.init(1), for: .vertical)
        body.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        body.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        contentContainer.setContentHuggingPriority(.init(1), for: .vertical)
        contentContainer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        contentContainer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    }

    private func wireSidebar() {
        sidebar.onSelectTab = { [weak self] tabID in
            guard let self, let idx = self.tabs.items.firstIndex(where: { $0.id == tabID }) else { return }
            self.tabs.select(at: idx)
            self.selectCurrentTab(focus: true)
        }
        sidebar.onCloseTab = { [weak self] tabID in
            guard let self, let idx = self.tabs.items.firstIndex(where: { $0.id == tabID }) else { return }
            self.closeTab(at: idx, hideIfOnlyHome: false)
        }
        sidebar.onCloseOtherTabs = { [weak self] tabID in
            guard let self, let idx = self.tabs.items.firstIndex(where: { $0.id == tabID }) else { return }
            self.closeOtherTabs(keepingAt: idx)
        }
        sidebar.onDropFiles = { [weak self] urls in
            self?.handleDroppedFiles(urls)
        }
        sidebar.onLayoutChanged = { [weak self] in
            self?.updateSidebar()
        }
    }

    private func buildTopBar() -> NSView {
        let bar = TitleBarView()
        bar.material = .headerView
        bar.blendingMode = .withinWindow
        bar.state = .followsWindowActiveState

        configureBarButton(backButton, symbol: "chevron.left", tip: "Back", action: #selector(goBack))
        configureBarButton(forwardButton, symbol: "chevron.right", tip: "Forward", action: #selector(goForward))
        configureBarButton(reloadButton, symbol: "arrow.clockwise", tip: "Reload", action: #selector(reloadOrStop))
        configureBarButton(outlineButton, symbol: "list.bullet.indent", tip: "Table of Contents", action: #selector(toggleOutline))
        configureBarButton(openExternalButton, symbol: "safari", tip: "Open in Browser", action: #selector(openExternally))
        configureBarButton(starButton, symbol: "star", tip: "Keep on Home", action: #selector(toggleStar))
        configureBarButton(newTabButton, symbol: "plus", tip: "New Tab", action: #selector(newTabAction))
        configureBarButton(pinButton, symbol: "pin", tip: "Pin Panel", action: #selector(togglePinAction))
        outlineButton.isHidden = true

        configureSearchEngineButton()

        addressField.placeholderString = "Search or enter website"
        addressField.bezelStyle = .roundedBezel
        addressField.usesSingleLineMode = true
        addressField.lineBreakMode = .byTruncatingTail
        addressField.font = .systemFont(ofSize: NSFont.systemFontSize)
        addressField.delegate = self
        addressField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addressField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        pageStatusLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        pageStatusLabel.textColor = .secondaryLabelColor
        pageStatusLabel.lineBreakMode = .byClipping
        pageStatusLabel.isHidden = true
        pageStatusLabel.setContentHuggingPriority(.required, for: .horizontal)
        pageStatusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let leftSpacer = NSView()
        let rightSpacer = NSView()
        leftSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        rightSpacer.setContentHuggingPriority(.init(1), for: .horizontal)

        let row = NSStackView(views: [
            backButton, forwardButton, reloadButton, outlineButton,
            leftSpacer, searchEngineButton, addressField, rightSpacer,
            pageStatusLabel, openExternalButton, starButton, newTabButton, pinButton,
        ])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 5
        row.detachesHiddenViews = true
        row.setCustomSpacing(2, after: searchEngineButton)
        row.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(row)

        let preferredAddressWidth = addressField.widthAnchor.constraint(equalToConstant: 440)
        // Weaker than the window's own size (500), or he could not make it narrower.
        preferredAddressWidth.priority = .init(490)
        let equalSpacers = leftSpacer.widthAnchor.constraint(equalTo: rightSpacer.widthAnchor)
        equalSpacers.priority = .defaultLow

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: bar.topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -7),
            leftSpacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 14),
            rightSpacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 14),
            equalSpacers,
            searchEngineButton.widthAnchor.constraint(equalToConstant: 24),
            addressField.widthAnchor.constraint(greaterThanOrEqualToConstant: 100),
            addressField.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
            preferredAddressWidth,
        ])
        updatePinButton()
        return bar
    }

    private func configureSearchEngineButton() {
        searchEngineButton.isBordered = false
        searchEngineButton.imagePosition = .imageOnly
        searchEngineButton.toolTip = "Search Engine"
        searchEngineButton.setContentHuggingPriority(.required, for: .horizontal)
        if let cell = searchEngineButton.cell as? NSPopUpButtonCell {
            cell.arrowPosition = .noArrow
        }
        rebuildSearchEngineMenu()
    }

    private func rebuildSearchEngineMenu() {
        let menu = NSMenu()
        let titleItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        titleItem.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search Engine")
        menu.addItem(titleItem)

        for engine in SearchEngine.allCases {
            let item = NSMenuItem(
                title: engine.displayName, action: #selector(selectSearchEngine(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = engine.rawValue
            item.state = (engine == searchEngine) ? .on : .off
            menu.addItem(item)
        }
        searchEngineButton.menu = menu
    }

    private func buildFindBar() {
        findBar.isHidden = true
        findField.placeholderString = "Find in page"
        findField.sendsSearchStringImmediately = true
        findField.sendsWholeSearchString = false
        findField.target = self
        findField.action = #selector(findFieldChanged)
        findField.delegate = self
        findField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        findCountLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        findCountLabel.textColor = .secondaryLabelColor
        findCountLabel.lineBreakMode = .byClipping
        findCountLabel.isHidden = true
        findCountLabel.setContentHuggingPriority(.required, for: .horizontal)
        findCountLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let prev = NSButton()
        configureBarButton(prev, symbol: "chevron.up", tip: "Previous Match", action: #selector(findPrevious))
        let next = NSButton()
        configureBarButton(next, symbol: "chevron.down", tip: "Next Match", action: #selector(findNext))
        let done = NSButton()
        configureBarButton(done, symbol: "xmark", tip: "Close Find", action: #selector(closeFindBar))

        let row = NSStackView(views: [findField, findCountLabel, prev, next, done])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.detachesHiddenViews = true
        row.translatesAutoresizingMaskIntoConstraints = false
        findBar.addSubview(row)

        let sep = makeSeparator()
        sep.translatesAutoresizingMaskIntoConstraints = false
        findBar.addSubview(sep)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: findBar.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: findBar.trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: findBar.topAnchor, constant: 5),
            row.bottomAnchor.constraint(equalTo: sep.topAnchor, constant: -5),
            sep.leadingAnchor.constraint(equalTo: findBar.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: findBar.trailingAnchor),
            sep.bottomAnchor.constraint(equalTo: findBar.bottomAnchor),
        ])
    }

    private func configureBarButton(_ button: NSButton, symbol: String, tip: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        button.bezelStyle = .accessoryBarAction
        button.isBordered = true
        button.toolTip = tip
        button.target = self
        button.action = action
        button.setContentHuggingPriority(.required, for: .horizontal)
    }

    private func makeSeparator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        return box
    }

    // MARK: - Tabs

    private func makeHomeTab() -> Tab {
        let homeView = HomeView(
            store: homeStore,
            onOpen: { [weak self] site in self?.openHomeSite(site, inNewTab: false) },
            onOpenInNewTab: { [weak self] site in self?.openHomeSite(site, inNewTab: true) },
            onRename: { [weak self] site in self?.renameSite(site) }
        )
        let hosting = NSHostingView(rootView: homeView)
        // Content must never dictate the window's size.
        hosting.sizingOptions = []
        return Tab(kind: .home(hosting))
    }

    private func makeWebTab(configuration: WKWebViewConfiguration? = nil, ownerTab: Tab?) -> WebTab {
        let web = WebTab(configuration: configuration)
        web.panelProvider = { [weak self] in self?.panel }
        web.onChange = { [weak self] in self?.syncUI() }
        web.onOpenInNewTab = { [weak self] url in self?.openWebInNewTab(url, fromOpener: true) }
        web.onDropFiles = { [weak self] urls in self?.handleDroppedFiles(urls) }
        web.onDidClose = { [weak self, weak ownerTab] in
            guard let self, let ownerTab,
                  let index = self.tabs.items.firstIndex(where: { $0.id == ownerTab.id })
            else { return }
            self.closeTab(at: index, hideIfOnlyHome: false)
        }
        web.onCreateTab = { [weak self] config in
            guard let self else { return WebTab(configuration: config) }
            let newTab = self.makeHomeTab()
            let childWeb = self.makeWebTab(configuration: config, ownerTab: newTab)
            newTab.replace(with: .web(childWeb))
            self.tabs.insertAfterSelected(newTab, fromOpener: true)
            self.mount(tab: newTab)
            self.selectCurrentTab(focus: true)
            return childWeb
        }
        return web
    }

    private func makeDocumentTab(url: URL) -> DocumentTab {
        let doc = DocumentTab(fileURL: url, placeStore: placeStore)
        doc.onChange = { [weak self] in self?.syncUI() }
        doc.onOpenWebLink = { [weak self] webURL in self?.openWebInNewTab(webURL, fromOpener: true) }
        doc.onDropFiles = { [weak self] urls in self?.handleDroppedFiles(urls) }
        doc.onRequestFocus = { [weak self, weak doc] view in
            guard let self, let doc, case .document(let selectedDoc) = self.tabs.selected.kind,
                  selectedDoc === doc
            else { return }
            self.panel?.makeFirstResponder(view)
        }
        return doc
    }

    private func makeBookTab(url: URL) -> BookTab {
        let book = BookTab(fileURL: url, placeStore: placeStore)
        book.onChange = { [weak self] in self?.syncUI() }
        book.onOpenWebLink = { [weak self] webURL in self?.openWebInNewTab(webURL, fromOpener: true) }
        book.onDropFiles = { [weak self] urls in self?.handleDroppedFiles(urls) }
        book.resultsView.onCancel = { [weak self] in self?.closeFindBar() }
        book.onRequestFocus = { [weak self, weak book] view in
            guard let self, let book, case .book(let selectedBook) = self.tabs.selected.kind,
                  selectedBook === book
            else { return }
            self.panel?.makeFirstResponder(view)
        }
        return book
    }

    private func mount(tab: Tab) {
        let view = tab.container
        view.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
    }

    private func selectCurrentTab(focus: Bool) {
        outlinePopover.close()
        if isEditingAddress {
            isEditingAddress = false
            panel?.makeFirstResponder(nil)
        }
        let current = tabs.selected
        for tab in tabs.items {
            tab.setActive(tab.id == current.id)
        }
        if !current.canFind { findBar.isHidden = true }
        syncUI()
        if focus {
            if current.isHome {
                focusAddressField()
            } else if let target = current.firstResponderView {
                panel?.makeFirstResponder(target)
            }
        }
    }

    private func openWebInCurrentTab(_ url: URL) {
        let tab = tabs.selected
        if case .web(let web) = tab.kind {
            web.load(url)
        } else {
            let web = makeWebTab(ownerTab: tab)
            tab.replace(with: .web(web))
            web.load(url)
        }
        syncUI()
        if let target = tab.firstResponderView {
            panel?.makeFirstResponder(target)
        }
    }

    private func openWebInNewTab(_ url: URL, fromOpener: Bool) {
        let tab = makeHomeTab()
        let web = makeWebTab(ownerTab: tab)
        tab.replace(with: .web(web))
        tabs.insertAfterSelected(tab, fromOpener: fromOpener)
        mount(tab: tab)
        web.load(url)
        selectCurrentTab(focus: true)
    }

    private func openFile(_ url: URL, inNewTab: Bool) {
        let canonical = SupportedFile.canonical(url)
        if tabs.select(where: { $0.canonicalFileURL == canonical }) {
            selectCurrentTab(focus: true)
            return
        }
        let kind: Tab.Kind = SupportedFile.isEPUB(url)
            ? .book(makeBookTab(url: url))
            : .document(makeDocumentTab(url: url))
        if !inNewTab && tabs.selected.isHome {
            tabs.selected.replace(with: kind)
            selectCurrentTab(focus: true)
        } else {
            let tab = Tab(kind: kind)
            tabs.insertAfterSelected(tab, fromOpener: false)
            mount(tab: tab)
            selectCurrentTab(focus: true)
        }
    }

    private func openHomeSite(_ site: HomeSite, inNewTab: Bool) {
        if site.isFile {
            if let resolved = homeStore.resolveFile(for: site) {
                if let oldURL = resolved.movedFrom {
                    placeStore.move(from: oldURL, to: resolved.url)
                }
                openFile(resolved.url, inNewTab: inNewTab)
            } else {
                presentMissingFileAlert(for: site)
            }
        } else if inNewTab {
            openWebInNewTab(site.url, fromOpener: false)
        } else {
            openWebInCurrentTab(site.url)
        }
    }

    private func closeTab(at index: Int, hideIfOnlyHome: Bool) {
        if hideIfOnlyHome, tabs.count == 1, tabs.selected.isHome {
            onHide?()
            return
        }
        let removed = tabs.close(at: index) {
            let fresh = makeHomeTab()
            mount(tab: fresh)
            return fresh
        }
        removed?.close()
        selectCurrentTab(focus: true)
    }

    private func closeOtherTabs(keepingAt index: Int) {
        let removed = tabs.closeOthers(keepingAt: index)
        for tab in removed { tab.close() }
        selectCurrentTab(focus: true)
    }

    // MARK: - UI Sync

    private func syncUI() {
        let tab = tabs.selected
        backButton.isEnabled = tab.canGoBack
        forwardButton.isEnabled = tab.canGoForward
        reloadButton.isEnabled = !tab.isHome
        reloadButton.image = NSImage(
            systemSymbolName: tab.isLoading ? "xmark" : "arrow.clockwise",
            accessibilityDescription: tab.isLoading ? "Stop" : "Reload")

        outlineButton.isHidden = tab.outlineRoot == nil
        updatePageStatusVisibility()

        openExternalButton.isEnabled = tab.canOpenExternally
        let extSymbol = tab.isDocument ? "arrow.up.forward.app" : "safari"
        let extTip = tab.isDocument ? "Open in Default App" : "Open in Browser"
        openExternalButton.image = NSImage(systemSymbolName: extSymbol, accessibilityDescription: extTip)
        openExternalButton.toolTip = extTip

        starButton.isEnabled = tab.canStar
        let starred = tab.canStar && (tab.url.map { homeStore.contains(url: $0) } ?? false)
        starButton.image = NSImage(
            systemSymbolName: starred ? "star.fill" : "star",
            accessibilityDescription: starred ? "Remove from Home" : "Keep on Home")
        starButton.contentTintColor = starred ? .controlAccentColor : nil

        if !isEditingAddress {
            addressField.stringValue = tab.displayAddress(editing: false)
        }
        if let status = tab.findStatus, !findBar.isHidden {
            findCountLabel.stringValue = status
            findCountLabel.isHidden = false
        } else {
            findCountLabel.isHidden = true
        }
        updateSidebar()
    }

    @objc private func rootFrameChanged() {
        updatePageStatusVisibility()
        updateSidebar()
    }

    private func updatePageStatusVisibility() {
        if let status = tabs.selected.pageStatus, rootView.bounds.width >= 650 {
            pageStatusLabel.stringValue = status
            pageStatusLabel.isHidden = false
        } else {
            pageStatusLabel.isHidden = true
        }
    }

    private func updatePinButton() {
        pinButton.image = NSImage(
            systemSymbolName: isPinned ? "pin.fill" : "pin",
            accessibilityDescription: isPinned ? "Unpin Panel" : "Pin Panel")
        pinButton.contentTintColor = isPinned ? .controlAccentColor : nil
    }

    private func updateSidebar() {
        let show = tabs.showsTabStrip
        sidebar.isHidden = !show
        let paneWidth = rootView.bounds.width
        sidebarWidthConstraint.constant = show ? sidebar.effectiveWidth(forPaneWidth: paneWidth) : 0
        guard show else { return }
        sidebar.update(tabs: tabs.items, selectedIndex: tabs.selectedIndex, paneWidth: paneWidth)
    }

    // MARK: - Actions

    @objc private func goBack() { tabs.selected.goBack() }
    @objc private func goForward() { tabs.selected.goForward() }
    @objc private func reloadOrStop() { tabs.selected.reloadOrStop() }
    @objc private func togglePinAction() { onTogglePin?() }

    @objc private func selectSearchEngine(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let chosen = SearchEngine(rawValue: raw)
        else { return }
        searchEngine = chosen
        UserDefaults.standard.set(chosen.rawValue, forKey: Self.searchEngineKey)
        rebuildSearchEngineMenu()
    }

    @objc private func toggleOutline() {
        guard let root = tabs.selected.outlineRoot else { return }
        outlinePopover.toggle(root: root, relativeTo: outlineButton) { [weak self] item in
            self?.tabs.selected.go(to: item)
        }
    }

    @objc private func newTabAction() {
        let tab = makeHomeTab()
        tabs.appendAndSelect(tab)
        mount(tab: tab)
        selectCurrentTab(focus: true)
    }

    @objc private func openExternally() {
        guard tabs.selected.canOpenExternally, let url = tabs.selected.url else { return }
        NSWorkspace.shared.open(url)
        onHideIfUnpinned?()
    }

    @objc private func toggleStar() {
        let tab = tabs.selected
        guard tab.canStar, let url = tab.url else { return }
        homeStore.toggle(title: tab.title, url: url)
        syncUI()
    }

    private func openFilePanel() {
        guard let panel else { return }
        Task { @MainActor in
            let openPanel = NSOpenPanel()
            openPanel.allowedContentTypes = SupportedFile.contentTypes
            openPanel.allowsMultipleSelection = true
            openPanel.canChooseFiles = true
            openPanel.canChooseDirectories = false
            if await openPanel.beginSheetModal(for: panel) == .OK {
                openFiles(openPanel.urls)
            }
        }
    }

    private func focusAddressField() {
        addressField.stringValue = tabs.selected.displayAddress(editing: true)
        panel?.makeFirstResponder(addressField)
        addressField.currentEditor()?.selectAll(nil)
    }

    private func showFindBar() {
        guard tabs.selected.canFind else { return }
        findBar.isHidden = false
        panel?.makeFirstResponder(findField)
        findField.currentEditor()?.selectAll(nil)
    }

    @objc private func closeFindBar() {
        findBar.isHidden = true
        tabs.selected.find("", backwards: false)
        if let target = tabs.selected.firstResponderView {
            panel?.makeFirstResponder(target)
        }
    }

    @objc private func findFieldChanged() {
        tabs.selected.find(findField.stringValue, backwards: false, incremental: true)
    }

    @objc private func findNext() {
        let query = findField.stringValue
        guard !query.isEmpty else { return }
        tabs.selected.find(query, backwards: false)
    }

    @objc private func findPrevious() {
        let query = findField.stringValue
        guard !query.isEmpty else { return }
        tabs.selected.find(query, backwards: true)
    }

    private func renameSite(_ site: HomeSite) {
        guard let panel else { return }
        Task { @MainActor in
            let alert = NSAlert()
            alert.messageText = "Rename Item"
            alert.addButton(withTitle: "Rename")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
            field.stringValue = site.title
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            if await alert.beginSheetModal(for: panel) == .alertFirstButtonReturn {
                homeStore.rename(id: site.id, to: field.stringValue)
            }
        }
    }

    private func presentMissingFileAlert(for site: HomeSite) {
        guard let panel else { return }
        Task { @MainActor in
            let alert = NSAlert()
            alert.messageText = "\"\(site.title)\" could not be found."
            alert.informativeText = "The file may have been moved or deleted."
            alert.addButton(withTitle: "Remove Tile")
            alert.addButton(withTitle: "Keep")
            if await alert.beginSheetModal(for: panel) == .alertFirstButtonReturn {
                homeStore.remove(id: site.id)
            }
        }
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidBeginEditing(_ obj: Notification) {
        if obj.object as? NSTextField === addressField {
            isEditingAddress = true
            let editingText = tabs.selected.displayAddress(editing: true)
            if addressField.stringValue != editingText {
                addressField.stringValue = editingText
            }
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if obj.object as? NSTextField === addressField {
            isEditingAddress = false
            addressField.stringValue = tabs.selected.displayAddress(editing: false)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === addressField {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                isEditingAddress = false
                if let target = Address.resolveTarget(addressField.stringValue, engine: searchEngine) {
                    switch target {
                    case .web(let url): openWebInCurrentTab(url)
                    case .file(let url): openFile(url, inNewTab: false)
                    }
                }
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                isEditingAddress = false
                addressField.stringValue = tabs.selected.displayAddress(editing: false)
                panel?.makeFirstResponder(tabs.selected.firstResponderView ?? rootView)
                return true
            }
        } else if control === findField {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if NSEvent.modifierFlags.contains(.shift) { findPrevious() } else { findNext() }
                return true
            }
            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                return tabs.selected.moveFindSelection(backwards: false)
            }
            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                return tabs.selected.moveFindSelection(backwards: true)
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                closeFindBar()
                return true
            }
        }
        return false
    }

    // MARK: - Key Equivalents

    private func handleControlKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let offset: Int
        switch (Int(event.keyCode), flags) {
        case (kVK_Tab, .control): offset = 1
        case (kVK_Tab, [.control, .shift]): offset = -1
        case (_, .control) where event.charactersIgnoringModifiers == "]": offset = 1
        case (_, .control) where event.charactersIgnoringModifiers == "[": offset = -1
        default: return false
        }
        guard tabs.count > 1 else { return true }
        tabs.step(by: offset)
        selectCurrentTab(focus: true)
        return true
    }

    private func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        if handleControlKey(event) { return true }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }

        if flags == .command {
            switch chars {
            case "t": newTabAction(); return true
            case "w": closeTab(at: tabs.selectedIndex, hideIfOnlyHome: true); return true
            case "o": openFilePanel(); return true
            case "l": focusAddressField(); return true
            case "r": tabs.selected.reload(); return true
            case "[": tabs.selected.goBack(); return true
            case "]": tabs.selected.goForward(); return true
            case "d": toggleStar(); return true
            case "f": showFindBar(); return true
            case "g": if !findBar.isHidden { findNext(); return true }
            case "=", "+": tabs.selected.zoomIn(); return true
            case "-": tabs.selected.zoomOut(); return true
            case "0": tabs.selected.resetZoom(); return true
            case "q": NSApp.terminate(nil); return true
            case ",": onOpenConfiguration?(); return true
            default:
                if let digit = Int(chars), (1...9).contains(digit) {
                    tabs.selectByShortcut(digit)
                    selectCurrentTab(focus: true)
                    return true
                }
            }
        } else if flags == [.command, .shift] {
            switch chars {
            case "+", "=": tabs.selected.zoomIn(); return true
            case ",", "<":
                // Later, not here: this may ask something.
                DispatchQueue.main.async { [weak self] in self?.onReadConfiguration?() }
                return true
            case "g": if !findBar.isHidden { findPrevious(); return true }
            default: break
            }
        }
        return false
    }
}
