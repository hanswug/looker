// SPDX-License-Identifier: GPL-2.0-only
import Carbon.HIToolbox
import Testing

@testable import Looker

@MainActor
@Suite struct OwnConfigTests {
    @Test func theFirstVersionOfTheFileSaysHyperL() {
        let read = OwnConfig.read(OwnConfig.template)
        #expect(read.key == .standard)
        #expect(read.key?.label == "Hyper+L")
        #expect(read.problems == [])
    }

    @Test func noKeyIsFine() {
        for text in ["", "# key = ctrl+a\n", "\n\n"] {
            let read = OwnConfig.read(text)
            #expect(read.key == nil)
            #expect(read.problems == [])
        }
    }

    @Test func readsKeys() {
        let cases: [(String, Int, Int, String)] = [
            ("hyper+t", kVK_ANSI_T, Key.hyper, "Hyper+T"),
            ("ctrl+alt+shift+cmd+g", kVK_ANSI_G, Key.hyper, "Hyper+G"),
            ("Control + Option + L", kVK_ANSI_L, controlKey | optionKey, "Control+Option+L"),
            ("cmd+shift+space", kVK_Space, cmdKey | shiftKey, "Shift+Command+Space"),
            ("alt+7", kVK_ANSI_7, optionKey, "Option+7"),
            ("ctrl+=", kVK_ANSI_Equal, controlKey, "Control+="),
            ("f6", kVK_F6, 0, "F6"),
            ("f20", kVK_F20, 0, "F20"),
        ]
        for (text, code, modifiers, label) in cases {
            let read = OwnConfig.read("key = \(text)")
            #expect(read.key?.code == code, "\(text)")
            #expect(read.key?.modifiers == modifiers, "\(text)")
            #expect(read.key?.label == label)
            #expect(read.problems == [], "\(text)")
        }
    }

    @Test func neverTakesALetterAwayFromTyping() {
        for text in ["l", "shift+l", "space", "hyper", "hyper+", "+", "hypr+l", "ctrl+f99", "ctrl+?"] {
            let read = OwnConfig.read("key = \(text)")
            #expect(read.key == nil, "\(text)")
            #expect(read.problems.count == 1, "\(text)")
        }
    }

    @Test func saysWhichLineIsWrongAndKeepsTheGoodOne() {
        let read = OwnConfig.read("# mine\nkey = ctrl+alt+l\ncolour = red\nnonsense\n")
        #expect(read.key?.label == "Control+Option+L")
        #expect(read.problems.map { $0.prefix(7) } == ["Line 3:", "Line 4:"])
    }
}
