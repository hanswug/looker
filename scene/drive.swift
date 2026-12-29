// drive hyper | key <code> [cmd,shift] | text <string> | click x y (panel-relative, from top left) | frame
// Types only when Looker has the keyboard; clicks only when Looker's window is under the pointer.
import AppKit
let a = CommandLine.arguments
guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.hanswug.looker").first else { print("no Looker"); exit(1) }
let src = CGEventSource(stateID: .hidSystemState)
func post(_ k: Int, _ d: Bool, _ f: CGEventFlags, _ s: String? = nil) {
    let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(k), keyDown: d)!; e.flags = f
    if let s { let u = Array(s.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
    e.post(tap: .cghidEventTap); usleep(12000)
}
func chord(_ k: Int, _ f: CGEventFlags) {
    let mods: [(Int, CGEventFlags)] = [(59, .maskControl), (58, .maskAlternate), (56, .maskShift), (55, .maskCommand)].filter { f.contains($0.1) }
    var held: CGEventFlags = []
    for m in mods { held.insert(m.1); post(m.0, true, held) }
    post(k, true, held); post(k, false, held)
    for m in mods.reversed() { held.remove(m.1); post(m.0, false, held) }
}
func hasKeyboard() -> Bool {
    var v: AnyObject?; AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &v)
    guard let v else { return false }; var p: pid_t = 0; AXUIElementGetPid(v as! AXUIElement, &p); return p == app.processIdentifier
}
func guardFocus() { if !hasKeyboard() { print("STOP: Looker does not have the keyboard"); exit(1) } }
let wins = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as! [[String: Any]]
func rect(_ w: [String: Any]) -> CGRect { CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary)! }
// The pane, not a popover above it: the largest window.
let mine = wins.filter { $0[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier }.max { rect($0).width * rect($0).height < rect($1).width * rect($1).height }
switch a[1] {
case "hyper": chord(37, [.maskControl, .maskAlternate, .maskShift, .maskCommand])
case "key": guardFocus(); var f: CGEventFlags = []; if a.count > 3 { if a[3].contains("cmd") { f.insert(.maskCommand) }; if a[3].contains("shift") { f.insert(.maskShift) }; if a[3].contains("ctrl") { f.insert(.maskControl) } }; chord(Int(a[2])!, f)
case "text": for c in a[2] { guardFocus(); post(0, true, [], String(c)); post(0, false, [], String(c)) }
case "click":
    guard let m = mine else { print("not on screen"); exit(1) }
    let p = CGPoint(x: rect(m).minX + Double(a[2])!, y: rect(m).minY + Double(a[3])!)
    let under = wins.first { ($0[kCGWindowLayer as String] as? Int ?? 0) < 20 && rect($0).contains(p) }
    guard under?[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier else { print("STOP: something else is under the pointer"); exit(1) }
    let before = CGEvent(source: nil)?.location
    var f: CGEventFlags = []; if a.count > 4, a[4] == "cmd" { f = .maskCommand }
    for t in [CGEventType.leftMouseDown, .leftMouseUp] { let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!; e.flags = f; e.post(tap: .cghidEventTap); usleep(50000) }
    if let before { CGWarpMouseCursorPosition(before) }
default: break
}
if a[1] == "frame" { if let m = mine { let r = rect(m); print(m[kCGWindowNumber as String]!, Int(r.minX), Int(r.minY), Int(r.width), Int(r.height), "keyboard:", hasKeyboard()) } else { print("hidden, front:", NSWorkspace.shared.frontmostApplication?.localizedName ?? "?") } }
