// SPDX-License-Identifier: GPL-2.0-only

/// Pure tab ordering and selection rules, kept separate from views so tests need no screen.
struct TabList<Item: Identifiable> {
    private(set) var items: [Item]
    private(set) var selectedIndex: Int
    private var openers: [Item.ID: Item.ID] = [:]

    init(initial: Item) {
        self.items = [initial]
        self.selectedIndex = 0
    }

    var selected: Item { items[selectedIndex] }
    var count: Int { items.count }
    var showsTabStrip: Bool { items.count >= 2 }

    mutating func appendAndSelect(_ item: Item) {
        items.append(item)
        selectedIndex = items.count - 1
    }

    /// Inserts next to the current tab and selects it. Pass `fromOpener: true` for tabs opened
    /// from the current page (links, Command+click, popups) so closing returns to the opener.
    mutating func insertAfterSelected(_ item: Item, fromOpener: Bool = false) {
        if fromOpener {
            openers[item.id] = selected.id
        }
        let index = selectedIndex + 1
        items.insert(item, at: index)
        selectedIndex = index
    }

    mutating func select(at index: Int) {
        guard items.indices.contains(index) else { return }
        selectedIndex = index
    }

    /// Selects the first matching tab and returns true if found (used to avoid opening a file twice).
    @discardableResult
    mutating func select(where predicate: (Item) -> Bool) -> Bool {
        guard let index = items.firstIndex(where: predicate) else { return false }
        selectedIndex = index
        return true
    }

    /// Control+Tab and Control+] go to the next tab, with Shift and Control+[ to the one before.
    /// In the order of the strip, and round at the ends, as in Safari.
    mutating func step(by offset: Int) {
        selectedIndex = ((selectedIndex + offset) % items.count + items.count) % items.count
    }

    /// Command+1…8 selects that 1-based tab if present; Command+9 always selects the last.
    mutating func selectByShortcut(_ number: Int) {
        guard (1...9).contains(number) else { return }
        if number == 9 {
            selectedIndex = items.count - 1
        } else if number - 1 < items.count {
            selectedIndex = number - 1
        }
    }

    /// Closes the tab at `index`. Closing the last tab leaves a fresh homepage tab.
    /// Closing the selected tab returns to its opener if still open; otherwise right, else left.
    @discardableResult
    mutating func close(at index: Int, makeHome: () -> Item) -> Item? {
        guard items.indices.contains(index) else { return nil }
        let removed = items.remove(at: index)
        let openerID = openers.removeValue(forKey: removed.id)
        if items.isEmpty {
            items = [makeHome()]
            selectedIndex = 0
            return removed
        }
        if index < selectedIndex {
            selectedIndex -= 1
        } else if index == selectedIndex {
            if let openerID, let openerIndex = items.firstIndex(where: { $0.id == openerID }) {
                selectedIndex = openerIndex
            } else {
                selectedIndex = min(index, items.count - 1)
            }
        }
        return removed
    }

    @discardableResult
    mutating func closeSelected(makeHome: () -> Item) -> Item? {
        close(at: selectedIndex, makeHome: makeHome)
    }

    /// Closes every tab except the one at `index` and returns the removed tabs.
    @discardableResult
    mutating func closeOthers(keepingAt index: Int) -> [Item] {
        guard items.indices.contains(index) else { return [] }
        let kept = items[index]
        let removed = items.enumerated().compactMap { $0.offset == index ? nil : $0.element }
        for item in removed { openers.removeValue(forKey: item.id) }
        openers.removeValue(forKey: kept.id)
        items = [kept]
        selectedIndex = 0
        return removed
    }
}
