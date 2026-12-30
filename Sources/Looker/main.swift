// SPDX-License-Identifier: GPL-2.0-only
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: PanelController?
    private var hotKey: HotKey?
    private var key: Key?
    private var pendingOpenURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.makeMainMenu()

        let controller = PanelController()
        self.controller = controller

        controller.onReadConfiguration = { [weak self] in self?.readKey() }
        readKey()

        if !pendingOpenURLs.isEmpty {
            let urls = pendingOpenURLs
            pendingOpenURLs = []
            controller.openFiles(urls)
        }
    }

    /// The key from his file, or Hyper+L. If that one can't be had, the key before stays.
    private func readKey() {
        var (wanted, problems) = OwnConfig.read()
        let before = key ?? .standard
        if wanted == nil { wanted = problems.isEmpty ? .standard : before }
        for next in [wanted ?? before, before] {
            if next == key { break }
            if let new = HotKey(next, action: { [weak controller] in controller?.toggle() }) {
                hotKey?.release()
                hotKey = new
                key = next
                break
            }
            let taken = "Another app holds \(next.label)."
            if !problems.contains(taken) { problems.append(taken) }
        }
        guard !problems.isEmpty else { return }
        let now = key.map { "Looker listens to \($0.label)." }
            ?? "Looker has no key now. Open the app again to show it."
        let alert = NSAlert()
        alert.messageText = "Something in Looker's settings doesn't work"
        alert.informativeText = (problems + [now]).joined(separator: "\n\n")
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open Settings")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn { controller?.openConfiguration() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let controller {
            controller.openFiles(urls)
        } else {
            pendingOpenURLs.append(contentsOf: urls)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.show()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.willTerminate()
    }

    /// Never shown (accessory app), but RootView forwards unhandled key equivalents here
    /// so Copy/Paste/Undo reach the address field and WKWebView.
    private static func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        return mainMenu
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
