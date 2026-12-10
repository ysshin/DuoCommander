import XCTest
@testable import DuoCore

final class SortingTests: XCTestCase {

    private func file(_ name: String, size: Int64 = 0, modified: Date = .distantPast) -> FileItem {
        FileItem(
            url: URL(fileURLWithPath: "/tmp/\(name)"),
            name: name,
            isDirectory: false,
            size: size,
            modified: modified
        )
    }

    private func folder(_ name: String) -> FileItem {
        FileItem(url: URL(fileURLWithPath: "/tmp/\(name)"), name: name, isDirectory: true)
    }

    private var parent: FileItem {
        FileItem(url: URL(fileURLWithPath: "/"), name: "..", isDirectory: true, isParentLink: true)
    }

    private func names(_ items: [FileItem]) -> [String] { items.map(\.name) }

    func testParentLinkIsAlwaysFirst() {
        for ascending in [true, false] {
            for field in SortField.allCases {
                let sorted = Sorter.sort(
                    [file("a.txt"), parent, folder("zzz")],
                    by: SortSpec(field: field, ascending: ascending)
                )
                XCTAssertEqual(sorted.first?.name, "..", "\(field) ascending=\(ascending)")
            }
        }
    }

    func testDirectoriesFirstGrouping() {
        let sorted = Sorter.sort(
            [file("a.txt"), folder("zebra"), file("b.txt"), folder("apple")],
            by: SortSpec(field: .name, ascending: true, directoriesFirst: true)
        )
        XCTAssertEqual(names(sorted), ["apple", "zebra", "a.txt", "b.txt"])
    }

    func testDirectoriesFirstCanBeDisabled() {
        let sorted = Sorter.sort(
            [file("a.txt"), folder("zebra"), file("b.txt"), folder("apple")],
            by: SortSpec(field: .name, ascending: true, directoriesFirst: false)
        )
        XCTAssertEqual(names(sorted), ["a.txt", "apple", "b.txt", "zebra"])
    }

    func testNaturalNumberOrdering() {
        let sorted = Sorter.sort(
            [file("file10.txt"), file("file2.txt"), file("file1.txt")],
            by: SortSpec(field: .name)
        )
        // Finder-style: 2 before 10, not lexicographic.
        XCTAssertEqual(names(sorted), ["file1.txt", "file2.txt", "file10.txt"])
    }

    func testSizeSortDescending() {
        let sorted = Sorter.sort(
            [file("small", size: 10), file("big", size: 1000), file("mid", size: 500)],
            by: SortSpec(field: .size, ascending: false)
        )
        XCTAssertEqual(names(sorted), ["big", "mid", "small"])
    }

    func testModifiedSort() {
        let now = Date()
        let sorted = Sorter.sort(
            [
                file("old", modified: now.addingTimeInterval(-3600)),
                file("new", modified: now),
                file("mid", modified: now.addingTimeInterval(-60)),
            ],
            by: SortSpec(field: .modified, ascending: false)
        )
        XCTAssertEqual(names(sorted), ["new", "mid", "old"])
    }

    func testExtensionSortFallsBackToName() {
        let sorted = Sorter.sort(
            [file("b.txt"), file("a.txt"), file("c.md")],
            by: SortSpec(field: .ext, ascending: true)
        )
        XCTAssertEqual(names(sorted), ["c.md", "a.txt", "b.txt"])
    }

    func testEqualKeysTieBreakOnNameRegardlessOfDirection() {
        // All sizes equal, so name decides and stays ascending both ways —
        // keeps the list from reshuffling arbitrarily between reloads.
        let items = [file("c", size: 5), file("a", size: 5), file("b", size: 5)]
        XCTAssertEqual(names(Sorter.sort(items, by: SortSpec(field: .size, ascending: true))), ["a", "b", "c"])
        XCTAssertEqual(names(Sorter.sort(items, by: SortSpec(field: .size, ascending: false))), ["a", "b", "c"])
    }
}
