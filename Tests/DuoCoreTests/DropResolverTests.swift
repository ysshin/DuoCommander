import XCTest
@testable import DuoCore

final class DropResolverTests: XCTestCase {

    private var root: URL!
    private var left: URL!
    private var right: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DuoDropTests-\(UUID().uuidString)")
        left = root.appendingPathComponent("left")
        right = root.appendingPathComponent("right")
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func makeFile(_ name: String, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try "x".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func makeDir(_ name: String, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Volume rule

    /// Both temp folders are on one volume, so the unmodified drag is a move.
    func testSameVolumeDragMoves() throws {
        let file = try makeFile("a.txt", in: left)
        XCTAssertEqual(DropResolver.effect(sources: [file], destination: right), .move)
    }

    func testOptionForcesCopy() throws {
        let file = try makeFile("a.txt", in: left)
        XCTAssertEqual(
            DropResolver.effect(sources: [file], destination: right, modifiers: .option),
            .copy
        )
    }

    func testCommandForcesMove() throws {
        let file = try makeFile("a.txt", in: left)
        XCTAssertEqual(
            DropResolver.effect(sources: [file], destination: right, modifiers: .command),
            .move
        )
    }

    /// ⌥ and ⌘ together: copy wins, because it is the one that cannot lose the
    /// original.
    func testOptionWinsOverCommand() throws {
        let file = try makeFile("a.txt", in: left)
        XCTAssertEqual(
            DropResolver.effect(sources: [file], destination: right, modifiers: [.option, .command]),
            .copy
        )
    }

    // MARK: - What the source allows

    func testACopyOnlySourceCannotBeTurnedIntoAMove() throws {
        let file = try makeFile("a.txt", in: left)
        XCTAssertEqual(
            DropResolver.effect(
                sources: [file],
                destination: right,
                modifiers: .command,
                allowed: .copy
            ),
            .copy
        )
    }

    func testASourceThatAllowsNothingIsRejected() throws {
        let file = try makeFile("a.txt", in: left)
        XCTAssertEqual(
            DropResolver.effect(sources: [file], destination: right, allowed: []),
            .rejected
        )
    }

    // MARK: - Rejections

    func testRejectsADropIntoTheFolderTheFileIsAlreadyIn() throws {
        let file = try makeFile("a.txt", in: left)
        XCTAssertEqual(DropResolver.effect(sources: [file], destination: left), .rejected)
    }

    func testRejectsAFolderDroppedOnItself() throws {
        let folder = try makeDir("stuff", in: left)
        XCTAssertEqual(DropResolver.effect(sources: [folder], destination: folder), .rejected)
    }

    func testRejectsAFolderDroppedIntoItsOwnSubfolder() throws {
        let folder = try makeDir("stuff", in: left)
        let inner = try makeDir("inner", in: folder)
        XCTAssertEqual(DropResolver.effect(sources: [folder], destination: inner), .rejected)
    }

    func testRejectsADestinationThatIsNotAFolder() throws {
        let source = try makeFile("a.txt", in: left)
        let target = try makeFile("b.txt", in: right)
        XCTAssertEqual(DropResolver.effect(sources: [source], destination: target), .rejected)
    }

    func testRejectsAnEmptyDrag() {
        XCTAssertEqual(DropResolver.effect(sources: [], destination: right), .rejected)
    }

    /// A mixed drag is accepted for the items that can move; `FileOperations`
    /// reports the rest per item rather than refusing the whole drop.
    func testOneUsableItemIsEnough() throws {
        let usable = try makeFile("a.txt", in: left)
        let alreadyThere = try makeFile("b.txt", in: right)
        XCTAssertEqual(
            DropResolver.effect(sources: [alreadyThere, usable], destination: right),
            .move
        )
    }

    // MARK: - Effect mapping

    func testEffectMapsToTransferKind() {
        XCTAssertEqual(DropEffect.copy.kind, .copy)
        XCTAssertEqual(DropEffect.move.kind, .move)
        XCTAssertNil(DropEffect.rejected.kind)
    }
}
