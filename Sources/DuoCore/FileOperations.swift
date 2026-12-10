import Foundation

/// What to do when the destination already has an item with the same name.
public enum CollisionPolicy: Sendable, Equatable {
    /// Leave the existing item alone, don't transfer the source.
    case skip
    /// Move the existing item to the Trash, then transfer. Never unlinks.
    case overwrite
    /// Transfer under a new name: `notes.md` -> `notes 2.md`.
    case autoRename
}

public enum TransferKind: Sendable, Equatable {
    case copy, move

    /// Capitalised for headings: "Copy", "Move".
    public var label: String { self == .copy ? "Copy" : "Move" }
    /// Lowercase for mid-sentence use: "nothing to copy".
    public var verb: String { self == .copy ? "copy" : "move" }
    /// Past tense for result messages: "3 copied".
    public var pastVerb: String { self == .copy ? "copied" : "moved" }
}

/// Outcome of a batch operation. Partial success is the normal case — one bad
/// file must not abort the rest — so every item lands in exactly one bucket.
public struct OperationReport: Sendable {
    public struct Failure: Sendable, Identifiable {
        public let url: URL
        public let message: String
        public var id: URL { url }
        public init(url: URL, message: String) {
            self.url = url
            self.message = message
        }
    }

    public var succeeded: [URL] = []
    public var skipped: [URL] = []
    public var failures: [Failure] = []

    public init() {}

    public var hasFailures: Bool { !failures.isEmpty }
    public var isEmpty: Bool { succeeded.isEmpty && skipped.isEmpty && failures.isEmpty }
}

public struct FileOperations: Sendable {

    // FileManager is not Sendable, but this type only ever reads from it and is
    // handed to a detached task to keep large copies off the main thread.
    nonisolated(unsafe) private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    // MARK: - Transfer

    /// Names in `sources` that already exist in `destination`.
    public func collisions(for sources: [URL], in destination: URL) -> [URL] {
        sources.filter { source in
            let target = destination.appendingPathComponent(source.lastPathComponent)
            // A source already sitting in the destination is a no-op, not a clash.
            guard target.standardizedFileURL != source.standardizedFileURL else { return false }
            return fileManager.fileExists(atPath: target.path)
        }
    }

    public func copy(_ sources: [URL], to destination: URL, policy: CollisionPolicy) -> OperationReport {
        transfer(sources, to: destination, kind: .copy, policy: policy)
    }

    public func move(_ sources: [URL], to destination: URL, policy: CollisionPolicy) -> OperationReport {
        transfer(sources, to: destination, kind: .move, policy: policy)
    }

    public func transfer(
        _ sources: [URL],
        to destination: URL,
        kind: TransferKind,
        policy: CollisionPolicy
    ) -> OperationReport {
        var report = OperationReport()

        guard isDirectory(destination) else {
            for source in sources {
                report.failures.append(.init(url: source, message: "Destination is not a folder"))
            }
            return report
        }

        for source in sources {
            let name = source.lastPathComponent
            var target = destination.appendingPathComponent(name)

            // Transferring onto itself: nothing to do.
            if target.standardizedFileURL == source.standardizedFileURL {
                report.skipped.append(source)
                continue
            }
            // A folder cannot swallow itself; FileManager would either fail
            // obscurely or recurse, so reject it up front.
            if Self.isSameOrDescendant(destination, of: source) {
                report.failures.append(
                    .init(url: source, message: "Cannot \(kind.verb) a folder into itself or one of its own subfolders")
                )
                continue
            }
            guard fileManager.fileExists(atPath: source.path) else {
                report.failures.append(.init(url: source, message: "Source no longer exists"))
                continue
            }

            if fileManager.fileExists(atPath: target.path) {
                switch policy {
                case .skip:
                    report.skipped.append(source)
                    continue
                case .autoRename:
                    target = Self.uniqueURL(for: name, in: destination, fileManager: fileManager)
                case .overwrite:
                    // Deliberately Trash rather than remove: an overwrite stays
                    // recoverable from Finder. This app never unlinks silently.
                    do {
                        try fileManager.trashItem(at: target, resultingItemURL: nil)
                    } catch {
                        report.failures.append(
                            .init(url: source, message: "Could not move the existing item to the Trash: \(error.localizedDescription)")
                        )
                        continue
                    }
                }
            }

            do {
                switch kind {
                case .copy: try fileManager.copyItem(at: source, to: target)
                case .move: try fileManager.moveItem(at: source, to: target)
                }
                report.succeeded.append(target)
            } catch {
                report.failures.append(.init(url: source, message: error.localizedDescription))
            }
        }
        return report
    }

    // MARK: - Delete

    /// Moves items to the Trash. There is intentionally no permanent-delete API
    /// in this type; losing data must never be one keystroke away.
    public func trash(_ urls: [URL]) -> OperationReport {
        var report = OperationReport()
        for url in urls {
            do {
                try fileManager.trashItem(at: url, resultingItemURL: nil)
                report.succeeded.append(url)
            } catch {
                report.failures.append(.init(url: url, message: error.localizedDescription))
            }
        }
        return report
    }

    /// Finder's Duplicate: a copy beside the original under a free name.
    ///
    /// Not `transfer` into the same folder — that is defined as a no-op, and
    /// has to stay one, or dropping a selection back where it came from would
    /// start cloning files.
    public func duplicate(_ urls: [URL]) -> OperationReport {
        var report = OperationReport()
        for url in urls {
            guard fileManager.fileExists(atPath: url.path) else {
                report.failures.append(.init(url: url, message: "Source no longer exists"))
                continue
            }
            let parent = url.deletingLastPathComponent()
            let target = Self.uniqueURL(
                for: url.lastPathComponent,
                in: parent,
                fileManager: fileManager
            )
            do {
                try fileManager.copyItem(at: url, to: target)
                report.succeeded.append(target)
            } catch {
                report.failures.append(.init(url: url, message: error.localizedDescription))
            }
        }
        return report
    }

    // MARK: - Create / rename

    @discardableResult
    public func createDirectory(named name: String, in parent: URL) throws -> URL {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let validated = Self.validate(name: trimmed) else {
            throw OperationError.invalidName(trimmed)
        }
        let target = parent.appendingPathComponent(validated)
        guard !fileManager.fileExists(atPath: target.path) else {
            throw OperationError.alreadyExists(validated)
        }
        try fileManager.createDirectory(at: target, withIntermediateDirectories: false)
        return target
    }

    @discardableResult
    public func rename(_ url: URL, to newName: String) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let validated = Self.validate(name: trimmed) else {
            throw OperationError.invalidName(trimmed)
        }
        guard validated != url.lastPathComponent else { return url }
        let target = url.deletingLastPathComponent().appendingPathComponent(validated)
        // Case-only renames ("notes" -> "Notes") hit this on case-insensitive
        // APFS, where fileExists is true for the source itself.
        let isCaseOnlyRename = target.standardizedFileURL.path
            .compare(url.standardizedFileURL.path, options: .caseInsensitive) == .orderedSame
        if fileManager.fileExists(atPath: target.path), !isCaseOnlyRename {
            throw OperationError.alreadyExists(validated)
        }
        try fileManager.moveItem(at: url, to: target)
        return target
    }

    // MARK: - Helpers

    /// Finder-style de-duplication: `notes.md` -> `notes 2.md` -> `notes 3.md`.
    public static func uniqueURL(for name: String, in directory: URL, fileManager: FileManager = .default) -> URL {
        var candidate = directory.appendingPathComponent(name)
        guard fileManager.fileExists(atPath: candidate.path) else { return candidate }

        let ext = candidate.pathExtension
        let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path), counter < 10_000 {
            let attempt = ext.isEmpty ? "\(stem) \(counter)" : "\(stem) \(counter).\(ext)"
            candidate = directory.appendingPathComponent(attempt)
            counter += 1
        }
        return candidate
    }

    /// True when `candidate` is `ancestor` itself or lives underneath it.
    /// Symlinks are resolved so a linked path cannot sneak past the check.
    static func isSameOrDescendant(_ candidate: URL, of ancestor: URL) -> Bool {
        let child = candidate.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let parent = ancestor.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        guard child.count >= parent.count else { return false }
        return Array(child.prefix(parent.count)) == parent
    }

    /// Rejects empty names, path separators, and the directory aliases. Returns
    /// nil when the name is unusable.
    static func validate(name: String) -> String? {
        guard !name.isEmpty, name != ".", name != ".." else { return nil }
        guard !name.contains("/"), !name.contains("\0") else { return nil }
        return name
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }
}

public enum OperationError: LocalizedError, Equatable {
    case invalidName(String)
    case alreadyExists(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName(let name):
            return name.isEmpty ? "Enter a name" : "'\(name)' is not a usable name"
        case .alreadyExists(let name):
            return "'\(name)' already exists"
        }
    }
}
