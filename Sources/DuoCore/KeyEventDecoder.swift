import Foundation

/// Turns a raw key event into the chords it could match.
///
/// Kept free of AppKit so it can be tested directly: this is the layer that
/// silently stopped matching bare-letter bindings under a Korean input method,
/// which is exactly the kind of failure that needs a test rather than a
/// code read.
public enum KeyEventDecoder {

    /// Candidate chords, most reliable first. The caller tries them in order
    /// and uses the first one bound in the keymap.
    ///
    /// `keyCode` is the primary source because it identifies the *physical*
    /// key: with a non-Latin input method active, the C key reports its
    /// characters as "ㅊ", but its key code is 8 under every layout and IME.
    /// The reported characters are tried afterwards so someone on a non-ANSI
    /// physical layout can bind what is printed on the key.
    public static func chords(
        keyCode: UInt16,
        charactersIgnoringModifiers characters: String?,
        modifiers: KeyChord.Modifiers
    ) -> [KeyChord] {
        var candidates: [KeyChord] = []

        if let positional = keyCodeMap[keyCode] {
            candidates.append(KeyChord(positional, modifiers))
        }

        if let scalar = characters?.unicodeScalars.first {
            if let special = functionKey(for: scalar) {
                candidates.append(KeyChord(special, modifiers))
            } else {
                let character = Character(scalar)
                // An IME-composed syllable is never what a config names, so
                // only ASCII is worth trying.
                if character.isASCII {
                    candidates.append(
                        KeyChord(.character(Character(character.lowercased())), modifiers)
                    )
                    // `charactersIgnoringModifiers` still applies Shift, so ⇧.
                    // arrives as ">" while a config most likely says "period".
                    if modifiers.contains(.shift), let base = unshifted[character] {
                        candidates.append(KeyChord(.character(base), modifiers))
                    }
                }
            }
        }

        var seen = Set<KeyChord>()
        return candidates.filter { seen.insert($0).inserted }
    }

    /// ANSI key codes (Carbon `kVK_*`) for every key a binding can name.
    static let keyCodeMap: [UInt16: KeyChord.Key] = [
        // Letters
        0: .character("a"),   1: .character("s"),   2: .character("d"),
        3: .character("f"),   4: .character("h"),   5: .character("g"),
        6: .character("z"),   7: .character("x"),   8: .character("c"),
        9: .character("v"),  11: .character("b"),  12: .character("q"),
        13: .character("w"), 14: .character("e"),  15: .character("r"),
        16: .character("y"), 17: .character("t"),  31: .character("o"),
        32: .character("u"), 34: .character("i"),  35: .character("p"),
        37: .character("l"), 38: .character("j"),  40: .character("k"),
        45: .character("n"), 46: .character("m"),

        // Digits
        18: .character("1"), 19: .character("2"), 20: .character("3"),
        21: .character("4"), 23: .character("5"), 22: .character("6"),
        26: .character("7"), 28: .character("8"), 25: .character("9"),
        29: .character("0"),

        // Punctuation
        24: .character("="), 27: .character("-"), 30: .character("]"),
        33: .character("["), 39: .character("'"), 41: .character(";"),
        42: .character("\\"), 43: .character(","), 44: .character("/"),
        47: .character("."), 50: .character("`"),

        // Editing / navigation
        36: .enter, 76: .enter, 48: .tab, 49: .space,
        51: .backspace, 53: .escape, 117: .forwardDelete,
        115: .home, 119: .end, 116: .pageUp, 121: .pageDown,
        123: .left, 124: .right, 125: .down, 126: .up,

        // Function keys
        122: .function(1),  120: .function(2),   99: .function(3),
        118: .function(4),   96: .function(5),   97: .function(6),
         98: .function(7),  100: .function(8),  101: .function(9),
        109: .function(10), 103: .function(11), 111: .function(12),
        105: .function(13), 107: .function(14), 113: .function(15),
        106: .function(16),  64: .function(17),  79: .function(18),
         80: .function(19),  90: .function(20),
    ]

    /// US-layout shifted punctuation and digits, mapped back to their base key.
    static let unshifted: [Character: Character] = [
        "~": "`", "!": "1", "@": "2", "#": "3", "$": "4", "%": "5",
        "^": "6", "&": "7", "*": "8", "(": "9", ")": "0", "_": "-",
        "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'",
        "<": ",", ">": ".", "?": "/",
    ]

    /// AppKit's `NSUpArrowFunctionKey` and friends live in the Unicode private
    /// use area; the values are spelled out here to keep this file AppKit-free.
    static func functionKey(for scalar: Unicode.Scalar) -> KeyChord.Key? {
        switch scalar.value {
        case 0x09:          return .tab
        case 0x0D, 0x03:    return .enter
        case 0x1B:          return .escape
        case 0x20:          return .space
        case 0x7F, 0x08:    return .backspace
        case 0xF700:        return .up
        case 0xF701:        return .down
        case 0xF702:        return .left
        case 0xF703:        return .right
        case 0xF728:        return .forwardDelete
        case 0xF729:        return .home
        case 0xF72B:        return .end
        case 0xF72C:        return .pageUp
        case 0xF72D:        return .pageDown
        case 0xF704...0xF717:
            return .function(Int(scalar.value) - 0xF704 + 1)
        default:
            return nil
        }
    }
}
