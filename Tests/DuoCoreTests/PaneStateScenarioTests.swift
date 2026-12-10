import XCTest
@testable import DuoCore

/// In-memory directory tree, so pane scenarios run deterministically with no
/// filesystem involved.
struct FakeTree: DirectoryReading {

    /// Directory path -> child names. A name ending in "/" is a directory.
    var layout: [String: [String]]

    func list(_ directory: URL, showHidden: Bool) throws -> [FileItem] {
        let path = directory.standardizedFileURL.path
        guard let children = layout[path] else {
            throw CocoaError(.fileNoSuchFile)
        }
        return children.compactMap { raw in
            let isDirectory = raw.hasSuffix("/")
            let name = isDirectory ? String(raw.dropLast()) : raw
            if !showHidden && name.hasPrefix(".") { return nil }
            return FileItem(
                url: URL(fileURLWithPath: path).appendingPathComponent(name),
                name: name,
                isDirectory: isDirectory,
                isHidden: name.hasPrefix("."),
                size: isDirectory ? 0 : Int64(name.count * 100),
                modified: Date(timeIntervalSince1970: 1_700_000_000)
            )
        }
    }

    func parentItem(of directory: URL) -> FileItem? {
        let current = directory.standardizedFileURL
        guard current.path != "/" else { return nil }
        return FileItem(
            url: current.deletingLastPathComponent(),
            name: "..",
            isDirectory: true,
            isParentLink: true
        )
    }
}

final class PaneStateScenarioTests: XCTestCase {

    private let tree = FakeTree(layout: [
        "/work": ["docs/", "src/", "a.txt", "b.txt", "c.txt", ".hidden"],
        "/work/docs": ["readme.md", "notes.md"],
        "/work/src": ["main.swift"],
        "/": ["work/"],
    ])

    /// Rows in /work are: 0 ".."  1 "docs"  2 "src"  3 "a.txt"  4 "b.txt"  5 "c.txt"
    /// A fresh pane puts the cursor on row 1, the first selectable row — never
    /// on `..`, which cannot be selected and would leave no visible cursor.
    private func pane(_ path: String = "/work") -> PaneState {
        PaneState(directory: URL(fileURLWithPath: path), reader: tree)
    }

    private func names(_ state: PaneState) -> [String] {
        state.actionTargets.map(\.lastPathComponent).sorted()
    }

    // MARK: - Rendering, for eyeballing behaviour in the test log

    /// Renders a pane as the UI draws it: a filled block is selected, and `>`
    /// marks the focused row. Only the focused pane shows anything.
    private func render(_ state: PaneState, focused: Bool) -> [String] {
        state.items.enumerated().map { index, item in
            let cursor = (focused && index == state.cursor) ? ">" : " "
            let fill = (focused && state.isSelected(item)) ? "██" : "  "
            let suffix = item.isDirectory && !item.isParentLink ? "/" : ""
            return "\(cursor)\(fill) \(item.name)\(suffix)"
        }
    }

    private func dump(_ label: String, _ left: PaneState, _ right: PaneState, active: String) {
        let l = render(left, focused: active == "left")
        let r = render(right, focused: active == "right")
        print("\n── \(label) ──")
        for i in 0..<max(l.count, r.count) {
            let a = i < l.count ? l[i] : ""
            let b = i < r.count ? r[i] : ""
            print(String(format: "  %-20@ │ %@", a as NSString, b as NSString))
        }
        let focusedState = active == "left" ? left : right
        print("  → acts on: \(names(focusedState)) (\(focusedState.selectionCount) selected)")
    }

    // MARK: - The core promise: one highlight during normal navigation

    func testPlainCursorMoveKeepsExactlyOneRowSelected() {
        var state = pane()
        for step in 0..<5 {
            state.moveCursor(by: 1)
            XCTAssertEqual(
                state.selectionCount, 1,
                "step \(step): a plain move must collapse the selection"
            )
            XCTAssertTrue(state.isSelected(state.currentItem!))
        }
    }

    func testFreshPaneStartsOnTheFirstSelectableRow() {
        let state = pane()
        XCTAssertEqual(state.cursor, 1, "row 0 is `..`")
        XCTAssertEqual(state.currentItem?.name, "docs")
        XCTAssertEqual(state.selectionCount, 1, "the cursor must always be visible")
        XCTAssertEqual(names(state), ["docs"])
    }

    func testParentRowIsStillReachableAndSelectsNothing() {
        var state = pane()
        state.cursorToTop()
        XCTAssertEqual(state.currentItem?.name, "..")
        XCTAssertEqual(state.selectionCount, 0)
        XCTAssertTrue(state.actionTargets.isEmpty, "copying `..` must do nothing")
    }

    func testCursorIsAlwaysTheSelectionWhenOnAFile() {
        var state = pane()
        state.moveCursor(to: 3)
        XCTAssertEqual(names(state), ["a.txt"])
        state.moveCursor(to: 5)
        XCTAssertEqual(names(state), ["c.txt"])
    }

    // MARK: - Shift extension

    func testShiftDownExtendsARange() {
        var state = pane()
        state.moveCursor(to: 3)                       // a.txt
        state.moveCursor(by: 1, extending: true)      // + b.txt
        state.moveCursor(by: 1, extending: true)      // + c.txt

        XCTAssertEqual(names(state), ["a.txt", "b.txt", "c.txt"])
        XCTAssertEqual(state.cursor, 5)
    }

    func testShiftThenPlainMoveCollapsesBackToOne() {
        var state = pane()
        state.moveCursor(to: 3)
        state.moveCursor(by: 2, extending: true)
        XCTAssertEqual(state.selectionCount, 3)

        state.moveCursor(by: 1)
        XCTAssertEqual(state.selectionCount, 1, "plain arrow must reset the selection")
        XCTAssertEqual(names(state), ["c.txt"])
    }

    func testShiftExtensionCanShrinkBackTowardsTheAnchor() {
        var state = pane()
        state.moveCursor(to: 3)                       // anchor a.txt
        state.moveCursor(by: 2, extending: true)      // a,b,c
        XCTAssertEqual(state.selectionCount, 3)

        state.moveCursor(by: -1, extending: true)     // back to a,b
        XCTAssertEqual(names(state), ["a.txt", "b.txt"])
    }

    func testShiftExtensionAcrossTheParentRowNeverTargetsIt() {
        var state = pane()
        state.moveCursor(to: 2)                       // src
        state.cursorToTop(extending: true)            // sweeps over ".."

        XCTAssertEqual(names(state), ["docs", "src"])
        XCTAssertFalse(state.actionTargets.contains { $0.path == "/" })
    }

    func testShiftEndSelectsToTheBottom() {
        var state = pane()
        state.moveCursor(to: 4)                       // b.txt
        state.cursorToBottom(extending: true)
        XCTAssertEqual(names(state), ["b.txt", "c.txt"])
    }

    // MARK: - Pointer semantics

    func testPlainClickReplacesTheSelection() {
        var state = pane()
        state.selectAll()
        state.selectOnly(at: 4)
        XCTAssertEqual(names(state), ["b.txt"])
        XCTAssertEqual(state.cursor, 4)
    }

    func testShiftClickExtendsFromTheAnchor() {
        var state = pane()
        state.selectOnly(at: 3)
        state.extendSelection(to: 5)
        XCTAssertEqual(names(state), ["a.txt", "b.txt", "c.txt"])
    }

    func testCommandClickCollectsScatteredRows() {
        var state = pane()
        state.selectOnly(at: 1)                       // docs
        state.toggleSelection(at: 3)                  // + a.txt
        state.toggleSelection(at: 5)                  // + c.txt

        XCTAssertEqual(names(state), ["a.txt", "c.txt", "docs"])
    }

    func testCommandClickOnASelectedRowRemovesIt() {
        var state = pane()
        state.selectOnly(at: 3)
        state.toggleSelection(at: 4)
        XCTAssertEqual(names(state), ["a.txt", "b.txt"])

        state.toggleSelection(at: 3)
        XCTAssertEqual(names(state), ["b.txt"])
    }

    func testCommandClickOnTheParentRowIsIgnored() {
        var state = pane()
        state.selectOnly(at: 3)
        state.toggleSelection(at: 0)
        XCTAssertEqual(names(state), ["a.txt"], "`..` cannot join a selection")
    }

    func testShiftClickAfterCommandClickExtendsFromTheLastClick() {
        var state = pane()
        state.selectOnly(at: 1)
        state.toggleSelection(at: 4)                  // anchor moves to b.txt
        state.extendSelection(to: 5)
        XCTAssertEqual(names(state), ["b.txt", "c.txt"])
    }

    // MARK: - Select all / collapse

    func testSelectAllExcludesTheParentRow() {
        var state = pane()
        state.selectAll()
        XCTAssertEqual(state.selectionCount, 5)
        XCTAssertFalse(state.actionTargets.contains { $0.path == "/" })
        XCTAssertEqual(names(state), ["a.txt", "b.txt", "c.txt", "docs", "src"])
    }

    func testCollapseSelectionLeavesOnlyTheFocusedRow() {
        var state = pane()
        state.moveCursor(to: 3)
        state.selectAll()
        state.collapseSelection()
        XCTAssertEqual(names(state), ["a.txt"])
    }

    func testToggleAtCursorDoesNotMoveTheCursor() {
        var state = pane()
        state.moveCursor(to: 3)
        state.toggleSelectionAtCursor()
        XCTAssertEqual(state.cursor, 3)
        XCTAssertEqual(state.selectionCount, 0)
    }

    // MARK: - Navigation

    func testEnteringADirectoryLandsOnTheFirstRealRowWithACursor() {
        var state = pane()
        state.selectAll()
        state.selectOnly(at: 1)                       // docs
        XCTAssertNil(state.open())

        XCTAssertEqual(state.directory.path, "/work/docs")
        // Not row 0: landing on `..` left the pane with no visible cursor,
        // which read as the cursor disappearing on every folder change.
        XCTAssertEqual(state.cursor, 1)
        XCTAssertEqual(state.currentItem?.name, "notes.md")
        XCTAssertEqual(
            state.selectionCount, 1,
            "a new listing still shows where the cursor is"
        )
        XCTAssertEqual(names(state), ["notes.md"], "marks from the old folder are gone")
    }

    func testGoingUpAndBackDownAlwaysLeavesAVisibleCursor() {
        var state = pane()
        for _ in 0..<3 {
            state.selectOnly(at: 1)                   // docs
            XCTAssertNil(state.open())                // into /work/docs
            XCTAssertEqual(state.selectionCount, 1, "cursor lost on the way in")

            state.goParent()                          // back to /work
            XCTAssertEqual(state.selectionCount, 1, "cursor lost on the way out")
            XCTAssertEqual(state.currentItem?.name, "docs")
        }
    }

    func testGoParentSelectsTheFolderJustLeft() {
        var state = pane("/work/docs")
        state.goParent()

        XCTAssertEqual(state.directory.path, "/work")
        XCTAssertEqual(state.currentItem?.name, "docs")
        XCTAssertEqual(names(state), ["docs"], "the folder you came out of is selected")
    }

    func testOpenOnTheParentRowGoesUp() {
        var state = pane("/work/src")
        state.cursorToTop()
        XCTAssertEqual(state.currentItem?.name, "..")
        XCTAssertNil(state.open())
        XCTAssertEqual(state.directory.path, "/work")
    }

    func testOpenOnAFileReturnsItWithoutChangingDirectory() {
        var state = pane()
        state.moveCursor(to: 3)
        XCTAssertEqual(state.open()?.lastPathComponent, "a.txt")
        XCTAssertEqual(state.directory.path, "/work")
    }

    // MARK: - Reload behaviour

    func testRefreshKeepsAMultiRowSelection() {
        var state = pane()
        state.moveCursor(to: 3)
        state.moveCursor(by: 2, extending: true)
        XCTAssertEqual(state.selectionCount, 3)

        state.reload(.keepCurrent)
        XCTAssertEqual(names(state), ["a.txt", "b.txt", "c.txt"])
        XCTAssertEqual(state.currentItem?.name, "c.txt")
    }

    func testRefreshDropsRowsThatVanishedAndNeverEndsUpWithNothing() {
        var shrinking = FakeTree(layout: tree.layout)
        var state = PaneState(directory: URL(fileURLWithPath: "/work"), reader: shrinking)
        state.selectAll()

        shrinking.layout["/work"] = ["docs/"]
        state = PaneState(directory: URL(fileURLWithPath: "/work"), reader: shrinking)
        state.selectAll()
        XCTAssertEqual(names(state), ["docs"])
    }

    func testSortingKeepsTheCursorAndSelectionOnTheSameFile() {
        var state = pane()
        state.moveCursor(to: 4)                       // b.txt
        state.setSort(field: .name)                   // toggles to descending

        XCTAssertEqual(state.currentItem?.name, "b.txt", "cursor follows the file, not the index")
        XCTAssertEqual(names(state), ["b.txt"])
    }

    func testTogglingHiddenKeepsTheCursorAndRevealsRows() {
        var state = pane()
        state.moveCursor(to: 3)
        state.toggleHidden()

        XCTAssertTrue(state.showHidden)
        XCTAssertEqual(state.currentItem?.name, "a.txt")
        XCTAssertTrue(state.items.contains { $0.name == ".hidden" })
    }

    // MARK: - Robustness

    func testCursorCannotLeaveTheList() {
        var state = pane()
        state.moveCursor(by: -99)
        XCTAssertEqual(state.cursor, 0)
        state.moveCursor(by: 99)
        XCTAssertEqual(state.cursor, state.items.count - 1)
        XCTAssertEqual(state.selectionCount, 1)
    }

    func testUnreadableDirectoryYieldsOnlyTheParentRowAndAnError() {
        var state = PaneState(directory: URL(fileURLWithPath: "/nope"), reader: tree)
        XCTAssertNotNil(state.loadError)
        XCTAssertEqual(state.items.map(\.name), [".."])
        XCTAssertTrue(state.actionTargets.isEmpty)

        // Must not crash or select anything.
        state.selectAll()
        state.moveCursor(by: 1, extending: true)
        state.toggleSelectionAtCursor()
        XCTAssertEqual(state.selectionCount, 0)
    }

    // MARK: - Two panes together

    func testOnlyTheFocusedPaneEverShowsAHighlight() {
        var left = pane()
        var right = pane("/work/docs")
        left.moveCursor(to: 3)
        right.moveCursor(to: 1)

        dump("focus = left", left, right, active: "left")
        XCTAssertEqual(render(left, focused: true).filter { $0.contains("██") }.count, 1)
        XCTAssertEqual(render(right, focused: false).filter { $0.contains("██") }.count, 0)

        dump("Tab → focus = right", left, right, active: "right")
        XCTAssertEqual(render(left, focused: false).filter { $0.contains("██") }.count, 0)
        XCTAssertEqual(render(right, focused: true).filter { $0.contains("██") }.count, 1)
        XCTAssertEqual(left.cursor, 3, "the unfocused pane remembers where it was")
    }

    func testFullWalkthrough() {
        var left = pane()
        var right = pane("/work/docs")
        dump("start", left, right, active: "left")

        left.moveCursor(by: 2)                        // -> a.txt
        dump("down ×2", left, right, active: "left")
        XCTAssertEqual(left.currentItem?.name, "a.txt")
        XCTAssertEqual(left.selectionCount, 1)

        left.moveCursor(by: 1, extending: true)
        left.moveCursor(by: 1, extending: true)
        dump("shift+down ×2", left, right, active: "left")
        XCTAssertEqual(names(left), ["a.txt", "b.txt", "c.txt"])

        left.moveCursor(by: -1)
        dump("up ×1 (back to one row)", left, right, active: "left")
        XCTAssertEqual(left.selectionCount, 1)
        XCTAssertEqual(names(left), ["b.txt"])

        left.toggleSelection(at: 5)
        dump("cmd+click c.txt (scattered selection)", left, right, active: "left")
        XCTAssertEqual(names(left), ["b.txt", "c.txt"])

        left.collapseSelection()
        dump("Esc", left, right, active: "left")
        XCTAssertEqual(left.selectionCount, 1)
    }
}
