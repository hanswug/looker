// Clicks the middle of a stand-in's window, only if nothing lies on top of that spot.
import AppKit
let wins = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as! [[String: Any]]
func rect(_ w: [String: Any]) -> CGRect { CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary)! }
let pid = pid_t(CommandLine.arguments[1])!
guard let m = wins.first(where: { $0[kCGWindowOwnerPID as String] as? pid_t == pid }) else { print("no stand-in"); exit(1) }
let p = CGPoint(x: rect(m).midX - 60, y: rect(m).maxY - 25)
let under = wins.first { ($0[kCGWindowLayer as String] as? Int ?? 0) < 20 && rect($0).contains(p) }
guard under?[kCGWindowOwnerPID as String] as? pid_t == pid else { print("STOP: covered by", under?[kCGWindowOwnerName as String] ?? "?"); exit(1) }
let before = CGEvent(source: nil)?.location, s = CGEventSource(stateID: .hidSystemState)
for t in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: s, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap); usleep(50000) }
if let before { CGWarpMouseCursorPosition(before) }
