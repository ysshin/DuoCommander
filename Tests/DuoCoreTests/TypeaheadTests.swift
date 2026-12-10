import XCTest
@testable import DuoCore

final class TypeaheadTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        t0.addingTimeInterval(seconds)
    }

    func testFirstKeystrokeStartsAPrefix() {
        var typeahead = Typeahead()
        XCTAssertEqual(typeahead.append("c", now: t0), .search("c"))
        XCTAssertEqual(typeahead.buffer, "c")
        XCTAssertTrue(typeahead.isActive)
    }

    func testConsecutiveKeystrokesBuildAPrefix() {
        var typeahead = Typeahead()
        _ = typeahead.append("s", now: at(0))
        _ = typeahead.append("r", now: at(0.2))
        XCTAssertEqual(typeahead.append("c", now: at(0.4)), .search("src"))
    }

    func testPrefixExpiresAfterTheTimeout() {
        var typeahead = Typeahead()
        _ = typeahead.append("s", now: at(0))
        // Past the timeout the next key starts over rather than extending.
        XCTAssertEqual(
            typeahead.append("r", now: at(Typeahead.timeout + 0.1)),
            .search("r")
        )
        XCTAssertEqual(typeahead.buffer, "r")
    }

    func testRepeatingTheSameLetterCyclesInsteadOfBuilding() {
        var typeahead = Typeahead()
        XCTAssertEqual(typeahead.append("a", now: at(0)), .search("a"))
        XCTAssertEqual(typeahead.append("a", now: at(0.2)), .cycle("a"))
        XCTAssertEqual(typeahead.append("a", now: at(0.4)), .cycle("a"))
        XCTAssertEqual(typeahead.buffer, "a", "the buffer must not grow to \"aaa\"")
    }

    func testDoubledLetterInsideALongerPrefixStillBuilds() {
        var typeahead = Typeahead()
        _ = typeahead.append("b", now: at(0))
        _ = typeahead.append("o", now: at(0.1))
        // "boo" is a real prefix, so this is not a cycle.
        XCTAssertEqual(typeahead.append("o", now: at(0.2)), .search("boo"))
    }

    func testClearResetsEverything() {
        var typeahead = Typeahead()
        _ = typeahead.append("a", now: t0)
        typeahead.clear()
        XCTAssertFalse(typeahead.isActive)
        XCTAssertEqual(typeahead.buffer, "")
        // After clearing, the next key starts a fresh prefix even immediately.
        XCTAssertEqual(typeahead.append("b", now: at(0.01)), .search("b"))
    }

    func testExpireIfNeededDropsAStalePrefix() {
        var typeahead = Typeahead()
        _ = typeahead.append("a", now: at(0))
        typeahead.expireIfNeeded(now: at(0.5))
        XCTAssertTrue(typeahead.isActive)
        typeahead.expireIfNeeded(now: at(Typeahead.timeout + 0.1))
        XCTAssertFalse(typeahead.isActive)
    }

    // MARK: - Which keys count as typing

    func testLettersDigitsAndFilenamePunctuationAreTypeable() {
        for character in Array("abzAZ09.-_()[]~") {
            XCTAssertTrue(
                Typeahead.isTypeable(character, hasPrefix: false),
                "\(character) should be typeable"
            )
        }
    }

    func testSpaceOnlyCountsOnceAPrefixExists() {
        // On its own, Space is free to be a command key.
        XCTAssertFalse(Typeahead.isTypeable(" ", hasPrefix: false))
        // Inside a prefix it is part of a filename.
        XCTAssertTrue(Typeahead.isTypeable(" ", hasPrefix: true))
    }

    func testControlCharactersAreNotTypeable() {
        XCTAssertFalse(Typeahead.isTypeable("\t", hasPrefix: true))
        XCTAssertFalse(Typeahead.isTypeable("\n", hasPrefix: true))
        XCTAssertFalse(Typeahead.isTypeable("\u{7F}", hasPrefix: true))
    }

    func testKoreanJamoIsNotTypeable() {
        // IME jamo cannot be prefix-matched against a composed filename, so it
        // falls through to the keymap rather than silently doing nothing.
        XCTAssertFalse(Typeahead.isTypeable("ㅊ", hasPrefix: false))
        XCTAssertFalse(Typeahead.isTypeable("한", hasPrefix: true))
    }
}

final class TypeToSelectMatchingTests: XCTestCase {

    private let tree = FakeTree(layout: [
        "/work": [
            "docs/", "src/", "assets/",
            "app.swift", "Apple.txt", "banana.txt", "config.json", "café.txt",
        ],
        "/": ["work/"],
    ])

    /// Sorted rows in /work:
    /// 0 ".."  1 "assets"  2 "docs"  3 "src"
    /// 4 "app.swift"  5 "Apple.txt"  6 "banana.txt"  7 "café.txt"  8 "config.json"
    /// A fresh pane starts on row 1, not on `..`.
    private func pane() -> PaneState {
        PaneState(directory: URL(fileURLWithPath: "/work"), reader: tree)
    }

    func testPrefixJumpsToTheFirstMatch() {
        var state = pane()
        XCTAssertTrue(state.selectMatch(prefix: "b"))
        XCTAssertEqual(state.currentItem?.name, "banana.txt")
        XCTAssertEqual(state.selectionCount, 1, "type-to-select picks exactly one row")
    }

    func testMatchingIsCaseInsensitive() {
        var state = pane()
        XCTAssertTrue(state.selectMatch(prefix: "APP"))
        XCTAssertEqual(state.currentItem?.name, "app.swift")
    }

    func testMatchingIgnoresDiacritics() {
        var state = pane()
        XCTAssertTrue(state.selectMatch(prefix: "cafe"))
        XCTAssertEqual(state.currentItem?.name, "café.txt")
    }

    func testLongerPrefixNarrowsTheMatch() {
        var state = pane()
        XCTAssertTrue(state.selectMatch(prefix: "c"))
        XCTAssertEqual(state.currentItem?.name, "café.txt")
        XCTAssertTrue(state.selectMatch(prefix: "con"))
        XCTAssertEqual(state.currentItem?.name, "config.json")
    }

    func testFoldersAreMatchedToo() {
        var state = pane()
        XCTAssertTrue(state.selectMatch(prefix: "d"))
        XCTAssertEqual(state.currentItem?.name, "docs")
    }

    func testMatchIsAnchoredToTheStartOfTheName() {
        var state = pane()
        // "nana" appears inside banana.txt but not at the start.
        XCTAssertFalse(state.selectMatch(prefix: "nana"))
    }

    func testNoMatchLeavesTheSelectionAlone() {
        var state = pane()
        state.selectOnly(at: 6)
        XCTAssertFalse(state.selectMatch(prefix: "zzz"))
        XCTAssertEqual(state.currentItem?.name, "banana.txt", "a dead end must not move the cursor")
        XCTAssertEqual(state.selectionCount, 1)
    }

    func testParentRowIsNeverMatched() {
        var state = pane()
        let before = state.currentItem?.name
        // ".." starts with "." and would otherwise be the first match.
        XCTAssertFalse(state.selectMatch(prefix: ".."))
        XCTAssertEqual(state.currentItem?.name, before, "a dead end must not move the cursor")
    }

    func testCyclingWalksThroughEveryMatchThenWraps() {
        var state = pane()
        // Three rows start with "a": assets, app.swift, Apple.txt.
        XCTAssertTrue(state.selectMatch(prefix: "a"))
        XCTAssertEqual(state.currentItem?.name, "assets")

        XCTAssertTrue(state.selectMatch(prefix: "a", startingAfter: state.cursor))
        XCTAssertEqual(state.currentItem?.name, "app.swift")

        XCTAssertTrue(state.selectMatch(prefix: "a", startingAfter: state.cursor))
        XCTAssertEqual(state.currentItem?.name, "Apple.txt")

        // Wraps back to the first match rather than dead-ending.
        XCTAssertTrue(state.selectMatch(prefix: "a", startingAfter: state.cursor))
        XCTAssertEqual(state.currentItem?.name, "assets")
    }

    func testCyclingWithASingleMatchStaysPut() {
        var state = pane()
        XCTAssertTrue(state.selectMatch(prefix: "b"))
        XCTAssertTrue(state.selectMatch(prefix: "b", startingAfter: state.cursor))
        XCTAssertEqual(state.currentItem?.name, "banana.txt")
    }

    func testEmptyPrefixMatchesNothing() {
        var state = pane()
        XCTAssertNil(state.indexMatching(prefix: ""))
    }

    func testMatchingOnAnEmptyListIsSafe() {
        var state = PaneState(directory: URL(fileURLWithPath: "/nope"), reader: tree)
        XCTAssertFalse(state.selectMatch(prefix: "a"))
        XCTAssertNil(state.indexMatching(prefix: "a", startingAfter: 0))
    }
}

final class CommandKeyLayoutTests: XCTestCase {

    func testBareLettersAreUnboundSoTypingCanSearch() {
        for letter in Array("abcdefghijklmnopqrstuvwxyz") {
            let chord = KeyChord(.character(letter))
            XCTAssertNil(
                Keymap.default.action(for: chord),
                "bare '\(letter)' must stay free for type-to-select"
            )
        }
    }

    func testCommandsLiveOnControl() {
        let expected: [(Character, Action)] = [
            ("c", .copyToOtherPane),
            ("e", .edit),
            ("m", .moveToOtherPane),
            ("r", .rename),
            ("n", .newFolder),
            ("d", .trash),
            ("v", .view),
            ("h", .toggleHidden),
            ("o", .openInFinder),
            ("s", .syncPanes),
            ("f", .findInFolder),
        ]
        for (letter, action) in expected {
            XCTAssertEqual(
                Keymap.default.action(for: KeyChord(.character(letter), .control)),
                action,
                "⌃\(letter.uppercased())"
            )
        }
    }

    func testControlIsWhatGetsLabelled() {
        XCTAssertEqual(
            Keymap.default.primaryChord(for: .copyToOtherPane)?.displaySymbol,
            "⌃C"
        )
        XCTAssertEqual(Keymap.default.primaryChord(for: .edit)?.displaySymbol, "⌃E")
        XCTAssertEqual(Keymap.default.primaryChord(for: .trash)?.displaySymbol, "⌃D")
    }

    func testNavigationKeysStayBare() {
        XCTAssertEqual(Keymap.default.action(for: KeyChord(.tab)), .switchPane)
        XCTAssertEqual(Keymap.default.action(for: KeyChord(.up)), .cursorUp)
        XCTAssertEqual(Keymap.default.action(for: KeyChord(.enter)), .openItem)
        XCTAssertEqual(Keymap.default.action(for: KeyChord(.escape)), .collapseSelection)
    }

    /// A key labelled "delete" deletes. Going up a level stays on ← and ⌘↑, so
    /// nothing is lost by taking ⌫ off it.
    func testDeleteKeysTrash() {
        XCTAssertEqual(Keymap.default.action(for: KeyChord(.backspace)), .trash)
        XCTAssertEqual(Keymap.default.action(for: KeyChord(.forwardDelete)), .trash)
        XCTAssertEqual(Keymap.default.action(for: KeyChord(.backspace, .command)), .trash)
    }

    func testGoParentKeepsItsArrowAndCommandKeys() {
        XCTAssertEqual(Keymap.default.action(for: KeyChord(.left)), .goParent)
        XCTAssertEqual(Keymap.default.action(for: KeyChord(.up, .command)), .goParent)
    }

    /// Space previews, as it does in Finder.
    ///
    /// It can do that *and* still extend a search prefix because the two never
    /// want it at the same time: `Typeahead.isTypeable` only claims Space once
    /// a prefix exists, and `KeyRouter` gives it to the prefix in that case.
    /// The binding is what Space does the rest of the time.
    func testSpacePreviewsAndStillBelongsToAnOpenSearchPrefix() {
        XCTAssertEqual(Keymap.default.action(for: KeyChord(.space)), .quickLook)
        XCTAssertFalse(Typeahead.isTypeable(" ", hasPrefix: false))
        XCTAssertTrue(Typeahead.isTypeable(" ", hasPrefix: true))
    }

    func testControlDoesNotCollideWithMacOSSystemShortcuts() {
        // ⌃Space switches input source and ⌃arrows drive Mission Control;
        // binding either would fight the OS.
        XCTAssertNil(Keymap.default.action(for: KeyChord(.space, .control)))
        for key in [KeyChord.Key.up, .down, .left, .right] {
            XCTAssertNil(Keymap.default.action(for: KeyChord(key, .control)))
        }
    }

    func testUserCanStillBindABareLetterToOverrideTypeToSelect() {
        var map = Keymap.default
        let warnings = map.apply(rawBindings: ["c": "copyToOtherPane"])
        XCTAssertTrue(warnings.isEmpty)
        XCTAssertEqual(map.action(for: KeyChord(.character("c"))), .copyToOtherPane)
    }
}

final class TerminalCommandTests: XCTestCase {

    func testControlTOpensATerminal() {
        XCTAssertEqual(
            Keymap.default.action(for: KeyChord(.character("t"), .control)),
            .openTerminal
        )
        XCTAssertEqual(
            Keymap.default.primaryChord(for: .openTerminal)?.displaySymbol,
            "⌃T"
        )
    }

    func testDefaultTerminalIsITerm2AddressedByBundleID() {
        // The app ships as "iTerm.app" but calls itself iTerm2, so `-a iTerm2`
        // would fail to resolve; the bundle id is stable either way.
        XCTAssertEqual(ExternalCommand.defaultTerminal.command, "open")
        XCTAssertEqual(
            ExternalCommand.defaultTerminal.args,
            ["-b", "com.googlecode.iterm2", "{dir}"]
        )
    }

    func testTerminalOpensThePaneDirectoryNotTheSelectedFile() {
        let context = CommandContext(
            file: URL(fileURLWithPath: "/work/notes.md"),
            files: [URL(fileURLWithPath: "/work/notes.md")],
            directory: URL(fileURLWithPath: "/work"),
            otherDirectory: URL(fileURLWithPath: "/other")
        )
        XCTAssertEqual(
            ExternalCommand.defaultTerminal.expandedArgs(in: context),
            ["-b", "com.googlecode.iterm2", "/work"]
        )
    }

    func testTerminalNeedsNoSelectionToLaunch() {
        // ⌃T must work in an empty folder, so it must not be gated on a file.
        XCTAssertFalse(ExternalCommand.defaultTerminal.requiresFile)
    }

    func testTerminalIsConfigurable() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DuoTerm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("config.json")
        try #"""
        { "terminal": { "command": "open", "args": ["-a", "Ghostty", "{dir}"] } }
        """#.write(to: url, atomically: true, encoding: .utf8)

        let result = ConfigurationStore(fileURL: url).load()
        XCTAssertEqual(result.configuration.terminal.args, ["-a", "Ghostty", "{dir}"])
        XCTAssertTrue(result.warnings.isEmpty)
        // Other commands keep their defaults.
        XCTAssertEqual(result.configuration.editor, .defaultEditor)
    }
}
