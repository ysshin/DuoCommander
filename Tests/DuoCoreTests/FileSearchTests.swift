import XCTest
@testable import DuoCore

final class NameMatcherTests: XCTestCase {

    func testBlankQueryHasNoMatcher() {
        XCTAssertNil(NameMatcher(query: ""))
        XCTAssertNil(NameMatcher(query: "   \n"))
    }

    func testSubstringAnywhereInTheName() {
        let matcher = NameMatcher(query: "port")
        XCTAssertEqual(matcher?.matches("report.md"), true)
        XCTAssertEqual(matcher?.matches("Portfolio"), true)
        XCTAssertEqual(matcher?.matches("export"), true)
        XCTAssertEqual(matcher?.matches("notes.txt"), false)
    }

    func testIgnoresCaseAndAccents() {
        let matcher = NameMatcher(query: "cafe")
        XCTAssertEqual(matcher?.matches("Café Notes.txt"), true)
        XCTAssertEqual(matcher?.matches("CAFE.md"), true)
    }

    /// The reason search exists as a box rather than as type-to-select: a text
    /// field hands over finished text, so Korean works.
    func testMatchesKoreanRegardlessOfNormalization() {
        let matcher = NameMatcher(query: "한글")
        XCTAssertEqual(matcher?.matches("한글문서.txt"), true)
        XCTAssertEqual(
            matcher?.matches("한글문서.txt".decomposedStringWithCanonicalMapping),
            true
        )
        XCTAssertEqual(matcher?.matches("영문.txt"), false)
    }

    func testDecomposedQueryMatchesComposedName() {
        let matcher = NameMatcher(query: "한글".decomposedStringWithCanonicalMapping)
        XCTAssertEqual(matcher?.matches("한글문서.txt"), true)
    }

    func testStarGlobsAgainstTheWholeName() {
        let matcher = NameMatcher(query: "*.png")
        XCTAssertEqual(matcher?.matches("icon.png"), true)
        XCTAssertEqual(matcher?.matches("ICON.PNG"), true)
        XCTAssertEqual(matcher?.matches("icon.png.bak"), false)
        XCTAssertEqual(matcher?.matches("png"), false)
    }

    func testQuestionMarkIsExactlyOneCharacter() {
        let matcher = NameMatcher(query: "file-?.txt")
        XCTAssertEqual(matcher?.matches("file-1.txt"), true)
        XCTAssertEqual(matcher?.matches("file-12.txt"), false)
        XCTAssertEqual(matcher?.matches("file-.txt"), false)
    }

    func testGlobWithSeveralStars() {
        let matcher = NameMatcher(query: "*report*2024*")
        XCTAssertEqual(matcher?.matches("final-report-q1-2024-draft.pdf"), true)
        XCTAssertEqual(matcher?.matches("report-2023.pdf"), false)
    }

    /// A pattern of nothing but stars against a long name must not backtrack
    /// its way into taking forever.
    func testPathologicalGlobStillTerminates() {
        let matcher = NameMatcher(query: String(repeating: "*a", count: 12) + "b")
        XCTAssertEqual(matcher?.matches(String(repeating: "a", count: 400)), false)
    }
}

final class FileSearchTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("duo-search-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func make(_ relativePath: String) throws {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try "x".write(to: url, atomically: true, encoding: .utf8)
    }

    private func makeFolder(_ relativePath: String) throws {
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(relativePath),
            withIntermediateDirectories: true
        )
    }

    /// Collects every hit, as the UI does across batches.
    private func search(
        _ query: String,
        showHidden: Bool = false,
        limit: Int = FileSearch.defaultLimit,
        batchSize: Int = 48
    ) -> (hits: [SearchHit], outcome: FileSearchOutcome) {
        let collected = Collector()
        let outcome = FileSearch(limit: limit, batchSize: batchSize).run(
            query: query,
            in: root,
            showHidden: showHidden,
            onBatch: { collected.add($0) }
        )
        return (collected.hits, outcome)
    }

    /// Hits arrive on whatever thread the walk runs on, so the test gathers
    /// them behind a lock rather than appending to a captured array.
    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [SearchHit] = []

        func add(_ batch: [SearchHit]) {
            lock.lock()
            storage.append(contentsOf: batch)
            lock.unlock()
        }

        var hits: [SearchHit] {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
    }

    func testFindsMatchesInSubfolders() throws {
        try make("notes.txt")
        try make("deep/one/notes-copy.txt")
        try make("deep/one/two/other.md")

        let result = search("notes")
        XCTAssertEqual(result.outcome, .completed)
        XCTAssertEqual(
            Set(result.hits.map(\.relativePath)),
            ["notes.txt", "deep/one/notes-copy.txt"]
        )
    }

    func testReportsTheFolderEachHitWasFoundIn() throws {
        try make("top.txt")
        try make("a/b/top.txt")

        let directories = search("top.txt").hits.map(\.relativeDirectory).sorted()
        XCTAssertEqual(directories, ["", "a/b"])
    }

    /// The enumerator resolves symlinks in what it yields, so the root has to
    /// be recognised under its real name too — otherwise every hit looks like
    /// it is sitting in the search root.
    func testFolderIsReportedThroughASymlinkedRoot() throws {
        try make("inside/deep/found.txt")
        let link = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("duo-search-link-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        defer { try? FileManager.default.removeItem(at: link) }

        let collected = Collector()
        _ = FileSearch().run(query: "found", in: link, onBatch: { collected.add($0) })
        XCTAssertEqual(collected.hits.map(\.relativeDirectory), ["inside/deep"])
    }

    func testFindsFoldersAsWellAsFiles() throws {
        try makeFolder("sources/images")
        try make("sources/images/logo.png")

        let hits = search("images").hits
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.item.isDirectory, true)
    }

    func testHiddenFilesAreSkippedUnlessAsked() throws {
        try make(".hidden-notes.txt")
        try make("visible-notes.txt")

        XCTAssertEqual(search("notes").hits.count, 1)
        XCTAssertEqual(search("notes", showHidden: true).hits.count, 2)
    }

    func testHiddenFoldersAreNotDescendedIntoUnlessAsked() throws {
        try make(".cache/notes.txt")

        XCTAssertEqual(search("notes").hits.count, 0)
        XCTAssertEqual(search("notes", showHidden: true).hits.count, 1)
    }

    func testGlobQuery() throws {
        try make("a/icon.png")
        try make("b/icon.png.bak")
        try make("c/photo.PNG")

        let hits = search("*.png").hits
        XCTAssertEqual(Set(hits.map(\.item.name)), ["icon.png", "photo.PNG"])
    }

    func testStopsAtTheLimitAndSaysSo() throws {
        for index in 0..<30 {
            try make("many/match-\(index).txt")
        }
        let result = search("match", limit: 10, batchSize: 4)
        XCTAssertEqual(result.outcome, .hitLimit)
        XCTAssertEqual(result.hits.count, 10)
    }

    func testBlankQueryFindsNothing() throws {
        try make("notes.txt")
        let result = search("   ")
        XCTAssertEqual(result.outcome, .completed)
        XCTAssertTrue(result.hits.isEmpty)
    }

    func testCancellationStopsTheWalk() throws {
        // More than the 128-file cancellation check interval, so the walk has
        // somewhere to stop.
        for index in 0..<600 {
            try make("bulk/match-\(index).txt")
        }
        let collected = Collector()
        let outcome = FileSearch(limit: 10_000, batchSize: 8).run(
            query: "match",
            in: root,
            isCancelled: { true },
            onBatch: { collected.add($0) }
        )
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertLessThan(collected.hits.count, 600)
    }

    func testSearchingAnUnreadableSubfolderDoesNotFailTheSearch() throws {
        try make("open/notes.txt")
        try makeFolder("closed")
        try make("closed/notes-inside.txt")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000],
            ofItemAtPath: root.appendingPathComponent("closed").path
        )
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: root.appendingPathComponent("closed").path
            )
        }

        let result = search("notes")
        XCTAssertEqual(result.outcome, .completed)
        XCTAssertTrue(result.hits.map(\.item.name).contains("notes.txt"))
    }

    func testHitsArriveInBatchesWhileTheWalkIsStillRunning() throws {
        for index in 0..<20 {
            try make("match-\(index).txt")
        }
        let batchCount = Counter()
        _ = FileSearch(limit: 1000, batchSize: 4).run(
            query: "match",
            in: root,
            onBatch: { _ in batchCount.increment() }
        )
        XCTAssertGreaterThan(batchCount.value, 1)
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func increment() { lock.lock(); count += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    }
}
