import XCTest
@testable import DuoCore

final class KeyChordTests: XCTestCase {

    func testParsesFunctionKeys() {
        XCTAssertEqual(KeyChord(parsing: "f5"), KeyChord(.function(5)))
        XCTAssertEqual(KeyChord(parsing: "F12"), KeyChord(.function(12)))
        XCTAssertNil(KeyChord(parsing: "f99"))
    }

    func testParsesNamedKeys() {
        XCTAssertEqual(KeyChord(parsing: "tab"), KeyChord(.tab))
        XCTAssertEqual(KeyChord(parsing: "return"), KeyChord(.enter))
        XCTAssertEqual(KeyChord(parsing: "enter"), KeyChord(.enter))
        XCTAssertEqual(KeyChord(parsing: "pgdn"), KeyChord(.pageDown))
        XCTAssertEqual(KeyChord(parsing: "backspace"), KeyChord(.backspace))
    }

    func testParsesModifiers() {
        XCTAssertEqual(
            KeyChord(parsing: "cmd+shift+n"),
            KeyChord(.character("n"), [.command, .shift])
        )
        XCTAssertEqual(
            KeyChord(parsing: "ctrl+alt+x"),
            KeyChord(.character("x"), [.control, .option])
        )
        // Aliases and symbols resolve to the same chord.
        XCTAssertEqual(KeyChord(parsing: "command+a"), KeyChord(parsing: "⌘+a"))
        XCTAssertEqual(KeyChord(parsing: "option+a"), KeyChord(parsing: "alt+a"))
    }

    func testCaseIsNormalized() {
        XCTAssertEqual(KeyChord(parsing: "CMD+A"), KeyChord(parsing: "cmd+a"))
    }

    func testParsesPunctuationKeys() {
        XCTAssertEqual(
            KeyChord(parsing: "cmd+shift+period"),
            KeyChord(.character("."), [.command, .shift])
        )
        // A trailing separator is treated as the key, not a delimiter.
        XCTAssertEqual(KeyChord(parsing: "cmd+-"), KeyChord(.character("-"), .command))
    }

    func testRejectsUnknownTokens() {
        XCTAssertNil(KeyChord(parsing: ""))
        XCTAssertNil(KeyChord(parsing: "hyper+a"))
        XCTAssertNil(KeyChord(parsing: "cmd+nope"))
    }

    func testDescriptionRoundTrips() {
        for raw in ["f5", "cmd+shift+n", "ctrl+alt+x", "tab", "cmd+up", "cmd+shift+period"] {
            let chord = KeyChord(parsing: raw)
            XCTAssertNotNil(chord, raw)
            XCTAssertEqual(KeyChord(parsing: chord!.description), chord, raw)
        }
    }

    func testDisplaySymbol() {
        XCTAssertEqual(KeyChord(parsing: "f5")?.displaySymbol, "F5")
        XCTAssertEqual(KeyChord(parsing: "cmd+shift+n")?.displaySymbol, "⇧⌘N")
        XCTAssertEqual(KeyChord(parsing: "cmd+backspace")?.displaySymbol, "⌘⌫")
    }
}

final class KeymapTests: XCTestCase {

    func testDefaultsCoverTheCoreFunctionKeys() {
        let map = Keymap.default
        XCTAssertEqual(map.action(for: KeyChord(.function(2))), .rename)
        XCTAssertEqual(map.action(for: KeyChord(.function(3))), .edit)
        XCTAssertEqual(map.action(for: KeyChord(.function(5))), .copyToOtherPane)
        XCTAssertEqual(map.action(for: KeyChord(.tab)), .switchPane)
    }

    func testEveryDefaultChordParses() {
        // Guards against a typo in the default table silently dropping a binding.
        XCTAssertFalse(Keymap.default.bindings.isEmpty)
        for (chord, _) in Keymap.default.bindings {
            XCTAssertEqual(KeyChord(parsing: chord.description), chord)
        }
    }

    func testApplyOverridesSingleBindingAndLeavesRest() {
        var map = Keymap.default
        let warnings = map.apply(rawBindings: ["f5": "moveToOtherPane"])

        XCTAssertTrue(warnings.isEmpty)
        XCTAssertEqual(map.action(for: KeyChord(.function(5))), .moveToOtherPane)
        // Untouched defaults survive.
        XCTAssertEqual(map.action(for: KeyChord(.function(2))), .rename)
    }

    func testApplyCanUnbind() {
        var map = Keymap.default
        let warnings = map.apply(rawBindings: ["tab": Keymap.unboundToken])
        XCTAssertTrue(warnings.isEmpty)
        XCTAssertNil(map.action(for: KeyChord(.tab)))
    }

    func testApplyReportsUnknownKeyAndAction() {
        var map = Keymap.default
        let warnings = map.apply(rawBindings: [
            "hyper+q": "rename",
            "f12": "selfDestruct",
        ])
        XCTAssertEqual(warnings.count, 2)
        // F12 has no default binding, so a rejected entry leaves it unbound
        // rather than silently binding something else.
        XCTAssertNil(map.action(for: KeyChord(.function(12))))
    }

    func testPrimaryChordPrefersControlOverAliasesAndFunctionKeys() {
        // copyToOtherPane is bound to ⌃C, F5 and ⇧⌘C. The label must be the
        // house style, not an alias and not the interceptable function key.
        XCTAssertEqual(
            Keymap.default.primaryChord(for: .copyToOtherPane),
            KeyChord(.character("c"), .control)
        )
        XCTAssertEqual(
            Keymap.default.primaryChord(for: .edit),
            KeyChord(.character("e"), .control)
        )
        XCTAssertEqual(
            Keymap.default.primaryChord(for: .trash),
            KeyChord(.character("d"), .control)
        )
    }

    func testPrimaryChordPrefersABareLetterWhenTheUserBindsOne() {
        var map = Keymap.default
        _ = map.apply(rawBindings: ["c": "copyToOtherPane"])
        XCTAssertEqual(map.primaryChord(for: .copyToOtherPane), KeyChord(.character("c")))
    }

    func testPrimaryChordFallsBackToModifierComboBeforeFunctionKey() {
        // refresh has no ⌃ binding, so the label is its ⌘ combination rather
        // than a function key.
        let chord = Keymap.default.primaryChord(for: .refresh)
        XCTAssertNotNil(chord)
        XCTAssertFalse(chord!.isFunctionKey)
        XCTAssertTrue(chord!.modifiers.contains(.command))
    }

    func testFindIsBoundToBothTheHouseStyleAndTheUniversalKey() {
        let map = Keymap.default
        XCTAssertEqual(map.action(for: KeyChord(.character("f"), .control)), .findInFolder)
        XCTAssertEqual(map.action(for: KeyChord(.character("f"), .command)), .findInFolder)
        XCTAssertEqual(
            map.primaryChord(for: .findInFolder),
            KeyChord(.character("f"), .control)
        )
    }

    /// ⌘+ on a US keyboard is physically ⇧⌘=, so both have to work — and the
    /// one that used to be a syncPanes alias must now zoom.
    func testZoomIsBoundOnBothSpellingsOfPlus() {
        let map = Keymap.default
        XCTAssertEqual(map.action(for: KeyChord(.character("="), .command)), .zoomIn)
        XCTAssertEqual(map.action(for: KeyChord(.character("="), [.command, .shift])), .zoomIn)
        XCTAssertEqual(map.action(for: KeyChord(.character("-"), .command)), .zoomOut)
        XCTAssertEqual(map.action(for: KeyChord(.character("0"), .command)), .zoomReset)
    }

    func testCompareIsBoundAndLabelledWithItsControlChord() {
        let map = Keymap.default
        XCTAssertEqual(map.action(for: KeyChord(.character("="), .control)), .compare)
        XCTAssertEqual(map.action(for: KeyChord(.function(9))), .compare)
        XCTAssertEqual(
            map.primaryChord(for: .compare),
            KeyChord(.character("="), .control),
            "the status bar must show ⌃=, not the interceptable F9"
        )
    }

    /// One sync, one direction, one key: the focused pane follows the other.
    func testSyncIsASingleActionOnControlS() {
        let map = Keymap.default
        XCTAssertEqual(map.action(for: KeyChord(.character("s"), .control)), .syncPanes)
        XCTAssertEqual(map.primaryChord(for: .syncPanes), KeyChord(.character("s"), .control))
        // The keys the two-direction version used are free again.
        XCTAssertNil(map.action(for: KeyChord(.character("g"), .control)))
        XCTAssertNil(map.action(for: KeyChord(.character("`"), .control)))
    }

    /// Two actions on one chord is a silent loss: the table is a dictionary, so
    /// the second entry wins and the first action becomes unreachable.
    func testNoDefaultChordIsBoundTwice() {
        var seen: [KeyChord: Action] = [:]
        for (chord, action) in Keymap.default.bindings {
            XCTAssertNil(seen[chord], "\(chord) is bound twice")
            seen[chord] = action
        }
    }

    /// Actions with no default key must be deliberate, not forgotten. These
    /// three are reachable from the right-click menu, which is where someone
    /// looks for them; a key each would spend three chords on operations that
    /// are not in anyone's muscle memory.
    func testEveryActionWithoutADefaultBindingIsDeliberate() {
        let unbound = Set(Action.allCases.filter { Keymap.default.chords(for: $0).isEmpty })
        XCTAssertEqual(unbound, [.duplicate, .compress, .toggleSelectionAtCursor])
    }

    /// Finder's keys for the things Finder also has.
    func testClipboardAndInfoKeysMatchFinder() {
        let map = Keymap.default
        XCTAssertEqual(map.action(for: KeyChord(.character("c"), .command)), .copyToClipboard)
        XCTAssertEqual(map.action(for: KeyChord(.character("v"), .command)), .pasteFromClipboard)
        XCTAssertEqual(map.action(for: KeyChord(.character("i"), .command)), .getInfo)
        XCTAssertEqual(map.action(for: KeyChord(.space)), .quickLook)
    }

    /// ⌘C must stay distinct from ⌃C: one is the clipboard, the other copies
    /// into the other pane, and swapping them would move files by surprise.
    func testClipboardCopyIsNotTheSameActionAsCopyToOtherPane() {
        let map = Keymap.default
        XCTAssertEqual(map.action(for: KeyChord(.character("c"), .control)), .copyToOtherPane)
        XCTAssertNotEqual(
            map.action(for: KeyChord(.character("c"), .command)),
            map.action(for: KeyChord(.character("c"), .control))
        )
    }

    func testDefaultRawBindingsRoundTripToTheSameMap() {
        var rebuilt = Keymap()
        let warnings = rebuilt.apply(rawBindings: Keymap.defaultRawBindings)
        XCTAssertTrue(warnings.isEmpty, "\(warnings)")
        XCTAssertEqual(rebuilt, Keymap.default)
    }
}

final class ExternalCommandTests: XCTestCase {

    private let context = CommandContext(
        file: URL(fileURLWithPath: "/tmp/left/notes.md"),
        files: [
            URL(fileURLWithPath: "/tmp/left/a.txt"),
            URL(fileURLWithPath: "/tmp/left/b.txt"),
        ],
        directory: URL(fileURLWithPath: "/tmp/left"),
        otherDirectory: URL(fileURLWithPath: "/tmp/right")
    )

    func testExpandsSinglePlaceholders() {
        let command = ExternalCommand(command: "code", args: ["-g", "{file}", "{dir}", "{otherDir}", "{name}"])
        XCTAssertEqual(
            command.expandedArgs(in: context),
            ["-g", "/tmp/left/notes.md", "/tmp/left", "/tmp/right", "notes.md"]
        )
    }

    func testFilesPlaceholderSplicesMultipleArguments() {
        let command = ExternalCommand(command: "open", args: ["-a", "Preview", "{files}"])
        XCTAssertEqual(
            command.expandedArgs(in: context),
            ["-a", "Preview", "/tmp/left/a.txt", "/tmp/left/b.txt"]
        )
    }

    func testPlaceholderInsideLargerArgument() {
        let command = ExternalCommand(command: "sh", args: ["--path={file}"])
        XCTAssertEqual(command.expandedArgs(in: context), ["--path=/tmp/left/notes.md"])
    }

    func testRequiresFile() {
        XCTAssertTrue(ExternalCommand.defaultEditor.requiresFile)
        XCTAssertFalse(ExternalCommand(command: "open", args: ["{dir}"]).requiresFile)
    }

    func testMissingFileExpandsToEmptyStringRatherThanCrashing() {
        let empty = CommandContext(
            file: nil,
            files: [],
            directory: URL(fileURLWithPath: "/tmp"),
            otherDirectory: URL(fileURLWithPath: "/tmp")
        )
        // {files} collapses to nothing and {file} to "", so the launch is a
        // no-op instead of a crash. AppState refuses the launch before this.
        XCTAssertEqual(
            ExternalCommand.defaultEditor.expandedArgs(in: empty),
            ["-a", "Sublime Text"]
        )
        XCTAssertEqual(
            ExternalCommand(command: "x", args: ["{file}"]).expandedArgs(in: empty),
            [""]
        )
    }

    func testDefaultEditorOpensSublimeWithEverySelectedFile() {
        let context = CommandContext(
            file: URL(fileURLWithPath: "/tmp/a.txt"),
            files: [URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/b.txt")],
            directory: URL(fileURLWithPath: "/tmp"),
            otherDirectory: URL(fileURLWithPath: "/tmp")
        )
        XCTAssertEqual(
            ExternalCommand.defaultEditor.expandedArgs(in: context),
            ["-a", "Sublime Text", "/tmp/a.txt", "/tmp/b.txt"]
        )
    }
}

final class ConfigurationTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DuoConfigTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func store(_ json: String?) throws -> ConfigurationStore {
        let url = directory.appendingPathComponent("config.json")
        if let json { try json.write(to: url, atomically: true, encoding: .utf8) }
        return ConfigurationStore(fileURL: url)
    }

    func testPartialConfigFallsBackToDefaultsForEverythingElse() throws {
        let result = try store(#"{ "showHidden": true }"#).load()

        XCTAssertTrue(result.configuration.showHidden)
        XCTAssertEqual(result.configuration.editor, .defaultEditor)
        XCTAssertEqual(result.configuration.rightPath, Configuration().rightPath)
        XCTAssertTrue(result.warnings.isEmpty)
    }

    func testConfigKeysMergeOverDefaults() throws {
        let result = try store(#"{ "keys": { "f3": "view", "f9": "newFolder" } }"#).load()

        XCTAssertEqual(result.keymap.action(for: KeyChord(.function(3))), .view)
        XCTAssertEqual(result.keymap.action(for: KeyChord(.function(9))), .newFolder)
        // A default that the config did not mention is still bound.
        XCTAssertEqual(result.keymap.action(for: KeyChord(.function(5))), .copyToOtherPane)
        XCTAssertTrue(result.warnings.isEmpty)
    }

    func testConfiguredEditorIsParsed() throws {
        let json = #"""
        { "editor": { "command": "/opt/homebrew/bin/code", "args": ["-g", "{file}"] } }
        """#
        let result = try store(json).load()
        XCTAssertEqual(result.configuration.editor.command, "/opt/homebrew/bin/code")
        XCTAssertEqual(result.configuration.editor.args, ["-g", "{file}"])
    }

    func testMissingFileLoadsDefaultsWithoutWarnings() throws {
        let result = try store(nil).load()
        XCTAssertEqual(result.configuration, Configuration())
        XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertNil(result.sourceURL)
    }

    func testBrokenJSONLoadsDefaultsWithAWarning() throws {
        let result = try store("{ this is not json ").load()
        XCTAssertEqual(result.configuration, Configuration())
        XCTAssertEqual(result.keymap, Keymap.default)
        XCTAssertEqual(result.warnings.count, 1)
    }

    func testBadBindingWarnsButStillLoads() throws {
        let result = try store(#"{ "keys": { "f5": "notAnAction" } }"#).load()
        XCTAssertEqual(result.warnings.count, 1)
        XCTAssertEqual(result.keymap.action(for: KeyChord(.function(5))), .copyToOtherPane)
    }

    func testSaveThenLoadRoundTrips() throws {
        let configStore = try store(nil)
        var config = Configuration()
        config.showHidden = true
        config.editor = ExternalCommand(command: "nvim", args: ["{file}"])
        config.keys = ["f5": "moveToOtherPane"]

        try configStore.save(config)
        let result = configStore.load()

        XCTAssertEqual(result.configuration, config)
        XCTAssertEqual(result.keymap.action(for: KeyChord(.function(5))), .moveToOtherPane)
    }

    func testWriteStarterCreatesAnEditableFileOnlyOnce() throws {
        let configStore = try store(nil)

        XCTAssertTrue(configStore.writeStarterIfMissing())
        XCTAssertFalse(configStore.writeStarterIfMissing())

        let result = configStore.load()
        // The starter spells out the whole keymap so every binding is visible.
        XCTAssertEqual(result.keymap, Keymap.default)
        XCTAssertFalse(result.configuration.keys.isEmpty)
        XCTAssertTrue(result.warnings.isEmpty)
    }

    func testPathExpansionFallsBackToHomeForMissingDirectory() {
        let url = Configuration.expand("/definitely/not/here-\(UUID().uuidString)")
        XCTAssertEqual(url, FileManager.default.homeDirectoryForCurrentUser)
    }

    func testTildeExpansion() {
        XCTAssertEqual(Configuration.expand("~"), FileManager.default.homeDirectoryForCurrentUser)
    }
}

final class ComparerCommandTests: XCTestCase {

    private let context = CommandContext(
        file: URL(fileURLWithPath: "/left/report.md"),
        files: [URL(fileURLWithPath: "/left/report.md"), URL(fileURLWithPath: "/right/report.md")],
        directory: URL(fileURLWithPath: "/left"),
        otherDirectory: URL(fileURLWithPath: "/right"),
        otherFile: URL(fileURLWithPath: "/right/report.md")
    )

    func testOtherFileIsSubstituted() {
        let command = ExternalCommand(command: "open", args: ["-a", "ysDiff", "{file}", "{otherFile}"])
        XCTAssertEqual(
            command.expandedArgs(in: context),
            ["-a", "ysDiff", "/left/report.md", "/right/report.md"]
        )
    }

    /// `{file}` is a substring-safe replacement: it must not eat the `file` in
    /// `{otherFile}` and leave a half-substituted argument.
    func testFilePlaceholderDoesNotCorruptOtherFile() {
        let command = ExternalCommand(command: "x", args: ["{otherFile}"])
        XCTAssertEqual(command.expandedArgs(in: context), ["/right/report.md"])
    }

    func testOtherFileIsEmptyWhenAbsent() {
        let command = ExternalCommand(command: "x", args: ["{otherFile}"])
        let lonely = CommandContext(
            file: nil,
            files: [],
            directory: URL(fileURLWithPath: "/a"),
            otherDirectory: URL(fileURLWithPath: "/b")
        )
        XCTAssertEqual(command.expandedArgs(in: lonely), [""])
    }

    func testRequirementsAreDetected() {
        XCTAssertTrue(ExternalCommand.defaultComparer.requiresFile)
        XCTAssertTrue(ExternalCommand.defaultComparer.requiresOtherFile)
        XCTAssertFalse(ExternalCommand.defaultEditor.requiresOtherFile)
    }

    func testDefaultComparerPointsAtYsDiff() {
        XCTAssertEqual(ExternalCommand.defaultComparer.command, "open")
        XCTAssertTrue(ExternalCommand.defaultComparer.args.contains("ysDiff"))
    }

    /// A config written before `comparer` existed must still load, with the
    /// default comparer filled in.
    func testConfigWithoutComparerStillLoads() throws {
        let data = Data(#"{"leftPath": "/tmp"}"#.utf8)
        let decoded = try JSONDecoder().decode(Configuration.self, from: data)
        XCTAssertEqual(decoded.comparer, .defaultComparer)
    }

    func testConfigCanOverrideTheComparer() throws {
        let json = #"{"comparer": {"command": "open", "args": ["-a", "Kaleidoscope", "{file}", "{otherFile}"]}}"#
        let decoded = try JSONDecoder().decode(Configuration.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.comparer.args[1], "Kaleidoscope")
    }
}
