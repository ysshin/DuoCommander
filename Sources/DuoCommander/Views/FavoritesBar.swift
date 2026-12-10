import DuoCore
import SwiftUI

/// The strip of saved folders above the panes.
///
/// Every chip carries its slot number, because the number *is* the shortcut:
/// the bar is the discoverable half of ⌃1…⌃5, and a chip that showed only a
/// name would leave the keys undiscoverable. Clicking sends the active pane
/// there, which is exactly what the key does — one behaviour, two ways in.
struct FavoritesBar: View {

    let favorites: Favorites
    /// Folder of the pane the next click will move, used to mark the chip the
    /// active pane is already showing.
    let activeDirectory: URL
    /// Side of that pane, named so the bar can say where a click will land.
    let activeSide: Side
    /// Shortcut label for a slot, read from the live keymap so a rebind shows
    /// up here too.
    let shortcut: (Int) -> String
    let onSelect: (Int) -> Void
    let onSetToActive: (Int) -> Void
    let onRename: (Int) -> Void
    let onRemove: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(Favorites.slots), id: \.self) { slot in
                chip(slot)
            }
            Spacer(minLength: 0)
            Text(activeSide == .left ? "→ left pane" : "→ right pane")
                .duoFont(9)
                .foregroundStyle(.tertiary)
        }
        .duoPadding(.horizontal, 8)
        .duoPadding(.vertical, 4)
        .background(Color(nsColor: .windowBackgroundColor))
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func chip(_ slot: Int) -> some View {
        if let favorite = favorites.item(at: slot) {
            let isCurrent = favorite.url.path == activeDirectory.standardizedFileURL.path
            Button {
                onSelect(slot)
            } label: {
                HStack(spacing: 4) {
                    slotBadge(slot, filled: true)
                    Text(favorite.label)
                        .duoFont(11, weight: isCurrent ? .semibold : .regular)
                        .lineLimit(1)
                }
                .duoPadding(.horizontal, 6)
                .duoPadding(.vertical, 3)
                .background(
                    isCurrent ? Color.accentColor.opacity(0.18) : Color(nsColor: .controlColor),
                    in: RoundedRectangle(cornerRadius: 5)
                )
                // A favorite on an unplugged disk stays in the list; dimming
                // says so without the bar rearranging itself behind the user.
                .opacity(favorite.exists ? 1 : 0.45)
            }
            .buttonStyle(.plain)
            .help(helpText(slot: slot, path: favorite.path, exists: favorite.exists))
            .contextMenu {
                Button("Set to This Folder") { onSetToActive(slot) }
                Button("Rename…") { onRename(slot) }
                Divider()
                Button("Remove") { onRemove(slot) }
            }
        } else {
            // An empty slot is a target, not a gap: clicking it saves the
            // folder you are looking at, so filling the bar needs no menu.
            Button {
                onSetToActive(slot)
            } label: {
                HStack(spacing: 4) {
                    slotBadge(slot, filled: false)
                    Image(systemName: "plus")
                        .duoFont(8, weight: .semibold)
                        .foregroundStyle(.tertiary)
                }
                .duoPadding(.horizontal, 6)
                .duoPadding(.vertical, 3)
                .background {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(
                            Color.secondary.opacity(0.35),
                            style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                        )
                }
            }
            .buttonStyle(.plain)
            .help("Save this folder as favorite \(slot)\(shortcutSuffix(slot))")
        }
    }

    private func slotBadge(_ slot: Int, filled: Bool) -> some View {
        Text("\(slot)")
            .duoFont(9, weight: .bold, design: .monospaced)
            .foregroundStyle(filled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
    }

    private func helpText(slot: Int, path: String, exists: Bool) -> String {
        let availability = exists ? "" : "\nNot available right now"
        return "\(path)\(shortcutSuffix(slot))\(availability)"
    }

    private func shortcutSuffix(_ slot: Int) -> String {
        let label = shortcut(slot)
        return label.isEmpty ? "" : "  (\(label))"
    }
}
