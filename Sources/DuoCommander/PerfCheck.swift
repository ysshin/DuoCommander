import AppKit
import DuoCore
import SwiftUI

/// Times the things that happen on every keystroke, with the real view
/// hierarchy on screen.
///
/// "The app feels slow" is not actionable and guessing from a code read is how
/// you end up optimising the wrong loop. This drives the same paths the
/// keyboard does — model mutation, SwiftUI update, AppKit layout, draw — and
/// reports milliseconds per step at several folder sizes, so a cost that grows
/// with the number of files is visible as a cost that grows with the number of
/// files.
///
/// Run with `DuoCommander --perf-check`, pointing `XDG_CONFIG_HOME` at a
/// scratch directory.
@MainActor
enum PerfCheck {

    static func run() -> Never {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        say("\n══ keymap lookups ══")
        say("   Every label in the status bar and the favorites bar asks the")
        say("   keymap what key an action is on, on every redraw.")
        measureKeymap()

        // Overridable so a bisect can run one size instead of three.
        let sizes = ProcessInfo.processInfo.environment["DUO_PERF_SIZES"]?
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        for count in (sizes?.isEmpty == false ? sizes! : [200, 1000, 3000]) {
            say("\n══ a folder of \(count) files ══")
            measurePane(fileCount: count)
        }

        exit(0)
    }

    // MARK: - Helpers

    /// Milliseconds for one iteration of `body`, run `iterations` times.
    private static func time(_ iterations: Int, _ body: () -> Void) -> Double {
        let started = Date()
        for _ in 0..<iterations { body() }
        return Date().timeIntervalSince(started) / Double(iterations) * 1000
    }

    private static func report(_ label: String, _ milliseconds: Double, budget: Double) {
        let verdict = milliseconds <= budget ? "OK " : "SLOW"
        print(String(format: "   %@ %-42@ %7.3f ms", verdict, label as NSString, milliseconds))
        // stdout is a pipe when this runs from a script, so without a flush
        // nothing appears until the process exits — and a run that hangs would
        // then report nothing at all, which is the one case worth seeing.
        fflush(stdout)
    }

    private static func say(_ text: String) {
        print(text)
        fflush(stdout)
    }

    // MARK: - Keymap

    private static func measureKeymap() {
        let keymap = Keymap.default
        report("Keymap.chords(for:)", time(2000) { _ = keymap.chords(for: .rename) }, budget: 0.02)
        report("Keymap.primaryChord(for:)", time(2000) { _ = keymap.primaryChord(for: .rename) }, budget: 0.02)

        // What one status-bar redraw actually costs: a label for every hint.
        let hintActions: [Action] = [
            .rename, .edit, .copyToOtherPane, .moveToOtherPane,
            .newFolder, .trash, .findInFolder, .compare,
        ]
        report("one status bar's worth of labels (8)", time(500) {
            for action in hintActions { _ = keymap.primaryChord(for: action)?.displaySymbol }
        }, budget: 0.1)
    }

    // MARK: - Pane

    private static func measurePane(fileCount: Int) {
        let root = makeTree(fileCount: fileCount)
        defer { try? FileManager.default.removeItem(at: root) }

        let state = AppState()
        state.left.navigate(to: root)
        state.right.navigate(to: root)

        // Model only: no view attached, so this is the cost of the state change
        // by itself.
        report("model: moveCursor", time(200) {
            state.left.moveCursor(by: 1)
        }, budget: 0.5)

        report("model: reload", time(20) {
            state.left.reload()
        }, budget: 20)

        // Now with the real window, which is where the keystroke cost actually
        // lands.
        let host = NSHostingView(rootView: DualPaneView(state: state))
        host.frame = NSRect(x: 0, y: 0, width: 1000, height: 600)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        settle(host, seconds: 0.5)

        /// One frame: change the model, let SwiftUI commit, lay out, draw.
        func frame(_ change: () -> Void) {
            change()
            drain()
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
        }

        report("on screen: cursor down (1 frame)", time(20) {
            frame { state.perform(.cursorDown) }
        }, budget: 16)

        report("on screen: cursor down, no draw", time(20) {
            state.perform(.cursorDown)
            drain()
        }, budget: 16)

        report("on screen: select all", time(4) {
            frame { state.perform(.selectAll) }
        }, budget: 50)

        report("on screen: switch pane", time(6) {
            frame { state.perform(.switchPane) }
        }, budget: 16)

        let parent = root.deletingLastPathComponent()
        report("on screen: folder change", time(4) {
            frame { state.left.navigate(to: root) }
            frame { state.left.navigate(to: parent) }
        }, budget: 120)

        window.close()
    }

    /// Lets the main run loop process everything already queued, without
    /// waiting for anything new — the closest thing to "what the app would do
    /// before the next keystroke".
    ///
    /// Bounded, because SwiftUI keeps a source signalled while it has work
    /// scheduled and an unbounded loop here never returns.
    private static func drain(limit: Int = 32) {
        for _ in 0..<limit {
            if CFRunLoopRunInMode(.defaultMode, 0, true) != .handledSource { return }
        }
    }

    private static func settle(_ host: NSView, seconds: TimeInterval) {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        host.layoutSubtreeIfNeeded()
    }

    private static func makeTree(fileCount: Int) -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("duo-perf-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for index in 0..<fileCount {
            try? "x".write(
                to: root.appendingPathComponent(String(format: "file-%05d.txt", index)),
                atomically: true,
                encoding: .utf8
            )
        }
        return root
    }
}
