import Foundation

/// One search result: the file, plus where it was found relative to the folder
/// the search started in.
///
/// The folder matters as much as the name here — a recursive search routinely
/// turns up four files called `README.md`, and a list of four identical names
/// is useless.
public struct SearchHit: Identifiable, Hashable, Sendable {

    public let item: FileItem
    /// Folder holding the hit, relative to the search root. Empty when the hit
    /// sits directly in the root.
    public let relativeDirectory: String

    public var id: URL { item.url }

    public init(item: FileItem, relativeDirectory: String) {
        self.item = item
        self.relativeDirectory = relativeDirectory
    }

    public var relativePath: String {
        relativeDirectory.isEmpty ? item.name : "\(relativeDirectory)/\(item.name)"
    }
}

/// Why a search stopped. The caller shows a different line for each: a capped
/// search is not the same answer as an exhausted one.
public enum FileSearchOutcome: Sendable, Equatable {
    /// The whole tree was walked.
    case completed
    /// Stopped at `limit` hits; there may be more.
    case hitLimit
    /// The query changed or the sheet closed before the walk finished.
    case cancelled
}

/// Name matching for search.
///
/// Substring by default, because that is what someone typing three letters into
/// a find box means. A query containing `*` or `?` is treated as a glob against
/// the whole name instead, which is how `*.png` reads to anyone who has used a
/// shell — and a bare substring search for `*.png` would match nothing at all.
///
/// Both sides are canonically precomposed before folding, so a Korean name
/// stored decomposed on APFS (`ㅎ` + `ㅏ` + `ㄴ`) still matches a composed
/// query typed into the field. This is why search can find Korean filenames
/// while type-to-select cannot: a text field hands over finished text.
public struct NameMatcher: Sendable, Equatable {

    private let needle: [Character]
    private let isGlob: Bool

    /// nil for a blank query — "match everything" is never what an empty find
    /// box should mean.
    public init?(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        needle = Array(Self.fold(trimmed))
        isGlob = trimmed.contains("*") || trimmed.contains("?")
    }

    public func matches(_ name: String) -> Bool {
        let haystack = Array(Self.fold(name))
        return isGlob
            ? Self.glob(haystack, pattern: needle)
            : Self.contains(haystack, needle)
    }

    /// Case- and accent-insensitive, and normalization-insensitive.
    static func fold(_ string: String) -> String {
        string
            .precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func contains(_ haystack: [Character], _ needle: [Character]) -> Bool {
        guard !needle.isEmpty else { return true }
        guard haystack.count >= needle.count else { return false }
        let last = haystack.count - needle.count
        for start in 0...last {
            var offset = 0
            while offset < needle.count, haystack[start + offset] == needle[offset] {
                offset += 1
            }
            if offset == needle.count { return true }
        }
        return false
    }

    /// `*` spans any run of characters, `?` exactly one. Iterative with a single
    /// backtrack point, so a pattern full of stars cannot blow up on a long
    /// name.
    static func glob(_ text: [Character], pattern: [Character]) -> Bool {
        var textIndex = 0
        var patternIndex = 0
        var starIndex: Int?
        var textAtStar = 0

        while textIndex < text.count {
            if patternIndex < pattern.count,
               pattern[patternIndex] == "?" || pattern[patternIndex] == text[textIndex] {
                textIndex += 1
                patternIndex += 1
            } else if patternIndex < pattern.count, pattern[patternIndex] == "*" {
                starIndex = patternIndex
                textAtStar = textIndex
                patternIndex += 1
            } else if let star = starIndex {
                // Give the last `*` one more character and try again.
                patternIndex = star + 1
                textAtStar += 1
                textIndex = textAtStar
            } else {
                return false
            }
        }
        while patternIndex < pattern.count, pattern[patternIndex] == "*" {
            patternIndex += 1
        }
        return patternIndex == pattern.count
    }
}

/// Walks a folder and everything under it, reporting files whose name matches.
///
/// Synchronous and free of any UI or actor: the caller runs it off the main
/// thread and hands in the cancellation check, which is what makes it testable
/// without a window.
public struct FileSearch: Sendable {

    /// Enough to fill any list a person will read, and a hard stop on a search
    /// started from `/` by accident.
    public static let defaultLimit = 1000

    public let limit: Int
    /// Hits are handed over in groups, so a result list can fill in while a big
    /// tree is still being walked without a main-thread hop per file.
    public let batchSize: Int

    public init(limit: Int = defaultLimit, batchSize: Int = 48) {
        self.limit = max(1, limit)
        self.batchSize = max(1, batchSize)
    }

    private static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey,
        .isSymbolicLinkKey,
        .isHiddenKey,
        .fileSizeKey,
        .totalFileAllocatedSizeKey,
        .contentModificationDateKey,
        .nameKey,
    ]

    /// Runs the walk, calling `onBatch` as results accumulate.
    ///
    /// Unreadable subfolders are skipped rather than failing the search: a
    /// recursive search that aborts on the first permission-denied folder is
    /// useless under a home directory.
    @discardableResult
    public func run(
        query: String,
        in root: URL,
        showHidden: Bool = false,
        isCancelled: @Sendable () -> Bool = { false },
        onBatch: @Sendable ([SearchHit]) -> Void = { _ in }
    ) -> FileSearchOutcome {
        guard let matcher = NameMatcher(query: query) else {
            return .completed
        }

        let base = Self.resolvedRoot(root)
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !showHidden { options.insert(.skipsHiddenFiles) }

        guard let enumerator = FileManager.default.enumerator(
            at: base,
            includingPropertiesForKeys: Self.resourceKeys,
            options: options,
            // Keep going past a folder we cannot read.
            errorHandler: { _, _ in true }
        ) else {
            return .completed
        }

        var batch: [SearchHit] = []
        var found = 0
        var visited = 0

        func flush() {
            guard !batch.isEmpty else { return }
            onBatch(batch)
            batch.removeAll(keepingCapacity: true)
        }

        while let url = enumerator.nextObject() as? URL {
            visited += 1
            // Checked periodically rather than per file: cancellation only has
            // to be noticed quickly, and `isCancelled` may be a lock away.
            if visited % 128 == 0, isCancelled() {
                flush()
                return .cancelled
            }

            guard matcher.matches(url.lastPathComponent) else { continue }

            batch.append(
                SearchHit(
                    item: DirectoryLister.makeItem(url),
                    relativeDirectory: Self.relativeDirectory(of: url, level: enumerator.level)
                )
            )
            found += 1
            if batch.count >= batchSize { flush() }
            if found >= limit {
                flush()
                return .hitLimit
            }
        }

        flush()
        return isCancelled() ? .cancelled : .completed
    }

    /// The root with every symlink in it resolved.
    ///
    /// `FileManager.enumerator` yields nothing at all for a URL that *is* a
    /// symlink, which would make search silently find nothing in a folder like
    /// `~/work -> /Volumes/disk/work`. `URL.resolvingSymlinksInPath` is not
    /// enough: it deliberately leaves `/var` and `/tmp` alone, so the paths it
    /// returns still disagree with the ones the enumerator hands back.
    static func resolvedRoot(_ root: URL) -> URL {
        let standardized = root.standardizedFileURL
        guard let resolved = realpath(standardized.path, nil) else { return standardized }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    /// The hit's folder, written relative to the search root.
    ///
    /// Taken from the enumerator's own depth rather than by trimming the root
    /// off the path: the enumerator resolves symlinks in what it yields, so the
    /// two paths cannot be assumed to share a prefix, and the depth is exact
    /// either way. Level 1 is a direct child of the root, which is why its
    /// folder is reported as "".
    static func relativeDirectory(of url: URL, level: Int) -> String {
        guard level > 1 else { return "" }
        return url
            .deletingLastPathComponent()
            .pathComponents
            .suffix(level - 1)
            .joined(separator: "/")
    }
}
