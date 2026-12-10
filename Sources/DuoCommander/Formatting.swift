import AppKit
import DuoCore
import Foundation

enum Format {

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yy-MM-dd HH:mm"
        return formatter
    }()

    static func size(_ item: FileItem) -> String {
        if item.isParentLink { return "" }
        if item.isDirectory { return "––" }
        return byteFormatter.string(fromByteCount: item.size)
    }

    static func modified(_ item: FileItem) -> String {
        if item.isParentLink || item.modified == .distantPast { return "" }
        return dateFormatter.string(from: item.modified)
    }

    static func totalSize(_ items: [FileItem]) -> String {
        let total = items.filter { !$0.isDirectory && !$0.isParentLink }
            .reduce(Int64(0)) { $0 + $1.size }
        return byteFormatter.string(fromByteCount: total)
    }
}

/// File icons come from Launch Services, which is slow enough to matter while
/// scrolling, so they are cached by extension. Every regular `.txt` shares one
/// icon, so caching per extension rather than per file is enough.
@MainActor
enum IconCache {

    private static var cache: [String: NSImage] = [:]

    static func icon(for item: FileItem) -> NSImage {
        if item.isDirectory {
            let key = item.isSymlink ? "__dir_link__" : "__dir__"
            if let cached = cache[key] { return cached }
            let icon = NSWorkspace.shared.icon(forFileType: NSFileTypeForHFSTypeCode(OSType(kGenericFolderIcon)))
            cache[key] = icon
            return icon
        }
        let key = item.ext.isEmpty ? "__file__" : item.ext
        if let cached = cache[key] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: item.url.path)
        cache[key] = icon
        return icon
    }
}
