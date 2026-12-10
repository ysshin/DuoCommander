import AppKit
import DuoCore
import SwiftUI

/// All pointer handling for one region of a pane: clicks, dragging files out,
/// and accepting files dropped in.
///
/// **Why AppKit rather than SwiftUI gestures.** `.onTapGesture(count:)` cannot
/// express "act on the first click immediately, and also recognize a double
/// click": combining two tap gestures either swallows one or delays the single
/// click while it waits for a possible second. `mouseDown` carries `clickCount`,
/// so the first click acts at once and the second arrives as its own event.
///
/// **Why the drag and drop live here too.** They are the same press. A drag has
/// to start from the `mouseDown` that might instead have been a click, and a
/// drop highlight has to appear on the same view the click would have hit —
/// splitting them across stacked SwiftUI layers means fighting over which one
/// receives the event.
struct MouseArea: NSViewRepresentable {

    /// Click count and the modifiers held at the time.
    var onClick: (Int, NSEvent.ModifierFlags) -> Void
    /// Builds the right-click menu, or returns nil for no menu. Called before
    /// the menu is shown, so it may move the selection first — which is what
    /// makes right-clicking an unselected row act on that row.
    var contextMenu: (() -> NSMenu?)?
    /// Present makes this area a drag source.
    var drag: Drag?
    /// Present makes this area a drop destination.
    var drop: Drop?

    struct Drag {
        /// True when the press landed on something already selected, so the
        /// selection has to survive until a drag is ruled out. Without this,
        /// pressing a row inside a multi-row selection collapses it to that one
        /// row and the drag carries a single file — Finder defers the same way.
        var holdsSelection: (NSEvent.ModifierFlags) -> Bool
        /// Files to drag. Empty cancels the drag.
        var urls: () -> [URL]
        /// Called when the session ends; the flag is true when the receiver
        /// moved or trashed the files, so the source needs to reload.
        var ended: (Bool) -> Void
    }

    struct Drop {
        /// What a drop here would do. `.rejected` refuses the drag, which is
        /// what puts the no-drop cursor on screen.
        var effect: ([URL], DropResolver.Modifiers, DropResolver.Allowed) -> DropEffect
        var perform: ([URL], DropEffect) -> Void
        /// Draw the highlight on this view. True only where the view *is* the
        /// destination — a file row that forwards the drop to its enclosing
        /// folder must not light up as though the files were going into it.
        var highlightsSelf: Bool = true
        /// Reports whether this view is currently a valid target, for areas
        /// that let something larger draw the feedback instead.
        var onTargetChange: ((Bool) -> Void)?
    }

    func makeNSView(context: Context) -> MouseView {
        let view = MouseView()
        view.apply(self)
        return view
    }

    func updateNSView(_ nsView: MouseView, context: Context) {
        nsView.apply(self)
    }

    final class MouseView: NSView, NSDraggingSource {

        private var onClick: ((Int, NSEvent.ModifierFlags) -> Void)?
        private var contextMenu: (() -> NSMenu?)?
        private var drag: Drag?
        private var drop: Drop?

        /// The `mouseDown` a drag would begin from, kept until the pointer
        /// moves far enough or the button comes up.
        private var pressedEvent: NSEvent?
        /// A click withheld from `onClick` pending the drag decision.
        private var deferredClick: (count: Int, modifiers: NSEvent.ModifierFlags)?

        private var isDropTarget = false {
            didSet {
                guard oldValue != isDropTarget else { return }
                needsDisplay = true
                drop?.onTargetChange?(isDropTarget)
            }
        }

        func apply(_ area: MouseArea) {
            onClick = area.onClick
            contextMenu = area.contextMenu
            drag = area.drag
            let hadDrop = drop != nil
            drop = area.drop
            if (drop != nil) != hadDrop {
                if drop != nil {
                    registerForDraggedTypes([.fileURL])
                } else {
                    unregisterDraggedTypes()
                }
            }
        }

        /// Clicking must not steal focus from the pane list, and the view draws
        /// nothing except the drop highlight.
        override var acceptsFirstResponder: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        // MARK: - Context menu

        /// AppKit asks for the menu on right-click *and* on Control-click, and
        /// pops it up itself — so overriding this is all that a context menu
        /// needs, with no event handling of its own.
        override func menu(for event: NSEvent) -> NSMenu? {
            contextMenu?()
        }

        // MARK: - Click and drag out

        override func mouseDown(with event: NSEvent) {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            pressedEvent = drag == nil ? nil : event

            if let drag, drag.holdsSelection(modifiers) {
                deferredClick = (event.clickCount, modifiers)
            } else {
                deferredClick = nil
                onClick?(event.clickCount, modifiers)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let drag, let pressed = pressedEvent else { return }
            // A few points of slop, so a click with a shaky hand stays a click.
            let dx = event.locationInWindow.x - pressed.locationInWindow.x
            let dy = event.locationInWindow.y - pressed.locationInWindow.y
            guard (dx * dx + dy * dy) > 9 else { return }

            pressedEvent = nil
            deferredClick = nil

            let urls = drag.urls()
            guard !urls.isEmpty else { return }

            let origin = convert(pressed.locationInWindow, from: nil)
            let items = urls.enumerated().map { Self.draggingItem(for: $1, index: $0, at: origin) }
            beginDraggingSession(with: items, event: pressed, source: self)
        }

        override func mouseUp(with event: NSEvent) {
            pressedEvent = nil
            guard let click = deferredClick else { return }
            deferredClick = nil
            onClick?(click.count, click.modifiers)
        }

        private static func draggingItem(for url: URL, index: Int, at origin: NSPoint) -> NSDraggingItem {
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 32, height: 32)
            // Cascade a few icons so a multi-file drag looks like more than one
            // file, without stacking fifty images for a fifty-file selection.
            let step = CGFloat(min(index, 4)) * 5
            item.setDraggingFrame(
                NSRect(x: origin.x - 16 + step, y: origin.y - 16 - step, width: 32, height: 32),
                contents: icon
            )
            return item
        }

        // MARK: - NSDraggingSource

        func draggingSession(
            _ session: NSDraggingSession,
            sourceOperationMaskFor context: NSDraggingContext
        ) -> NSDragOperation {
            [.copy, .move]
        }

        func draggingSession(
            _ session: NSDraggingSession,
            endedAt screenPoint: NSPoint,
            operation: NSDragOperation
        ) {
            drag?.ended(operation.contains(.move) || operation.contains(.delete))
        }

        // MARK: - Drop destination

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            operation(for: sender)
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            operation(for: sender)
        }

        override func draggingExited(_ sender: NSDraggingInfo?) {
            isDropTarget = false
        }

        override func draggingEnded(_ sender: NSDraggingInfo) {
            isDropTarget = false
        }

        /// A row recycled out of the list mid-drag gets no `draggingExited`, so
        /// it has to retract its own report or the pane stays lit.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { isDropTarget = false }
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            defer { isDropTarget = false }
            guard let drop else { return false }
            let urls = Self.fileURLs(from: sender)
            let effect = drop.effect(
                urls,
                Self.modifiers(),
                Self.allowed(sender.draggingSourceOperationMask)
            )
            guard effect != .rejected else { return false }
            drop.perform(urls, effect)
            return true
        }

        private func operation(for sender: NSDraggingInfo) -> NSDragOperation {
            guard let drop else {
                isDropTarget = false
                return []
            }
            let urls = Self.fileURLs(from: sender)
            let effect = drop.effect(
                urls,
                Self.modifiers(),
                Self.allowed(sender.draggingSourceOperationMask)
            )
            isDropTarget = effect != .rejected
            switch effect {
            case .copy:     return .copy
            case .move:     return .move
            case .rejected: return []
            }
        }

        private static func fileURLs(from info: NSDraggingInfo) -> [URL] {
            let objects = info.draggingPasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            )
            return (objects as? [URL]) ?? []
        }

        /// Read live rather than from the drag event: the user can press ⌥ or ⌘
        /// at any point during the drag, and the answer must follow.
        private static func modifiers() -> DropResolver.Modifiers {
            let flags = NSEvent.modifierFlags
            var result: DropResolver.Modifiers = []
            if flags.contains(.option)  { result.insert(.option) }
            if flags.contains(.command) { result.insert(.command) }
            return result
        }

        private static func allowed(_ mask: NSDragOperation) -> DropResolver.Allowed {
            var result: DropResolver.Allowed = []
            if mask.contains(.copy)    { result.insert(.copy) }
            if mask.contains(.move)    { result.insert(.move) }
            // Some sources advertise only `.generic`; treat that as a copy,
            // which is the interpretation that cannot lose the original.
            if mask.contains(.generic) { result.insert(.copy) }
            return result
        }

        // MARK: - Drop highlight

        override func draw(_ dirtyRect: NSRect) {
            guard isDropTarget, drop?.highlightsSelf == true else { return }
            NSColor.controlAccentColor.withAlphaComponent(0.20).setFill()
            bounds.fill()
            let outline = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
            outline.lineWidth = 2
            NSColor.controlAccentColor.setStroke()
            outline.stroke()
        }
    }
}
