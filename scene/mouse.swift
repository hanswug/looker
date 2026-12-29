// mouse hover|middle|double|click x y : at a point of Looker's pane, only if Looker lies there. hover leaves the pointer.
import AppKit
let a = CommandLine.arguments, wins = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as! [[String: Any]]
func rect(_ w: [String: Any]) -> CGRect { CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary)! }
func looker(_ w: [String: Any]) -> Bool { w[kCGWindowOwnerName as String] as? String == "Looker" }
guard let m = wins.filter(looker).max(by: { rect($0).width * rect($0).height < rect($1).width * rect($1).height }) else { print("not on screen"); exit(1) }
let p = CGPoint(x: rect(m).minX + Double(a[2])!, y: rect(m).minY + Double(a[3])!)
guard let u = wins.first(where: { ($0[kCGWindowLayer as String] as? Int ?? 0) < 20 && rect($0).contains(p) }), looker(u) else { print("STOP: something in the way"); exit(1) }
let s = CGEventSource(stateID: .hidSystemState), before = CGEvent(source: nil)?.location
func post(_ t: CGEventType, _ b: CGMouseButton = .left, _ n: Int64 = 1) { let e = CGEvent(mouseEventSource: s, mouseType: t, mouseCursorPosition: p, mouseButton: b)!; e.setIntegerValueField(.mouseEventClickState, value: n); e.post(tap: .cghidEventTap); usleep(30000) }
post(.mouseMoved)
switch a[1] {
case "middle": post(.otherMouseDown, .center); post(.otherMouseUp, .center)
case "double": post(.leftMouseDown); post(.leftMouseUp); post(.leftMouseDown, .left, 2); post(.leftMouseUp, .left, 2)
case "click": post(.leftMouseDown); post(.leftMouseUp)
default: exit(0)
}
if let before { CGWarpMouseCursorPosition(before) }
