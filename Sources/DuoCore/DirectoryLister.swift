import Foundation

/// Reads a directory into `FileItem` rows.
public struct DirectoryLister: Sendable {

    private static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isSymbolicLinkKey,
        .isHiddenKey,
        .fileSizeKey,
        .totalFileAllocatedSizeKey,
        .contentModificationDateKey,
        .nameKey,
    ]

    nonisolated(unsafe) private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    /// Contents of `directory`, unsorted. Throws if the directory cannot be read
    /// (missing, or no permission — the caller surfaces that to the pane).
    public func list(_ directory: URL, showHidden: Bool) throws -> [FileItem] {
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(Self.resourceKeys),
            options: showHidden ? [] : [.skipsHiddenFiles]
        )
        return urls.map(Self.makeItem)
    }

    /// The synthetic `..` row, or nil when `directory` is the filesystem root.
    public func parentItem(of directory: URL) -> FileItem? {
        let current = directory.standardizedFileURL
        guard current.path != "/" else { return nil }
        return FileItem(
            url: current.deletingLastPathComponent(),
            name: "..",
            isDirectory: true,
            isParentLink: true
        )
    }

    static func makeItem(_ url: URL) -> FileItem {
        let values = try? url.resourceValues(forKeys: resourceKeys)
        let isDirectory = values?.isDirectory ?? false
        // Directory sizes are not meaningful here; computing them means walking
        // the tree, which is a separate explicit action (not yet implemented).
        let size: Int64 = isDirectory
            ? 0
            : Int64(values?.fileSize ?? values?.totalFileAllocatedSize ?? 0)
        return FileItem(
            url: url,
            name: values?.name ?? url.lastPathComponent,
            isDirectory: isDirectory,
            isSymlink: values?.isSymbolicLink ?? false,
            isHidden: values?.isHidden ?? false,
            size: size,
            modified: values?.contentModificationDate ?? .distantPast
        )
    }
}
