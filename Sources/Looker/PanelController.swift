// SPDX-License-Identifier: GPL-2.0-only
import AppKit

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private static let pinnedKey = "isPinned"

    private let panel = Panel()
    private let browser: BrowserController
    private var loan = Loan()
    private var pinPolicy: PinPolicy
    private var clickMonitor: Any?
    private var dragPollTask: Task<Void, Never>?
    /// His settings should be read again.
    var onReadConfiguration: () -> Void = {}

    override init() {
        let pinned = UserDefaults.standard.bool(forKey: Self.pinnedKey)
        self.pinPolicy = PinPolicy(isPinned: pinned)
        self.browser = BrowserController(panel: panel, isPinned: pinned)
        super.init()

        panel.delegate = self
        panel.contentView = browser.rootView
        browser.onHide = { [weak self] in self?.hide() }
        browser.onHideIfUnpinned = { [weak self] in
            guard let self, !self.pinPolicy.isPinned else { return }
            self.hide()
        }
        browser.onOpenConfiguration = { [weak self] in self?.openConfiguration() }
        browser.onReadConfiguration = { [weak self] in self?.onReadConfiguration() }
        browser.onTogglePin = { [weak self] in self?.togglePin() }
        browser.onDropOnPanel = { [weak self] in
            self?.pinPolicy.droppedOnPanel()
            self?.dragPollTask?.cancel()
            self?.dragPollTask = nil
        }
        browser.onTakeKeyboard = { [weak self] in
            self?.takeKeyboard()
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appCameToFront),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    /// The key always toggles, pinned or not.
    func toggle() {
        if panel.isVisible { hide() } else { show() }
    }

    /// Out of the way first, pinned or not, so the editor gets the keyboard.
    func openConfiguration() {
        if panel.isVisible { hide() }
        OwnConfig.open()
    }

    func openFiles(_ urls: [URL]) {
        if !panel.isVisible { show() }
        browser.openFiles(urls)
    }

    func willTerminate() {
        browser.didHide()
    }

    private func takeKeyboard() {
        guard panel.isVisible else { return }
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        browser.focusSelectedTab()
        // When triggered from performDragOperation, macOS's drag teardown returns key focus to
        // the source app after the callback returns. Re-taking key on the next run-loop turn
        // borrows the keyboard without activating Looker, so hiding still hands it back via Loan.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.panel.makeKeyAndOrderFront(nil)
            self.panel.orderFrontRegardless()
            self.browser.focusSelectedTab()
        }
    }

    private func togglePin() {
        pinPolicy.isPinned.toggle()
        UserDefaults.standard.set(pinPolicy.isPinned, forKey: Self.pinnedKey)
        browser.setPinned(pinPolicy.isPinned)
    }

    func show() {
        pinPolicy.reset()
        dragPollTask?.cancel()
        dragPollTask = nil
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        loan.panelBecameKey(frontmost: front == getpid() ? nil : front)
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        browser.didShow()
        if clickMonitor == nil { watchClicks() }
    }

    private func hide() {
        pinPolicy.reset()
        dragPollTask?.cancel()
        dragPollTask = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        browser.didHide()
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        // Opened from Finder, or after a message of our own, this app really is the front
        // one, and an empty front app would keep the keyboard. Hiding it gives it back.
        if NSApp.isActive { NSApp.hide(nil) }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        loan.panelBecameKey(frontmost: front == getpid() ? loan.underneath : front)
    }

    @objc private func appCameToFront(_ notification: Notification) {
        guard panel.isVisible,
              let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != getpid()
        else { return }
        let takeBack = loan.cameToFront(
            app.processIdentifier, isRegular: app.activationPolicy == .regular, hasWindows: Self.hasWindows)
        if takeBack { panel.makeKeyAndOrderFront(nil) }
    }

    /// Clicks and drags in other apps only, which needs no permission.
    private func watchClicks() {
        clickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp]
        ) { [weak self] event in
            let isDown = event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown
            let number = event.windowNumber > 0
                ? event.windowNumber
                : NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
            MainActor.assumeIsolated {
                if isDown {
                    self?.handleOutsideMouseDown(windowNumber: number)
                } else {
                    self?.handleOutsideMouseUp()
                }
            }
        }
    }

    private func handleOutsideMouseDown(windowNumber: Int) {
        let info = Self.windowInfo(for: windowNumber)
        let owner = info?[kCGWindowOwnerPID as String] as? pid_t
        loan.clicked(owner: owner)

        let layer = info?[kCGWindowLayer as String] as? Int ?? 0
        let isMenuBar = Self.menuBarLayers.contains(layer)
        let isRegular = owner.flatMap { NSRunningApplication(processIdentifier: $0) }?.activationPolicy == .regular
        pinPolicy.mouseDownOutside(ownerPID: owner, ownPID: getpid(), isRegularApp: isRegular, isMenuBar: isMenuBar)

        if pinPolicy.pendingHide {
            startDragEndPoll()
        }
    }

    private func handleOutsideMouseUp() {
        guard NSEvent.pressedMouseButtons == 0 else { return }
        finishOutsideGesture()
    }

    /// System drag sessions can swallow global mouse-up; poll pressedMouseButtons until release.
    private func startDragEndPoll() {
        dragPollTask?.cancel()
        dragPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(70))
                guard !Task.isCancelled, let self, self.pinPolicy.pendingHide else { return }
                if NSEvent.pressedMouseButtons == 0 {
                    self.finishOutsideGesture()
                    return
                }
            }
        }
    }

    private func finishOutsideGesture() {
        dragPollTask?.cancel()
        dragPollTask = nil
        let inPanel = panel.isVisible && panel.frame.contains(NSEvent.mouseLocation)
        if pinPolicy.mouseReleased(inPanel: inPanel) {
            hide()
        }
    }

    private static var menuBarLayers: ClosedRange<Int> {
        Int(CGWindowLevelForKey(.mainMenuWindow))...Int(CGWindowLevelForKey(.statusWindow))
    }

    private static func windows(_ option: CGWindowListOption, _ window: CGWindowID) -> [[String: Any]] {
        CGWindowListCopyWindowInfo(option, window) as? [[String: Any]] ?? []
    }

    private static func windowInfo(for number: Int) -> [String: Any]? {
        guard number > 0 else { return nil }
        return windows(.optionIncludingWindow, CGWindowID(number)).first
    }

    /// Menu bar items don't count: they stay when a dialog goes.
    private static func hasWindows(_ pid: pid_t) -> Bool {
        windows(.optionOnScreenOnly, kCGNullWindowID).contains {
            $0[kCGWindowOwnerPID as String] as? pid_t == pid
                && !menuBarLayers.contains($0[kCGWindowLayer as String] as? Int ?? 0)
        }
    }
}
