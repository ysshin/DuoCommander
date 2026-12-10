import AppKit
import DuoCore
import SwiftUI

/// Renders `PaneView` offscreen and reports whether the cursor is actually
/// painted, by reading pixels.
///
/// Headless model tests prove the cursor *index* is right; they cannot prove
/// the cursor is *drawn*. Critically, this keeps ONE hosting view alive and
/// mutates the model underneath it, the way the real app does — rebuilding the
/// view for each state would skip the update and scrolling paths, which is
/// exactly where a disappearing cursor hides.
///
/// Run with `DuoCommander --render-check`.
@MainActor
enum RenderCheck {

    private static let width = 520
    private static let height = 300

    static func run() -> Never {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        let fm = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("duo-render-check-\(UUID().uuidString)")
        let sub = root.appendingPathComponent("zz-subfolder")
        try? fm.createDirectory(at: sub, withIntermediateDirectories: true)
        // A long parent and a short child: the case where a stale scroll offset
        // can leave the cursor off-screen after entering a folder.
        for index in 0..<60 {
            try? "x".write(
                to: root.appendingPathComponent(String(format: "file-%02d.txt", index)),
                atomically: true,
                encoding: .utf8
            )
        }
        for name in ["inner-one.txt", "inner-two.txt"] {
            try? "x".write(to: sub.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }

        let pane = PaneModel(side: .left, directory: root)
        var isActive = true

        // One view, kept alive for the whole run.
        let host = NSHostingView(
            rootView: PaneView(
                pane: pane,
                isActive: true,
                onActivate: {},
                onOpen: {},
                onSort: { _ in }
            )
        )
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        // A real, visible window: an unhosted or offscreen view never draws,
        // and `List` is NSTableView-backed so it needs a window to lay out at
        // all. The window is shown briefly and closed at the end.
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: width, height: height),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Duo render check"
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        NSApp.setActivationPolicy(.accessory)

        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
            host.layoutSubtreeIfNeeded()
        }

        func capture(_ label: String) {
            settle()
            report(label, pane, host: host, isActive: isActive)
        }

        capture("1. fresh pane")

        pane.cursorToBottom()
        capture("2. cursor at the bottom of a 60-item folder")

        pane.selectOnly(at: pane.items.count - 1)   // zz-subfolder sorts last
        capture("3. cursor on 'zz-subfolder' (scrolled far down)")

        pane.navigate(to: sub)
        capture("4. AFTER ENTERING the short subfolder")

        pane.goParent()
        capture("5. AFTER GOING UP into the long folder")

        pane.cursorToTop()
        capture("6. cursor forced onto '..'")

        isActive = false
        host.rootView = PaneView(
            pane: pane,
            isActive: false,
            onActivate: {},
            onOpen: {},
            onSort: { _ in }
        )
        capture("7. same pane but NOT focused")

        window.close()
        try? fm.removeItem(at: root)
        exit(0)
    }

    private static func report(
        _ label: String,
        _ pane: PaneModel,
        host: NSHostingView<PaneView>,
        isActive: Bool
    ) {
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            print("[\(label)] could not create a bitmap")
            return
        }
        host.cacheDisplay(in: host.bounds, to: rep)

        print("\n── \(label) ──")
        print("   model: cursor=\(pane.cursor)/\(pane.items.count) selected=\(pane.selectionCount) item=\(pane.currentItem?.name ?? "nil")")

        // The header and footer carry a 10% accent tint when focused, so "any
        // blue pixel" is not evidence of a cursor. Only near-undiluted accent
        // counts, and the top 8px strip (the active-pane indicator) is skipped.
        let scale = rep.pixelsHigh / Int(host.bounds.height)
        let topStrip = 4 * scale
        var barRows: [Int] = []
        var fillRows: [Int] = []
        for y in topStrip..<rep.pixelsHigh {
            if let bar = rep.colorAt(x: 1, y: y), isFullAccent(bar) { barRows.append(y) }
            if let fill = rep.colorAt(x: 200, y: y), isFullAccent(fill) { fillRows.append(y) }
        }
        // Second pass over the row band only (header and footer excluded), for
        // anything accent-tinted: a border or a partial fill, not just a solid
        // selection. The cursor must be findable by one of the two.
        let bandTop = 52 * scale
        let bandBottom = max(bandTop, rep.pixelsHigh - 30 * scale)
        var tintRows: [Int] = []
        for y in bandTop..<bandBottom {
            for x in stride(from: 1, to: min(rep.pixelsWide, 260), by: 4) {
                // Skip the icon column: the stock macOS folder icon is blue and
                // would otherwise be mistaken for an accent highlight.
                if x > 4 * scale && x < 38 * scale { continue }
                if let c = rep.colorAt(x: x, y: y), isAccentTint(c) {
                    tintRows.append(y)
                    break
                }
            }
        }
        print("   accent pixels: cursor-bar \(describe(barRows)), row-fill \(describe(fillRows))")
        print("   accent tint in row band: \(describe(tintRows))")

        let visible = !barRows.isEmpty || !fillRows.isEmpty || !tintRows.isEmpty
        if isActive {
            print(visible ? "   OK  cursor is VISIBLE" : "   BAD cursor is INVISIBLE (off-screen or not drawn)")
        } else {
            print(visible ? "   BAD unfocused pane should draw nothing" : "   OK  unfocused pane draws nothing")
        }
    }

    /// True when the pixel is (near enough) the undiluted accent colour, which
    /// only the cursor bar and a selected row's fill use.
    private static func isFullAccent(_ color: NSColor) -> Bool {
        guard let rgb = color.usingColorSpace(.deviceRGB),
              let accent = NSColor.controlAccentColor.usingColorSpace(.deviceRGB)
        else { return false }
        let distance = abs(rgb.redComponent - accent.redComponent)
            + abs(rgb.greenComponent - accent.greenComponent)
            + abs(rgb.blueComponent - accent.blueComponent)
        return distance < 0.25 && rgb.alphaComponent > 0.5
    }

    /// Any clearly accent-hued pixel: catches a border or a translucent fill.
    private static func isAccentTint(_ color: NSColor) -> Bool {
        guard let rgb = color.usingColorSpace(.deviceRGB),
              let accent = NSColor.controlAccentColor.usingColorSpace(.deviceRGB)
        else { return false }
        let maxC = max(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
        let minC = min(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
        let saturation = maxC == 0 ? 0 : (maxC - minC) / maxC
        guard saturation > 0.20, rgb.alphaComponent > 0.5 else { return false }
        // Same hue family as the accent, so stray coloured file icons do not
        // register as a cursor.
        return abs(rgb.hueComponent - accent.hueComponent) < 0.08
    }

    private static func describe(_ rows: [Int]) -> String {
        guard !rows.isEmpty else { return "none" }
        var ranges: [String] = []
        var start = rows[0]
        var previous = rows[0]
        for y in rows.dropFirst() {
            if y != previous + 1 {
                ranges.append(start == previous ? "\(start)" : "\(start)-\(previous)")
                start = y
            }
            previous = y
        }
        ranges.append(start == previous ? "\(start)" : "\(start)-\(previous)")
        return "y=\(ranges.joined(separator: ","))"
    }
}
