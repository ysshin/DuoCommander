import AppKit
import DuoCore
import SwiftUI

struct PaneView: View {

    let pane: PaneModel
    let isActive: Bool
    let onActivate: () -> Void
    let onOpen: () -> Void
    let onSort: (SortField) -> Void
    var transfer: TransferHandlers = .inert
    /// Right-click menus, handed in like the transfer handlers so the pane
    /// still knows nothing about `AppState`. `row` is nil for the areas that
    /// are the folder rather than an item in it.
    var contextMenu: ((_ row: Int?) -> NSMenu?)?

    /// The drag-and-drop half of the pane's behaviour, handed in rather than
    /// reached for, so `PaneView` still knows nothing about `AppState`.
    struct TransferHandlers {
        var dragURLs: () -> [URL]
        var dragEnded: (Bool) -> Void
        var effect: ([URL], URL, DropResolver.Modifiers, DropResolver.Allowed) -> DropEffect
        var drop: ([URL], URL, DropEffect) -> Void

        /// Carries nothing and accepts nothing — for the render check, which
        /// draws panes with no app state behind them.
        static let inert = TransferHandlers(
            dragURLs: { [] },
            dragEnded: { _ in },
            effect: { _, _, _, _ in .rejected },
            drop: { _, _, _ in }
        )
    }

    /// How many of this pane's areas currently report themselves as a drop
    /// target for the pane's own folder.
    @State private var paneDropTargets = 0

    /// Read once per redraw and handed down as a value. See `PaneMetrics` for
    /// why the rows must not read it themselves.
    @Environment(\.textScale) private var textScale

    private var metrics: PaneMetrics { PaneMetrics(scale: textScale) }

    private var isDropTargeted: Bool { paneDropTargets > 0 }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            columnTitles
            Divider()
            rows
            Divider()
            footer
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(isActive ? Color.accentColor : Color.clear)
                .frame(height: 2)
        }
        .overlay {
            // "The files are going into this pane's folder."
            Rectangle()
                .strokeBorder(Color.accentColor, lineWidth: 3)
                .opacity(isDropTargeted ? 1 : 0)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: isActive ? "folder.fill" : "folder")
                .foregroundStyle(isActive ? Color.accentColor : .secondary)
            Text(pane.displayPath)
                .duoFont(12, weight: isActive ? .semibold : .regular)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 4)
            if pane.showHidden {
                Image(systemName: "eye")
                    .duoFont(10)
                    .foregroundStyle(.secondary)
                    .help("Showing hidden files")
            }
        }
        .duoPadding(.horizontal, 8)
        .duoPadding(.vertical, 5)
        .background(isActive ? Color.accentColor.opacity(0.10) : Color.clear)
        .contentShape(Rectangle())
        // The header names the pane's folder, so it is the one drop target that
        // is always visible no matter how the list is scrolled.
        .overlay {
            MouseArea(
                onClick: { _, _ in onActivate() },
                contextMenu: { contextMenu?(nil) },
                drop: dropBehavior(destination: pane.directory)
            )
        }
    }

    private var columnTitles: some View {
        HStack(spacing: 0) {
            sortButton(.name, "Name")
                .frame(maxWidth: .infinity, alignment: .leading)
            sortButton(.size, "Size")
                .duoFrame(width: 74, alignment: .trailing)
            sortButton(.modified, "Modified")
                .duoFrame(width: 104, alignment: .trailing)
        }
        .duoFont(10)
        .foregroundStyle(.secondary)
        .duoPadding(.leading, 30)
        .duoPadding(.trailing, 8)
        .duoPadding(.vertical, 3)
        .background(Color(nsColor: .windowBackgroundColor))
        // Behind the sort buttons, not over them: the buttons keep their
        // clicks, and the bare strip around them still counts as clicking this
        // pane.
        .background {
            MouseArea(
                onClick: { _, _ in onActivate() },
                contextMenu: { contextMenu?(nil) },
                drop: dropBehavior(destination: pane.directory)
            )
        }
    }

    private func sortButton(_ field: SortField, _ title: String) -> some View {
        Button {
            onActivate()
            onSort(field)
        } label: {
            HStack(spacing: 2) {
                Text(title)
                if pane.sortSpec.field == field {
                    Image(systemName: pane.sortSpec.ascending ? "chevron.up" : "chevron.down")
                        .duoFont(7, weight: .bold)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Rows

    /// Drawn by `PaneListView` rather than built as SwiftUI rows.
    ///
    /// It was a `List` of `FileRow`s, chosen because `List` is `NSTableView`
    /// backed and so `scrollTo` actually works. The problem was never
    /// scrolling: every row is handed its `isCursor` and `isSelected` from
    /// here, so one arrow key rebuilt every row in the folder — 128 ms per
    /// keystroke in a folder of a thousand files, and it grew from there.
    /// Drawing the rows makes an update cost what is on screen instead of what
    /// is in the folder.
    private var rows: some View {
        PaneList(
            items: pane.items,
            directory: pane.directory,
            cursor: pane.cursor,
            selection: pane.selectionURLs,
            isActive: isActive,
            metrics: metrics,
            scrollToken: pane.revision,
            onClick: { index, clickCount, modifiers in
                onActivate()
                handleClick(index: index, clickCount: clickCount, modifiers: modifiers)
            },
            onContextMenu: { contextMenu?($0) },
            onActivate: onActivate,
            dragURLs: transfer.dragURLs,
            dragEnded: transfer.dragEnded,
            dropEffect: { urls, destination, modifiers, allowed in
                transfer.effect(urls, destination, modifiers, allowed)
            },
            performDrop: { urls, destination, effect in
                transfer.drop(urls, destination, effect)
            },
            onPaneTargeted: { targeted in
                // Counted, not a flag: AppKit does not promise that the old
                // area's exit arrives before the new area's enter.
                paneDropTargets = max(0, paneDropTargets + (targeted ? 1 : -1))
            }
        )
        .frame(maxHeight: .infinity)
    }

    // MARK: - Drop targets

    /// A folder row swallows the drop; anything else hands it to the pane's own
    /// folder, which is what makes the whole list a target rather than only the
    /// folders in it. `..` counts as a folder, so dropping on it moves files up
    /// one level.
    private func dropDestination(for item: FileItem) -> URL {
        item.isDirectory ? item.url : pane.directory
    }

    /// A target for `destination`. When that is the pane's own folder the
    /// feedback is a border around the whole pane, not a box around whichever
    /// row the pointer happens to be over — a file row lighting up would read
    /// as "into this file", which is not what is about to happen.
    private func dropBehavior(destination: URL) -> MouseArea.Drop {
        let isPaneItself = destination.path == pane.directory.path
        return MouseArea.Drop(
            effect: { urls, modifiers, allowed in
                transfer.effect(urls, destination, modifiers, allowed)
            },
            perform: { urls, effect in
                transfer.drop(urls, destination, effect)
            },
            highlightsSelf: !isPaneItself,
            onTargetChange: isPaneItself ? { targeted in
                // Counted, not a flag: AppKit does not promise that the old
                // area's exit arrives before the new area's enter.
                paneDropTargets = max(0, paneDropTargets + (targeted ? 1 : -1))
            } : nil
        )
    }

    /// Standard macOS list semantics: plain click replaces the selection,
    /// Shift extends a range, ⌘ adds or removes one row.
    private func handleClick(index: Int, clickCount: Int, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.command) {
            pane.toggleSelection(at: index)
        } else if modifiers.contains(.shift) {
            pane.extendSelection(to: index)
        } else {
            pane.selectOnly(at: index)
            if clickCount >= 2 { onOpen() }
        }
    }

    // MARK: - Footer

    /// Always answers "what will the next keystroke act on?" — with two
    /// identical lists on screen, the row highlight alone is thin confirmation
    /// before pressing C.
    private var footer: some View {
        HStack(spacing: 5) {
            if let error = pane.loadError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(error)
                    .lineLimit(1)
            } else {
                if pane.selectionCount > 1 {
                    Image(systemName: "checklist")
                        .duoFont(9)
                        .foregroundStyle(isActive ? Color.accentColor : .secondary)
                    Text("\(pane.selectionCount) selected")
                        .fontWeight(.semibold)
                        .foregroundStyle(isActive ? Color.accentColor : .secondary)
                } else if let current = pane.currentItem, !current.isParentLink {
                    Image(systemName: "arrowtriangle.right.fill")
                        .duoFont(7)
                        .foregroundStyle(isActive ? Color.accentColor : .secondary)
                    Text(current.name)
                        .fontWeight(isActive ? .semibold : .regular)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("Parent folder")
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text("\(fileCount) items · \(Format.totalSize(pane.items))")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .duoFont(10)
        .duoPadding(.horizontal, 8)
        .duoPadding(.vertical, 4)
        .background(isActive ? Color.accentColor.opacity(0.10) : Color(nsColor: .windowBackgroundColor))
        .contentShape(Rectangle())
        .overlay {
            MouseArea(
                onClick: { _, _ in onActivate() },
                contextMenu: { contextMenu?(nil) },
                drop: dropBehavior(destination: pane.directory)
            )
        }
    }

    private var fileCount: Int {
        pane.items.filter { !$0.isParentLink }.count
    }
}
