import XCTest
@testable import DuoCore

final class FavoritesTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DuoFavoritesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Slots

    func testSlotsAreOneBased() throws {
        let a = try folder("a")
        let b = try folder("b")
        var favorites = Favorites()
        favorites.add(a)
        favorites.add(b)

        XCTAssertEqual(favorites.item(at: 1)?.url.path, a.path)
        XCTAssertEqual(favorites.item(at: 2)?.url.path, b.path)
        XCTAssertNil(favorites.item(at: 0))
        XCTAssertNil(favorites.item(at: 3))
    }

    func testAddReportsTheSlotItLandedIn() throws {
        var favorites = Favorites()
        XCTAssertEqual(favorites.add(try folder("a")), .added(slot: 1))
        XCTAssertEqual(favorites.add(try folder("b")), .added(slot: 2))
    }

    func testAddingTheSameFolderTwiceReportsTheExistingSlot() throws {
        let a = try folder("a")
        var favorites = Favorites()
        favorites.add(try folder("other"))
        favorites.add(a)

        XCTAssertEqual(favorites.add(a), .alreadyPresent(slot: 2))
        XCTAssertEqual(favorites.count, 2)
    }

    /// A trailing slash or an unstandardized path is the same folder.
    func testDuplicateDetectionIgnoresPathSpelling() throws {
        let a = try folder("a")
        var favorites = Favorites()
        favorites.add(a)

        let spelled = root.appendingPathComponent("./a/")
        XCTAssertEqual(favorites.add(spelled), .alreadyPresent(slot: 1))
    }

    func testCapacityIsEnforced() throws {
        var favorites = Favorites()
        for index in 0..<Favorites.capacity {
            XCTAssertEqual(favorites.add(try folder("f\(index)")), .added(slot: index + 1))
        }
        XCTAssertTrue(favorites.isFull)
        XCTAssertEqual(favorites.add(try folder("one-too-many")), .full)
        XCTAssertEqual(favorites.count, Favorites.capacity)
    }

    func testInitTruncatesBeyondCapacity() {
        let many = (0..<20).map { Favorite(path: "/tmp/f\($0)") }
        XCTAssertEqual(Favorites(many).count, Favorites.capacity)
    }

    func testSetReplacesASlot() throws {
        let a = try folder("a")
        let b = try folder("b")
        var favorites = Favorites()
        favorites.add(a)

        XCTAssertTrue(favorites.set(slot: 1, to: b))
        XCTAssertEqual(favorites.item(at: 1)?.url.path, b.path)
        XCTAssertEqual(favorites.count, 1)
    }

    /// Setting past the end appends rather than leaving a hole, so slot numbers
    /// stay contiguous however the UI calls in.
    func testSetBeyondTheEndAppends() throws {
        var favorites = Favorites()
        XCTAssertTrue(favorites.set(slot: 4, to: try folder("a")))
        XCTAssertEqual(favorites.count, 1)
        XCTAssertNotNil(favorites.item(at: 1))
    }

    func testSetRejectsSlotsOutsideTheRange() throws {
        var favorites = Favorites()
        XCTAssertFalse(favorites.set(slot: 0, to: try folder("a")))
        XCTAssertFalse(favorites.set(slot: Favorites.capacity + 1, to: try folder("a")))
        XCTAssertTrue(favorites.isEmpty)
    }

    func testRemoveShiftsLaterSlotsDown() throws {
        let a = try folder("a")
        let b = try folder("b")
        let c = try folder("c")
        var favorites = Favorites()
        favorites.add(a)
        favorites.add(b)
        favorites.add(c)

        XCTAssertEqual(favorites.remove(slot: 2)?.url.path, b.path)
        XCTAssertEqual(favorites.item(at: 1)?.url.path, a.path)
        XCTAssertEqual(favorites.item(at: 2)?.url.path, c.path)
        XCTAssertNil(favorites.remove(slot: 3))
    }

    func testMoveReorders() throws {
        let a = try folder("a")
        let b = try folder("b")
        var favorites = Favorites()
        favorites.add(a)
        favorites.add(b)

        XCTAssertTrue(favorites.move(slot: 2, to: 1))
        XCTAssertEqual(favorites.item(at: 1)?.url.path, b.path)
        XCTAssertFalse(favorites.move(slot: 1, to: 1))
        XCTAssertFalse(favorites.move(slot: 1, to: 5))
    }

    func testSlotLookupByURL() throws {
        let a = try folder("a")
        var favorites = Favorites()
        favorites.add(try folder("other"))
        favorites.add(a)

        XCTAssertEqual(favorites.slot(for: a), 2)
        XCTAssertTrue(favorites.contains(a))
        XCTAssertNil(favorites.slot(for: try folder("elsewhere")))
    }

    // MARK: - Favorite

    func testHomeRelativePathsAreStoredWithTilde() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let favorite = Favorite(url: home.appendingPathComponent("src"))

        XCTAssertEqual(favorite.path, "~/src")
        XCTAssertEqual(favorite.url.path, home.appendingPathComponent("src").path)
    }

    func testLabelFallsBackToTheFolderName() throws {
        let a = try folder("project")
        XCTAssertEqual(Favorite(url: a).label, "project")
        XCTAssertEqual(Favorite(url: a, name: "  ").label, "project")
        XCTAssertEqual(Favorite(url: a, name: "Work").label, "Work")
    }

    func testMissingFolderIsReportedRatherThanDropped() throws {
        let gone = root.appendingPathComponent("ejected-volume")
        let favorite = Favorite(url: gone)
        XCTAssertFalse(favorite.exists)
        XCTAssertEqual(favorite.path, gone.path)
    }

    func testAFileIsNotAValidFavorite() throws {
        let file = root.appendingPathComponent("notes.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertFalse(Favorite(url: file).exists)
    }

    // MARK: - Store

    private var storeURL: URL { root.appendingPathComponent("favorites.json") }

    func testRoundTripsThroughDisk() throws {
        let store = FavoritesStore(fileURL: storeURL)
        XCTAssertNil(store.load())

        var favorites = Favorites()
        favorites.add(try folder("a"), name: "Alpha")
        favorites.add(try folder("b"))
        XCTAssertTrue(store.save(favorites))

        XCTAssertEqual(store.load(), favorites)
    }

    /// The file is a plain array so it stays hand-editable.
    func testFileIsAJSONArray() throws {
        let store = FavoritesStore(fileURL: storeURL)
        var favorites = Favorites()
        favorites.add(try folder("a"), name: "Alpha")
        store.save(favorites)

        let text = try String(contentsOf: storeURL, encoding: .utf8)
        XCTAssertTrue(text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("["))
        XCTAssertTrue(text.contains("\"Alpha\""))
        // Not escaped as \/, which would make the file unpleasant to read.
        XCTAssertFalse(text.contains("\\/"))
    }

    /// An unnamed favorite should not write `"name": ""` into the file.
    func testUnnamedFavoritesOmitTheNameKey() throws {
        let store = FavoritesStore(fileURL: storeURL)
        var favorites = Favorites()
        favorites.add(try folder("a"))
        store.save(favorites)

        let text = try String(contentsOf: storeURL, encoding: .utf8)
        XCTAssertFalse(text.contains("name"), text)
        XCTAssertEqual(store.load(), favorites)
    }

    func testDecodesAHandWrittenArray() throws {
        let json = """
        [
          { "name": "work", "path": "~/work" },
          { "path": "/tmp" }
        ]
        """
        try json.write(to: storeURL, atomically: true, encoding: .utf8)

        let loaded = FavoritesStore(fileURL: storeURL).load()
        XCTAssertEqual(loaded?.count, 2)
        XCTAssertEqual(loaded?.item(at: 1)?.label, "work")
        XCTAssertEqual(loaded?.item(at: 2)?.path, "/tmp")
    }

    func testBrokenFileLoadsAsNilRatherThanThrowing() throws {
        try "{ not json".write(to: storeURL, atomically: true, encoding: .utf8)
        XCTAssertNil(FavoritesStore(fileURL: storeURL).load())
    }

    func testSeedsOnFirstLoadAndKeepsAnEmptiedListEmpty() throws {
        let store = FavoritesStore(fileURL: storeURL)
        let seeded = store.loadOrSeed()
        XCTAssertFalse(seeded.isEmpty, "a seeded bar should show real places")
        XCTAssertTrue(FileManager.default.fileExists(atPath: storeURL.path))

        // A user who deliberately removed every favorite must not have them
        // handed back on the next launch.
        store.save(Favorites())
        XCTAssertTrue(store.loadOrSeed().isEmpty)
    }

    func testSuggestedStaysWithinCapacityAndOnlyExistingFolders() {
        let suggested = Favorites.suggested
        XCTAssertLessThanOrEqual(suggested.count, Favorites.capacity)
        for favorite in suggested.items {
            XCTAssertTrue(favorite.exists, "\(favorite.path) should exist")
        }
    }
}
