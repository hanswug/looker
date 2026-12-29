// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

/// A key for the whole Mac, the way Carbon wants it.
struct Key: Equatable {
    let code: Int
    let modifiers: Int
    let label: String

    static let hyper = controlKey | optionKey | shiftKey | cmdKey
    static let standard = Key(code: kVK_ANSI_L, modifiers: hyper, label: "Hyper+L")

    static func == (a: Key, b: Key) -> Bool { a.code == b.code && a.modifiers == b.modifiers }

    /// `hyper+l`, `ctrl+alt+space`, `f6`. Nil if it isn't a key Looker may take.
    /// On the main thread only: macOS ends an app that asks for the layout anywhere else.
    @MainActor
    init?(_ text: String) {
        var parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let last = parts.removeLast()
        var modifiers = 0
        for part in parts {
            guard let modifier = Self.modifiers[part] else { return nil }
            modifiers |= modifier
        }
        let isFunctionKey: Bool
        if let (code, name) = Self.named[last] {
            self.code = code
            isFunctionKey = last.wholeMatch(of: /f\d+/) != nil
            label = Self.label(modifiers, name)
        } else if last.count == 1, let code = Self.code(typing: last) {
            self.code = code
            isFunctionKey = false
            label = Self.label(modifiers, last.uppercased())
        } else {
            return nil
        }
        // Without one of these three, a letter could never be typed again anywhere.
        guard modifiers & ~shiftKey != 0 || isFunctionKey else { return nil }
        self.modifiers = modifiers
    }

    private init(code: Int, modifiers: Int, label: String) {
        self.code = code
        self.modifiers = modifiers
        self.label = label
    }

    private static func label(_ modifiers: Int, _ name: String) -> String {
        if modifiers == hyper { return "Hyper+\(name)" }
        let held = [(controlKey, "Control"), (optionKey, "Option"), (shiftKey, "Shift"), (cmdKey, "Command")]
            .filter { modifiers & $0.0 != 0 }.map(\.1)
        return (held + [name]).joined(separator: "+")
    }

    private static let modifiers = [
        "hyper": hyper, "ctrl": controlKey, "control": controlKey, "alt": optionKey, "opt": optionKey,
        "option": optionKey, "shift": shiftKey, "cmd": cmdKey, "command": cmdKey, "super": cmdKey,
    ]

    private static let named: [String: (Int, String)] = {
        var keys = [
            "space": (kVK_Space, "Space"), "tab": (kVK_Tab, "Tab"), "return": (kVK_Return, "Return"),
            "enter": (kVK_Return, "Return"), "escape": (kVK_Escape, "Escape"), "backspace": (kVK_Delete, "Backspace"),
            "delete": (kVK_ForwardDelete, "Delete"), "home": (kVK_Home, "Home"), "end": (kVK_End, "End"),
            "page_up": (kVK_PageUp, "Page Up"), "page_down": (kVK_PageDown, "Page Down"),
            "up": (kVK_UpArrow, "Up"), "down": (kVK_DownArrow, "Down"), "left": (kVK_LeftArrow, "Left"),
            "right": (kVK_RightArrow, "Right"),
        ]
        let functions = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
            kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
        ]
        for (index, code) in functions.enumerated() { keys["f\(index + 1)"] = (code, "F\(index + 1)") }
        return keys
    }()

    /// Where a character sits on his keyboard layout, not counting the number pad.
    @MainActor
    private static func code(typing character: String) -> Int? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = withExtendedLifetime(source) { Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data }
        return data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            return (0..<128).first { code in
                guard !(kVK_ANSI_KeypadDecimal...kVK_ANSI_Keypad9).contains(code) else { return false }
                var dead: UInt32 = 0
                var length = 0
                var typed = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, typed.count, &length, &typed)
                return status == noErr && length > 0
                    && String(utf16CodeUnits: typed, count: length) == character
            }
        }
    }
}

/// Looker's own file: one `name = value` on a line, `#` before a comment.
@MainActor
enum OwnConfig {
    static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/looker/config")

    static let template = """
        # Looker's settings.
        # After a change, press Command+Shift+comma in Looker.

        # The key that opens and hides Looker. hyper is Control, Option, Shift and Command together.
        # Others: ctrl+alt+l, cmd+shift+space, f6
        key = hyper+l

        """

    /// - Returns: his key, or nil if the text names none, and what is wrong with it.
    static func read(_ text: String) -> (key: Key?, problems: [String]) {
        var key: Key?
        var problems: [String] = []
        for (index, line) in text.components(separatedBy: .newlines).enumerated() {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let halves = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard halves.count == 2, halves[0] == "key" else {
                problems.append("Line \(index + 1): Looker doesn't know “\(line)”.")
                continue
            }
            if let new = Key(halves[1]) {
                key = new
            } else {
                problems.append(
                    "Line \(index + 1): Looker can't use “\(halves[1])” as its key. It needs Control, Option or "
                        + "Command with it, unless it is an F key.")
            }
        }
        return (key, problems)
    }

    static func read() -> (key: Key?, problems: [String]) {
        guard FileManager.default.fileExists(atPath: file.path) else { return (nil, []) }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            return (nil, ["Looker can't read its settings file."])
        }
        return read(text)
    }

    /// In his editor, with a first version if there is none yet.
    static func open() {
        do {
            if !FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try template.write(to: file, atomically: true, encoding: .utf8)
            }
        } catch {
            NSLog("Looker could not make its settings file: %@", error.localizedDescription)
            return
        }
        guard let editor = NSWorkspace.shared.urlForApplication(toOpen: UTType.plainText) else { return }
        NSWorkspace.shared.open([file], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
    }
}
