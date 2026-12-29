// dragto <pid of the stand-in> x y : drags from it onto Looker at x y (from Looker's top left).
import AppKit
let wins = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as! [[String: Any]]
func rect(_ w: [String: Any]) -> CGRect { CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary)! }
let a = CommandLine.arguments, pid = pid_t(a[1])!
guard let s = wins.first(where: { $0[kCGWindowOwnerPID as String] as? pid_t == pid }), let l = wins.filter({ $0[kCGWindowOwnerName as String] as? String == "Looker" }).max(by: { rect($0).width * rect($0).height < rect($1).width * rect($1).height }) else { print("windows missing"); exit(1) }
let from = CGPoint(x: rect(s).midX, y: rect(s).maxY - 30), to = CGPoint(x: rect(l).minX + Double(a[2])!, y: rect(l).minY + Double(a[3])!), home = a.count > 4
for (p, o) in home ? [(from, pid)] : [(from, pid), (to, l[kCGWindowOwnerPID as String] as! pid_t)] { guard wins.first(where: { ($0[kCGWindowLayer as String] as? Int ?? 0) < 20 && rect($0).contains(p) })?[kCGWindowOwnerPID as String] as? pid_t == o else { print("STOP: something in the way"); exit(1) } }
let end = home ? CGPoint(x: from.x + 15, y: from.y + 10) : to
let src = CGEventSource(stateID: .hidSystemState), before = CGEvent(source: nil)?.location
func post(_ t: CGEventType, _ p: CGPoint) { CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap); usleep(25000) }
post(.mouseMoved, from); post(.leftMouseDown, from)
for i in 1...20 { let f = Double(i) / 20; post(.leftMouseDragged, CGPoint(x: from.x + (end.x - from.x) * f, y: from.y + (end.y - from.y) * f)) }
usleep(250000); post(.leftMouseDragged, end); post(.leftMouseUp, end); if let before { CGWarpMouseCursorPosition(before) }
