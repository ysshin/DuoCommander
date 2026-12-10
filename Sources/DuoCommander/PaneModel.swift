import AppKit
import DuoCore
import Foundation
import Observation

/// Observable wrapper around `DuoCore.PaneState`.
///
/// All cursor and mark behaviour lives in `PaneState` so it can be tested
/// headlessly; this type only makes it observable to SwiftUI and adds
/// presentation helpers.
@MainActor
@Observable
final class PaneModel {

    let side: Side
    private(set) var state: PaneState
    /// Bumped on every cursor move or reload. The list view scrolls to the
    /// cursor when this changes, which is how "keep the cursor on screen"
    /// survives a reload that leaves the cursor index unchanged.
    private(set) var revision = 0

    init(side: Side, directory: URL, sortSpec: SortSpec = SortSpec(), showHidden: Bool = false) {
        self.side = side
        self.state = PaneState(directory: directory, sortSpec: sortSpec, showHidden: showHidden)
    }

    // MARK: - Read-through

    var directory: URL { state.directory }
    var items: [FileItem] { state.items }
    var cursor: Int { state.cursor }
    var selectionCount: Int { state.selectionCount }
    var currentItem: FileItem? { state.currentItem }
    var actionTargets: [URL] { state.actionTargets }
    var loadError: String? { state.loadError }
    /// The selection as a set, for the drawn list — which asks "is this row
    /// selected" for every row it paints and must not do a linear search each
    /// time.
    var selectionURLs: Set<URL> { state.selection }
    var sortSpec: SortSpec { state.sortSpec }
    var showHidden: Bool { state.showHidden }

    func isSelected(_ item: FileItem) -> Bool { state.isSelected(item) }

    func item(at index: Int) -> FileItem? {
        items.indices.contains(index) ? items[index] : nil
    }

    var displayPath: String { DisplayPath.abbreviate(state.directory) }

    // MARK: - Write-through

    func reload(_ focus: PaneState.Focus = .keepCurrent) {
        state.reload(focus)
        revision += 1
    }

    func moveCursor(by delta: Int, extending: Bool = false) {
        state.moveCursor(by: delta, extending: extending)
        revision += 1
    }
    func cursorToTop(extending: Bool = false) {
        state.cursorToTop(extending: extending)
        revision += 1
    }
    func cursorToBottom(extending: Bool = false) {
        state.cursorToBottom(extending: extending)
        revision += 1
    }

    func navigate(to url: URL) {
        state.navigate(to: url)
        revision += 1
    }
    func goParent() {
        state.goParent()
        revision += 1
    }

    @discardableResult
    func open() -> URL? { state.open() }

    @discardableResult
    func selectMatch(prefix: String, startingAfter: Int? = nil) -> Bool {
        defer { revision += 1 }
        return state.selectMatch(prefix: prefix, startingAfter: startingAfter)
    }

    func selectOnly(at index: Int) { state.selectOnly(at: index) }
    func extendSelection(to index: Int) { state.extendSelection(to: index) }
    func toggleSelection(at index: Int) { state.toggleSelection(at: index) }
    func toggleSelectionAtCursor() { state.toggleSelectionAtCursor() }
    func selectAll() { state.selectAll() }
    func collapseSelection() { state.collapseSelection() }

    func setSort(field: SortField) { state.setSort(field: field) }
    func toggleHidden() { state.toggleHidden() }

    func setShowHidden(_ value: Bool) {
        guard state.showHidden != value else { return }
        state.showHidden = value
        state.reload(.keepCurrent)
    }

    func setDirectoriesFirst(_ value: Bool) {
        guard state.sortSpec.directoriesFirst != value else { return }
        state.sortSpec.directoriesFirst = value
        state.reload(.keepCurrent)
    }
}
