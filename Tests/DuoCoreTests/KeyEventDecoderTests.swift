import XCTest
@testable import DuoCore

final class KeyEventDecoderTests: XCTestCase {

    /// Key codes used below, by physical position.
    private enum Code {
        static let c: UInt16 = 8
        static let e: UInt16 = 14
        static let a: UInt16 = 0
        static let tab: UInt16 = 48
        static let space: UInt16 = 49
        static let period: UInt16 = 47
        static let f5: UInt16 = 96
        static let upArrow: UInt16 = 126
        static let backspace: UInt16 = 51
    }

    private func decode(
        _ keyCode: UInt16,
        _ characters: String?,
        _ modifiers: KeyChord.Modifiers = []
    ) -> [KeyChord] {
        KeyEventDecoder.chords(
            keyCode: keyCode,
            charactersIgnoringModifiers: characters,
            modifiers: modifiers
        )
    }

    // MARK: - The bug this file exists for

    func testControlCommandResolvesUnderKoreanInputMethod() {
        // With the 2-set Korean IME active, the C key reports "ㅊ". Matching on
        // characters alone made every letter binding dead.
        let chords = decode(Code.c, "ㅊ", .control)
        XCTAssertEqual(chords.first, KeyChord(.character("c"), .control))
        XCTAssertEqual(Keymap.default.action(for: chords.first!), .copyToOtherPane)
    }

    func testEditCommandResolvesUnderKoreanInputMethod() {
        let chords = decode(Code.e, "ㄷ", .control)
        XCTAssertEqual(chords.first, KeyChord(.character("e"), .control))
        XCTAssertEqual(Keymap.default.action(for: chords.first!), .edit)
    }

    func testComposedSyllableIsNotOfferedAsACandidate() {
        // "차" must never become a chord — only the positional "c" may.
        let chords = decode(Code.c, "차")
        XCTAssertEqual(chords, [KeyChord(.character("c"))])
    }

    func testEveryControlCommandSurvivesAKoreanIME() {
        // Guards the whole ⌃ command set, not just ⌃C and ⌃E.
        let koreanJamo = ["ㅊ", "ㄷ", "ㅁ", "ㄱ", "ㅜ", "ㅍ", "ㅎ", "ㅐ", "ㄴ", "ㅇ"]
        let codes: [UInt16] = [8, 14, 46, 15, 45, 9, 4, 31, 1, 2]
        for (code, jamo) in zip(codes, koreanJamo) {
            let chords = decode(code, jamo, .control)
            XCTAssertNotNil(chords.first, "keyCode \(code)")
            XCTAssertNotNil(
                Keymap.default.action(for: chords.first!),
                "keyCode \(code) produced \(chords.first!) which is unbound"
            )
        }
    }

    func testBareKeyUnderKoreanIMEStillDecodesPositionally() {
        // The chord is unbound now (bare letters belong to type-to-select), but
        // decoding must still be positional so a user who binds a bare letter
        // gets it under any input method.
        XCTAssertEqual(decode(Code.c, "ㅊ").first, KeyChord(.character("c")))
        XCTAssertNil(Keymap.default.action(for: KeyChord(.character("c"))))
    }

    // MARK: - Normal US layout

    func testLatinCharacterResolves() {
        XCTAssertEqual(decode(Code.c, "c").first, KeyChord(.character("c")))
    }

    func testUppercaseIsNormalized() {
        let chords = decode(Code.a, "A", [.command, .shift])
        XCTAssertTrue(chords.contains(KeyChord(.character("a"), [.command, .shift])))
    }

    func testModifiersArePassedThrough() {
        XCTAssertEqual(
            decode(Code.c, "c", [.command, .shift]).first,
            KeyChord(.character("c"), [.command, .shift])
        )
    }

    // MARK: - Special keys

    func testNamedKeys() {
        XCTAssertEqual(decode(Code.tab, "\t").first, KeyChord(.tab))
        XCTAssertEqual(decode(Code.space, " ").first, KeyChord(.space))
        XCTAssertEqual(decode(Code.backspace, "\u{7F}").first, KeyChord(.backspace))
    }

    func testArrowKeys() {
        let upArrowScalar = String(UnicodeScalar(0xF700)!)
        XCTAssertEqual(decode(Code.upArrow, upArrowScalar).first, KeyChord(.up))
    }

    func testFunctionKeys() {
        let f5Scalar = String(UnicodeScalar(0xF704 + 4)!)
        XCTAssertEqual(decode(Code.f5, f5Scalar).first, KeyChord(.function(5)))
        XCTAssertEqual(
            Keymap.default.action(for: KeyChord(.function(5))),
            .copyToOtherPane
        )
    }

    func testShiftedPunctuationOffersTheUnshiftedBase() {
        // ⇧⌘. reports ">" but the config says "cmd+shift+period".
        let chords = decode(Code.period, ">", [.command, .shift])
        XCTAssertTrue(
            chords.contains(KeyChord(.character("."), [.command, .shift])),
            "\(chords)"
        )
        XCTAssertEqual(Keymap.default.action(for: chords.first!), .toggleHidden)
    }

    // MARK: - Robustness

    func testUnknownKeyCodeWithNoCharactersYieldsNothing() {
        XCTAssertTrue(decode(200, nil).isEmpty)
    }

    func testCandidatesAreDeduplicated() {
        // keyCode and characters agree here, so only one chord should come out.
        XCTAssertEqual(decode(Code.c, "c"), [KeyChord(.character("c"))])
    }

    func testKeyCodeTakesPriorityOverCharacters() {
        // If the two disagree, position wins — that is the whole fix.
        let chords = decode(Code.c, "v")
        XCTAssertEqual(chords.first, KeyChord(.character("c")))
        XCTAssertEqual(chords.count, 2, "the character-derived chord is kept as a fallback")
    }
}
