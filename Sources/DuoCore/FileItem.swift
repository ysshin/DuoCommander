import Foundation

/// One row in a pane. Also used for the synthetic `..` parent row, which is
/// flagged with `isParentLink` so sorting can pin it to the top and file
/// operations can refuse to act on it.
public struct FileItem: Identifiable, Hashable, Sendable {
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let isHidden: Bool
    public let size: Int64
    public let modified: Date
    public let isParentLink: Bool

    public var id: URL { url }

    public init(
        url: URL,
        name: String,
        isDirectory: Bool,
        isSymlink: Bool = false,
        isHidden: Bool = false,
        size: Int64 = 0,
        modified: Date = .distantPast,
        isParentLink: Bool = false
    ) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.isHidden = isHidden
        self.size = size
        self.modified = modified
        self.isParentLink = isParentLink
    }

    /// Lowercased extension, empty for directories and extension-less files.
    public var ext: String {
        isDirectory ? "" : url.pathExtension.lowercased()
    }
}
