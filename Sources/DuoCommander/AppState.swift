import AppKit
import DuoCore
import Foundation
import Observation

/// Modal prompts. Anything that mutates files and is not trivially reversible
/// goes through one of these.
enum Dialog: Identifiable {
    case rename(FileItem)
    case newFolder
    /// Type a path and go there. Total Commander reaches this by pressing
    /// Rename on the `..` row, which is also how it works here.
    case goToPath(initial: String)
    /// Rename a favorite slot's label.
    case renameFavorite(slot: Int, name: String, path: String)
    /// Find box, searching `root` and everything under it.
    case find(root: URL)
    case confirmTrash([URL])
    case collision(kind: TransferKind, sources: [URL], destination: URL, conflicts: [URL])
    case report(OperationReport)
    case message(title: String, detail: String)
    case help

    var id: String {
        switch self {
        case .rename(let item):     return "rename:\(item.url.path)"
        case .newFolder:            return "newFolder"
        case .goToPath:             return "goToPath"
        case .renameFavorite(let slot, _, _): return "renameFavorite:\(slot)"
        case .find(let root):       return "find:\(root.path)"
        case .confirmTrash:         return "confirmTrash"
        case .collision:            return "collision"
        case .report:               return "report"
        case .message(let title, _): return "message:\(title)"
        case .help:                 return "help"
        }
    }
}

@MainActor
@Observable
final class AppState {

    private(set) var configuration: Configuration
    private(set) var keymap: Keymap
    private(set) var configWarnings: [String] = []
    /// Saved folders, addressed by slot. Written to disk on every change, so
    /// clicking a chip never leaves the bar and the file disagreeing.
    private(set) var favorites: Favorites

    let left: PaneModel
    let right: PaneModel
    var active: Side = .left

    var dialog: Dialog?
    var isBusy = false
    /// Transient one-line note in the status bar. Set through `setStatus`,
    /// never assigned directly, so it cannot outlive its moment.
    private(set) var statusMessage: String?
    /// Text size for the whole window. Lives here rather than in the config
    /// file: ⌘+ changes it, and the config file is the user's own to write.
    private(set) var textScale: Double = TextScale.default
    private(set) var typeahead = Typeahead()

    private let store = ConfigurationStore()
    private let sessions = SessionStore()
    private let favoritesStore = FavoritesStore()
    private let ops = FileOperations()

    /// Last value written to the session file, so a save only touches disk when
    /// something actually changed. Starts nil rather than at the launch state,
    /// so the first save always creates the file.
    private var savedSession: Session?
    private var terminationObserver: (any NSObjectProtocol)?
    /// Pending clear of `statusMessage`.
    private var statusExpiry: Task<Void, Never>?

    var activePane: PaneModel { active == .left ? left : right }
    var otherPane: PaneModel { active == .left ? right : left }

    init() {
        // Give the user a file to edit on first launch, so "configurable" is
        // discoverable rather than documented-only.
        store.writeStarterIfMissing()
        let loaded = store.load()
        configuration = loaded.configuration
        keymap = loaded.keymap
        configWarnings = loaded.warnings
        favorites = favoritesStore.loadOrSeed()

        let startup = Startup.resolve(
            configuration: loaded.configuration,
            session: sessions.load()
        )
        active = startup.active
        textScale = startup.textScale

        left = PaneModel(
            side: .left,
            directory: startup.left,
            sortSpec: startup.leftSort,
            showHidden: loaded.configuration.showHidden
        )
        right = PaneModel(
            side: .right,
            directory: startup.right,
            sortSpec: startup.rightSort,
            showHidden: loaded.configuration.showHidden
        )

        if !configWarnings.isEmpty {
            dialog = .message(
                title: "Configuration warning",
                detail: configWarnings.joined(separator: "\n")
            )
        }
        observeTermination()
    }

    var configFileURL: URL { store.fileURL }

    // MARK: - Session

    /// ⌘Q is the common exit, but the app can also be quit from the Dock or
    /// logged out from under, so the state is written whenever it changes
    /// rather than only on the way out.
    private func observeTermination() {
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveSession() }
        }
    }

    /// Writes the current folders and text size, if they differ from what is on
    /// disk. Cheap enough to call after any action; silent on failure, because
    /// losing the restore position is not worth interrupting anyone over.
    ///
    /// Written even when `restoreLastDirectories` is off, because the file also
    /// holds the zoom level now. Whether the folders are *read back* is still
    /// that setting's business, and `Startup.resolve` is where it is honoured.
    func saveSession() {
        let current = Session(
            left: left.directory,
            right: right.directory,
            active: active,
            textScale: textScale,
            leftSort: SavedSort(left.sortSpec),
            rightSort: SavedSort(right.sortSpec)
        )
        guard current != savedSession else { return }
        savedSession = current
        sessions.save(current)
    }

    // MARK: - Status line

    /// How long a note stays up. Long enough to read after a copy finishes,
    /// short enough that it does not become the permanent contents of the bar.
    private static let statusLifetime: Duration = .seconds(6)

    /// Shows a note, replacing any note already up, and clears it again on its
    /// own.
    ///
    /// It expires because the status bar's other job is showing the key hints
    /// (Rename, Edit, Copy…), and a message that never left took that row away
    /// for the rest of the session.
    func setStatus(_ message: String?) {
        statusExpiry?.cancel()
        statusExpiry = nil
        statusMessage = message
        guard message != nil else { return }
        statusExpiry = Task { [weak self] in
            try? await Task.sleep(for: AppState.statusLifetime)
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }

    // MARK: - Sorting

    /// Sorts a pane by `field`, or reverses it when it is already sorted by
    /// that field.
    ///
    /// Routed through here rather than called on the pane directly, by the
    /// column headers, the right-click menu and the View menu alike — it is
    /// the only place that knows the choice has to outlive the launch.
    func setSort(field: SortField, in side: Side) {
        active = side
        pane(side).setSort(field: field)
        saveSession()
    }

    func setSortOnActivePane(field: SortField) {
        setSort(field: field, in: active)
    }

    // MARK: - Zoom

    /// Sets the text size and says so, because the top and bottom bars both
    /// grow silently and a step of 15% on its own can read as a redraw glitch.
    /// Already at the end of the ladder is reported too, so ⌘- that does
    /// nothing is not mistaken for a dead key.
    func setTextScale(_ value: Double) {
        let next = TextScale.normalize(value)
        guard next != textScale else {
            setStatus("Text size is already \(TextScale.label(next))")
            return
        }
        textScale = next
        setStatus("Text size \(TextScale.label(next))")
        saveSession()
    }

    // MARK: - Type to select

    /// Feeds a typed character to the active pane's prefix search.
    /// Returns true when the key was consumed.
    func typeToSelect(_ character: Character) -> Bool {
        guard configuration.typeToSelect else { return false }
        guard Typeahead.isTypeable(character, hasPrefix: typeahead.isActive) else { return false }

        switch typeahead.append(character) {
        case .search(let prefix):
            let found = activePane.selectMatch(prefix: prefix)
            setStatus(found ? "Find: \(prefix)" : "Find: \(prefix) — no match")
        case .cycle(let prefix):
            // Same letter again: step to the next match, wrapping around.
            let found = activePane.selectMatch(prefix: prefix, startingAfter: activePane.cursor)
            setStatus(found ? "Find: \(prefix)" : "Find: \(prefix) — no match")
        }
        return true
    }

    private func clearTypeahead() {
        guard typeahead.isActive else { return }
        typeahead.clear()
        setStatus(nil)
    }

    // MARK: - Action dispatch

    /// Single entry point for every bound key and menu item. Keeping dispatch
    /// in one place is what lets the keymap be pure data.
    func perform(_ action: Action) {
        // While a prompt is open, keys belong to the prompt.
        guard dialog == nil || !action.mutatesFiles else { return }

        // Escape backs out of a search prefix first, and only collapses the
        // selection once there is no prefix left to cancel.
        if action == .collapseSelection, typeahead.isActive {
            clearTypeahead()
            return
        }
        clearTypeahead()

        // One line for all five slot keys; the slot lives in the action.
        if let slot = action.favoriteSlot {
            goToFavorite(slot: slot)
            saveSession()
            return
        }

        switch action {
        case .cursorUp:        activePane.moveCursor(by: -1)
        case .cursorDown:      activePane.moveCursor(by: 1)
        case .cursorPageUp:    activePane.moveCursor(by: -20)
        case .cursorPageDown:  activePane.moveCursor(by: 20)
        case .cursorTop:       activePane.cursorToTop()
        case .cursorBottom:    activePane.cursorToBottom()
        case .openItem:        openCurrent()
        case .goParent:        activePane.goParent()
        case .switchPane:      active = (active == .left) ? .right : .left
        case .goToPath:        requestGoToPath()
        case .findInFolder:    requestFind()
        case .addFavorite:     addCurrentFolderToFavorites()
        case .goFavorite1, .goFavorite2, .goFavorite3, .goFavorite4, .goFavorite5:
            break   // handled above, by slot

        case .cursorUpExtend:         activePane.moveCursor(by: -1, extending: true)
        case .cursorDownExtend:       activePane.moveCursor(by: 1, extending: true)
        case .cursorPageUpExtend:     activePane.moveCursor(by: -20, extending: true)
        case .cursorPageDownExtend:   activePane.moveCursor(by: 20, extending: true)
        case .cursorTopExtend:        activePane.cursorToTop(extending: true)
        case .cursorBottomExtend:     activePane.cursorToBottom(extending: true)
        case .selectAll:              activePane.selectAll()
        case .collapseSelection:      activePane.collapseSelection()
        case .toggleSelectionAtCursor: activePane.toggleSelectionAtCursor()

        case .copyToOtherPane: requestTransfer(.copy)
        case .moveToOtherPane: requestTransfer(.move)
        case .rename:          requestRename()
        case .newFolder:       dialog = .newFolder
        case .trash:           requestTrash()
        case .duplicate:       duplicateSelection()
        case .compress:        compressSelection()

        case .copyToClipboard:   copyToClipboard()
        case .pasteFromClipboard: pasteFromClipboard()

        case .edit:            launch(configuration.editor, label: "editor")
        case .view:            launch(configuration.viewer, label: "viewer")
        case .openInFinder:    revealInFinder()
        case .openTerminal:    launch(configuration.terminal, label: "terminal")
        case .quickLook:       toggleQuickLook()
        case .getInfo:         showGetInfo()
        case .compare:         compareAcrossPanes()

        case .refresh:         left.reload(); right.reload()
        case .toggleHidden:    left.toggleHidden(); right.toggleHidden()
        case .syncPanes:       followOtherPane()
        case .reloadConfig:    reloadConfiguration()

        case .zoomIn:          setTextScale(TextScale.zoomedIn(from: textScale))
        case .zoomOut:         setTextScale(TextScale.zoomedOut(from: textScale))
        case .zoomReset:       setTextScale(TextScale.default)
        }

        saveSession()
    }

    // MARK: - Open / launch

    private func openCurrent() {
        if let fileURL = activePane.open() {
            NSWorkspace.shared.open(fileURL)
        }
    }

    private func launch(_ command: ExternalCommand, label: String) {
        let pane = activePane
        let targets = pane.actionTargets
        guard !command.requiresFile || !targets.isEmpty else {
            setStatus("No file to open in the \(label)")
            return
        }
        let context = CommandContext(
            file: targets.first,
            files: targets,
            directory: pane.directory,
            otherDirectory: otherPane.directory
        )
        do {
            try CommandLauncher.launch(command, context: context)
            setStatus(nil)
        } catch {
            dialog = .message(
                title: "Could not launch the \(label)",
                detail: """
                \(error.localizedDescription)

                Check the \(label) command in your config file:
                \(store.fileURL.path)
                """
            )
        }
    }

    /// Moves the active pane to the other pane's folder.
    ///
    /// Guarded against the no-op case: `navigate` reloads and sends the cursor
    /// back to the top, so pressing this when both panes already agree would
    /// throw away the row you were on to achieve nothing.
    private func followOtherPane() {
        let destination = otherPane.directory
        guard activePane.directory.standardizedFileURL.path != destination.standardizedFileURL.path else {
            setStatus("Both panes are already in \(DisplayPath.folderName(destination))")
            return
        }
        activePane.navigate(to: destination)
        setStatus(nil)
    }

    // MARK: - Duplicate / compress

    private func duplicateSelection() {
        let targets = activePane.actionTargets
        guard !targets.isEmpty else {
            setStatus("Nothing to duplicate")
            return
        }
        isBusy = true
        let ops = self.ops
        Task {
            let report = await Task.detached { ops.duplicate(targets) }.value
            finish(report, verb: "duplicated")
        }
    }

    /// Zips the selection next to it, as Finder's Compress does.
    ///
    /// Shelled out to `ditto`/`zip` rather than written here: those are the
    /// tools that already handle resource forks, symlinks and permissions the
    /// way the rest of macOS expects, and a zip this app wrote itself would be
    /// subtly different from the one Finder writes.
    private func compressSelection() {
        let targets = activePane.actionTargets
        guard !targets.isEmpty else {
            setStatus("Nothing to compress")
            return
        }
        let directory = activePane.directory
        let archiveName = targets.count == 1
            ? targets[0].deletingPathExtension().lastPathComponent + ".zip"
            : "Archive.zip"
        let archive = FileOperations.uniqueURL(for: archiveName, in: directory)
        let names = targets.map(\.lastPathComponent)

        isBusy = true
        Task {
            let failure = await Task.detached { () -> String? in
                let process = Process()
                if targets.count == 1 {
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                    process.arguments = [
                        "-c", "-k", "--sequesterRsrc", "--keepParent",
                        names[0], archive.lastPathComponent,
                    ]
                } else {
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                    process.arguments = ["-r", "-q", archive.lastPathComponent] + names
                }
                process.currentDirectoryURL = directory
                let errors = Pipe()
                process.standardError = errors
                do {
                    try process.run()
                    let data = errors.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else {
                        let text = String(data: data, encoding: .utf8) ?? ""
                        return text.isEmpty ? "exit code \(process.terminationStatus)" : text
                    }
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value

            isBusy = false
            activePane.reload(.named(archive.lastPathComponent))
            if let failure {
                dialog = .message(title: "Could not compress", detail: failure)
            } else {
                setStatus("Compressed to \(archive.lastPathComponent)")
            }
        }
    }

    // MARK: - Clipboard

    private func copyToClipboard() {
        let targets = activePane.actionTargets
        guard !targets.isEmpty else {
            setStatus("Nothing to copy")
            return
        }
        guard Clipboard.write(targets) else {
            setStatus("Could not put that on the clipboard")
            return
        }
        setStatus(targets.count == 1
            ? "Copied \(targets[0].lastPathComponent)"
            : "Copied \(targets.count) items")
    }

    /// Pastes clipboard files into the active pane's folder, through the same
    /// collision prompt and report as every other transfer.
    func pasteFromClipboard() {
        let sources = Clipboard.read()
        guard !sources.isEmpty else {
            setStatus("The clipboard has no files")
            return
        }
        let destination = activePane.directory
        let conflicts = ops.collisions(for: sources, in: destination)
        if conflicts.isEmpty {
            run(.copy, sources: sources, destination: destination, policy: .skip)
        } else {
            dialog = .collision(
                kind: .copy,
                sources: sources,
                destination: destination,
                conflicts: conflicts
            )
        }
    }

    var clipboardHasFiles: Bool { Clipboard.hasFiles }

    // MARK: - Quick Look / Get Info

    private func toggleQuickLook() {
        let targets = activePane.actionTargets
        guard !targets.isEmpty else {
            // On the `..` row there is nothing to preview; previewing the
            // folder itself is what Reveal in Finder is for.
            setStatus("Nothing to preview")
            return
        }
        // Open on the row the cursor is on, not the first of the selection, so
        // the preview matches where the eye already is.
        let cursorURL = activePane.currentItem?.url
        let start = cursorURL.flatMap { targets.firstIndex(of: $0) } ?? 0
        QuickLook.shared.toggle(targets, startIndex: start)
    }

    func quickLook(_ urls: [URL], startingAt index: Int = 0) {
        guard !urls.isEmpty else { return }
        QuickLook.shared.show(urls, startIndex: index)
    }

    /// Finder's Get Info window.
    ///
    /// There is no public API for it, so Finder is asked to open its own —
    /// which needs the one-time automation permission. Denied is not an error
    /// worth a dialog: the status line says so and Reveal in Finder is right
    /// there.
    func showGetInfo() {
        let targets = activePane.actionTargets
        guard !targets.isEmpty else {
            setStatus("Nothing to get info about")
            return
        }
        let items = targets
            .map { "(POSIX file \"\($0.path.replacingOccurrences(of: "\"", with: "\\\""))\")" }
            .joined(separator: ", ")
        let source = """
        tell application "Finder"
            activate
            open information window of every item of {\(items)}
        end tell
        """
        Task {
            let failure = await Task.detached { () -> String? in
                var error: NSDictionary?
                NSAppleScript(source: source)?.executeAndReturnError(&error)
                return error?[NSAppleScript.errorMessage] as? String
            }.value
            if let failure {
                setStatus("Finder would not open Get Info: \(failure)")
            }
        }
    }

    // MARK: - Compare

    /// Hands two paths to the configured diff tool.
    ///
    /// Two gestures, because both are natural and they never collide:
    ///
    ///  - **Two things selected in one pane** compares those two with each
    ///    other. Picking two files side by side in the same folder is the
    ///    common case, and sending the other pane in would be a surprise.
    ///  - **Otherwise** compares what each pane has focused, which is what a
    ///    two-pane window is for.
    ///
    /// Folders are allowed through: the comparer is told two paths and decides
    /// what they mean, so ⌃= on two folders is a folder comparison without
    /// this needing a second action.
    private func compareAcrossPanes() {
        let selected = activePane.actionTargets
        let left: URL
        let right: URL

        if selected.count == 2 {
            left = selected[0]
            right = selected[1]
        } else if selected.count > 2 {
            setStatus("Select two items, or one in each pane, to compare")
            return
        } else {
            guard let own = comparableItem(in: activePane) else {
                setStatus("Nothing to compare in this pane")
                return
            }
            guard let other = comparableItem(in: otherPane) else {
                setStatus("Nothing to compare in the other pane")
                return
            }
            left = own
            right = other
        }

        // Always left pane first, so the sides in the diff match the sides on
        // screen however the panes are focused.
        let ordered = active == .left || selected.count == 2 ? (left, right) : (right, left)
        launchComparer(ordered.0, ordered.1)
    }

    /// What a pane offers up for comparison: its focused row, or the folder
    /// itself when the cursor is sitting on `..`.
    private func comparableItem(in pane: PaneModel) -> URL? {
        if let current = pane.currentItem, !current.isParentLink {
            return current.url
        }
        return pane.directory
    }

    private func launchComparer(_ left: URL, _ right: URL) {
        let context = CommandContext(
            file: left,
            files: [left, right],
            directory: activePane.directory,
            otherDirectory: otherPane.directory,
            otherFile: right
        )
        do {
            try CommandLauncher.launch(configuration.comparer, context: context)
            setStatus("Comparing \(left.lastPathComponent) ↔ \(right.lastPathComponent)")
        } catch {
            dialog = .message(
                title: "Could not launch the comparer",
                detail: """
                \(error.localizedDescription)

                The default is ysDiff, which macOS has to be able to find by \
                name — copy ysDiff.app to /Applications, or open it once.

                You can point this at any diff tool in your config file:
                \(store.fileURL.path)

                  "comparer": { "command": "open", \
                "args": ["-a", "Kaleidoscope", "{file}", "{otherFile}"] }
                """
            )
        }
    }

    private func revealInFinder() {
        let targets = activePane.actionTargets
        if targets.isEmpty {
            NSWorkspace.shared.open(activePane.directory)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(targets)
        }
    }

    // MARK: - Transfers

    private func requestTransfer(_ kind: TransferKind) {
        let sources = activePane.actionTargets
        guard !sources.isEmpty else {
            setStatus("Nothing to \(kind.verb)")
            return
        }
        let destination = otherPane.directory
        let conflicts = ops.collisions(for: sources, in: destination)
        if conflicts.isEmpty {
            run(kind, sources: sources, destination: destination, policy: .skip)
        } else {
            dialog = .collision(
                kind: kind,
                sources: sources,
                destination: destination,
                conflicts: conflicts
            )
        }
    }

    func run(_ kind: TransferKind, sources: [URL], destination: URL, policy: CollisionPolicy) {
        dialog = nil
        isBusy = true
        let ops = self.ops
        Task {
            // Off the main actor: copying a large tree must not freeze the UI.
            let report = await Task.detached {
                ops.transfer(sources, to: destination, kind: kind, policy: policy)
            }.value
            finish(report, verb: kind.pastVerb)
        }
    }

    // MARK: - Drag and drop

    func pane(_ side: Side) -> PaneModel { side == .left ? left : right }

    /// Files a drag starting in `side` should carry.
    ///
    /// The whole selection, not the row under the pointer — which is why the
    /// view holds off on changing the selection until it knows whether a press
    /// on an already-selected row turned into a drag.
    func dragTargets(in side: Side) -> [URL] {
        pane(side).actionTargets
    }

    /// What a drop on `destination` would do. Asked during the drag to pick the
    /// cursor badge and the highlight, and again at the drop, so it must not
    /// have side effects.
    func dropEffect(
        sources: [URL],
        destination: URL,
        modifiers: DropResolver.Modifiers,
        allowed: DropResolver.Allowed
    ) -> DropEffect {
        // Refuse while a prompt is up or a transfer is running, so the drag
        // shows a no-drop cursor instead of being silently swallowed.
        guard dialog == nil, !isBusy else { return .rejected }
        return DropResolver.effect(
            sources: sources,
            destination: destination,
            modifiers: modifiers,
            allowed: allowed
        )
    }

    /// Runs a completed drop. Goes through the same collision prompt and report
    /// as ⌃C and ⌃M — a drop is not a different kind of file operation.
    func performDrop(_ sources: [URL], onto destination: URL, effect: DropEffect, in side: Side) {
        guard let kind = effect.kind, dialog == nil, !isBusy else { return }
        active = side
        let conflicts = ops.collisions(for: sources, in: destination)
        if conflicts.isEmpty {
            run(kind, sources: sources, destination: destination, policy: .skip)
        } else {
            dialog = .collision(
                kind: kind,
                sources: sources,
                destination: destination,
                conflicts: conflicts
            )
        }
    }

    /// A drag that ended outside the app may have moved or trashed the files,
    /// and the pane has no other way to learn that.
    func dragSessionEnded(movedFiles: Bool) {
        guard movedFiles else { return }
        left.reload()
        right.reload()
    }

    // MARK: - Trash

    private func requestTrash() {
        let targets = activePane.actionTargets
        guard !targets.isEmpty else {
            setStatus("Nothing to delete")
            return
        }
        if configuration.confirmTrash {
            dialog = .confirmTrash(targets)
        } else {
            runTrash(targets)
        }
    }

    func runTrash(_ urls: [URL]) {
        dialog = nil
        isBusy = true
        let ops = self.ops
        Task {
            let report = await Task.detached { ops.trash(urls) }.value
            finish(report, verb: "moved to Trash")
        }
    }

    // MARK: - Rename / new folder

    /// Rename, except on the `..` row.
    ///
    /// There, Total Commander opens the current folder's full path for editing
    /// and *navigates* to whatever you type. It reads oddly written down, but
    /// it is the fastest path entry on a file manager: the one row that has no
    /// name to change is the row that offers the folder's own name instead.
    private func requestRename() {
        guard let item = activePane.currentItem, !item.isParentLink else {
            requestGoToPath()
            return
        }
        dialog = .rename(item)
    }

    private func requestGoToPath() {
        dialog = .goToPath(initial: activePane.directory.path)
    }

    // MARK: - Find

    /// Opens the find box on the active pane's folder. The root is captured now
    /// rather than read live, so the pane moving under the sheet cannot change
    /// what a running search is searching.
    private func requestFind() {
        dialog = .find(root: activePane.directory)
    }

    /// Sends the active pane to a search result: into the folder if the hit is
    /// one, otherwise to the file's folder with the file focused — the same
    /// landing as typing a file path into Go to Folder.
    func goToSearchHit(_ hit: SearchHit) {
        dialog = nil
        let pane = activePane
        if hit.item.isDirectory {
            pane.navigate(to: hit.item.url)
        } else {
            pane.navigate(to: hit.item.url.deletingLastPathComponent())
            pane.reload(.named(hit.item.name))
        }
        setStatus(hit.relativeDirectory.isEmpty ? nil : "Found in \(hit.relativeDirectory)")
        saveSession()
    }

    /// Sends the active pane to a typed path. A file is not an error: the pane
    /// opens its folder with the file focused, which is what someone pasting a
    /// path out of a log or a terminal is usually after.
    func commitGoToPath(_ text: String) {
        let pane = activePane
        switch PathResolver.resolve(text, relativeTo: pane.directory) {
        case .directory(let url):
            dialog = nil
            setStatus(nil)
            pane.navigate(to: url)
            saveSession()

        case .file(let url):
            dialog = nil
            setStatus(nil)
            pane.navigate(to: url.deletingLastPathComponent())
            pane.reload(.named(url.lastPathComponent))
            saveSession()

        case .empty:
            dialog = nil

        case .missing(let path):
            dialog = .message(
                title: "No such folder",
                detail: "\(path) does not exist.\n\nNothing was created or changed."
            )
        }
    }

    // MARK: - Favorites

    func goToFavorite(slot: Int) {
        guard let favorite = favorites.item(at: slot) else {
            setStatus("Favorite \(slot) is empty — ⌘D saves this folder")
            return
        }
        guard favorite.exists else {
            setStatus("\(favorite.label) is not available (\(favorite.path))")
            return
        }
        activePane.navigate(to: favorite.url)
        setStatus(nil)
        saveSession()
    }

    func addCurrentFolderToFavorites() {
        let url = activePane.directory
        switch favorites.add(url) {
        case .added(let slot):
            saveFavorites()
            setStatus("Favorite \(slot): \(DisplayPath.folderName(url))")
        case .alreadyPresent(let slot):
            setStatus("Already favorite \(slot)")
        case .full:
            setStatus("Favorites are full (\(Favorites.capacity)) — drop one first")
        }
    }

    /// Points a slot at the active pane's folder, replacing what was there.
    /// The bar's empty chips and its "Set to this folder" item both land here.
    func setFavorite(slot: Int) {
        let url = activePane.directory
        guard favorites.set(slot: slot, to: url) else { return }
        saveFavorites()
        setStatus("Favorite \(slot): \(DisplayPath.folderName(url))")
    }

    func removeFavorite(slot: Int) {
        guard let removed = favorites.remove(slot: slot) else { return }
        saveFavorites()
        setStatus("Removed \(removed.label) from favorites")
    }

    func moveFavorite(slot: Int, to destination: Int) {
        guard favorites.move(slot: slot, to: destination) else { return }
        saveFavorites()
    }

    func requestRenameFavorite(slot: Int) {
        guard let favorite = favorites.item(at: slot) else { return }
        dialog = .renameFavorite(slot: slot, name: favorite.label, path: favorite.path)
    }

    func commitFavoriteName(slot: Int, to name: String) {
        guard let favorite = favorites.item(at: slot) else {
            dialog = nil
            return
        }
        guard favorites.set(slot: slot, to: favorite.url, name: name) else { return }
        saveFavorites()
        dialog = nil
    }

    private func saveFavorites() {
        favoritesStore.save(favorites)
    }

    func commitRename(_ item: FileItem, to newName: String) {
        do {
            let renamed = try ops.rename(item.url, to: newName)
            dialog = nil
            activePane.reload(.named(renamed.lastPathComponent))
            setStatus(nil)
        } catch {
            dialog = .message(title: "Rename failed", detail: error.localizedDescription)
        }
    }

    func commitNewFolder(named name: String) {
        do {
            let created = try ops.createDirectory(named: name, in: activePane.directory)
            dialog = nil
            activePane.reload(.named(created.lastPathComponent))
            setStatus(nil)
        } catch {
            dialog = .message(title: "Could not create folder", detail: error.localizedDescription)
        }
    }

    // MARK: - Config

    func reloadConfiguration() {
        let loaded = store.load()
        configuration = loaded.configuration
        keymap = loaded.keymap
        configWarnings = loaded.warnings
        // favorites.json is hand-editable too, so the reload key picks it up —
        // otherwise editing the file would need a restart while editing the
        // config next to it would not.
        favorites = favoritesStore.loadOrSeed()

        for pane in [left, right] {
            pane.setShowHidden(loaded.configuration.showHidden)
            pane.setDirectoriesFirst(loaded.configuration.directoriesFirst)
        }
        left.reload()
        right.reload()

        if loaded.warnings.isEmpty {
            setStatus("Configuration reloaded")
        } else {
            dialog = .message(title: "Configuration warning", detail: loaded.warnings.joined(separator: "\n"))
        }
    }

    func openConfigFile() {
        store.writeStarterIfMissing()
        do {
            try CommandLauncher.launch(
                configuration.editor,
                context: CommandContext(
                    file: store.fileURL,
                    files: [store.fileURL],
                    directory: store.fileURL.deletingLastPathComponent(),
                    otherDirectory: store.fileURL.deletingLastPathComponent()
                )
            )
        } catch {
            NSWorkspace.shared.open(store.fileURL)
        }
    }

    // MARK: - Shared completion

    private func finish(_ report: OperationReport, verb: String) {
        isBusy = false
        left.reload()
        right.reload()
        activePane.collapseSelection()

        if report.hasFailures {
            dialog = .report(report)
            return
        }
        var parts: [String] = []
        if !report.succeeded.isEmpty { parts.append("\(report.succeeded.count) \(verb)") }
        if !report.skipped.isEmpty { parts.append("\(report.skipped.count) skipped") }
        setStatus(parts.isEmpty ? nil : parts.joined(separator: " · "))
    }

    /// Chord label for menus and the status bar, e.g. "F5".
    func shortcutLabel(for action: Action) -> String {
        keymap.primaryChord(for: action)?.displaySymbol ?? ""
    }
}
