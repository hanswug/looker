// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import ImageIO
import PDFKit

/// PDFView subclass that lets dropped PDF/image files open as new tabs instead of being ignored.
@MainActor
private final class LookerPDFView: PDFView {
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

/// Transfers a newly created PDFDocument once from a background load task to @MainActor.
private struct LoadedDocument: @unchecked Sendable {
    let document: PDFDocument
    let isImage: Bool
}

private enum DocumentLoadFailure: Error {
    case missing
    case damaged

    var message: String {
        switch self {
        case .missing: "This file could not be found."
        case .damaged: "This file is damaged or cannot be read."
        }
    }
}

/// One local document tab: handles PDFs and system-supported pictures via PDFKit.
@MainActor
final class DocumentTab: NSObject, PDFViewDelegate {
    let fileURL: URL
    let canonicalURL: URL
    let container = NSView()

    private(set) var title: String
    private(set) var isLoading = true
    private(set) var isShowingError = false
    private(set) var pageStatus: String?
    private(set) var miniIcon: NSImage?
    private(set) var outlineRoot: OutlineNode?

    var onChange: (() -> Void)?
    var onOpenWebLink: ((URL) -> Void)?
    var onDropFiles: (([URL]) -> Void)?
    var onRequestFocus: ((NSView) -> Void)?

    var hasOutline: Bool { outlineRoot != nil }

    var firstResponderView: NSView {
        if passwordOverlay?.isHidden == false, let passwordField { return passwordField }
        return pdfView
    }

    private let pdfView = LookerPDFView()
    private let spinner = NSProgressIndicator()
    private let placeStore: PlaceStore
    private var isImage = false
    private var userZoomedImage = false
    private var loadTask: Task<Void, Never>?
    private var iconTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var lastDestination: PDFDestination?
    private var isAdjustingLayout = false
    private var hasSettled = false
    private var currentMatch: PDFSelection?
    private var lastQuery = ""

    private var errorOverlay: NSBox?
    private var errorLabel: NSTextField?
    private var passwordOverlay: NSBox?
    private var passwordField: NSSecureTextField?
    private var passwordErrorLabel: NSTextField?

    init(fileURL: URL, placeStore: PlaceStore) {
        self.fileURL = fileURL
        self.canonicalURL = SupportedFile.canonical(fileURL)
        self.title = fileURL.lastPathComponent
        self.placeStore = placeStore
        super.init()

        pdfView.backgroundColor = .windowBackgroundColor
        pdfView.delegate = self
        pdfView.postsFrameChangedNotifications = true
        pdfView.isHidden = true
        pdfView.onDropFiles = { [weak self] urls in self?.onDropFiles?(urls) }
        embed(pdfView)

        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(pageOrScaleChanged), name: .PDFViewPageChanged, object: pdfView)
        nc.addObserver(self, selector: #selector(pageOrScaleChanged), name: .PDFViewScaleChanged, object: pdfView)
        nc.addObserver(self, selector: #selector(frameChanged), name: NSView.frameDidChangeNotification, object: pdfView)

        startLoading()
    }

    func reload() {
        startLoading()
    }

    func savePlaceNow() {
        saveTask?.cancel()
        saveTask = nil
        persistPlace()
    }

    func close() {
        savePlaceNow()
        loadTask?.cancel()
        loadTask = nil
        iconTask?.cancel()
        iconTask = nil
        NotificationCenter.default.removeObserver(self)
        pdfView.delegate = nil
        pdfView.document = nil
        container.removeFromSuperview()
    }

    func zoomIn() {
        guard pdfView.document != nil, !isShowingError else { return }
        userZoomedImage = true
        pdfView.autoScales = false
        pdfView.scaleFactor = min(pdfView.scaleFactor * 1.15, 6.0)
        scheduleSave()
    }

    func zoomOut() {
        guard pdfView.document != nil, !isShowingError else { return }
        userZoomedImage = true
        pdfView.autoScales = false
        pdfView.scaleFactor = max(pdfView.scaleFactor / 1.15, 0.2)
        scheduleSave()
    }

    func resetZoom() {
        guard pdfView.document != nil, !isShowingError else { return }
        if isImage {
            userZoomedImage = false
            fitImageToPane()
        } else {
            pdfView.autoScales = true
        }
        scheduleSave()
    }

    func go(to node: OutlineNode) {
        guard case .pdf(let outline) = node.target else { return }
        if let destination = outline.destination {
            pdfView.go(to: destination)
        } else if let action = outline.action as? PDFActionGoTo {
            pdfView.go(to: action.destination)
        }
        updateStatusAndSpot()
        scheduleSave()
    }

    func find(_ query: String, backwards: Bool) {
        guard let doc = pdfView.document, !doc.isLocked, !isImage else { return }
        if query.isEmpty {
            currentMatch = nil
            lastQuery = ""
            pdfView.highlightedSelections = nil
            pdfView.clearSelection()
            return
        }
        var options: NSString.CompareOptions = [.caseInsensitive]
        if backwards { options.insert(.backwards) }
        let start = (query == lastQuery) ? currentMatch : nil
        lastQuery = query

        var match = doc.findString(query, fromSelection: start, withOptions: options)
        if match == nil, start != nil {
            match = doc.findString(query, fromSelection: nil, withOptions: options)
        }
        currentMatch = match
        if let match {
            pdfView.currentSelection = match
            pdfView.highlightedSelections = [match]
            pdfView.go(to: match)
        } else {
            pdfView.highlightedSelections = nil
            pdfView.clearSelection()
        }
    }

    // MARK: - Loading

    private func startLoading() {
        loadTask?.cancel()
        hideError()
        passwordOverlay?.isHidden = true
        pdfView.isHidden = true
        isLoading = true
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

    private func finishLoading(_ result: Result<LoadedDocument, DocumentLoadFailure>) {
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        isLoading = false

        switch result {
        case .failure(let failure):
            outlineRoot = nil
            showError(failure.message)
        case .success(let loaded):
            isImage = loaded.isImage
            pdfView.displayMode = loaded.isImage ? .singlePage : .singlePageContinuous
            pdfView.displaysPageBreaks = !loaded.isImage
            pdfView.document = loaded.document

            if loaded.document.isLocked {
                outlineRoot = nil
                showPasswordPrompt()
            } else {
                revealDocument()
            }
        }
        onChange?()
    }

    private func revealDocument() {
        hasSettled = false
        isAdjustingLayout = true
        passwordOverlay?.isHidden = true
        hideError()
        pdfView.isHidden = false
        observeScrollView()

        if isImage {
            outlineRoot = nil
            userZoomedImage = false
            fitImageToPane()
        } else if let doc = pdfView.document, doc.pageCount > 0 {
            outlineRoot = doc.outlineRoot.flatMap(OutlineNode.from(pdfRoot:))
            if let saved = placeStore.place(for: canonicalURL) {
                if saved.autoScales {
                    pdfView.autoScales = true
                } else {
                    pdfView.autoScales = false
                    pdfView.scaleFactor = CGFloat(max(0.2, min(6.0, saved.scaleFactor)))
                }
                let pageIndex = min(max(0, saved.pageIndex), doc.pageCount - 1)
                if let page = doc.page(at: pageIndex) {
                    let dest = PDFDestination(page: page, at: CGPoint(x: saved.pointX, y: saved.pointY))
                    lastDestination = dest
                    pdfView.go(to: dest)
                }
            } else {
                pdfView.autoScales = true
                if let firstPage = doc.page(at: 0) {
                    let top = PDFDestination(
                        page: firstPage, at: CGPoint(x: 0, y: firstPage.bounds(for: .mediaBox).maxY))
                    lastDestination = top
                    pdfView.go(to: top)
                }
            }
        }
        updateStatusAndSpot()
        loadMiniIconIfNeeded()

        // Re-apply initial spot/fit after PDFView finishes its first layout pass at the pane's real size.
        Task { @MainActor [weak self] in
            guard let self, self.pdfView.document != nil, !self.isShowingError else { return }
            self.pdfView.layoutSubtreeIfNeeded()
            if self.isImage {
                if !self.userZoomedImage { self.fitImageToPane() }
            } else if let dest = self.lastDestination {
                self.pdfView.go(to: dest)
            }
            self.isAdjustingLayout = false
            self.hasSettled = true
            self.updateStatusAndSpot()
            self.onRequestFocus?(self.pdfView)
            self.onChange?()
        }
    }

    private func loadMiniIconIfNeeded() {
        guard miniIcon == nil, iconTask == nil else { return }
        let url = fileURL
        iconTask = Task { @MainActor [weak self] in
            let image = await Thumbnails.miniIcon(for: url)
            guard !Task.isCancelled, let self else { return }
            self.miniIcon = image
            self.onChange?()
        }
    }

    private func observeScrollView() {
        guard let scrollView = pdfView.subviews.first(where: { $0 is NSScrollView }) as? NSScrollView else { return }
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollBoundsChanged),
            name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    private nonisolated static func loadInBackground(url: URL) async -> Result<LoadedDocument, DocumentLoadFailure> {
        await Task.detached(priority: .userInitiated) {
            // Coordinate read so iCloud placeholders download off the main thread without freezing UI.
            var coordError: NSError?
            var outcome: Result<LoadedDocument, DocumentLoadFailure> = .failure(.missing)
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { readURL in
                guard FileManager.default.fileExists(atPath: readURL.path) else {
                    outcome = .failure(.missing)
                    return
                }
                if SupportedFile.isPDF(readURL) {
                    if let doc = PDFDocument(url: readURL) {
                        outcome = .success(LoadedDocument(document: doc, isImage: false))
                    } else {
                        outcome = .failure(.damaged)
                    }
                } else {
                    if let doc = makeImageDocument(from: readURL) {
                        outcome = .success(LoadedDocument(document: doc, isImage: true))
                    } else {
                        outcome = .failure(.damaged)
                    }
                }
            }
            if coordError != nil {
                return FileManager.default.fileExists(atPath: url.path) ? .failure(.damaged) : .failure(.missing)
            }
            return outcome
        }.value
    }

    /// Reads any system image format with EXIF orientation applied and wraps it in a 1-page PDFDocument.
    private nonisolated static func makeImageDocument(from url: URL) -> PDFDocument? {
        if SVGPicture.isSVG(url) {
            return (try? Data(contentsOf: url)).flatMap(SVGPicture.document(from:))
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pw = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let ph = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let maxDim = max(pw, ph)

        let cgImage: CGImage?
        if maxDim > 0 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDim,
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        } else {
            cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let cgImage else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        guard let page = PDFPage(image: image) else { return nil }
        let doc = PDFDocument()
        doc.insert(page, at: 0)
        return doc
    }

    // MARK: - Place & Resize

    private func fitImageToPane() {
        guard let page = pdfView.document?.page(at: 0) else { return }
        let pageSize = page.bounds(for: .mediaBox).size
        let viewSize = pdfView.bounds.size
        guard pageSize.width > 0, pageSize.height > 0, viewSize.width > 24, viewSize.height > 24 else { return }
        let fit = min((viewSize.width - 24) / pageSize.width, (viewSize.height - 24) / pageSize.height)
        pdfView.autoScales = false
        pdfView.scaleFactor = min(fit, 1.0)
    }

    private func currentTopLeftDestination() -> PDFDestination? {
        guard let page = pdfView.currentPage else { return nil }
        let topY = pdfView.isFlipped ? pdfView.bounds.minY : pdfView.bounds.maxY
        let point = pdfView.convert(NSPoint(x: pdfView.bounds.minX, y: topY), to: page)
        return PDFDestination(page: page, at: point)
    }

    private func updateStatusAndSpot() {
        guard let doc = pdfView.document, !doc.isLocked else {
            pageStatus = nil
            return
        }
        if !isImage, let page = pdfView.currentPage {
            let index = doc.index(for: page)
            pageStatus = "Page \(index + 1) of \(doc.pageCount)"
            if hasSettled && !isAdjustingLayout {
                lastDestination = currentTopLeftDestination()
            }
        } else {
            pageStatus = nil
        }
    }

    @objc private func pageOrScaleChanged() {
        updateStatusAndSpot()
        onChange?()
        if hasSettled { scheduleSave() }
    }

    @objc private func scrollBoundsChanged() {
        guard hasSettled && !isAdjustingLayout else { return }
        lastDestination = currentTopLeftDestination()
        scheduleSave()
    }

    @objc private func frameChanged() {
        guard pdfView.document != nil, !isShowingError else { return }
        if isImage {
            if !userZoomedImage { fitImageToPane() }
        } else if let spot = lastDestination {
            isAdjustingLayout = true
            pdfView.go(to: spot)
            isAdjustingLayout = false
        }
    }

    private func scheduleSave() {
        guard !isImage else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.persistPlace()
        }
    }

    private func persistPlace() {
        guard !isImage, let doc = pdfView.document, !doc.isLocked,
              let dest = currentTopLeftDestination() ?? lastDestination,
              let page = dest.page
        else { return }
        let place = DocumentPlace(
            path: canonicalURL.path,
            pageIndex: doc.index(for: page),
            pointX: Double(dest.point.x),
            pointY: Double(dest.point.y),
            scaleFactor: Double(pdfView.scaleFactor),
            autoScales: pdfView.autoScales,
            updatedAt: Date()
        )
        placeStore.save(place)
    }

    // MARK: - PDFViewDelegate

    nonisolated func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        MainActor.assumeIsolated {
            if Address.isWebURL(url) {
                onOpenWebLink?(url)
            }
        }
    }

    // MARK: - Password & Error Overlays

    private func showPasswordPrompt() {
        if passwordOverlay == nil {
            let overlay = NSBox()
            overlay.boxType = .custom
            overlay.borderType = .noBorder
            overlay.fillColor = .windowBackgroundColor

            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
            icon.symbolConfiguration = .init(pointSize: 28, weight: .regular)
            icon.contentTintColor = .secondaryLabelColor

            let prompt = NSTextField(labelWithString: "This PDF is password protected.")
            prompt.font = .systemFont(ofSize: NSFont.systemFontSize)

            let field = NSSecureTextField()
            field.placeholderString = "Password"
            field.target = self
            field.action = #selector(unlockAction)
            field.widthAnchor.constraint(equalToConstant: 220).isActive = true

            let unlock = NSButton(title: "Unlock", target: self, action: #selector(unlockAction))
            unlock.bezelStyle = .push
            unlock.keyEquivalent = "\r"

            let err = NSTextField(labelWithString: "Incorrect password.")
            err.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            err.textColor = .systemRed
            err.isHidden = true

            let stack = NSStackView(views: [icon, prompt, field, unlock, err])
            stack.orientation = .vertical
            stack.alignment = .centerX
            stack.spacing = 10
            stack.translatesAutoresizingMaskIntoConstraints = false
            overlay.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
            ])
            embed(overlay)
            passwordOverlay = overlay
            passwordField = field
            passwordErrorLabel = err
        }
        passwordField?.stringValue = ""
        passwordErrorLabel?.isHidden = true
        passwordOverlay?.isHidden = false
        if let passwordField { onRequestFocus?(passwordField) }
    }

    @objc private func unlockAction() {
        guard let doc = pdfView.document, let field = passwordField else { return }
        let password = field.stringValue
        field.stringValue = ""
        if doc.unlock(withPassword: password) {
            revealDocument()
            onRequestFocus?(pdfView)
            onChange?()
        } else {
            passwordErrorLabel?.isHidden = false
        }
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
        startLoading()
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
