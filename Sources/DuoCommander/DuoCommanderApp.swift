import AppKit
import DuoCore
import SwiftUI

@main
struct DuoCommanderApp: App {

    @State private var state = AppState()
    @State private var router: KeyRouter?

    init() {
        if CommandLine.arguments.contains("--render-check") {
            MainActor.assumeIsolated { RenderCheck.run() }
        }
        if CommandLine.arguments.contains("--layout-check") {
            MainActor.assumeIsolated { LayoutCheck.run() }
        }
        if CommandLine.arguments.contains("--perf-check") {
            MainActor.assumeIsolated { PerfCheck.run() }
        }
    }

    var body: some Scene {
        Window("Duo Commander", id: "main") {
            DualPaneView(state: state)
                .onAppear {
                    if router == nil {
                        let newRouter = KeyRouter(state: state)
                        newRouter.install()
                        router = newRouter
                    }
                    // Needed when the binary is run directly rather than from
                    // the .app bundle, so the window takes focus.
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .windowToolbarStyle(.unifiedCompact)
        // Ties the window's minimum size to the content's. Without it the
        // window can be dragged shorter than the panes and the status bar need,
        // and what falls off the bottom is the status bar.
        .windowResizability(.contentMinSize)
        .commands {
            // Menu items carry no keyboardShortcut: the keymap in the config
            // file is the single source of truth, and KeyRouter owns the
            // keyboard. The chord is shown in the title instead.
            CommandMenu("Actions") {
                menuItem(.copyToOtherPane)
                menuItem(.moveToOtherPane)
                menuItem(.rename)
                menuItem(.newFolder)
                menuItem(.trash)
                Divider()
                menuItem(.compare)
                Divider()
                menuItem(.edit)
                menuItem(.view)
                menuItem(.openInFinder)
                menuItem(.openTerminal)
                Divider()
                menuItem(.switchPane)
                menuItem(.goParent)
                menuItem(.goToPath)
                menuItem(.findInFolder)
                menuItem(.syncPanes)
            }
            CommandMenu("Favorites") {
                ForEach(Array(Favorites.slots), id: \.self) { slot in
                    favoriteItem(slot)
                }
                Divider()
                menuItem(.addFavorite)
            }
            CommandMenu("View") {
                menuItem(.zoomIn)
                menuItem(.zoomOut)
                menuItem(.zoomReset)
                Divider()
                menuItem(.toggleHidden)
                menuItem(.refresh)
                Divider()
                ForEach(SortField.allCases, id: \.self) { field in
                    Button("Sort by \(field.label)") {
                        state.setSortOnActivePane(field: field)
                    }
                }
            }
            CommandGroup(replacing: .help) {
                Button("Show Key Bindings…") { state.dialog = .help }
                Button("Open Config File") { state.openConfigFile() }
                Button("Reload Configuration") { state.perform(.reloadConfig) }
            }
        }
    }

    /// A favorites slot. Empty slots stay in the menu, disabled, so the slot
    /// numbers in the menu always match the ones on the keys.
    @ViewBuilder
    private func favoriteItem(_ slot: Int) -> some View {
        let chord = Action.goFavorite(slot: slot).map { state.shortcutLabel(for: $0) } ?? ""
        let suffix = chord.isEmpty ? "" : "  (\(chord))"
        if let favorite = state.favorites.item(at: slot) {
            Button("\(slot).  \(favorite.label)\(suffix)") {
                state.goToFavorite(slot: slot)
            }
        } else {
            Button("\(slot).  —\(suffix)") {}
                .disabled(true)
        }
    }

    private func menuItem(_ action: Action) -> some View {
        let chord = state.shortcutLabel(for: action)
        let title = chord.isEmpty ? action.label : "\(action.label)  (\(chord))"
        return Button(title) { state.perform(action) }
    }
}
