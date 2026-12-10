import DuoCore
import SwiftUI

struct DualPaneView: View {

    @Bindable var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            if state.configuration.showFavoritesBar {
                FavoritesBar(
                    favorites: state.favorites,
                    activeDirectory: state.activePane.directory,
                    activeSide: state.active,
                    shortcut: { slot in
                        guard let action = Action.goFavorite(slot: slot) else { return "" }
                        return state.shortcutLabel(for: action)
                    },
                    onSelect: { state.goToFavorite(slot: $0) },
                    onSetToActive: { state.setFavorite(slot: $0) },
                    onRename: { state.requestRenameFavorite(slot: $0) },
                    onRemove: { state.removeFavorite(slot: $0) }
                )
                Divider()
            }
            HSplitView {
                PaneView(
                    pane: state.left,
                    isActive: state.active == .left,
                    onActivate: { state.active = .left },
                    onOpen: { state.perform(.openItem) },
                    onSort: { state.setSort(field: $0, in: .left) },
                    transfer: handlers(for: .left),
                    contextMenu: menuBuilder(for: .left)
                )
                .duoMinFrame(width: 280)

                PaneView(
                    pane: state.right,
                    isActive: state.active == .right,
                    onActivate: { state.active = .right },
                    onOpen: { state.perform(.openItem) },
                    onSort: { state.setSort(field: $0, in: .right) },
                    transfer: handlers(for: .right),
                    contextMenu: menuBuilder(for: .right)
                )
                .duoMinFrame(width: 280)
            }
            // `HSplitView` is `NSSplitView`-backed and asks for whatever height
            // it can get. Without a priority the status bar below it was the
            // sibling that lost, and squeezing it to nothing is how the key
            // hints disappeared off the bottom of a short window.
            .layoutPriority(-1)

            Divider()
            StatusBar(state: state)
                .layoutPriority(1)
        }
        .duoMinFrame(width: 700, height: 420)
        .environment(\.textScale, state.textScale)
        .overlay {
            if state.isBusy {
                ZStack {
                    Color.black.opacity(0.12)
                    ProgressView()
                        .padding(18)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
                .ignoresSafeArea()
            }
        }
        .sheet(item: $state.dialog) { dialog in
            sheet(for: dialog)
        }
    }

    /// Right-click menus for one pane. A nil row means the click landed on the
    /// folder itself — empty space, the header, the footer, or `..`.
    private func menuBuilder(for side: Side) -> (Int?) -> NSMenu? {
        { row in
            let builder = PaneContextMenu(state: state, side: side)
            guard let row else { return builder.backgroundMenu() }
            return builder.menu(for: row)
        }
    }

    private func handlers(for side: Side) -> PaneView.TransferHandlers {
        PaneView.TransferHandlers(
            dragURLs: { state.dragTargets(in: side) },
            dragEnded: { moved in state.dragSessionEnded(movedFiles: moved) },
            effect: { urls, destination, modifiers, allowed in
                state.dropEffect(
                    sources: urls,
                    destination: destination,
                    modifiers: modifiers,
                    allowed: allowed
                )
            },
            drop: { urls, destination, effect in
                state.performDrop(urls, onto: destination, effect: effect, in: side)
            }
        )
    }

    @ViewBuilder
    private func sheet(for dialog: Dialog) -> some View {
        switch dialog {
        case .rename(let item):
            NamePromptSheet(
                title: "Rename",
                initialText: item.name,
                selectStemOnly: true,
                confirmLabel: "Rename",
                onCommit: { state.commitRename(item, to: $0) },
                onCancel: { state.dialog = nil }
            )

        case .newFolder:
            NamePromptSheet(
                title: "New Folder",
                initialText: "untitled folder",
                selectStemOnly: false,
                confirmLabel: "Create",
                onCommit: { state.commitNewFolder(named: $0) },
                onCancel: { state.dialog = nil }
            )

        case .goToPath(let initial):
            NamePromptSheet(
                title: "Go to Folder",
                initialText: initial,
                selectStemOnly: false,
                confirmLabel: "Go",
                detail: "Type a path, or a name relative to this folder. ~ works.",
                fieldWidth: 440,
                monospacedField: true,
                onCommit: { state.commitGoToPath($0) },
                onCancel: { state.dialog = nil }
            )

        case .find(let root):
            FindSheet(
                root: root,
                showHidden: state.activePane.showHidden,
                onOpen: { state.goToSearchHit($0) },
                onCancel: { state.dialog = nil }
            )

        case .renameFavorite(let slot, let name, let path):
            NamePromptSheet(
                title: "Rename Favorite \(slot)",
                initialText: name,
                selectStemOnly: false,
                confirmLabel: "Rename",
                detail: path,
                onCommit: { state.commitFavoriteName(slot: slot, to: $0) },
                onCancel: { state.dialog = nil }
            )

        case .confirmTrash(let urls):
            ConfirmTrashSheet(
                urls: urls,
                onConfirm: { state.runTrash(urls) },
                onCancel: { state.dialog = nil }
            )

        case .collision(let kind, let sources, let destination, let conflicts):
            CollisionSheet(
                kind: kind,
                conflicts: conflicts,
                destination: destination,
                onChoose: { policy in
                    state.run(kind, sources: sources, destination: destination, policy: policy)
                },
                onCancel: { state.dialog = nil }
            )

        case .report(let report):
            ReportSheet(report: report, onDismiss: { state.dialog = nil })

        case .message(let title, let detail):
            MessageSheet(
                title: title,
                detail: detail,
                configPath: state.configFileURL.path,
                onOpenConfig: { state.openConfigFile() },
                onDismiss: { state.dialog = nil }
            )

        case .help:
            HelpSheet(
                keymap: state.keymap,
                configPath: state.configFileURL.path,
                onOpenConfig: { state.openConfigFile() },
                onDismiss: { state.dialog = nil }
            )
        }
    }
}

/// The key hints along the bottom, plus a place for transient notes.
///
/// The hints and the note sit side by side rather than taking turns. They used
/// to share the row: setting a note replaced the hints, and because a note was
/// only ever cleared by the handful of actions that happened to assign nil, one
/// "Nothing to copy" left the bar hint-less for the rest of the session. Notes
/// now expire on their own (`AppState.setStatus`) *and* have their own space,
/// so neither change alone can take the hints away.
private struct StatusBar: View {

    let state: AppState

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                ForEach(hints, id: \.action) { hint in
                    HStack(spacing: 3) {
                        Text(state.shortcutLabel(for: hint.action))
                            .duoFont(10, weight: .semibold, design: .monospaced)
                            .duoPadding(.horizontal, 4)
                            .duoPadding(.vertical, 1)
                            .background(Color(nsColor: .controlColor), in: RoundedRectangle(cornerRadius: 3))
                        Text(hint.title)
                            .duoFont(10)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .fixedSize()

            Spacer(minLength: 8)

            if let message = state.statusMessage {
                Text(message)
                    .duoFont(10)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    // Lowest priority in the row: a long note shortens itself
                    // rather than pushing a hint off the end.
                    .layoutPriority(-1)
            }

            if state.textScale != TextScale.default {
                Text(TextScale.label(state.textScale))
                    .duoFont(9, weight: .semibold, design: .monospaced)
                    .foregroundStyle(.secondary)
                    .duoPadding(.horizontal, 4)
                    .duoPadding(.vertical, 1)
                    .background(Color(nsColor: .controlColor), in: RoundedRectangle(cornerRadius: 3))
                    .help("Text size — ⌘0 for actual size")
            }

            Button {
                state.dialog = .help
            } label: {
                Image(systemName: "questionmark.circle")
                    .duoFont(12)
            }
            .buttonStyle(.plain)
            .help("Show key bindings")
        }
        .duoPadding(.horizontal, 10)
        .duoPadding(.vertical, 5)
        .background(Color(nsColor: .windowBackgroundColor))
        // Never a flexible row: whatever height the labels need, and no share
        // of the leftover space for the split view to take back.
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Only the operations worth a permanent reminder. Labels come from the
    /// live keymap, so rebinding F5 updates this bar too.
    private var hints: [(action: Action, title: String)] {
        [
            (.rename, "Rename"),
            (.edit, "Edit"),
            (.copyToOtherPane, "Copy"),
            (.moveToOtherPane, "Move"),
            (.newFolder, "Folder"),
            (.trash, "Trash"),
            (.findInFolder, "Find"),
            (.compare, "Compare"),
        ]
        .filter { !state.shortcutLabel(for: $0.action).isEmpty }
    }
}
