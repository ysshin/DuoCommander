import Foundation

/// What a drop would do.
public enum DropEffect: Sendable, Equatable {
    case copy
    case move
    /// Nothing sensible to do — the destination is not a folder, or every item
    /// is already there, or a folder was dropped into itself.
    case rejected

    public var kind: TransferKind? {
        switch self {
        case .copy:     return .copy
        case .move:     return .move
        case .rejected: return nil
        }
    }
}

/// Finder's drag-and-drop rules, kept out of the view layer so they can be
/// tested without a mouse.
///
/// A drag within one volume moves; a drag across volumes copies — the second
/// rule exists because a move across volumes is a copy plus a delete, and
/// Finder refuses to do that silently. ⌥ forces a copy, ⌘ forces a move.
public enum DropResolver {

    public struct Modifiers: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// ⌥ — copy.
        public static let option  = Modifiers(rawValue: 1 << 0)
        /// ⌘ — move.
        public static let command = Modifiers(rawValue: 1 << 1)
    }

    /// What the drag source permits. A drag out of another app often offers a
    /// copy only, and that has the last word over any of our preferences.
    public struct Allowed: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let copy = Allowed(rawValue: 1 << 0)
        public static let move = Allowed(rawValue: 1 << 1)
        public static let both: Allowed = [.copy, .move]
    }

    public static func effect(
        sources: [URL],
        destination: URL,
        modifiers: Modifiers = [],
        allowed: Allowed = .both
    ) -> DropEffect {
        guard !sources.isEmpty, isDirectory(destination) else { return .rejected }

        // One usable item is enough to accept the drag; FileOperations reports
        // the rest per item rather than refusing the whole drop.
        let usable = sources.filter { canTransfer($0, into: destination) }
        guard !usable.isEmpty else { return .rejected }

        var wantsCopy: Bool
        if modifiers.contains(.option) {
            wantsCopy = true
        } else if modifiers.contains(.command) {
            wantsCopy = false
        } else {
            wantsCopy = !usable.allSatisfy { sameVolume($0, destination) }
        }
        // Fall back to whatever the source does allow, and only refuse when it
        // allows neither.
        if wantsCopy, !allowed.contains(.copy) { wantsCopy = false }
        if !wantsCopy, !allowed.contains(.move) { wantsCopy = true }
        guard allowed.contains(wantsCopy ? .copy : .move) else { return .rejected }

        return wantsCopy ? .copy : .move
    }

    /// False for the drops that cannot mean anything: an item onto itself, a
    /// folder into its own subtree, or a file back into the folder it is
    /// already in.
    /// Compared by `path`, not by `URL` equality: a URL built from a directory
    /// that exists on disk may carry a trailing slash while one built by
    /// appending a component does not, and the two are then unequal despite
    /// naming the same folder.
    public static func canTransfer(_ source: URL, into destination: URL) -> Bool {
        let from = source.standardizedFileURL
        let to = destination.standardizedFileURL.path
        guard from.path != to else { return false }
        guard !FileOperations.isSameOrDescendant(destination, of: source) else { return false }
        guard from.deletingLastPathComponent().path != to else { return false }
        return true
    }

    /// Same volume means a move is a rename, which is instant and lossless.
    ///
    /// Unknown identifiers are treated as *different* volumes: that resolves to
    /// a copy, which is the direction that cannot lose data.
    static func sameVolume(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let left = volumeIdentifier(lhs), let right = volumeIdentifier(rhs) else {
            return false
        }
        return left.isEqual(right)
    }

    private static func volumeIdentifier(_ url: URL) -> NSObject? {
        let values = try? url.resourceValues(forKeys: [.volumeIdentifierKey])
        return values?.volumeIdentifier as? NSObject
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }
}
