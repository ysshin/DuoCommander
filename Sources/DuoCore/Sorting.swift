import Foundation

public enum SortField: String, CaseIterable, Sendable, Codable {
    case name, ext, size, modified

    public var label: String {
        switch self {
        case .name: return "Name"
        case .ext: return "Kind"
        case .size: return "Size"
        case .modified: return "Modified"
        }
    }
}

public struct SortSpec: Sendable, Equatable, Codable {
    public var field: SortField
    public var ascending: Bool
    public var directoriesFirst: Bool

    public init(field: SortField = .name, ascending: Bool = true, directoriesFirst: Bool = true) {
        self.field = field
        self.ascending = ascending
        self.directoriesFirst = directoriesFirst
    }
}

public enum Sorter {

    /// Sorts rows for display. Invariants, in order of precedence:
    /// 1. `..` is always first, regardless of field or direction.
    /// 2. Directories group before files when `directoriesFirst`.
    /// 3. The chosen field decides, with name as the tie-breaker so the order
    ///    is stable and predictable across reloads.
    public static func sort(_ items: [FileItem], by order: SortSpec) -> [FileItem] {
        items.sorted { a, b in
            if a.isParentLink != b.isParentLink { return a.isParentLink }
            if order.directoriesFirst, a.isDirectory != b.isDirectory { return a.isDirectory }

            let result: Bool
            switch order.field {
            case .name:
                return applyDirection(compareNames(a, b), order.ascending) ?? false
            case .ext:
                if a.ext == b.ext { return compareNames(a, b) == .orderedAscending }
                result = a.ext < b.ext
            case .size:
                if a.size == b.size { return compareNames(a, b) == .orderedAscending }
                result = a.size < b.size
            case .modified:
                if a.modified == b.modified { return compareNames(a, b) == .orderedAscending }
                result = a.modified < b.modified
            }
            return order.ascending ? result : !result
        }
    }

    /// Finder-style natural ordering, so `file2` sorts before `file10`.
    private static func compareNames(_ a: FileItem, _ b: FileItem) -> ComparisonResult {
        a.name.localizedStandardCompare(b.name)
    }

    private static func applyDirection(_ result: ComparisonResult, _ ascending: Bool) -> Bool? {
        guard result != .orderedSame else { return nil }
        let isAscending = result == .orderedAscending
        return ascending ? isAscending : !isAscending
    }
}
