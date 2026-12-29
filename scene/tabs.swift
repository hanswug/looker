// Lists Looker's tabs by what VoiceOver would say, without walking into pages. tabs [press <n>]
import AppKit
import ApplicationServices
guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.hanswug.looker").first else { print("no Looker"); exit(1) }
func at(_ e: AXUIElement, _ n: String) -> AnyObject? { var v: AnyObject?; AXUIElementCopyAttributeValue(e, n as CFString, &v); return v }
let ax = AXUIElementCreateApplication(app.processIdentifier); AXUIElementSetMessagingTimeout(ax, 2)
var found: [(CGFloat, String, AXUIElement)] = []
func walk(_ e: AXUIElement, _ d: Int) {
    let role = at(e, kAXRoleAttribute) as? String ?? ""; if role == "AXWebArea" || d > 14 { return }
    var p = CGPoint.zero, s = CGSize.zero
    if let v = at(e, kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &p) }; if let v = at(e, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    if role == "AXButton", s.height > 28, s.height < 36, s.width > 36, p.y > 0 { found.append((p.y, at(e, kAXDescriptionAttribute) as? String ?? at(e, kAXTitleAttribute) as? String ?? "?", e)) }
    for c in at(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(c, d + 1) }
}
for w in at(ax, kAXWindowsAttribute) as? [AXUIElement] ?? [] { walk(w, 0) }
found.sort { $0.0 < $1.0 }
if CommandLine.arguments.count > 2, let n = Int(CommandLine.arguments[2]) { print("press:", AXUIElementPerformAction(found[n - 1].2, kAXPressAction as CFString).rawValue) } else { print(found.count, "tabs:", found.map { ((at($0.2, kAXSelectedAttribute) as? Bool ?? false) ? "→" : "") + String($0.1.prefix(24)) }.joined(separator: " | ")) }
