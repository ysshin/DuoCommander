import Foundation

/// One saved folder, shown as a slot in the favorites bar.
///
/// The path is stored as text rather than a URL, and abbreviated to `~` when it
/// sits under the home directory, so the file stays readable and portable
/// between machines with different user names.
public struct Favorite: Codable, Sendable, Equatable, Hashable {

    /// What the bar shows. Empty means "use the folder name".
    public var name: String
    public var path: String

    public init(name: String = "", path: String) {
        self.name = name
        self.path = path
    }

    public init(url: URL, name: String = "") {
        self.init(name: name, path: DisplayPath.abbreviate(url))
    }

    /// `name` is optional in the file: `{"path": "~/work"}` is a valid entry,
    /// and the folder's own name is used. Without this, one nameless
    /// hand-written entry would make the whole list fail to decode.
    // Spelled out because both sides of Codable are hand-written below.
    private enum CodingKeys: String, CodingKey {
        case name, path
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        path = try container.decode(String.self, forKey: .path)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
    }

    /// An unnamed favorite writes no `name` key at all, rather than an empty
    /// string: the file is meant to be read and edited, and `"name": ""` on
    /// every line is noise that says nothing.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(path, forKey: .path)
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            try container.encode(trimmed, forKey: .name)
        }
    }

    public var url: URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
    }

    /// Name to display: the stored label, else the folder name, else the path.
    public var label: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { return trimmed }
        return DisplayPath.folderName(url)
    }

    /// True when the folder is still there. A favorite pointing at an ejected
    /// volume stays in the list — it is shown dimmed rather than deleted,
    /// because plugging the disk back in should restore it.
    public var exists: Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return false
        }
        return isDirectory.boolValue
    }
}

/// The favorites list: a short, ordered set of folders addressed by slot
/// number, where slot 1 is `⌃1`.
///
/// Capped deliberately. The point of the list is that a slot number is in
/// muscle memory, and that only works while the numbers stay stable and few —
/// an unbounded list would be a second file tree, not a shortcut.
public struct Favorites: Sendable, Equatable {

    /// Number of addressable slots. `⌃1` … `⌃5`.
    public static let capacity = 5

    /// Compact: slot *n* is `items[n - 1]`, and there are never holes before a
    /// filled slot. Removing slot 2 shifts 3 down into it, which is visible in
    /// the bar because every chip is labelled with its own number.
    public private(set) var items: [Favorite]

    public init(_ items: [Favorite] = []) {
        self.items = Array(items.prefix(Self.capacity))
    }

    public var count: Int { items.count }
    public var isEmpty: Bool { items.isEmpty }
    public var isFull: Bool { items.count >= Self.capacity }

    /// All slot numbers, filled or not, for laying out the bar.
    public static var slots: ClosedRange<Int> { 1...capacity }

    /// The favorite in a 1-based slot, or nil when that slot is empty.
    public func item(at slot: Int) -> Favorite? {
        let index = slot - 1
        return items.indices.contains(index) ? items[index] : nil
    }

    public func url(at slot: Int) -> URL? { item(at: slot)?.url }

    /// First slot already pointing at `url`, or nil.
    public func slot(for url: URL) -> Int? {
        let target = url.standardizedFileURL.path
        guard let index = items.firstIndex(where: { $0.url.path == target }) else { return nil }
        return index + 1
    }

    public func contains(_ url: URL) -> Bool { slot(for: url) != nil }

    /// Why an add did nothing, so the caller can say so instead of failing
    /// silently.
    public enum AddResult: Sendable, Equatable {
        case added(slot: Int)
        case alreadyPresent(slot: Int)
        case full
    }

    /// Appends `url` to the first free slot.
    @discardableResult
    public mutating func add(_ url: URL, name: String = "") -> AddResult {
        if let existing = slot(for: url) { return .alreadyPresent(slot: existing) }
        guard !isFull else { return .full }
        items.append(Favorite(url: url, name: name))
        return .added(slot: items.count)
    }

    /// Points a specific slot at `url`, replacing whatever was there. Slots
    /// beyond the end append instead of leaving a hole, so the list stays
    /// compact however the UI calls in.
    @discardableResult
    public mutating func set(slot: Int, to url: URL, name: String = "") -> Bool {
        guard Self.slots.contains(slot) else { return false }
        let favorite = Favorite(url: url, name: name)
        let index = slot - 1
        if items.indices.contains(index) {
            items[index] = favorite
        } else {
            items.append(favorite)
        }
        return true
    }

    @discardableResult
    public mutating func remove(slot: Int) -> Favorite? {
        let index = slot - 1
        guard items.indices.contains(index) else { return nil }
        return items.remove(at: index)
    }

    /// Reorders a slot, for dragging a chip along the bar.
    @discardableResult
    public mutating func move(slot: Int, to destination: Int) -> Bool {
        let from = slot - 1
        let to = destination - 1
        guard items.indices.contains(from), items.indices.contains(to), from != to else {
            return false
        }
        let moved = items.remove(at: from)
        items.insert(moved, at: to)
        return true
    }

    /// Folders worth offering on first launch, limited to those that exist.
    /// A bar seeded with real places teaches what the slots are for; an empty
    /// bar just looks broken.
    public static var suggested: Favorites {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates: [URL] = [
            home,
            home.appendingPathComponent("Desktop"),
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Downloads"),
        ]
        var favorites = Favorites()
        for url in candidates where Favorite(url: url).exists {
            favorites.add(url)
        }
        return favorites
    }
}

// Encoded as a bare JSON array, so the file reads as the list it is:
// `[{"name": "work", "path": "~/work"}]`.
extension Favorites: Codable {

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(try container.decode([Favorite].self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(items)
    }
}

/// Reads and writes `~/.config/duo/favorites.json`.
///
/// A separate file from `config.json` for the same reason as the session: the
/// config is hand-written and the app must not reformat it, and favorites are
/// edited by clicking. Hand-editing this file still works — it is a plain list.
public struct FavoritesStore: Sendable {

    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL
    }

    public static var defaultFileURL: URL {
        ConfigurationStore.defaultDirectoryURL.appendingPathComponent("favorites.json")
    }

    /// nil when there is no file yet, which is how `loadOrSeed` tells a first
    /// launch from a user who deliberately emptied the bar.
    public func load() -> Favorites? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(Favorites.self, from: data)
    }

    @discardableResult
    public func save(_ favorites: Favorites) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try encoder.encode(favorites).write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// The saved list, or a seeded one written to disk on first launch.
    public func loadOrSeed() -> Favorites {
        if let existing = load() { return existing }
        let seeded = Favorites.suggested
        save(seeded)
        return seeded
    }
}
