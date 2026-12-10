import Foundation

/// Which pane. A `String` raw value because it is written to the session file,
/// where an ordinal would be unreadable and fragile.
public enum Side: String, Codable, Sendable, Hashable, CaseIterable {
    case left, right
}

/// Where the panes were when the app last quit.
///
/// Deliberately a separate file from `config.json`. The config is hand-written
/// and documented as the user's own; rewriting it on every quit would reorder
/// their keys and reformat their file to store something they never typed.
/// `leftPath`/`rightPath` in the config stay meaningful as "where a fresh
/// install starts".
/// The part of a pane's sort order that belongs to the session.
///
/// `directoriesFirst` is deliberately not here: it lives in `config.json` as a
/// preference the user wrote down, and a stale copy in the session file would
/// quietly override the file they edited. The field and the direction are the
/// opposite — changed by clicking a column header, many times a day — so they
/// belong with the folders and the window size.
public struct SavedSort: Codable, Sendable, Equatable {

    public var field: SortField
    public var ascending: Bool

    public init(field: SortField = .name, ascending: Bool = true) {
        self.field = field
        self.ascending = ascending
    }

    public init(_ spec: SortSpec) {
        self.init(field: spec.field, ascending: spec.ascending)
    }

    /// Combined with the preference from the config file.
    public func spec(directoriesFirst: Bool) -> SortSpec {
        SortSpec(field: field, ascending: ascending, directoriesFirst: directoriesFirst)
    }
}

public struct Session: Codable, Sendable, Equatable {

    public var leftPath: String
    public var rightPath: String
    public var active: Side
    /// Text size multiplier, as last left by ⌘+ / ⌘-.
    public var textScale: Double
    /// Each pane's sort order. Per pane, because they are set per pane.
    public var leftSort: SavedSort
    public var rightSort: SavedSort

    public init(
        leftPath: String,
        rightPath: String,
        active: Side,
        textScale: Double = TextScale.default,
        leftSort: SavedSort = SavedSort(),
        rightSort: SavedSort = SavedSort()
    ) {
        self.leftPath = leftPath
        self.rightPath = rightPath
        self.active = active
        self.textScale = TextScale.normalize(textScale)
        self.leftSort = leftSort
        self.rightSort = rightSort
    }

    public init(
        left: URL,
        right: URL,
        active: Side,
        textScale: Double = TextScale.default,
        leftSort: SavedSort = SavedSort(),
        rightSort: SavedSort = SavedSort()
    ) {
        self.init(
            leftPath: left.standardizedFileURL.path,
            rightPath: right.standardizedFileURL.path,
            active: active,
            textScale: textScale,
            leftSort: leftSort,
            rightSort: rightSort
        )
    }

    /// Hand-decoded so a session file written before a field existed still
    /// loads. A missing zoom level is 100%, not a failed restore.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            leftPath: try container.decode(String.self, forKey: .leftPath),
            rightPath: try container.decode(String.self, forKey: .rightPath),
            active: try container.decode(Side.self, forKey: .active),
            textScale: try container.decodeIfPresent(Double.self, forKey: .textScale)
                ?? TextScale.default,
            leftSort: try container.decodeIfPresent(SavedSort.self, forKey: .leftSort)
                ?? SavedSort(),
            rightSort: try container.decodeIfPresent(SavedSort.self, forKey: .rightSort)
                ?? SavedSort()
        )
    }
}

/// Reads and writes `~/.config/duo/session.json`.
///
/// Every operation is best-effort and silent: a session that cannot be restored
/// is a minor inconvenience, and one that cannot be saved must never interrupt
/// quitting.
public struct SessionStore: Sendable {

    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL
    }

    public static var defaultFileURL: URL {
        ConfigurationStore.defaultDirectoryURL.appendingPathComponent("session.json")
    }

    public func load() -> Session? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    @discardableResult
    public func save(_ session: Session) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try encoder.encode(session).write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

/// The folders and focus the app should open with.
public struct Startup: Sendable, Equatable {

    public var left: URL
    public var right: URL
    public var active: Side
    public var textScale: Double
    /// Complete sort orders: the saved field and direction, combined with
    /// `directoriesFirst` from the config file.
    public var leftSort: SortSpec
    public var rightSort: SortSpec

    public init(
        left: URL,
        right: URL,
        active: Side,
        textScale: Double = TextScale.default,
        leftSort: SortSpec = SortSpec(),
        rightSort: SortSpec = SortSpec()
    ) {
        self.left = left
        self.right = right
        self.active = active
        self.textScale = TextScale.normalize(textScale)
        self.leftSort = leftSort
        self.rightSort = rightSort
    }

    /// The saved session wins, per folder, when it still points at a readable
    /// directory; otherwise the configured path is used. Resolving per folder
    /// rather than all-or-nothing matters for the common case of one pane
    /// sitting on an ejected volume while the other is fine.
    ///
    /// The zoom level and the sort order are restored either way:
    /// `restoreLastDirectories` is about folders, and someone who turned it off
    /// because they always want to start in `~` did not thereby ask for their
    /// text size and their column order to be forgotten.
    public static func resolve(configuration: Configuration, session: Session?) -> Startup {
        let directoriesFirst = configuration.directoriesFirst
        let configured = Startup(
            left: configuration.leftURL,
            right: configuration.rightURL,
            active: .left,
            textScale: session?.textScale ?? TextScale.default,
            leftSort: (session?.leftSort ?? SavedSort()).spec(directoriesFirst: directoriesFirst),
            rightSort: (session?.rightSort ?? SavedSort()).spec(directoriesFirst: directoriesFirst)
        )
        guard configuration.restoreLastDirectories, let session else { return configured }
        return Startup(
            left: directory(session.leftPath, fallback: configured.left),
            right: directory(session.rightPath, fallback: configured.right),
            active: session.active,
            textScale: session.textScale,
            leftSort: session.leftSort.spec(directoriesFirst: directoriesFirst),
            rightSort: session.rightSort.spec(directoriesFirst: directoriesFirst)
        )
    }

    private static func directory(_ path: String, fallback: URL) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else { return fallback }
        return url
    }
}
