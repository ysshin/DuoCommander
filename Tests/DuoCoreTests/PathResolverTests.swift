import XCTest
@testable import DuoCore

final class PathResolverTests: XCTestCase {

    private var root: URL!
    private var child: URL!
    private var sibling: URL!
    private var file: URL!

    override func setUpWithError() throws {
        // /tmp is a symlink to /private/tmp on macOS, so resolve it up front:
        // the resolver standardizes paths, and the comparisons here should be
        // about the resolution, not about symlink spelling.
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
            .resolvingSymlinksInPath()
        root = base.appendingPathComponent("DuoPathTests-\(UUID().uuidString)")
        child = root.appendingPathComponent("child")
        sibling = root.appendingPathComponent("sibling")
        file = child.appendingPathComponent("notes.txt")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        try "x".write(to: file, atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func resolve(_ input: String, from base: URL? = nil) -> PathResolver.Resolution {
        PathResolver.resolve(input, relativeTo: base ?? root)
    }

    /// Compares by path: a directory URL and a plain one for the same folder
    /// are not `==`, and the spelling is not what these tests are about.
    private func assertDirectory(
        _ input: String,
        _ expected: URL,
        from base: URL? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case .directory(let url) = resolve(input, from: base) else {
            return XCTFail("expected a directory for '\(input)'", file: file, line: line)
        }
        XCTAssertEqual(url.path, expected.standardizedFileURL.path, file: file, line: line)
    }

    // MARK: - Absolute and relative

    func testAbsolutePath() {
        assertDirectory(child.path, child)
    }

    func testRelativeNameResolvesAgainstThePaneFolder() {
        assertDirectory("child", child)
    }

    func testDotDotWalksUp() {
        assertDirectory("../sibling", sibling, from: child)
        assertDirectory("..", root, from: child)
    }

    func testTildeExpands() {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        assertDirectory("~", home)
    }

    // MARK: - Files and misses

    /// A file is not a failure: the pane shows its folder with it focused.
    func testFileResolvesToTheFileItself() {
        XCTAssertEqual(resolve(file.path), .file(file))
    }

    func testMissingPathIsReportedWithTheCleanedUpPath() {
        let missing = root.appendingPathComponent("nope")
        guard case .missing(let shown) = resolve(missing.path) else {
            return XCTFail("expected .missing")
        }
        XCTAssertEqual(shown, missing.path)
    }

    /// Nothing is created: a typo must not leave a folder behind.
    func testMissingPathCreatesNothing() {
        let missing = root.appendingPathComponent("nope")
        _ = resolve(missing.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
    }

    func testBlankInputDoesNothing() {
        XCTAssertEqual(resolve(""), .empty)
        XCTAssertEqual(resolve("   \n"), .empty)
    }

    // MARK: - Shapes of pasted paths

    func testTrailingSlashIsIgnored() {
        assertDirectory(child.path + "/", child)
        assertDirectory("child/", child)
    }

    func testRootKeepsItsSlash() {
        assertDirectory("/", URL(fileURLWithPath: "/"))
    }

    func testSurroundingWhitespaceAndQuotesAreTrimmed() {
        assertDirectory("  \"\(child.path)\"  ", child)
        assertDirectory("'\(child.path)'", child)
    }

    func testFileURLSchemeIsAccepted() {
        assertDirectory("file://\(child.path)", child)
    }

    func testPercentEncodingFromAFileURLIsDecoded() throws {
        let spaced = root.appendingPathComponent("two words")
        try FileManager.default.createDirectory(at: spaced, withIntermediateDirectories: true)
        let encoded = "file://" + spaced.path.replacingOccurrences(of: " ", with: "%20")
        assertDirectory(encoded, spaced)
    }

    /// A path copied from a shell carries backslash-escaped spaces.
    func testShellEscapedSpacesAreUnescaped() throws {
        let spaced = root.appendingPathComponent("two words")
        try FileManager.default.createDirectory(at: spaced, withIntermediateDirectories: true)
        let escaped = spaced.path.replacingOccurrences(of: " ", with: "\\ ")
        assertDirectory(escaped, spaced)
    }

    // MARK: - Display

    func testAbbreviatesUnderHome() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        XCTAssertEqual(DisplayPath.abbreviate(home), "~")
        XCTAssertEqual(DisplayPath.abbreviate(home.appendingPathComponent("src")), "~/src")
        XCTAssertEqual(DisplayPath.abbreviate(URL(fileURLWithPath: "/usr/local")), "/usr/local")
    }

    /// `/` and the home folder get names: a list of places showing "/" and the
    /// login name tells the user nothing.
    func testFolderNamesForRootAndHome() {
        XCTAssertEqual(DisplayPath.folderName(URL(fileURLWithPath: "/")), "Macintosh HD")
        XCTAssertEqual(
            DisplayPath.folderName(FileManager.default.homeDirectoryForCurrentUser),
            "Home"
        )
        XCTAssertEqual(DisplayPath.folderName(child), "child")
    }
}
