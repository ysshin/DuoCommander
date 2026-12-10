import Foundation

/// A key plus modifiers, parsed from the strings users write in the config
/// file: `"f5"`, `"cmd+shift+n"`, `"tab"`, `"ctrl+alt+."`.
public struct KeyChord: Hashable, Sendable, CustomStringConvertible {

    public enum Key: Hashable, Sendable {
        /// Normalized to lowercase so `"cmd+A"` and `"cmd+a"` are one chord.
        case character(Character)
        /// F1...F20.
        case function(Int)
        case tab, enter, escape, space, backspace, forwardDelete
        case up, down, left, right
        case home, end, pageUp, pageDown
    }

    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let command = Modifiers(rawValue: 1 << 0)
        public static let shift   = Modifiers(rawValue: 1 << 1)
        public static let option  = Modifiers(rawValue: 1 << 2)
        public static let control = Modifiers(rawValue: 1 << 3)
    }

    public let key: Key
    public let modifiers: Modifiers

    public init(_ key: Key, _ modifiers: Modifiers = []) {
        self.key = key
        self.modifiers = modifiers
    }

    public var isCharacter: Bool {
        if case .character = key { return true }
        return false
    }

    public var isFunctionKey: Bool {
        if case .function = key { return true }
        return false
    }

    // MARK: - Parsing

    /// Parses a config string. Returns nil for anything unrecognized so the
    /// loader can report it as a warning instead of guessing.
    public init?(parsing raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty else { return nil }

        // Split on "+" or "-", but keep a trailing "+"/"-" that *is* the key
        // (as in "cmd++" or "cmd+-").
        var tokens: [String] = []
        var current = ""
        for ch in trimmed {
            if ch == "+" || ch == "-" {
                if current.isEmpty {
                    current.append(ch)      // the separator is the key itself
                } else {
                    tokens.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        guard let keyToken = tokens.popLast() else { return nil }

        var mods: Modifiers = []
        for token in tokens {
            guard let mod = Self.modifier(for: token) else { return nil }
            mods.insert(mod)
        }
        guard let parsedKey = Self.key(for: keyToken) else { return nil }

        self.key = parsedKey
        self.modifiers = mods
    }

    private static func modifier(for token: String) -> Modifiers? {
        switch token {
        case "cmd", "command", "meta", "super", "⌘": return .command
        case "shift", "⇧":                           return .shift
        case "opt", "option", "alt", "⌥":            return .option
        case "ctrl", "control", "⌃":                 return .control
        default:                                     return nil
        }
    }

    private static func key(for token: String) -> Key? {
        switch token {
        case "tab":                        return .tab
        case "enter", "return":            return .enter
        case "esc", "escape":              return .escape
        case "space", "spacebar":          return .space
        case "backspace", "bs":            return .backspace
        case "delete", "del", "forwarddelete": return .forwardDelete
        case "up", "arrowup":              return .up
        case "down", "arrowdown":          return .down
        case "left", "arrowleft":          return .left
        case "right", "arrowright":        return .right
        case "home":                       return .home
        case "end":                        return .end
        case "pageup", "pgup":             return .pageUp
        case "pagedown", "pgdn", "pgdown": return .pageDown
        case "period", "dot":              return .character(".")
        case "comma":                      return .character(",")
        case "slash":                      return .character("/")
        case "backslash":                  return .character("\\")
        case "minus", "hyphen":            return .character("-")
        case "plus":                       return .character("+")
        case "equal", "equals":            return .character("=")
        default:
            if token.hasPrefix("f"), let n = Int(token.dropFirst()), (1...20).contains(n) {
                return .function(n)
            }
            if token.count == 1, let ch = token.first {
                return .character(ch)
            }
            return nil
        }
    }

    // MARK: - Display

    /// Canonical form, round-trippable through `init(parsing:)`.
    public var description: String {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("ctrl") }
        if modifiers.contains(.option)  { parts.append("alt") }
        if modifiers.contains(.shift)   { parts.append("shift") }
        if modifiers.contains(.command) { parts.append("cmd") }
        parts.append(Self.name(for: key))
        return parts.joined(separator: "+")
    }

    /// Symbol form for menus and help, e.g. `⇧⌘N` or `F5`.
    public var displaySymbol: String {
        var out = ""
        if modifiers.contains(.control) { out += "⌃" }
        if modifiers.contains(.option)  { out += "⌥" }
        if modifiers.contains(.shift)   { out += "⇧" }
        if modifiers.contains(.command) { out += "⌘" }
        switch key {
        case .character(let ch):  out += String(ch).uppercased()
        case .function(let n):    out += "F\(n)"
        case .tab:                out += "⇥"
        case .enter:              out += "↩"
        case .escape:             out += "⎋"
        case .space:              out += "Space"
        case .backspace:          out += "⌫"
        case .forwardDelete:      out += "⌦"
        case .up:                 out += "↑"
        case .down:               out += "↓"
        case .left:               out += "←"
        case .right:              out += "→"
        case .home:               out += "↖"
        case .end:                out += "↘"
        case .pageUp:             out += "⇞"
        case .pageDown:           out += "⇟"
        }
        return out
    }

    private static func name(for key: Key) -> String {
        switch key {
        case .character(let ch):  return String(ch)
        case .function(let n):    return "f\(n)"
        case .tab:                return "tab"
        case .enter:              return "enter"
        case .escape:             return "escape"
        case .space:              return "space"
        case .backspace:          return "backspace"
        case .forwardDelete:      return "delete"
        case .up:                 return "up"
        case .down:               return "down"
        case .left:               return "left"
        case .right:              return "right"
        case .home:               return "home"
        case .end:                return "end"
        case .pageUp:             return "pageup"
        case .pageDown:           return "pagedown"
        }
    }
}
