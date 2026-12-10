import XCTest
@testable import DuoCore

/// Redirects Trash into the test sandbox so running the suite never touches the
/// real `~/.Trash`.
final class SandboxedFileManager: FileManager {
    let trashDirectory: URL

    init(trashDirectory: URL) {
        self.trashDirectory = trashDirectory
        super.init()
        try? super.createDirectory(at: trashDirectory, withIntermediateDirectories: true)
    }

    override func trashItem(
        at url: URL,
        resultingItemURL outResultingURL: AutoreleasingUnsafeMutablePointer<NSURL?>?
    ) throws {
        let target = FileOperations.uniqueURL(
            for: url.lastPathComponent,
            in: trashDirectory,
            fileManager: self
        )
        try moveItem(at: url, to: target)
        outResultingURL?.pointee = target as NSURL
    }
}

final class FileOperationsTests: XCTestCase {

    private var root: URL!
    private var left: URL!
    private var right: URL!
    private var trash: URL!
    private var fm: SandboxedFileManager!
    private var ops: FileOperations!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DuoCommanderTests-\(UUID().uuidString)")
        left = root.appendingPathComponent("left")
        right = root.appendingPathComponent("right")
        trash = root.appendingPathComponent("trash")
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)
        fm = SandboxedFileManager(trashDirectory: trash)
        ops = FileOperations(fileManager: fm)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixtures

    @discardableResult
    private func makeFile(_ name: String, in dir: URL, contents: String = "x") throws -> URL {
        let url = dir.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @discardableResult
    private func makeDir(_ name: String, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func read(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    // MARK: - uniqueURL

    func testUniqueURLAppendsCounterBeforeExtension() throws {
        try makeFile("notes.md", in: left)
        let first = FileOperations.uniqueURL(for: "notes.md", in: left)
        XCTAssertEqual(first.lastPathComponent, "notes 2.md")

        try makeFile("notes 2.md", in: left)
        let second = FileOperations.uniqueURL(for: "notes.md", in: left)
        XCTAssertEqual(second.lastPathComponent, "notes 3.md")
    }

    func testUniqueURLHandlesNamesWithoutExtension() throws {
        try makeFile("README", in: left)
        let url = FileOperations.uniqueURL(for: "README", in: left)
        XCTAssertEqual(url.lastPathComponent, "README 2")
    }

    func testUniqueURLLeavesFreeNameAlone() {
        let url = FileOperations.uniqueURL(for: "fresh.txt", in: left)
        XCTAssertEqual(url.lastPathComponent, "fresh.txt")
    }

    func testUniqueURLTreatsDotfileAsExtensionless() throws {
        try makeFile(".bashrc", in: left)
        let url = FileOperations.uniqueURL(for: ".bashrc", in: left)
        XCTAssertEqual(url.lastPathComponent, ".bashrc 2")
    }

    // MARK: - Containment guard

    func testIsSameOrDescendant() throws {
        let parent = try makeDir("project", in: left)
        let child = try makeDir("nested", in: parent)
        XCTAssertTrue(FileOperations.isSameOrDescendant(child, of: parent))
        XCTAssertTrue(FileOperations.isSameOrDescendant(parent, of: parent))
        XCTAssertFalse(FileOperations.isSameOrDescendant(parent, of: child))
        XCTAssertFalse(FileOperations.isSameOrDescendant(right, of: parent))
    }

    func testCopyIntoOwnSubdirectoryIsRejected() throws {
        let parent = try makeDir("project", in: left)
        let child = try makeDir("nested", in: parent)

        let report = ops.copy([parent], to: child, policy: .skip)

        XCTAssertEqual(report.failures.count, 1)
        XCTAssertTrue(report.succeeded.isEmpty)
        // The nested folder must not have gained a copy of its own ancestor.
        XCTAssertFalse(fm.fileExists(atPath: child.appendingPathComponent("project").path))
    }

    func testMoveIntoItselfIsRejected() throws {
        let folder = try makeDir("project", in: left)
        let report = ops.move([folder], to: folder, policy: .skip)
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertTrue(fm.fileExists(atPath: folder.path))
    }

    func testTransferToSameDirectoryIsSkippedNotDestroyed() throws {
        let file = try makeFile("a.txt", in: left, contents: "keep")
        let report = ops.move([file], to: left, policy: .overwrite)
        XCTAssertEqual(report.skipped, [file])
        XCTAssertTrue(report.failures.isEmpty)
        XCTAssertEqual(try read(file), "keep")
    }

    // MARK: - Collision detection

    func testCollisionsFindsOnlyClashingNames() throws {
        let a = try makeFile("same.txt", in: left)
        let b = try makeFile("unique.txt", in: left)
        try makeFile("same.txt", in: right)

        let clashes = ops.collisions(for: [a, b], in: right)
        XCTAssertEqual(clashes, [a])
    }

    func testCollisionsIgnoresItemAlreadyInDestination() throws {
        let a = try makeFile("a.txt", in: left)
        XCTAssertTrue(ops.collisions(for: [a], in: left).isEmpty)
    }

    // MARK: - Collision policies

    func testSkipPolicyLeavesDestinationUntouched() throws {
        let source = try makeFile("doc.txt", in: left, contents: "new")
        try makeFile("doc.txt", in: right, contents: "old")

        let report = ops.copy([source], to: right, policy: .skip)

        XCTAssertEqual(report.skipped, [source])
        XCTAssertEqual(try read(right.appendingPathComponent("doc.txt")), "old")
    }

    func testAutoRenamePolicyKeepsBothFiles() throws {
        let source = try makeFile("doc.txt", in: left, contents: "new")
        try makeFile("doc.txt", in: right, contents: "old")

        let report = ops.copy([source], to: right, policy: .autoRename)

        XCTAssertEqual(report.failures.count, 0)
        XCTAssertEqual(try read(right.appendingPathComponent("doc.txt")), "old")
        XCTAssertEqual(try read(right.appendingPathComponent("doc 2.txt")), "new")
    }

    func testOverwritePolicyTrashesOldFileInsteadOfDeletingIt() throws {
        let source = try makeFile("doc.txt", in: left, contents: "new")
        try makeFile("doc.txt", in: right, contents: "old")

        let report = ops.copy([source], to: right, policy: .overwrite)

        XCTAssertEqual(report.failures.count, 0)
        XCTAssertEqual(try read(right.appendingPathComponent("doc.txt")), "new")
        // The replaced file is recoverable, not gone.
        XCTAssertEqual(try read(trash.appendingPathComponent("doc.txt")), "old")
    }

    // MARK: - Partial failure

    func testOneBadSourceDoesNotAbortTheRest() throws {
        let good = try makeFile("good.txt", in: left, contents: "good")
        let missing = left.appendingPathComponent("ghost.txt")
        let alsoGood = try makeFile("also.txt", in: left, contents: "also")

        let report = ops.copy([good, missing, alsoGood], to: right, policy: .skip)

        XCTAssertEqual(report.succeeded.count, 2)
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertEqual(report.failures.first?.url, missing)
        XCTAssertTrue(fm.fileExists(atPath: right.appendingPathComponent("good.txt").path))
        XCTAssertTrue(fm.fileExists(atPath: right.appendingPathComponent("also.txt").path))
    }

    func testTransferToNonDirectoryDestinationFailsEveryItem() throws {
        let source = try makeFile("a.txt", in: left)
        let notADirectory = try makeFile("file.txt", in: right)

        let report = ops.copy([source], to: notADirectory, policy: .skip)

        XCTAssertEqual(report.failures.count, 1)
        XCTAssertTrue(report.succeeded.isEmpty)
    }

    // MARK: - Move semantics

    func testMoveRemovesSourceAndCreatesTarget() throws {
        let source = try makeFile("a.txt", in: left, contents: "payload")

        let report = ops.move([source], to: right, policy: .skip)

        XCTAssertEqual(report.succeeded.count, 1)
        XCTAssertFalse(fm.fileExists(atPath: source.path))
        XCTAssertEqual(try read(right.appendingPathComponent("a.txt")), "payload")
    }

    func testCopyDirectoryRecursively() throws {
        let folder = try makeDir("project", in: left)
        try makeFile("inner.txt", in: folder, contents: "deep")

        let report = ops.copy([folder], to: right, policy: .skip)

        XCTAssertEqual(report.succeeded.count, 1)
        XCTAssertEqual(
            try read(right.appendingPathComponent("project/inner.txt")),
            "deep"
        )
    }

    // MARK: - Trash

    func testTrashMovesItemsOutOfTheTree() throws {
        let file = try makeFile("gone.txt", in: left, contents: "bye")

        let report = ops.trash([file])

        XCTAssertEqual(report.succeeded, [file])
        XCTAssertFalse(fm.fileExists(atPath: file.path))
        XCTAssertEqual(try read(trash.appendingPathComponent("gone.txt")), "bye")
    }

    func testTrashReportsMissingItemAsFailure() {
        let report = ops.trash([left.appendingPathComponent("nope.txt")])
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertTrue(report.succeeded.isEmpty)
    }

    // MARK: - Name validation

    func testValidateRejectsDangerousNames() {
        XCTAssertNil(FileOperations.validate(name: ""))
        XCTAssertNil(FileOperations.validate(name: "."))
        XCTAssertNil(FileOperations.validate(name: ".."))
        XCTAssertNil(FileOperations.validate(name: "a/b"))
        XCTAssertNil(FileOperations.validate(name: "../escape"))
        XCTAssertEqual(FileOperations.validate(name: "ok name.txt"), "ok name.txt")
        XCTAssertEqual(FileOperations.validate(name: "한글 폴더"), "한글 폴더")
    }

    // MARK: - Create / rename

    func testCreateDirectory() throws {
        let created = try ops.createDirectory(named: "  새 폴더  ", in: left)
        XCTAssertEqual(created.lastPathComponent, "새 폴더")
        XCTAssertTrue(fm.fileExists(atPath: created.path))
    }

    func testCreateDirectoryRejectsDuplicate() throws {
        try ops.createDirectory(named: "dup", in: left)
        XCTAssertThrowsError(try ops.createDirectory(named: "dup", in: left)) { error in
            XCTAssertEqual(error as? OperationError, .alreadyExists("dup"))
        }
    }

    func testCreateDirectoryRejectsTraversal() {
        XCTAssertThrowsError(try ops.createDirectory(named: "../escape", in: left)) { error in
            XCTAssertEqual(error as? OperationError, .invalidName("../escape"))
        }
    }

    func testRenameFile() throws {
        let file = try makeFile("before.txt", in: left, contents: "same")
        let renamed = try ops.rename(file, to: "after.txt")

        XCTAssertEqual(renamed.lastPathComponent, "after.txt")
        XCTAssertFalse(fm.fileExists(atPath: file.path))
        XCTAssertEqual(try read(renamed), "same")
    }

    func testRenameRejectsExistingName() throws {
        let file = try makeFile("a.txt", in: left)
        try makeFile("b.txt", in: left)
        XCTAssertThrowsError(try ops.rename(file, to: "b.txt")) { error in
            XCTAssertEqual(error as? OperationError, .alreadyExists("b.txt"))
        }
    }

    func testRenameToSameNameIsNoOp() throws {
        let file = try makeFile("a.txt", in: left, contents: "keep")
        let result = try ops.rename(file, to: "a.txt")
        XCTAssertEqual(result, file)
        XCTAssertEqual(try read(file), "keep")
    }

    func testCaseOnlyRenameSucceeds() throws {
        let file = try makeFile("notes.txt", in: left, contents: "keep")
        let renamed = try ops.rename(file, to: "Notes.txt")
        XCTAssertEqual(renamed.lastPathComponent, "Notes.txt")
        XCTAssertEqual(try read(renamed), "keep")
    }
}

final class DuplicateTests: XCTestCase {

    private var root: URL!
    private var ops: FileOperations!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DuoDuplicate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ops = FileOperations()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ name: String, _ contents: String = "x") throws -> URL {
        let url = root.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testDuplicateSitsBesideTheOriginalUnderAFreeName() throws {
        let original = try file("notes.md", "hello")
        let report = ops.duplicate([original])

        XCTAssertEqual(report.failures.count, 0)
        XCTAssertEqual(report.succeeded.count, 1)
        XCTAssertEqual(report.succeeded[0].lastPathComponent, "notes 2.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path), "original survives")
        XCTAssertEqual(try String(contentsOf: report.succeeded[0], encoding: .utf8), "hello")
    }

    func testDuplicatingTwiceKeepsCounting() throws {
        let original = try file("notes.md")
        _ = ops.duplicate([original])
        let second = ops.duplicate([original])
        XCTAssertEqual(second.succeeded.first?.lastPathComponent, "notes 3.md")
    }

    func testDuplicateCopiesAWholeFolder() throws {
        let folder = root.appendingPathComponent("tree")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("inner"),
            withIntermediateDirectories: true
        )
        try "deep".write(
            to: folder.appendingPathComponent("inner/file.txt"),
            atomically: true,
            encoding: .utf8
        )

        let report = ops.duplicate([folder])
        let copy = try XCTUnwrap(report.succeeded.first)
        XCTAssertEqual(copy.lastPathComponent, "tree 2")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: copy.appendingPathComponent("inner/file.txt").path)
        )
    }

    func testDuplicateReportsAMissingSourceWithoutStoppingTheRest() throws {
        let good = try file("good.txt")
        let ghost = root.appendingPathComponent("ghost.txt")

        let report = ops.duplicate([ghost, good])
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertEqual(report.failures[0].url, ghost)
        XCTAssertEqual(report.succeeded.count, 1)
    }

    /// Duplicate must not be confused with a transfer into the same folder,
    /// which is defined as a no-op — dropping a selection back where it came
    /// from must never start cloning files.
    func testTransferIntoTheSameFolderIsStillANoOp() throws {
        let original = try file("stay.txt")
        let report = ops.transfer([original], to: root, kind: .copy, policy: .autoRename)
        XCTAssertEqual(report.skipped, [original])
        XCTAssertTrue(report.succeeded.isEmpty)
    }
}
