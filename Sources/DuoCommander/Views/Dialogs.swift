import DuoCore
import SwiftUI

/// Text prompt used for both rename and new-folder. Autofocuses, commits on
/// Return, cancels on Escape.
struct NamePromptSheet: View {

    let title: String
    let initialText: String
    /// Range to preselect, used to select just the stem of a filename.
    let selectStemOnly: Bool
    let confirmLabel: String
    /// One line under the title, for explaining a prompt that is not obvious
    /// from its field alone.
    var detail: String? = nil
    /// Wider for paths, which are long and need to be read, not just typed.
    var fieldWidth: CGFloat = 320
    var monospacedField: Bool = false
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .duoFont(13, weight: .semibold)
                if let detail {
                    Text(detail)
                        .duoFont(11)
                        .foregroundStyle(.secondary)
                }
            }

            TextField("", text: $text)
                .textFieldStyle(.roundedBorder)
                .duoFont(12, design: monospacedField ? .monospaced : .default)
                .focused($focused)
                .duoFrame(width: fieldWidth)
                .onSubmit(commit)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(confirmLabel, action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .duoPadding(.all, 16)
        .onAppear {
            text = initialText
            focused = true
        }
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        onCommit(trimmed)
    }
}

struct ConfirmTrashSheet: View {

    let urls: [URL]
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "trash")
                    .duoFont(17)
                    .foregroundStyle(.orange)
                Text(urls.count == 1 ? "Move 1 item to the Trash?" : "Move \(urls.count) items to the Trash?")
                    .duoFont(13, weight: .semibold)
            }

            if urls.count <= 8 {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(urls, id: \.self) { url in
                        Text(url.lastPathComponent)
                            .duoFont(11)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Text("You can restore it from the Finder Trash.")
                .duoFont(11)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Move to Trash", action: onConfirm)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .duoPadding(.all, 16)
        .duoFrame(width: 380, alignment: .leading)
    }
}

struct CollisionSheet: View {

    let kind: TransferKind
    let conflicts: [URL]
    let destination: URL
    let onChoose: (CollisionPolicy) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("An item with the same name already exists")
                .duoFont(13, weight: .semibold)
            Text("\(conflicts.count) name(s) already exist in \(destination.lastPathComponent).")
                .duoFont(11)
                .foregroundStyle(.secondary)

            if conflicts.count <= 8 {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(conflicts, id: \.self) { url in
                        Text(url.lastPathComponent)
                            .duoFont(11)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                choice(.autoRename, "Keep Both", "\(kind.label) under a new name, e.g. notes 2.md")
                choice(.overwrite, "Replace", "The existing item goes to the Trash, so it stays recoverable")
                choice(.skip, "Skip", "Leave the duplicates alone and \(kind.verb) the rest")
            }
            .padding(.top, 2)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .duoPadding(.all, 16)
        .duoFrame(width: 420, alignment: .leading)
    }

    private func choice(_ policy: CollisionPolicy, _ title: String, _ detail: String) -> some View {
        Button {
            onChoose(policy)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                Text(detail)
                    .duoFont(10)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
    }
}

struct ReportSheet: View {

    let report: OperationReport
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("Could not process \(report.failures.count) item(s)")
                    .duoFont(13, weight: .semibold)
            }
            if !report.succeeded.isEmpty {
                Text("\(report.succeeded.count) succeeded.")
                    .duoFont(11)
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(report.failures) { failure in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(failure.url.lastPathComponent)
                                .duoFont(11, weight: .medium)
                            Text(failure.message)
                                .duoFont(10)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .duoMaxFrame(height: 200)

            HStack {
                Spacer()
                Button("OK", action: onDismiss)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .duoPadding(.all, 16)
        .duoFrame(width: 440, alignment: .leading)
    }
}

struct MessageSheet: View {

    let title: String
    let detail: String
    let configPath: String?
    let onOpenConfig: (() -> Void)?
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).duoFont(13, weight: .semibold)
            ScrollView {
                Text(detail)
                    .duoFont(11)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .duoMaxFrame(height: 180)

            HStack {
                if let onOpenConfig {
                    Button("Open Config File", action: onOpenConfig)
                }
                Spacer()
                Button("OK", action: onDismiss)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .duoPadding(.all, 16)
        .duoFrame(width: 420, alignment: .leading)
    }
}

/// Lists the live keymap. Because bindings are config data, the only honest
/// help screen is one generated from the keymap actually in effect.
struct HelpSheet: View {

    let keymap: Keymap
    let configPath: String
    let onOpenConfig: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Key Bindings").duoFont(13, weight: .semibold)
            Text(configPath)
                .duoFont(10, design: .monospaced)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Action.allCases, id: \.self) { action in
                        let chords = keymap.chords(for: action)
                        if !chords.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(action.label)
                                    .duoFont(11)
                                    .duoFrame(width: 170, alignment: .leading)
                                Text(chords.map(\.displaySymbol).joined(separator: "  "))
                                    .duoFont(11, design: .monospaced)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }
            .duoMaxFrame(height: 340)

            HStack {
                Button("Open Config File", action: onOpenConfig)
                Spacer()
                Button("OK", action: onDismiss)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .duoPadding(.all, 16)
        .duoFrame(width: 440, alignment: .leading)
    }
}
