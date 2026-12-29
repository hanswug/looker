// Where Looker's window is, and moving it the way a hand would leave it.
//   frame                 prints "number x y width height", or "none"
//   frame x y width height   moves and sizes it (through Accessibility)
import AppKit
import ApplicationServices

// FRAME_APP=<bundle id> asks about another app instead.
let identifier = ProcessInfo.processInfo.environment["FRAME_APP"] ?? "com.hanswug.looker"
guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first
else { print("none"); exit(1) }
let wanted = CommandLine.arguments.dropFirst().compactMap { Double($0) }
if wanted.count == 4 {
    var windows: AnyObject?
    let element = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows)
    guard let window = (windows as? [AXUIElement])?.first else { print("none"); exit(1) }
    var origin = CGPoint(x: wanted[0], y: wanted[1])
    var size = CGSize(width: wanted[2], height: wanted[3])
    AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &origin)!)
    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
    exit(0)
}
let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier {
    guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
          let frame = CGRect(dictionaryRepresentation: bounds) else { continue }
    print(window[kCGWindowNumber as String] as? Int ?? 0,
          Int(frame.minX), Int(frame.minY), Int(frame.width), Int(frame.height))
    exit(0)
}
print("none")
