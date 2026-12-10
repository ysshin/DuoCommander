import Foundation

/// Directory reading, abstracted so pane behaviour can be exercised against a
/// synthetic tree instead of the real filesystem.
public protocol DirectoryReading: Sendable {
    func list(_ directory: URL, showHidden: Bool) throws -> [FileItem]
    func parentItem(of directory: URL) -> FileItem?
}

extension DirectoryLister: DirectoryReading {}

/// One pane's directory, cursor, and selection — no UI, no AppKit.
///
/// The selection model is Finder's, not Total Commander's: there is one
/// selection, and the cursor is simply its focused member. A plain cursor move
/// collapses the selection to that single row, so exactly one thing is
/// highlighted unless the user deliberately extends with Shift or ⌘. Keeping a
/// separate "marked" set made two rows light up for one keypress, which read as
/// the app selecting things on its own.
public struct PaneState: Sendable {

    public private(set) var directory: URL
    public private(set) var items: [FileItem] = []
    /// Focused row. Always a valid index when `items` is non-empty.
    public private(set) var cursor: Int = 0
    /// Every selected row. Contains the cursor row whenever that row is
    /// selectable, except after a ⌘-click deselects it.
    public private(set) var selection: Set<URL> = []
    /// Where a Shift-extended range starts.
    private var anchor: Int = 0

    public var sortSpec: SortSpec
    public var showHidden: Bool
    public private(set) var loadError: String?

    private let reader: any DirectoryReading

    public init(
        directory: URL,
        sortSpec: SortSpec = SortSpec(),
        showHidden: Bool = false,
        reader: any DirectoryReading = DirectoryLister()
    ) {
        self.directory = directory.standardizedFileURL
        self.sortSpec = sortSpec
        self.showHidden = showHidden
        self.reader = reader
        reload(.top)
    }

    // MARK: - Derived state

    public var currentItem: FileItem? {
        items.indices.contains(cursor) ? items[cursor] : nil
    }

    public var selectionCount: Int { selection.count }

    public func isSelected(_ item: FileItem) -> Bool { selection.contains(item.url) }

    /// What an operation acts on. `..` is never included: it is a navigation
    /// affordance, not a file.
    public var actionTargets: [URL] {
        items.filter { selection.contains($0.url) && !$0.isParentLink }.map(\.url)
    }

    /// Rows that can be selected, i.e. everything but `..`.
    public var selectableItems: [FileItem] {
        items.filter { !$0.isParentLink }
    }

    // MARK: - Loading

    /// Where the cursor should land after a reload. Explicit because the right
    /// answer differs per caller: a refresh stays put, entering a folder goes to
    /// the top, and leaving one returns to the folder just left.
    public enum Focus: Sendable, Equatable {
        case keepCurrent
        case top
        case named(String)
    }

    public mutating func reload(_ focus: Focus = .keepCurrent) {
        let previousName: String? = {
            switch focus {
            case .keepCurrent:     return currentItem?.name
            case .top:             return nil
            case .named(let name): return name
            }
        }()
        let previousIndex = cursor
        let previousSelection = selection

        var rows: [FileItem] = []
        do {
            rows = Sorter.sort(try reader.list(directory, showHidden: showHidden), by: sortSpec)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
        if let parent = reader.parentItem(of: directory) {
            rows.insert(parent, at: 0)
        }
        items = rows

        if let previousName, let index = rows.firstIndex(where: { $0.name == previousName }) {
            cursor = index
        } else if focus == .keepCurrent {
            cursor = clamp(previousIndex)
        } else {
            // Not row 0: that is `..`, which cannot be selected, so landing
            // there would leave the pane with nothing selected and no visible
            // cursor right after changing folders.
            cursor = rows.firstIndex { !$0.isParentLink } ?? 0
        }
        anchor = cursor

        switch focus {
        case .keepCurrent:
            // A refresh keeps whatever is still on disk, so a selection is not
            // lost to an unrelated change in the directory.
            selection = previousSelection.intersection(Set(rows.map(\.url)))
            if selection.isEmpty { selectOnlyCursor() }
        case .top, .named:
            selectOnlyCursor()
        }
    }

    // MARK: - Cursor and selection

    private func clamp(_ index: Int) -> Int {
        guard !items.isEmpty else { return 0 }
        return min(max(index, 0), items.count - 1)
    }

    /// URL at `index`, or nil for `..` and out-of-range indices.
    private func selectableURL(at index: Int) -> URL? {
        guard items.indices.contains(index) else { return nil }
        let item = items[index]
        return item.isParentLink ? nil : item.url
    }

    private mutating func selectOnlyCursor() {
        selection = selectableURL(at: cursor).map { [$0] } ?? []
    }

    private mutating func selectRange(from: Int, to: Int) {
        let lower = min(from, to)
        let upper = max(from, to)
        selection = Set((lower...upper).compactMap { selectableURL(at: $0) })
    }

    /// Moves the focused row.
    ///
    /// Without `extending`, the selection collapses to the new row — the
    /// behaviour that keeps exactly one row highlighted during normal
    /// navigation. With `extending` (Shift held), the range from the anchor to
    /// the new row becomes the selection.
    public mutating func moveCursor(by delta: Int, extending: Bool = false) {
        guard !items.isEmpty else { return }
        setCursor(clamp(cursor + delta), extending: extending)
    }

    public mutating func moveCursor(to index: Int, extending: Bool = false) {
        guard items.indices.contains(index) else { return }
        setCursor(index, extending: extending)
    }

    public mutating func cursorToTop(extending: Bool = false) {
        guard !items.isEmpty else { return }
        setCursor(0, extending: extending)
    }

    public mutating func cursorToBottom(extending: Bool = false) {
        guard !items.isEmpty else { return }
        setCursor(items.count - 1, extending: extending)
    }

    private mutating func setCursor(_ index: Int, extending: Bool) {
        cursor = index
        if extending {
            selectRange(from: anchor, to: index)
        } else {
            anchor = index
            selectOnlyCursor()
        }
    }

    // MARK: - Pointer-driven selection

    /// Plain click: focus a row and make it the whole selection.
    public mutating func selectOnly(at index: Int) {
        moveCursor(to: index, extending: false)
    }

    /// Shift-click: extend from the anchor to this row.
    public mutating func extendSelection(to index: Int) {
        moveCursor(to: index, extending: true)
    }

    /// ⌘-click: add or remove one row, leaving the rest of the selection alone.
    /// This is the way to collect files that are not next to each other.
    public mutating func toggleSelection(at index: Int) {
        guard items.indices.contains(index) else { return }
        cursor = index
        anchor = index
        guard let url = selectableURL(at: index) else { return }
        if selection.contains(url) {
            selection.remove(url)
        } else {
            selection.insert(url)
        }
    }

    /// Toggles the focused row without moving the cursor. Unbound by default;
    /// available for users who want to collect scattered files by keyboard.
    public mutating func toggleSelectionAtCursor() {
        toggleSelection(at: cursor)
    }

    public mutating func selectAll() {
        selection = Set(selectableItems.map(\.url))
    }

    /// Escape: back to a single highlighted row.
    public mutating func collapseSelection() {
        anchor = cursor
        selectOnlyCursor()
    }

    // MARK: - Type to select

    /// First row whose name starts with `prefix`, searching from the top.
    ///
    /// `startingAfter` makes repeated presses of the same letter walk forward
    /// through the matches, wrapping at the end.
    public func indexMatching(prefix: String, startingAfter: Int? = nil) -> Int? {
        guard !prefix.isEmpty, !items.isEmpty else { return nil }

        func matches(_ item: FileItem) -> Bool {
            guard !item.isParentLink else { return false }
            return item.name.range(
                of: prefix,
                options: [.caseInsensitive, .diacriticInsensitive, .anchored]
            ) != nil
        }

        guard let start = startingAfter else {
            return items.firstIndex(where: matches)
        }
        // Walk the whole list once, beginning just after `start`.
        for offset in 1...items.count {
            let index = (start + offset) % items.count
            if matches(items[index]) { return index }
        }
        return nil
    }

    /// Moves to and selects the row matching `prefix`. Returns false when
    /// nothing matched, so the caller can signal a dead end.
    @discardableResult
    public mutating func selectMatch(prefix: String, startingAfter: Int? = nil) -> Bool {
        guard let index = indexMatching(prefix: prefix, startingAfter: startingAfter) else {
            return false
        }
        selectOnly(at: index)
        return true
    }

    // MARK: - Navigation

    /// A new listing shares nothing with the old one, so the selection restarts
    /// rather than carrying over files the user can no longer see.
    public mutating func navigate(to url: URL) {
        directory = url.standardizedFileURL
        cursor = 0
        reload(.top)
    }

    public mutating func goParent() {
        let current = directory.standardizedFileURL
        guard current.path != "/" else { return }
        let leavingName = current.lastPathComponent
        directory = current.deletingLastPathComponent()
        cursor = 0
        // Land on — and select — the folder just left, as Finder does.
        reload(.named(leavingName))
    }

    /// Enters a directory and returns nil, or returns a file URL for the caller
    /// to open externally.
    public mutating func open() -> URL? {
        guard let current = currentItem else { return nil }
        if current.isParentLink {
            goParent()
            return nil
        }
        if current.isDirectory {
            navigate(to: current.url)
            return nil
        }
        return current.url
    }

    // MARK: - View options

    public mutating func setSort(field: SortField) {
        if sortSpec.field == field {
            sortSpec.ascending.toggle()
        } else {
            sortSpec = SortSpec(
                field: field,
                ascending: true,
                directoriesFirst: sortSpec.directoriesFirst
            )
        }
        reload(.keepCurrent)
    }

    public mutating func toggleHidden() {
        showHidden.toggle()
        reload(.keepCurrent)
    }
}
