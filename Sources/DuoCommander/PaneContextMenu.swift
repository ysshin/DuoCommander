import AppKit
import DuoCore

/// A menu item that runs a closure.
///
/// `NSMenuItem` wants a target and a selector, which for a menu built fresh on
/// every right-click means a controller object per item. Carrying the closure
/// on the item instead keeps the menu a description of what the items do rather
/// than a web of selectors.
final class ActionMenuItem: NSMenuItem {

    private let handler: () -> Void

    init(
        _ title: String,
        shortcut: String = "",
        image: NSImage? = nil,
        isEnabled: Bool = true,
        state: NSControl.StateValue = .off,
        handler: @escaping () -> Void
    ) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        self.isEnabled = isEnabled
        self.state = state
        self.image = image
        // The chord is shown as plain text rather than as a real key
        // equivalent: the keymap is user data owned by `KeyRouter`, and giving
        // the menu its own equivalents would mean two places deciding what a
        // key does.
        if !shortcut.isEmpty {
            self.title = title
            let spacing = String(repeating: " ", count: 3)
            self.title = "\(title)\(spacing)\(shortcut)"
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { handler() }
}

/// Builds the right-click menus for a pane.
///
/// Finder's own contextual menu cannot be borrowed — it is built inside Finder,
/// and the extensions that add to it (Dropbox, version control helpers) are
/// loaded into Finder, not into other apps. What *is* available to any app is
/// everything the system offers about a file: the real "Open With" list from
/// Launch Services, Quick Look, the Share sheet, and Finder's Get Info window.
/// This menu is those, plus the operations this app already has, in the order
/// Finder puts them.
@MainActor
struct PaneContextMenu {

    let state: AppState
    let side: Side

    private var pane: PaneModel { state.pane(side) }

    /// Menu for a right-click on `item`.
    ///
    /// Right-clicking a row that is already selected acts on the whole
    /// selection; right-clicking outside it selects that row first. Finder
    /// behaves the same way, and the alternative — a menu whose items act on
    /// rows the user cannot see highlighted — is how people delete the wrong
    /// file.
    func menu(for index: Int) -> NSMenu? {
        state.active = side
        guard let item = pane.item(at: index) else { return backgroundMenu() }

        // Inside the selection, the selection is left exactly as it is — the
        // menu is about to act on all of it, so moving the cursor would only
        // change what a later keystroke means.
        if !pane.isSelected(item) {
            pane.selectOnly(at: index)
        }

        // The `..` row is navigation, not a file, so it gets the folder menu.
        guard !item.isParentLink else { return backgroundMenu() }

        let targets = pane.actionTargets
        guard !targets.isEmpty else { return backgroundMenu() }

        let menu = NSMenu()
        let plural = targets.count > 1
        let countSuffix = plural ? " (\(targets.count) items)" : ""

        menu.addItem(ActionMenuItem("Open", shortcut: "↩") {
            state.perform(.openItem)
        })
        if let openWith = openWithMenu(for: targets) {
            let item = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
            item.submenu = openWith
            menu.addItem(item)
        }
        menu.addItem(ActionMenuItem("Quick Look", shortcut: "Space") {
            state.quickLook(targets, startingAt: 0)
        })

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(
            "Copy to Other Pane\(countSuffix)",
            shortcut: state.shortcutLabel(for: .copyToOtherPane)
        ) {
            state.perform(.copyToOtherPane)
        })
        menu.addItem(ActionMenuItem(
            "Move to Other Pane\(countSuffix)",
            shortcut: state.shortcutLabel(for: .moveToOtherPane)
        ) {
            state.perform(.moveToOtherPane)
        })
        menu.addItem(ActionMenuItem(
            "Compare with Other Pane",
            shortcut: state.shortcutLabel(for: .compare)
        ) {
            state.perform(.compare)
        })

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(
            "Rename…",
            shortcut: state.shortcutLabel(for: .rename),
            isEnabled: !plural
        ) {
            state.perform(.rename)
        })
        menu.addItem(ActionMenuItem("Duplicate") { state.perform(.duplicate) })
        menu.addItem(ActionMenuItem(plural ? "Compress \(targets.count) Items" : "Compress") {
            state.perform(.compress)
        })
        menu.addItem(ActionMenuItem(
            "Move to Trash\(countSuffix)",
            shortcut: state.shortcutLabel(for: .trash)
        ) {
            state.perform(.trash)
        })

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Copy", shortcut: state.shortcutLabel(for: .copyToClipboard)) {
            state.perform(.copyToClipboard)
        })
        menu.addItem(ActionMenuItem(plural ? "Copy Pathnames" : "Copy Pathname", shortcut: "⌥⌘C") {
            copyPaths(targets)
        })

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Get Info", shortcut: state.shortcutLabel(for: .getInfo)) {
            state.perform(.getInfo)
        })
        menu.addItem(ActionMenuItem(
            "Reveal in Finder",
            shortcut: state.shortcutLabel(for: .openInFinder)
        ) {
            state.perform(.openInFinder)
        })
        menu.addItem(ActionMenuItem(
            "Open Terminal Here",
            shortcut: state.shortcutLabel(for: .openTerminal)
        ) {
            state.perform(.openTerminal)
        })
        menu.addItem(ActionMenuItem("Edit", shortcut: state.shortcutLabel(for: .edit)) {
            state.perform(.edit)
        })

        menu.addItem(.separator())
        menu.addItem(shareItem(for: targets))
        return menu
    }

    /// Menu for a right-click on empty space, the header, the footer, or `..`.
    func backgroundMenu() -> NSMenu? {
        state.active = side
        let menu = NSMenu()
        let folderName = Self.shortened(DisplayPath.folderName(pane.directory))

        menu.addItem(ActionMenuItem("New Folder", shortcut: state.shortcutLabel(for: .newFolder)) {
            state.perform(.newFolder)
        })

        let pasteable = Clipboard.read()
        menu.addItem(ActionMenuItem(
            pasteable.count > 1 ? "Paste \(pasteable.count) Items" : "Paste Item",
            shortcut: state.shortcutLabel(for: .pasteFromClipboard),
            isEnabled: !pasteable.isEmpty
        ) {
            state.perform(.pasteFromClipboard)
        })

        menu.addItem(.separator())
        let sortItem = NSMenuItem(title: "Sort By", action: nil, keyEquivalent: "")
        sortItem.submenu = sortMenu()
        menu.addItem(sortItem)
        menu.addItem(ActionMenuItem(
            "Show Hidden Files",
            shortcut: state.shortcutLabel(for: .toggleHidden),
            state: pane.showHidden ? .on : .off
        ) {
            state.perform(.toggleHidden)
        })
        menu.addItem(ActionMenuItem("Refresh", shortcut: state.shortcutLabel(for: .refresh)) {
            state.perform(.refresh)
        })

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Select All", shortcut: state.shortcutLabel(for: .selectAll)) {
            state.perform(.selectAll)
        })
        menu.addItem(ActionMenuItem("Go to Folder…", shortcut: state.shortcutLabel(for: .goToPath)) {
            state.perform(.goToPath)
        })
        menu.addItem(ActionMenuItem(
            "Find in \(folderName)…",
            shortcut: state.shortcutLabel(for: .findInFolder)
        ) {
            state.perform(.findInFolder)
        })

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(
            "Reveal \(folderName) in Finder",
            shortcut: state.shortcutLabel(for: .openInFinder)
        ) {
            state.perform(.openInFinder)
        })
        menu.addItem(ActionMenuItem(
            "Open Terminal Here",
            shortcut: state.shortcutLabel(for: .openTerminal)
        ) {
            state.perform(.openTerminal)
        })
        menu.addItem(ActionMenuItem("Copy Pathname", shortcut: "⌥⌘C") {
            copyPaths([pane.directory])
        })

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(
            "Follow Other Pane's Folder",
            shortcut: state.shortcutLabel(for: .syncPanes)
        ) {
            state.perform(.syncPanes)
        })
        menu.addItem(ActionMenuItem(
            "Add to Favorites",
            shortcut: state.shortcutLabel(for: .addFavorite)
        ) {
            state.perform(.addFavorite)
        })
        return menu
    }

    /// Keeps a folder name from stretching the menu across the screen. Menu
    /// titles are not a place to read a long name in full; the middle goes
    /// because the ends are what identify it.
    static func shortened(_ name: String, limit: Int = 28) -> String {
        guard name.count > limit else { return name }
        let keep = (limit - 1) / 2
        return "\(name.prefix(keep))…\(name.suffix(keep))"
    }

    // MARK: - Submenus

    private func sortMenu() -> NSMenu {
        let menu = NSMenu()
        for field in SortField.allCases {
            let isCurrent = pane.sortSpec.field == field
            let arrow = isCurrent ? (pane.sortSpec.ascending ? "  ↑" : "  ↓") : ""
            menu.addItem(ActionMenuItem(
                "\(field.label)\(arrow)",
                state: isCurrent ? .on : .off
            ) {
                state.setSort(field: field, in: side)
            })
        }
        return menu
    }

    /// Every application Launch Services says can open these files.
    ///
    /// The real list, in the system's own preference order, with the default
    /// app first and marked — the same list Finder shows, because it is the
    /// same source.
    private func openWithMenu(for urls: [URL]) -> NSMenu? {
        guard let first = urls.first else { return nil }
        let workspace = NSWorkspace.shared
        var candidates = workspace.urlsForApplications(toOpen: first)

        // For a multi-file selection, only apps that can open all of them.
        if urls.count > 1 {
            let others = urls.dropFirst().map { Set(workspace.urlsForApplications(toOpen: $0)) }
            candidates = candidates.filter { candidate in
                others.allSatisfy { $0.contains(candidate) }
            }
        }

        let menu = NSMenu()
        let defaultApp = workspace.urlForApplication(toOpen: first)
        if let defaultApp {
            menu.addItem(openWithItem(defaultApp, urls: urls, suffix: "  (default)"))
            menu.addItem(.separator())
        }
        for app in candidates where app != defaultApp {
            menu.addItem(openWithItem(app, urls: urls))
        }
        if menu.items.isEmpty {
            menu.addItem(ActionMenuItem("No applications", isEnabled: false) {})
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Other…") { chooseApplication(for: urls) })
        return menu
    }

    private func openWithItem(_ app: URL, urls: [URL], suffix: String = "") -> NSMenuItem {
        let name = FileManager.default.displayName(atPath: app.path)
            .replacingOccurrences(of: ".app", with: "")
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icon.size = NSSize(width: 16, height: 16)
        return ActionMenuItem("\(name)\(suffix)", image: icon) {
            open(urls, with: app)
        }
    }

    private func open(_ urls: [URL], with app: URL) {
        NSWorkspace.shared.open(
            urls,
            withApplicationAt: app,
            configuration: NSWorkspace.OpenConfiguration()
        ) { _, error in
            guard let error else { return }
            Task { @MainActor in
                state.setStatus("Could not open: \(error.localizedDescription)")
            }
        }
    }

    private func chooseApplication(for urls: [URL]) {
        let panel = NSOpenPanel()
        panel.message = "Choose an application to open with"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let app = panel.url else { return }
        open(urls, with: app)
    }

    /// The system Share sheet.
    ///
    /// A picker has to be shown relative to a view that is still on screen once
    /// the menu has closed, so it hangs off the window's content view. The
    /// anchor is resolved when the item is *clicked* rather than when the menu
    /// is built: at build time `keyWindow` can still be nil, and a Share item
    /// that quietly fails to appear is worse than one that opens somewhere
    /// slightly odd.
    private func shareItem(for urls: [URL]) -> NSMenuItem {
        ActionMenuItem("Share…") {
            guard let anchor = NSApp.keyWindow?.contentView
                ?? NSApp.mainWindow?.contentView
                ?? NSApp.windows.first(where: \.isVisible)?.contentView
            else {
                state.setStatus("Could not open the share sheet")
                return
            }
            let picker = NSSharingServicePicker(items: urls)
            picker.show(relativeTo: .zero, of: anchor, preferredEdge: .minY)
        }
    }

    private func copyPaths(_ urls: [URL]) {
        let text = urls.map(\.path).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        state.setStatus(urls.count == 1 ? "Copied the path" : "Copied \(urls.count) paths")
    }
}
