import Foundation

/// Every user-triggerable operation, as a stable name. Keys are bound to these
/// in the config file, so the set of actions is the app's public vocabulary —
/// renaming a case is a breaking change to users' configs.
public enum Action: String, CaseIterable, Sendable, Codable {

    // Navigation
    case cursorUp
    case cursorDown
    case cursorPageUp
    case cursorPageDown
    case cursorTop
    case cursorBottom
    case openItem
    case goParent
    case switchPane
    /// Prompts for a path and sends the active pane there.
    case goToPath
    /// Opens the find box: searches this folder and everything under it.
    case findInFolder

    // Favorites — one case per slot, because a key binding carries no
    // argument: the keymap stays a flat `chord -> action` table.
    case goFavorite1
    case goFavorite2
    case goFavorite3
    case goFavorite4
    case goFavorite5
    /// Saves the active pane's folder in the first free slot.
    case addFavorite

    // Selection — the `…Extend` variants grow the selection instead of
    // collapsing it to the focused row.
    case cursorUpExtend
    case cursorDownExtend
    case cursorPageUpExtend
    case cursorPageDownExtend
    case cursorTopExtend
    case cursorBottomExtend
    case selectAll
    case collapseSelection
    /// Adds or removes the focused row without moving. Unbound by default.
    case toggleSelectionAtCursor

    // File operations
    case copyToOtherPane
    case moveToOtherPane
    case rename
    case newFolder
    case trash
    /// A copy beside the original, under a free name.
    case duplicate
    /// Zip the selection next to it.
    case compress

    // Clipboard. Finder's ⌘C/⌘V, which move file *references* — distinct
    // from this app's ⌃C, which copies into the other pane straight away.
    case copyToClipboard
    case pasteFromClipboard

    // External tools
    case edit
    case view
    case openInFinder
    case openTerminal
    /// In-app preview panel, as Space does in Finder.
    case quickLook
    /// Finder's Get Info window, for the focused items.
    case getInfo
    /// Compares the focused item in each pane, in the configured diff tool.
    case compare

    // View / app
    case refresh
    case toggleHidden
    /// Sends the focused pane to the other pane's folder.
    ///
    /// One direction, not two. The pane you are looking at is the one you can
    /// see is in the wrong place, so "make this one match that one" is the move
    /// that needs a key; having its mirror image on a second key meant stopping
    /// to work out which key moved which pane.
    case syncPanes
    case reloadConfig
    /// Text size for the whole window, in fixed steps.
    case zoomIn
    case zoomOut
    case zoomReset

    public var label: String {
        switch self {
        case .cursorUp: return "Up"
        case .cursorDown: return "Down"
        case .cursorPageUp: return "Page up"
        case .cursorPageDown: return "Page down"
        case .cursorTop: return "Top"
        case .cursorBottom: return "Bottom"
        case .openItem: return "Open / enter folder"
        case .goParent: return "Parent folder"
        case .switchPane: return "Switch pane"
        case .goToPath: return "Go to folder…"
        case .findInFolder: return "Find in folder…"
        case .goFavorite1: return "Go to favorite 1"
        case .goFavorite2: return "Go to favorite 2"
        case .goFavorite3: return "Go to favorite 3"
        case .goFavorite4: return "Go to favorite 4"
        case .goFavorite5: return "Go to favorite 5"
        case .addFavorite: return "Add folder to favorites"
        case .cursorUpExtend: return "Extend selection up"
        case .cursorDownExtend: return "Extend selection down"
        case .cursorPageUpExtend: return "Extend selection page up"
        case .cursorPageDownExtend: return "Extend selection page down"
        case .cursorTopExtend: return "Extend selection to top"
        case .cursorBottomExtend: return "Extend selection to bottom"
        case .selectAll: return "Select all"
        case .collapseSelection: return "Collapse selection"
        case .toggleSelectionAtCursor: return "Toggle selection at cursor"
        case .copyToOtherPane: return "Copy to other pane"
        case .moveToOtherPane: return "Move to other pane"
        case .rename: return "Rename"
        case .newFolder: return "New folder"
        case .trash: return "Move to Trash"
        case .duplicate: return "Duplicate"
        case .compress: return "Compress"
        case .copyToClipboard: return "Copy"
        case .pasteFromClipboard: return "Paste"
        case .edit: return "Open in editor"
        case .view: return "Open in viewer"
        case .openInFinder: return "Reveal in Finder"
        case .openTerminal: return "Open terminal here"
        case .quickLook: return "Quick Look"
        case .getInfo: return "Get Info"
        case .compare: return "Compare left and right"
        case .refresh: return "Refresh"
        case .toggleHidden: return "Toggle hidden files"
        case .syncPanes: return "Follow the other pane's folder"
        case .reloadConfig: return "Reload configuration"
        case .zoomIn: return "Bigger text"
        case .zoomOut: return "Smaller text"
        case .zoomReset: return "Actual size"
        }
    }

    /// Favorite slot this action goes to, or nil when it is not one of the
    /// `goFavoriteN` cases. Lets the dispatcher handle all five in one line.
    public var favoriteSlot: Int? {
        switch self {
        case .goFavorite1: return 1
        case .goFavorite2: return 2
        case .goFavorite3: return 3
        case .goFavorite4: return 4
        case .goFavorite5: return 5
        default: return nil
        }
    }

    /// `goFavoriteN` for a 1-based slot, for building menus from the slot list.
    public static func goFavorite(slot: Int) -> Action? {
        allCases.first { $0.favoriteSlot == slot }
    }

    /// True when the action changes files on disk. Used to decide whether a
    /// confirmation or collision prompt is warranted.
    public var mutatesFiles: Bool {
        switch self {
        case .copyToOtherPane, .moveToOtherPane, .rename, .newFolder, .trash,
             .duplicate, .compress, .pasteFromClipboard:
            return true
        default:
            return false
        }
    }
}
