import DuoCore
import SwiftUI

/// Find in this folder and everything under it.
///
/// A sheet rather than a bar inside the pane: the results are a different list
/// from the folder's own, and borrowing the pane for them would mean the two
/// panes no longer both show a folder — which is the one thing a dual-pane file
/// manager promises. Picking a result sends the pane to that file, so the
/// sheet's job ends where normal navigation begins.
struct FindSheet: View {

    @State private var model: SearchModel
    let onOpen: (SearchHit) -> Void
    let onCancel: () -> Void

    @FocusState private var fieldFocused: Bool
    /// Resolved once, not per row. A result list can hold a thousand rows, and
    /// an environment-reading modifier on each of them costs what it costs in
    /// a pane — see `PaneMetrics`.
    @Environment(\.textScale) private var textScale
    /// Return can reach both the text field's submit and the default button,
    /// depending on where focus sits. Opening is a navigation, so it must
    /// happen once however many of those fire.
    @State private var opened = false

    /// `initialQuery` exists for the layout check, which has no keyboard to
    /// type into the field.
    init(
        root: URL,
        showHidden: Bool,
        initialQuery: String = "",
        onOpen: @escaping (SearchHit) -> Void,
        onCancel: @escaping () -> Void
    ) {
        let model = SearchModel(root: root, showHidden: showHidden)
        model.query = initialQuery
        _model = State(initialValue: model)
        self.onOpen = onOpen
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            field
            Text(model.summary)
                .duoFont(10)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            results
            buttons
        }
        .duoPadding(.all, 16)
        .duoFrame(width: 520, alignment: .leading)
        .onDisappear { model.cancel() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Find in Folder")
                .duoFont(13, weight: .semibold)
            Text(DisplayPath.abbreviate(model.root))
                .duoFont(10, design: .monospaced)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.head)
        }
    }

    private var field: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .duoFont(11)
                .foregroundStyle(.secondary)
            TextField("Name contains…", text: $model.query)
                .textFieldStyle(.plain)
                .duoFont(13)
                .focused($fieldFocused)
                .onChange(of: model.query) { _, _ in model.restart() }
                .onSubmit { openSelected() }
            if model.isSearching {
                ProgressView()
                    .controlSize(.small)
            } else if !model.query.isEmpty {
                Button {
                    model.query = ""
                    fieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .duoFont(11)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .duoPadding(.horizontal, 8)
        .duoPadding(.vertical, 5)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.secondary.opacity(0.3))
        }
        // The field keeps focus, so ↑ and ↓ have to be claimed here rather than
        // left to a list that never becomes first responder.
        .onKeyPress(.upArrow) { model.moveSelection(by: -1); return .handled }
        .onKeyPress(.downArrow) { model.moveSelection(by: 1); return .handled }
        .onAppear {
            fieldFocused = true
            // A prefilled query gets no onChange, so it needs starting here.
            if model.hasQuery { model.restart() }
        }
    }

    private var results: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(Array(model.hits.enumerated()), id: \.element.id) { index, hit in
                    row(hit, index: index)
                        .id(index)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 1)
            .onChange(of: model.selection) { _, new in
                proxy.scrollTo(new, anchor: nil)
            }
        }
        .duoFrame(height: 260)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
    }

    private func row(_ hit: SearchHit, index: Int) -> some View {
        let isSelected = index == model.selection
        let scale = textScale
        let name = Font.system(size: 12 * scale, weight: isSelected ? .semibold : .regular)
        let detail = Font.system(size: 10 * scale)
        let primary: Color = isSelected ? .white : .primary
        let secondary: Color = isSelected ? Color.white.opacity(0.8) : .secondary

        return HStack(spacing: 6) {
            if hit.item.isDirectory {
                Image(systemName: "folder.fill")
                    .font(detail)
                    .frame(width: 16 * scale)
                    .foregroundStyle(isSelected ? Color.white : Color.accentColor)
            } else {
                Image(nsImage: IconCache.icon(for: hit.item))
                    .resizable()
                    .frame(width: 14 * scale, height: 14 * scale)
            }
            Text(hit.item.name)
                .font(name)
                .lineLimit(1)
                .truncationMode(.middle)
            // Two files with the same name in different folders are the normal
            // case in a recursive search, so the folder is part of the row, not
            // a tooltip.
            Text(hit.relativeDirectory.isEmpty ? "this folder" : hit.relativeDirectory)
                .font(detail)
                .foregroundStyle(secondary)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 4)
            Text(Format.size(hit.item))
                .font(detail)
                .monospacedDigit()
                .foregroundStyle(secondary)
        }
        .foregroundStyle(primary)
        .padding(.horizontal, 6 * scale)
        .padding(.vertical, 3 * scale)
        .background(isSelected ? Color.accentColor : .clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { open(hit) }
        .onTapGesture { model.select(index) }
        .help(hit.item.url.path)
    }

    private var buttons: some View {
        HStack {
            Text("↑ ↓ to move · ↩ to go there")
                .duoFont(10)
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Cancel", role: .cancel, action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button("Go", action: openSelected)
                .keyboardShortcut(.defaultAction)
                .disabled(model.selectedHit == nil)
        }
    }

    private func openSelected() {
        guard !opened, let hit = model.selectedHit else { return }
        opened = true
        open(hit)
    }

    private func open(_ hit: SearchHit) {
        model.cancel()
        onOpen(hit)
    }
}
