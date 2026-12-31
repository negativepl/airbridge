import SwiftUI

/// What is selected in a grid (the gallery's photos, the files' icons), chosen
/// as in the Finder: a click takes one, ⌘-click adds or removes one, ⇧-click
/// takes everything in between, and the arrow keys walk from item to item.
struct GridSelection: Equatable {
    private(set) var ids: Set<String> = []
    /// The item clicked last, where a ⇧-click starts.
    private var anchor: String?
    /// Where the arrow keys go on from: the item reached last.
    private var cursor: String?
    /// What the last ⇧-click took: another one replaces it, so the range can
    /// shrink, and leaves alone what ⌘-clicks picked elsewhere.
    private var range: Set<String> = []

    var count: Int { ids.count }

    /// The selected item when it is the only one.
    var single: String? { ids.count == 1 ? ids.first : nil }

    func contains(_ id: String) -> Bool { ids.contains(id) }

    mutating func select(_ id: String) {
        ids = [id]
        anchor = id
        cursor = id
        range = []
    }

    mutating func toggle(_ id: String) {
        if ids.remove(id) == nil { ids.insert(id) }
        anchor = id
        cursor = id
        range = []
    }

    /// `order`: the items as the grid shows them.
    mutating func extend(to id: String, in order: [String]) {
        guard let anchor, let start = order.firstIndex(of: anchor), let end = order.firstIndex(of: id) else {
            select(id)
            return
        }
        ids.subtract(range)
        range = Set(order[min(start, end)...max(start, end)])
        ids.formUnion(range)
        cursor = id
    }

    /// An arrow key: the next item that way is selected, with ⇧ the range
    /// grows or shrinks to it. Returns the item to scroll to, or nil when
    /// there is nothing that way.
    mutating func move(_ direction: MoveCommandDirection, columns: Int, in order: [String], extending: Bool) -> String? {
        guard !order.isEmpty else { return nil }
        guard let cursor, let from = order.firstIndex(of: cursor) else {
            select(order[0])
            return order[0]
        }
        let columns = max(columns, 1)
        let to: Int
        switch direction {
        case .left: to = from - 1
        case .right: to = from + 1
        case .up: to = from - columns
        // Above a gap in a last row that is not full: its last item.
        case .down: to = from / columns < (order.count - 1) / columns ? min(from + columns, order.count - 1) : order.count
        @unknown default: return nil
        }
        guard order.indices.contains(to) else { return nil }
        if extending { extend(to: order[to], in: order) } else { select(order[to]) }
        return order[to]
    }

    /// A click with the keys held during it.
    mutating func click(_ id: String, modifiers: NSEvent.ModifierFlags, in order: [String]) {
        if modifiers.contains(.shift) {
            extend(to: id, in: order)
        } else if modifiers.contains(.command) {
            toggle(id)
        } else {
            select(id)
        }
    }

    /// A choice made elsewhere: the files' list keeps its own.
    mutating func replace(with ids: Set<String>) {
        guard ids != self.ids else { return }
        self = GridSelection()
        self.ids = ids
        anchor = ids.count == 1 ? ids.first : nil
        cursor = anchor
    }

    mutating func selectAll(_ order: [String]) {
        ids = Set(order)
        anchor = order.first
        cursor = order.first
        range = []
    }

    mutating func clear() { self = GridSelection() }

    /// Forgets items that are no longer listed.
    mutating func keep(_ listed: Set<String>) {
        guard !ids.isSubset(of: listed) else { return }
        ids.formIntersection(listed)
        range.formIntersection(listed)
        if let anchor, !listed.contains(anchor) { self.anchor = nil }
        if let cursor, !listed.contains(cursor) { self.cursor = nil }
    }
}

extension View {
    /// The arrow keys in a grid, also while one is held down. With ⌘ or ⌥ the
    /// keys are left to the system.
    func onArrowKeys(_ move: @escaping (_ direction: MoveCommandDirection, _ extending: Bool) -> Void) -> some View {
        onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: [.down, .repeat]) { press in
            guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
            let direction: MoveCommandDirection = switch press.key {
            case .leftArrow: .left
            case .rightArrow: .right
            case .upArrow: .up
            default: .down
            }
            move(direction, press.modifiers.contains(.shift))
            return .handled
        }
    }
}
