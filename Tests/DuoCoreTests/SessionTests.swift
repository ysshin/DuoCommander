import XCTest
@testable import DuoCore

final class SessionTests: XCTestCase {

    private var root: URL!
    private var left: URL!
    private var right: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DuoSessionTests-\(UUID().uuidString)")
        left = root.appendingPathComponent("left")
        right = root.appendingPathComponent("right")
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var storeURL: URL { root.appendingPathComponent("session.json") }

    // MARK: - Store

    func testRoundTripsThroughDisk() throws {
        let store = SessionStore(fileURL: storeURL)
        XCTAssertNil(store.load())

        let session = Session(left: left, right: right, active: .right)
        XCTAssertTrue(store.save(session))
        XCTAssertEqual(store.load(), session)
    }

    func testCorruptFileLoadsAsNoSession() throws {
        try "not json".write(to: storeURL, atomically: true, encoding: .utf8)
        XCTAssertNil(SessionStore(fileURL: storeURL).load())
    }

    // MARK: - Startup resolution

    func testSessionFoldersWinOverConfig() {
        let config = Configuration(leftPath: "/", rightPath: "/")
        let session = Session(left: left, right: right, active: .right)
        let startup = Startup.resolve(configuration: config, session: session)

        XCTAssertEqual(startup.left.path, left.path)
        XCTAssertEqual(startup.right.path, right.path)
        XCTAssertEqual(startup.active, .right)
    }

    func testConfigIsUsedWhenThereIsNoSession() {
        let config = Configuration(leftPath: "/", rightPath: "/")
        let startup = Startup.resolve(configuration: config, session: nil)

        XCTAssertEqual(startup.left.path, "/")
        XCTAssertEqual(startup.active, .left)
    }

    func testRestoreCanBeTurnedOff() {
        let config = Configuration(leftPath: "/", rightPath: "/", restoreLastDirectories: false)
        let session = Session(left: left, right: right, active: .right)
        let startup = Startup.resolve(configuration: config, session: session)

        XCTAssertEqual(startup.left.path, "/")
        XCTAssertEqual(startup.active, .left)
    }

    /// One pane on an ejected volume must not drag the other back to its
    /// configured path.
    func testAVanishedFolderFallsBackPerPane() throws {
        try FileManager.default.removeItem(at: right)
        let config = Configuration(leftPath: "/", rightPath: "/")
        let session = Session(left: left, right: right, active: .left)
        let startup = Startup.resolve(configuration: config, session: session)

        XCTAssertEqual(startup.left.path, left.path)
        XCTAssertEqual(startup.right.path, "/")
    }

    func testAFileWhereAFolderWasFallsBack() throws {
        try FileManager.default.removeItem(at: right)
        try "x".write(to: right, atomically: true, encoding: .utf8)
        let config = Configuration(leftPath: "/", rightPath: "/")
        let session = Session(left: left, right: right, active: .left)

        XCTAssertEqual(
            Startup.resolve(configuration: config, session: session).right.path,
            "/"
        )
    }

    // MARK: - Text size

    func testTextSizeRoundTripsThroughDisk() throws {
        let store = SessionStore(fileURL: storeURL)
        XCTAssertTrue(store.save(Session(left: left, right: right, active: .left, textScale: 1.3)))
        XCTAssertEqual(store.load()?.textScale, 1.3)
    }

    /// A session file written before zoom existed must still load.
    func testASessionFileWithNoTextSizeLoadsAtActualSize() throws {
        let json = #"{"active":"left","leftPath":"/tmp","rightPath":"/tmp"}"#
        try json.write(to: storeURL, atomically: true, encoding: .utf8)

        let loaded = SessionStore(fileURL: storeURL).load()
        XCTAssertEqual(loaded?.textScale, TextScale.default)
    }

    func testAHandEditedTextSizeIsPulledOntoTheLadder() throws {
        let json = #"{"active":"left","leftPath":"/tmp","rightPath":"/tmp","textScale":1.21}"#
        try json.write(to: storeURL, atomically: true, encoding: .utf8)

        XCTAssertEqual(SessionStore(fileURL: storeURL).load()?.textScale, 1.15)
    }

    /// `restoreLastDirectories` is about folders. Someone who always wants to
    /// start in `~` did not ask for their text size to be forgotten too.
    func testTextSizeIsRestoredEvenWithFolderRestoreOff() {
        let config = Configuration(leftPath: "/", rightPath: "/", restoreLastDirectories: false)
        let session = Session(left: left, right: right, active: .right, textScale: 1.45)
        let startup = Startup.resolve(configuration: config, session: session)

        XCTAssertEqual(startup.left.path, "/")
        XCTAssertEqual(startup.textScale, 1.45)
    }

    func testNoSessionStartsAtActualSize() {
        let startup = Startup.resolve(configuration: Configuration(), session: nil)
        XCTAssertEqual(startup.textScale, TextScale.default)
    }

    // MARK: - Sort order

    func testSortOrderRoundTripsThroughDisk() throws {
        let store = SessionStore(fileURL: storeURL)
        let session = Session(
            left: left,
            right: right,
            active: .left,
            leftSort: SavedSort(field: .modified, ascending: false),
            rightSort: SavedSort(field: .size, ascending: true)
        )
        XCTAssertTrue(store.save(session))

        let loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded.leftSort, SavedSort(field: .modified, ascending: false))
        XCTAssertEqual(loaded.rightSort, SavedSort(field: .size, ascending: true))
    }

    /// A session file written before sort order was saved must still load.
    func testASessionFileWithNoSortOrderLoadsSortedByName() throws {
        let json = #"{"active":"left","leftPath":"/tmp","rightPath":"/tmp"}"#
        try json.write(to: storeURL, atomically: true, encoding: .utf8)

        let loaded = try XCTUnwrap(SessionStore(fileURL: storeURL).load())
        XCTAssertEqual(loaded.leftSort, SavedSort(field: .name, ascending: true))
        XCTAssertEqual(loaded.rightSort, SavedSort(field: .name, ascending: true))
    }

    /// The panes sort independently, so the session has to keep them apart.
    func testEachPaneKeepsItsOwnSortOrder() {
        let config = Configuration()
        let session = Session(
            left: left,
            right: right,
            active: .left,
            leftSort: SavedSort(field: .modified, ascending: false),
            rightSort: SavedSort(field: .name, ascending: true)
        )
        let startup = Startup.resolve(configuration: config, session: session)

        XCTAssertEqual(startup.leftSort.field, .modified)
        XCTAssertFalse(startup.leftSort.ascending)
        XCTAssertEqual(startup.rightSort.field, .name)
        XCTAssertTrue(startup.rightSort.ascending)
    }

    /// `directoriesFirst` is a config-file preference. A session must supply
    /// the field and the direction and nothing else, or editing the config
    /// file would stop taking effect.
    func testDirectoriesFirstComesFromTheConfigNotTheSession() {
        let session = Session(
            left: left,
            right: right,
            active: .left,
            leftSort: SavedSort(field: .size, ascending: false)
        )
        for directoriesFirst in [true, false] {
            let config = Configuration(directoriesFirst: directoriesFirst)
            let startup = Startup.resolve(configuration: config, session: session)
            XCTAssertEqual(startup.leftSort.directoriesFirst, directoriesFirst)
            XCTAssertEqual(startup.leftSort.field, .size, "the saved field still applies")
        }
    }

    func testSortOrderIsRestoredEvenWithFolderRestoreOff() {
        let config = Configuration(restoreLastDirectories: false)
        let session = Session(
            left: left,
            right: right,
            active: .right,
            leftSort: SavedSort(field: .ext, ascending: false)
        )
        let startup = Startup.resolve(configuration: config, session: session)
        XCTAssertEqual(startup.leftSort.field, .ext)
    }

    func testNoSessionStartsSortedByNameAscending() {
        let startup = Startup.resolve(configuration: Configuration(), session: nil)
        XCTAssertEqual(startup.leftSort.field, .name)
        XCTAssertTrue(startup.leftSort.ascending)
        XCTAssertTrue(startup.leftSort.directoriesFirst)
    }

    /// Changing the sort order has to make the session differ, or the
    /// "nothing changed, skip the write" guard would drop it.
    func testADifferentSortMakesTheSessionDiffer() {
        let base = Session(left: left, right: right, active: .left)
        var sorted = base
        sorted.leftSort = SavedSort(field: .modified, ascending: false)
        XCTAssertNotEqual(base, sorted)
    }

    // MARK: - Config

    func testRestoreDefaultsOnAndSurvivesAMinimalConfigFile() throws {
        XCTAssertTrue(Configuration().restoreLastDirectories)

        let data = Data(#"{"leftPath": "/tmp"}"#.utf8)
        let decoded = try JSONDecoder().decode(Configuration.self, from: data)
        XCTAssertTrue(decoded.restoreLastDirectories)

        let off = Data(#"{"restoreLastDirectories": false}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(Configuration.self, from: off).restoreLastDirectories)
    }
}
