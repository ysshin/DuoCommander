import Foundation

/// Accumulates typed characters into a prefix, the way every macOS list does.
///
/// Typing letters is how people expect to move around a file list, so bare keys
/// belong to navigation rather than to commands. Commands live on ⌃.
public struct Typeahead: Sendable, Equatable {

    /// How long a prefix stays alive. Matches Finder closely enough that the
    /// two feel the same.
    public static let timeout: TimeInterval = 1.0

    public private(set) var buffer: String = ""
    private var lastKeystroke: Date?

    public init() {}

    public var isActive: Bool { !buffer.isEmpty }

    /// What the caller should do with the key just typed.
    public enum Outcome: Sendable, Equatable {
        /// Jump to the first row whose name starts with this prefix.
        case search(String)
        /// The same single letter was pressed again: step to the next row that
        /// starts with it, so repeated presses walk through the matches.
        case cycle(String)
    }

    public mutating func append(_ character: Character, now: Date = Date()) -> Outcome {
        let expired = lastKeystroke.map { now.timeIntervalSince($0) > Self.timeout } ?? true
        lastKeystroke = now

        if expired {
            buffer = String(character)
            return .search(buffer)
        }
        // Pressing "a" twice means "next match", not a prefix of "aa" — no file
        // list has ever been searched for a doubled letter on purpose.
        if buffer.count == 1, buffer.first == character {
            return .cycle(buffer)
        }
        buffer.append(character)
        return .search(buffer)
    }

    public mutating func clear() {
        buffer = ""
        lastKeystroke = nil
    }

    /// Drops an expired prefix. Call before reading `buffer` for display so a
    /// stale prefix is not shown.
    public mutating func expireIfNeeded(now: Date = Date()) {
        guard let lastKeystroke else { return }
        if now.timeIntervalSince(lastKeystroke) > Self.timeout { clear() }
    }

    /// True when a key should feed the prefix rather than the keymap.
    ///
    /// Space only counts once a prefix exists: on its own it is a command key,
    /// but inside a prefix it is part of a filename.
    public static func isTypeable(_ character: Character, hasPrefix: Bool) -> Bool {
        if character == " " { return hasPrefix }
        guard let ascii = character.asciiValue else {
            // Non-ASCII arrives as IME jamo, which cannot be prefix-matched
            // against a composed filename. Left to the keymap.
            return false
        }
        return ascii > 0x20 && ascii < 0x7F
    }
}
