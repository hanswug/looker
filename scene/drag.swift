// Drags with the mouse, as a hand moves or resizes a window. Only when Looker
// is what lies under the pointer where the drag starts.
//   drag x1 y1 x2 y2
import CoreGraphics
import Foundation

let numbers = CommandLine.arguments.dropFirst().compactMap { Double($0) }
guard CGPreflightPostEventAccess(), numbers.count == 4 else { print("drag: x1 y1 x2 y2"); exit(2) }
let from = CGPoint(x: numbers[0], y: numbers[1]), to = CGPoint(x: numbers[2], y: numbers[3])
let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
// Front to back; the pointer's own window and the menu bar lie above everything.
let under = windows.first {
    guard let dictionary = $0[kCGWindowBounds as String] as? NSDictionary,
          let bounds = CGRect(dictionaryRepresentation: dictionary) else { return false }
    return ($0[kCGWindowLayer as String] as? Int ?? 0) < 20 && bounds.contains(from)
}
guard under?[kCGWindowOwnerName as String] as? String == "Looker" else {
    print("drag: Looker is not under the pointer, not clicking")
    exit(1)
}
let source = CGEventSource(stateID: .hidSystemState)
func post(_ type: CGEventType, _ point: CGPoint) {
    CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
        .post(tap: .cghidEventTap)
    usleep(20_000)
}
let before = CGEvent(source: nil)?.location
post(.mouseMoved, from)
usleep(150_000)
post(.leftMouseDown, from)
for step in 1...20 {
    let part = Double(step) / 20
    post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part))
}
post(.leftMouseUp, to)
if let before { CGWarpMouseCursorPosition(before) }
