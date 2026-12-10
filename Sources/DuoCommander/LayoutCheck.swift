import AppKit
import DuoCore
import SwiftUI

/// Renders the whole window offscreen and reports, in numbers, whether the
/// status bar is actually painted and whether zoom reaches every part of the
/// tree.
///
/// The sibling of `RenderCheck`, which does the same for one pane's cursor. The
/// bugs these catch are invisible to model tests by construction: "the status
/// bar is missing" and "the text did not get bigger" are facts about pixels and
/// layout, and a passing `AppState` assertion says nothing about either.
///
/// Run with `DuoCommander --layout-check`. Point `XDG_CONFIG_HOME` at a scratch
/// directory first — the check builds a real `AppState`, which reads and writes
/// the config, session and favorites files.
@MainActor
enum LayoutCheck {

    private static let width = 900
    private static let height = 520

    static func run() -> Never {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        let tree = makeTree()
        let state = AppState()
        state.left.navigate(to: tree)
        state.right.navigate(to: tree.appendingPathComponent("alpha"))

        let host = NSHostingView(rootView: DualPaneView(state: state))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: width, height: height),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Duo layout check"
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        NSApp.setActivationPolicy(.accessory)

        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
            host.layoutSubtreeIfNeeded()
        }

        print("\n══ status bar ══")
        print("   The row of key hints along the bottom. It used to vanish for")
        print("   the rest of the session as soon as anything set a message.")

        settle()
        report("1. fresh window", host: host, scale: state.textScale)

        state.setStatus("Nothing to copy")
        settle()
        report("2. with a status message up", host: host, scale: state.textScale)

        print("\n══ zoom ══")
        print("   `fittingSize` is what the whole SwiftUI tree asks for, so it")
        print("   only grows if the fonts and the fixed metrics both scaled.")

        for scale in [TextScale.default, TextScale.maximum, TextScale.minimum] {
            state.setTextScale(scale)
            settle()
            let fitting = host.fittingSize
            print(String(
                format: "   %@  fittingSize %.0f×%.0f",
                TextScale.label(scale).padding(toLength: 5, withPad: " ", startingAt: 0),
                fitting.width,
                fitting.height
            ))
            report("   at \(TextScale.label(scale))", host: host, scale: scale)
        }

        state.setTextScale(TextScale.default)
        settle()

        print("\n══ remembered across launches ══")
        checkSessionPersistence(state: state)

        print("\n══ focus follows the pointer ══")
        print("   Clicking anywhere in a pane — including the blank area under")
        print("   the last row — has to make that pane the active one.")
        checkFocusOnClick(state: state, host: host, settle: settle)

        print("\n══ right-click menus ══")
        print("   The Finder-style context menus, as built for a real pane.")
        dumpMenus(state: state)

        print("\n══ find ══")
        searchPipelineCheck(root: tree)
        findSheetCheck(root: tree)

        window.close()
        try? FileManager.default.removeItem(at: tree)
        exit(0)
    }

    // MARK: - Status bar

    /// Counts painted pixels in the bottom strip, where the status bar lives.
    ///
    /// Any ink at all is the thing being tested: an empty strip means the bar
    /// was squeezed to nothing or pushed off the bottom of the window, which is
    /// exactly what the bug looked like.
    private static func report(_ label: String, host: NSView, scale: Double) {
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            print("[\(label)] could not create a bitmap")
            return
        }
        host.cacheDisplay(in: host.bounds, to: rep)

        let pixelScale = max(1, rep.pixelsHigh / Int(host.bounds.height))
        // Generous enough to hold the bar at every zoom level.
        let stripHeight = Int(44 * scale) * pixelScale
        let top = max(0, rep.pixelsHigh - stripHeight)

        var histogram: [Int: Int] = [:]
        var samples: [(x: Int, y: Int, color: NSColor)] = []
        for y in top..<rep.pixelsHigh {
            for x in stride(from: 2, to: rep.pixelsWide - 2, by: 2) {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                    continue
                }
                histogram[quantize(color), default: 0] += 1
                samples.append((x, y, color))
            }
        }
        guard let background = histogram.max(by: { $0.value < $1.value })?.key else {
            print("   \(label): strip could not be sampled")
            return
        }

        var inkRows = Set<Int>()
        var ink = 0
        for sample in samples where distance(sample.color, from: background) > 0.10 {
            ink += 1
            inkRows.insert(sample.y / pixelScale)
        }

        let barHeight = inkRows.isEmpty ? 0 : (inkRows.max()! - inkRows.min()! + 1)
        let verdict = ink > 40 ? "OK " : "BAD"
        print("   \(verdict) \(label): ink \(ink) px over \(barHeight) pt of the bottom strip")
    }

    private static func quantize(_ color: NSColor) -> Int {
        let r = Int(color.redComponent * 16)
        let g = Int(color.greenComponent * 16)
        let b = Int(color.blueComponent * 16)
        return r << 10 | g << 5 | b
    }

    private static func distance(_ color: NSColor, from quantized: Int) -> CGFloat {
        let r = CGFloat((quantized >> 10) & 31) / 16
        let g = CGFloat((quantized >> 5) & 31) / 16
        let b = CGFloat(quantized & 31) / 16
        return abs(color.redComponent - r)
            + abs(color.greenComponent - g)
            + abs(color.blueComponent - b)
    }

    // MARK: - Session

    /// Changes the sort order and the text size, then builds a *second*
    /// `AppState` over the same config directory — which is what a relaunch is.
    ///
    /// Round-tripping the `Session` struct is unit tested. What is not is the
    /// wiring: that clicking a column header reaches `saveSession`, that the
    /// file is written before the app could quit, and that a fresh `AppState`
    /// hands the saved order to its panes. Every one of those is a separate
    /// place to drop the value on the floor.
    private static func checkSessionPersistence(state: AppState) {
        state.setSort(field: .modified, in: .left)
        state.setSort(field: .size, in: .right)
        state.setTextScale(1.3)
        state.saveSession()

        let url = SessionStore.defaultFileURL
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(Session.self, from: data)
        else {
            print("   BAD no session file at \(url.path)")
            return
        }
        print("   wrote: leftSort=\(saved.leftSort.field.rawValue)"
            + "/\(saved.leftSort.ascending ? "asc" : "desc")"
            + " rightSort=\(saved.rightSort.field.rawValue) textScale=\(saved.textScale)")

        // A second AppState over the same files: the relaunch.
        let reopened = AppState()
        let leftOK = reopened.left.sortSpec.field == .modified
        let rightOK = reopened.right.sortSpec.field == .size
        let scaleOK = reopened.textScale == 1.3
        print("   \(leftOK ? "OK " : "BAD") left pane reopens sorted by "
            + "\(reopened.left.sortSpec.field.rawValue)")
        print("   \(rightOK ? "OK " : "BAD") right pane reopens sorted by "
            + "\(reopened.right.sortSpec.field.rawValue)")
        print("   \(scaleOK ? "OK " : "BAD") text size reopens at "
            + "\(TextScale.label(reopened.textScale))")

        // Reversing the same column has to persist too, not just the field.
        state.setSort(field: .modified, in: .left)
        state.saveSession()
        let reversed = AppState()
        print("   \(reversed.left.sortSpec.ascending == false ? "OK " : "BAD") "
            + "clicking the same column again reopens descending")

        // `directoriesFirst` must still come from the config file.
        print("   \(reversed.left.sortSpec.directoriesFirst ? "OK " : "BAD") "
            + "directoriesFirst still comes from the config")

        state.setTextScale(TextScale.default)
        state.setSort(field: .name, in: .left)
        state.setSort(field: .name, in: .right)
        state.saveSession()
    }

    // MARK: - Focus

    /// Synthesises real clicks into the hosted views and checks which pane
    /// ends up active.
    ///
    /// The blank strip under the last row is the case that broke: it is only
    /// part of the pane if the drawn list is sized to its viewport rather than
    /// to its rows, and nothing about the appearance says which of those is
    /// true. A click is the only honest test.
    private static func checkFocusOnClick(
        state: AppState,
        host: NSView,
        settle: () -> Void
    ) {
        // A folder with few rows, so there is blank area to aim at.
        let small = state.left.directory.appendingPathComponent("alpha")
        state.left.navigate(to: small)
        state.right.navigate(to: small)
        settle()

        let lists = findLists(in: host)
        guard lists.count == 2 else {
            print("   BAD expected two pane lists, found \(lists.count)")
            return
        }
        // Left pane first on screen.
        let ordered = lists.sorted {
            $0.convert($0.bounds.origin, to: nil).x < $1.convert($1.bounds.origin, to: nil).x
        }

        func clickBlankArea(of list: PaneListView) {
            // Below the rows but inside the view — which only exists if the
            // view was padded out to its viewport.
            let rowsHeight = CGFloat(state.left.items.count) * PaneListView.rowHeight(
                for: PaneMetrics(scale: state.textScale)
            )
            let y = min(list.bounds.height - 4, rowsHeight + 20)
            send(.leftMouseDown, to: list, at: NSPoint(x: list.bounds.midX, y: y))
        }

        print("   list heights vs viewport: " + ordered.map {
            let clip = $0.enclosingScrollView?.contentView.bounds.height ?? 0
            return String(format: "%.0f/%.0f", $0.bounds.height, clip)
        }.joined(separator: ", "))

        let fillsViewport = ordered.allSatisfy { list in
            let clip = list.enclosingScrollView?.contentView.bounds.height ?? 0
            return list.bounds.height >= clip - 0.5 && clip > 0
        }
        print("   \(fillsViewport ? "OK " : "BAD") each list covers its whole viewport")

        state.active = .left
        clickBlankArea(of: ordered[1])
        settle()
        print("   \(state.active == .right ? "OK " : "BAD") blank area of the right pane → active = \(state.active.rawValue)")

        clickBlankArea(of: ordered[0])
        settle()
        print("   \(state.active == .left ? "OK " : "BAD") blank area of the left pane → active = \(state.active.rawValue)")

        // And a click on a row still both activates and selects.
        send(.leftMouseDown, to: ordered[1], at: NSPoint(x: ordered[1].bounds.midX, y: 8))
        send(.leftMouseUp, to: ordered[1], at: NSPoint(x: ordered[1].bounds.midX, y: 8))
        settle()
        print("   \(state.active == .right ? "OK " : "BAD") a row in the right pane → active = \(state.active.rawValue)")
    }

    private static func send(_ type: NSEvent.EventType, to view: NSView, at point: NSPoint) {
        guard let window = view.window else { return }
        let inWindow = view.convert(point, to: nil)
        guard let event = NSEvent.mouseEvent(
            with: type,
            location: inWindow,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ) else { return }
        if type == .leftMouseDown {
            view.mouseDown(with: event)
        } else {
            view.mouseUp(with: event)
        }
    }

    private static func findLists(in view: NSView) -> [PaneListView] {
        var found: [PaneListView] = []
        if let list = view as? PaneListView { found.append(list) }
        for subview in view.subviews {
            found.append(contentsOf: findLists(in: subview))
        }
        return found
    }

    // MARK: - Context menus

    /// Builds both menus for the left pane and prints them.
    ///
    /// A menu is code that runs when nobody is looking: it is assembled on
    /// right-click, and a disabled item, a missing "Open With" list or a
    /// shortcut label that no longer matches the keymap are all invisible until
    /// someone opens it. Printing it is the only way to check it without a
    /// pointer.
    private static func dumpMenus(state: AppState) {
        let builder = PaneContextMenu(state: state, side: .left)

        // Put the cursor on a real file so the item menu has targets.
        let fileRow = state.left.items.firstIndex { !$0.isDirectory && !$0.isParentLink }
        guard let fileRow else {
            print("   BAD the demo tree has no file to right-click")
            return
        }
        state.left.selectOnly(at: fileRow)

        if let menu = builder.menu(for: fileRow) {
            print("   — on \(state.left.item(at: fileRow)?.name ?? "?") —")
            describe(menu, indent: 5)
            let titles = menu.items.map(\.title)
            let required = ["Open", "Quick Look", "Move to Trash", "Get Info", "Copy"]
            let missing = required.filter { needle in !titles.contains { $0.hasPrefix(needle) } }
            print("   \(missing.isEmpty ? "OK " : "BAD") the Finder staples are present"
                + (missing.isEmpty ? "" : " — missing \(missing)"))
            let hasOpenWith = menu.items.contains { $0.title == "Open With" && $0.submenu != nil }
            let openWithCount = menu.items.first { $0.title == "Open With" }?.submenu?.items.count ?? 0
            print("   \(hasOpenWith && openWithCount > 1 ? "OK " : "BAD") Open With lists \(openWithCount) entries from Launch Services")
        } else {
            print("   BAD no item menu was built")
        }

        if let menu = builder.backgroundMenu() {
            print("   — on empty space —")
            describe(menu, indent: 5)
            let titles = menu.items.map(\.title)
            let required = ["New Folder", "Paste", "Sort By", "Refresh"]
            let missing = required.filter { needle in !titles.contains { $0.hasPrefix(needle) } }
            print("   \(missing.isEmpty ? "OK " : "BAD") the folder staples are present"
                + (missing.isEmpty ? "" : " — missing \(missing)"))
            // Paste must be disabled when the clipboard holds no files, or the
            // menu offers something that silently does nothing.
            let paste = menu.items.first { $0.title.hasPrefix("Paste") }
            let expected = !Clipboard.read().isEmpty
            print("   \(paste?.isEnabled == expected ? "OK " : "BAD") Paste is "
                + "\(paste?.isEnabled == true ? "enabled" : "disabled")"
                + " and the clipboard \(expected ? "has" : "has no") files")
        } else {
            print("   BAD no background menu was built")
        }
    }

    private static func describe(_ menu: NSMenu, indent: Int) {
        let pad = String(repeating: " ", count: indent)
        for item in menu.items {
            if item.isSeparatorItem {
                print("\(pad)──")
                continue
            }
            var line = "\(pad)\(item.title)"
            if item.submenu != nil { line += " ▸" }
            if !item.isEnabled { line += "   [disabled]" }
            if item.state == .on { line += "   [on]" }
            print(line)
        }
    }

    // MARK: - Find sheet

    /// Drives `SearchModel` the way the sheet does — debounce, detached walk,
    /// batches handed back to the main actor — and prints what landed.
    ///
    /// `FileSearchTests` proves the walk finds the right files. What is only
    /// reachable with a run loop is whether those results survive the trip to
    /// the main actor and end up in the list the sheet reads.
    private static func searchPipelineCheck(root: URL) {
        let model = SearchModel(root: root, showHidden: false)
        model.query = "notes"
        model.restart()
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))

        let paths = model.hits.map(\.relativePath).sorted()
        let subfolderHits = model.hits.filter { !$0.relativeDirectory.isEmpty }.count
        print("   \(model.hits.isEmpty ? "BAD" : "OK ") \"notes\" → \(model.hits.count) hits, \(subfolderHits) of them in subfolders")
        print("       \(paths.joined(separator: ", "))")
        print("       summary line: \"\(model.summary)\"")
        print("       still searching: \(model.isSearching), outcome: \(String(describing: model.outcome))")

        // Korean, which type-to-select cannot do.
        let korean = SearchModel(root: root, showHidden: false)
        korean.query = "한글"
        korean.restart()
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        print("   \(korean.hits.isEmpty ? "BAD" : "OK ") \"한글\" → \(korean.hits.map(\.relativePath).joined(separator: ", "))")
    }

    /// The sheet draws its own results list, so "does it paint anything" is the
    /// question here; what it finds is `FileSearchTests`' job.
    private static func findSheetCheck(root: URL) {
        let host = NSHostingView(
            rootView: FindSheet(
                root: root,
                showHidden: false,
                initialQuery: "notes",
                onOpen: { _ in },
                onCancel: {}
            )
        )
        host.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        // Long enough for the debounce plus the walk.
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        host.layoutSubtreeIfNeeded()

        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            print("   BAD could not create a bitmap")
            window.close()
            return
        }
        host.cacheDisplay(in: host.bounds, to: rep)

        // Each result row paints a selected or plain row inside the list area;
        // counting rows that carry ink is enough to say the list filled in.
        let pixelScale = max(1, rep.pixelsHigh / Int(host.bounds.height))
        var inkRows = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: pixelScale) {
            var rowInk = 0
            for x in stride(from: 4, to: rep.pixelsWide - 4, by: 3) {
                if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                   color.brightnessComponent < 0.45 || color.saturationComponent > 0.3 {
                    rowInk += 1
                }
            }
            if rowInk > 3 { inkRows += 1 }
        }
        print(inkRows > 20
            ? "   OK  the sheet drew content on \(inkRows) rows"
            : "   BAD the sheet drew almost nothing (\(inkRows) rows)")
        window.close()
    }

    // MARK: - Demo tree

    private static func makeTree() -> URL {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("duo-layout-check-\(UUID().uuidString)")
        for folder in ["alpha/beta", "gamma"] {
            try? fm.createDirectory(
                at: root.appendingPathComponent(folder),
                withIntermediateDirectories: true
            )
        }
        let files = [
            "notes.txt", "readme.md", "alpha/notes-two.txt",
            "alpha/beta/notes-deep.txt", "gamma/한글문서.txt",
        ]
        for file in files {
            try? "x".write(
                to: root.appendingPathComponent(file),
                atomically: true,
                encoding: .utf8
            )
        }
        for index in 0..<25 {
            try? "x".write(
                to: root.appendingPathComponent(String(format: "file-%02d.txt", index)),
                atomically: true,
                encoding: .utf8
            )
        }
        return root
    }
}
