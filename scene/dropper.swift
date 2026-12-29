// A stand-in for Finder: a small window whose content is a file you can drag. dropper <file>
import AppKit
let file = URL(fileURLWithPath: CommandLine.arguments[1])
final class V: NSView, NSDraggingSource {
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
    override func mouseDown(with e: NSEvent) {
        let i = NSDraggingItem(pasteboardWriter: file as NSURL); i.setDraggingFrame(bounds, contents: NSImage(systemSymbolName: "doc", accessibilityDescription: nil)); beginDraggingSession(with: [i], event: e, source: self)
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
}
let app = NSApplication.shared; let normal = CommandLine.arguments.contains("normal"); app.setActivationPolicy(normal ? .regular : .accessory)
let w = NSPanel(contentRect: NSRect(x: 1250, y: 1200, width: 120, height: 90), styleMask: CommandLine.arguments.contains("normal") ? [.titled] : [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
w.level = normal ? .normal : .floating; w.hidesOnDeactivate = false; w.contentView = V(); w.orderFrontRegardless(); if normal { app.activate(ignoringOtherApps: true) }
DispatchQueue.main.asyncAfter(deadline: .now() + 12) { exit(0) }; app.run()
