import AppKit
import DuoCore
import SwiftUI

/// The file list, drawn directly.
///
/// **Why not SwiftUI.** `List` + `ForEach` rebuilds every row whenever anything
/// in the pane changes, because the rows are handed their `isCursor` and
/// `isSelected` from the enclosing body. One arrow key in a folder of a
/// thousand files cost 128 ms of view reconciliation — and that was *after*
/// making the rows equatable and free of environment lookups. The work is
/// proportional to the number of files in the folder, when the only thing that
/// changed is which two rows are highlighted.
///
/// Drawing the rows means an update touches only what is on screen: set a
/// property, redraw the thirty-odd visible rows. A cursor move is the same cost
/// in a folder of ten files and a folder of ten thousand.
///
/// This is the same shape as ysDiff's diff canvas, for the same reason: a
/// uniform row height makes "which row is at this y" and "which rows are in
/// this rectangle" arithmetic, and arithmetic does not care how long the list
/// is.
struct PaneList: NSViewRepresentable {

    let items: [FileItem]
    /// The pane's own folder — the destination for a drop that is not on a
    /// folder row.
    let directory: URL
    let cursor: Int
    let selection: Set<URL>
    let isActive: Bool
    let metrics: PaneMetrics
    /// Bumped by the owner to re-request a scroll even when the row is the
    /// same, so "go to the cursor" works after a reload.
    let scrollToken: Int

    var onClick: (Int, Int, NSEvent.ModifierFlags) -> Void
    var onContextMenu: (Int?) -> NSMenu?
    var onActivate: () -> Void
    var dragURLs: () -> [URL]
    var dragEnded: (Bool) -> Void
    /// What a drop on this destination would do, asked repeatedly during a drag.
    var dropEffect: ([URL], URL, DropResolver.Modifiers, DropResolver.Allowed) -> DropEffect
    var performDrop: ([URL], URL, DropEffect) -> Void
    /// True while the pane's own folder — rather than a folder row — is the
    /// drop destination, so the pane can draw a border around all of itself.
    var onPaneTargeted: (Bool) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let list = PaneListView()
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.documentView = list
        list.autoresizingMask = [.width]
        list.apply(self)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let list = scrollView.documentView as? PaneListView else { return }
        list.apply(self)
    }
}

final class PaneListView: NSView, NSDraggingSource {

    // MARK: - Content

    private var items: [FileItem] = []
    private var directory = URL(fileURLWithPath: "/")
    private var cursor = 0
    private var selection: Set<URL> = []
    private var isActive = false
    private var metrics = PaneMetrics(scale: 1)

    private var onClick: ((Int, Int, NSEvent.ModifierFlags) -> Void)?
    private var onContextMenu: ((Int?) -> NSMenu?)?
    private var onActivate: (() -> Void)?
    private var dragURLs: (() -> [URL])?
    private var dragEnded: ((Bool) -> Void)?
    private var dropEffect: (([URL], URL, DropResolver.Modifiers, DropResolver.Allowed) -> DropEffect)?
    private var performDrop: (([URL], URL, DropEffect) -> Void)?
    private var onPaneTargeted: ((Bool) -> Void)?

    private var lastScrollToken = Int.min
    private var rowHeight: CGFloat = 22
    /// False until the first `apply`, so that pass counts as a change even
    /// when the incoming values happen to equal the initial ones.
    private var hasApplied = false

    /// Row a drop would land in, when that row is a folder of its own.
    private var dropRow: Int? {
        didSet {
            guard dropRow != oldValue else { return }
            needsDisplay = true
        }
    }

    /// The press a drag might begin from.
    private var pressedEvent: NSEvent?
    /// A click withheld until a drag is ruled out.
    private var deferredClick: (row: Int, count: Int, modifiers: NSEvent.ModifierFlags)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Updating

    func apply(_ list: PaneList) {
        onClick = list.onClick
        onContextMenu = list.onContextMenu
        onActivate = list.onActivate
        dragURLs = list.dragURLs
        dragEnded = list.dragEnded
        dropEffect = list.dropEffect
        performDrop = list.performDrop
        onPaneTargeted = list.onPaneTargeted

        let metricsChanged = !hasApplied || metrics != list.metrics
        hasApplied = true
        // Comparing the arrays is cheaper than redrawing, and this runs on
        // every SwiftUI update including ones that changed nothing here.
        let itemsChanged = metricsChanged || !sameItems(as: list.items)
        let highlightChanged = cursor != list.cursor
            || selection != list.selection
            || isActive != list.isActive

        items = list.items
        directory = list.directory
        cursor = list.cursor
        selection = list.selection
        isActive = list.isActive
        metrics = list.metrics

        if metricsChanged { rowHeight = Self.rowHeight(for: metrics) }
        if itemsChanged {
            resizeToContents()
            needsDisplay = true
        } else if highlightChanged {
            needsDisplay = true
        }

        if list.scrollToken != lastScrollToken {
            lastScrollToken = list.scrollToken
            scrollRowToVisible(cursor)
        } else if pendingScrollRow != nil {
            scrollRowToVisible(cursor)
        }
    }

    /// Identity check that stops short of comparing every field of every row:
    /// a reload replaces the array wholesale, so count plus endpoints catches
    /// it, and a rename or a resort changes one of them.
    private func sameItems(as other: [FileItem]) -> Bool {
        guard items.count == other.count else { return false }
        guard let mine = items.first, let theirs = other.first else { return true }
        return mine == theirs && items[items.count - 1] == other[other.count - 1]
    }

    static func rowHeight(for metrics: PaneMetrics) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12 * metrics.scale)
        let textHeight = (font.ascender - font.descender + font.leading).rounded(.up)
        return max(metrics.iconSize, textHeight) + 2 * metrics.rowVerticalPadding
    }

    private func resizeToContents() {
        syncSize()
    }

    /// Keeps the drawn view exactly as wide as the viewport, and never shorter
    /// than it.
    ///
    /// The width is not left to `autoresizingMask`: autoresizing is
    /// *proportional*, and the document view starts at zero width because
    /// `makeNSView` runs before the scroll view has been laid out. Zero scaled
    /// proportionally stays zero, so the list drew nothing at all until
    /// something else happened to resize it.
    ///
    /// The minimum height is what makes the blank area under the last row part
    /// of the list rather than part of the scroll view. That strip has to
    /// belong to the pane: clicking it moves focus here, dropping on it drops
    /// into this folder, and right-clicking it opens this folder's menu. A
    /// document view sized only to its rows leaves all three to a scroll view
    /// that answers none of them.
    private func syncSize() {
        guard let clip = enclosingScrollView?.contentView else { return }
        let width = clip.bounds.width
        let height = max(CGFloat(items.count) * rowHeight, clip.bounds.height, 1)
        guard width > 0 else { return }
        guard frame.size.width != width || frame.size.height != height else { return }
        frame.size = NSSize(width: width, height: height)
        needsDisplay = true
    }

    /// Runs once per draw cycle, which is the last moment the size can still
    /// be corrected before anything is painted.
    override func viewWillDraw() {
        syncSize()
        if let pending = pendingScrollRow {
            scrollRowToVisible(pending)
        }
        super.viewWillDraw()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        resizeToContents()
        if window == nil { reportPaneTarget(false) }
    }

    // MARK: - Geometry

    private func row(at point: NSPoint) -> Int? {
        guard rowHeight > 0 else { return nil }
        let index = Int(point.y / rowHeight)
        return items.indices.contains(index) ? index : nil
    }

    private func rect(forRow index: Int) -> NSRect {
        NSRect(x: 0, y: CGFloat(index) * rowHeight, width: bounds.width, height: rowHeight)
    }

    /// A scroll that could not be honoured yet, because the viewport had no
    /// size to scroll within.
    private var pendingScrollRow: Int?

    func scrollRowToVisible(_ index: Int) {
        guard items.indices.contains(index), let clip = enclosingScrollView?.contentView else {
            return
        }
        // Before the first layout the clip view is zero-high, and every row is
        // "below the viewport": scrolling to it then puts the cursor off the
        // top the moment the pane gets its real height. Wait for a viewport.
        guard clip.bounds.height > 0 else {
            pendingScrollRow = index
            return
        }
        pendingScrollRow = nil

        let target = rect(forRow: index)
        let visible = clip.bounds
        guard !visible.contains(target) else { return }

        var origin = visible.origin
        if target.minY < visible.minY {
            origin.y = target.minY
        } else if target.maxY > visible.maxY {
            origin.y = target.maxY - visible.height
        }
        let maximum = max(0, CGFloat(items.count) * rowHeight - visible.height)
        origin.y = min(max(0, origin.y), maximum)
        clip.scroll(to: origin)
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        dirtyRect.fill()

        guard rowHeight > 0, !items.isEmpty else { return }
        let first = max(0, Int(dirtyRect.minY / rowHeight))
        let last = min(items.count - 1, Int(dirtyRect.maxY / rowHeight))
        guard first <= last else { return }

        for index in first...last {
            draw(row: index)
        }
    }

    private func draw(row index: Int) {
        let item = items[index]
        let frame = rect(forRow: index)
        let isSelected = selection.contains(item.url)
        // Only the focused pane draws highlights: two highlighted lists on one
        // screen hide which one the next keystroke acts on.
        let showsHighlight = isSelected && isActive
        let showsCursor = index == cursor && isActive

        if showsHighlight {
            NSColor.controlAccentColor.setFill()
            frame.fill()
        } else if showsCursor {
            NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
            frame.fill()
        }

        // The focused-but-unselectable row (`..`) gets a border instead of a
        // fill, so the cursor is never invisible.
        if showsCursor, !showsHighlight {
            NSColor.controlAccentColor.setStroke()
            let outline = NSBezierPath(rect: frame.insetBy(dx: 1, dy: 1))
            outline.lineWidth = 2
            outline.stroke()
        }
        if showsCursor {
            NSColor.controlAccentColor.setFill()
            NSRect(x: 0, y: frame.minY, width: metrics.cursorBarWidth, height: frame.height).fill()
        }
        if index == dropRow {
            NSColor.controlAccentColor.withAlphaComponent(0.20).setFill()
            frame.fill()
            NSColor.controlAccentColor.setStroke()
            let outline = NSBezierPath(rect: frame.insetBy(dx: 1, dy: 1))
            outline.lineWidth = 2
            outline.stroke()
        }

        let foreground: NSColor = showsHighlight ? .white : .labelColor
        let secondary: NSColor = showsHighlight
            ? NSColor.white.withAlphaComponent(0.85)
            : .secondaryLabelColor

        var x = metrics.cursorBarWidth + metrics.rowLeadingPadding
        let iconRect = NSRect(
            x: x,
            y: frame.minY + (frame.height - metrics.iconSize) / 2,
            width: metrics.iconSize,
            height: metrics.iconSize
        )
        if item.isParentLink {
            drawSymbol("arrow.turn.left.up", in: iconRect, color: foreground)
        } else {
            IconCache.icon(for: item).draw(in: iconRect)
        }
        x = iconRect.maxX + 6

        // Right-hand columns first, so the name knows how much room is left.
        let sizeText = attributed(Format.size(item), font: nameFont(for: item, bold: showsHighlight), color: foreground, monospacedDigits: true)
        let modifiedText = attributed(Format.modified(item), font: metrics.detailNSFont, color: secondary, monospacedDigits: true)

        let modifiedRect = NSRect(
            x: bounds.width - metrics.rowTrailingPadding - metrics.modifiedColumnWidth,
            y: textY(in: frame, for: modifiedText),
            width: metrics.modifiedColumnWidth,
            height: frame.height
        )
        let sizeRect = NSRect(
            x: modifiedRect.minX - metrics.sizeColumnWidth,
            y: textY(in: frame, for: sizeText),
            width: metrics.sizeColumnWidth,
            height: frame.height
        )
        draw(modifiedText, rightAlignedIn: modifiedRect)
        draw(sizeText, rightAlignedIn: sizeRect)

        var nameWidth = sizeRect.minX - x - 6
        if item.isSymlink {
            let symbolRect = NSRect(
                x: sizeRect.minX - 6 - metrics.iconSize * 0.7,
                y: frame.minY + (frame.height - metrics.iconSize * 0.7) / 2,
                width: metrics.iconSize * 0.7,
                height: metrics.iconSize * 0.7
            )
            drawSymbol("arrowshape.turn.up.right", in: symbolRect, color: secondary)
            nameWidth -= symbolRect.width + 4
        }
        guard nameWidth > 8 else { return }

        let nameText = attributed(
            item.name,
            font: nameFont(for: item, bold: showsHighlight),
            color: foreground,
            truncation: .byTruncatingMiddle
        )
        nameText.draw(in: NSRect(
            x: x,
            y: textY(in: frame, for: nameText),
            width: nameWidth,
            height: nameText.size().height
        ))
    }

    private func nameFont(for item: FileItem, bold: Bool) -> NSFont {
        let size = 12 * metrics.scale
        if bold { return .systemFont(ofSize: size, weight: .semibold) }
        if item.isDirectory && !item.isParentLink { return .systemFont(ofSize: size, weight: .medium) }
        return .systemFont(ofSize: size)
    }

    private func textY(in frame: NSRect, for text: NSAttributedString) -> CGFloat {
        frame.minY + (frame.height - text.size().height) / 2
    }

    private func attributed(
        _ string: String,
        font: NSFont,
        color: NSColor,
        monospacedDigits: Bool = false,
        truncation: NSLineBreakMode = .byClipping
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = truncation
        var resolved = font
        if monospacedDigits {
            let descriptor = font.fontDescriptor.addingAttributes([
                .featureSettings: [[
                    NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                    NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
                ]],
            ])
            resolved = NSFont(descriptor: descriptor, size: font.pointSize) ?? font
        }
        return NSAttributedString(string: string, attributes: [
            .font: resolved,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ])
    }

    private func draw(_ text: NSAttributedString, rightAlignedIn rect: NSRect) {
        let size = text.size()
        text.draw(at: NSPoint(x: rect.maxX - size.width, y: rect.minY))
    }

    /// Cached tinted symbols.
    ///
    /// Tinting a template image means compositing into a new one, which is not
    /// something to do per row per redraw. There are only a handful of
    /// combinations — two symbols, two colours, one size per zoom level — so
    /// they are built once.
    private static var symbolCache: [String: NSImage] = [:]

    private func drawSymbol(_ name: String, in rect: NSRect, color: NSColor) {
        let key = "\(name)|\(Int(rect.height))|\(color.description)"
        if let cached = Self.symbolCache[key] {
            cached.draw(in: rect)
            return
        }
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: rect.height * 0.8, weight: .regular))
        else { return }

        let tinted = NSImage(size: rect.size, flipped: false) { bounds in
            image.draw(in: bounds)
            color.set()
            bounds.fill(using: .sourceAtop)
            return true
        }
        Self.symbolCache[key] = tinted
        tinted.draw(in: rect)
    }

    // MARK: - Clicks

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        let point = convert(event.locationInWindow, from: nil)
        guard let index = row(at: point) else {
            pressedEvent = nil
            deferredClick = nil
            return
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        pressedEvent = event

        // A plain press on an already-selected row defers, so a drag can carry
        // the whole selection; ⌘ and ⇧ are selection edits that must land at
        // once. Finder defers the same way.
        let item = items[index]
        if modifiers.isEmpty, selection.contains(item.url) {
            deferredClick = (index, event.clickCount, modifiers)
        } else {
            deferredClick = nil
            onClick?(index, event.clickCount, modifiers)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed = pressedEvent else { return }
        // A few points of slop, so a click with a shaky hand stays a click.
        let dx = event.locationInWindow.x - pressed.locationInWindow.x
        let dy = event.locationInWindow.y - pressed.locationInWindow.y
        guard (dx * dx + dy * dy) > 9 else { return }

        pressedEvent = nil
        deferredClick = nil

        let urls = dragURLs?() ?? []
        guard !urls.isEmpty else { return }
        let origin = convert(pressed.locationInWindow, from: nil)
        let draggingItems = urls.enumerated().map {
            Self.draggingItem(for: $1, index: $0, at: origin)
        }
        beginDraggingSession(with: draggingItems, event: pressed, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        pressedEvent = nil
        guard let click = deferredClick else { return }
        deferredClick = nil
        onClick?(click.row, click.count, click.modifiers)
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

    // MARK: - Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        onActivate?()
        let point = convert(event.locationInWindow, from: nil)
        return onContextMenu?(row(at: point))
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
        dragEnded?(operation.contains(.move) || operation.contains(.delete))
    }

    // MARK: - Drop destination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        operation(for: sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        operation(for: sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        clearDropFeedback()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        clearDropFeedback()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearDropFeedback() }
        let point = convert(sender.draggingLocation, from: nil)
        let urls = Self.fileURLs(from: sender)
        guard let destination = destination(at: point) else { return false }
        let effect = dropEffect?(
            urls,
            destination.url,
            Self.modifiers(),
            Self.allowed(sender.draggingSourceOperationMask)
        ) ?? .rejected
        guard effect != .rejected else { return false }
        performDrop?(urls, destination.url, effect)
        return true
    }

    /// Where a drop at `point` would go.
    ///
    /// A folder row swallows the drop; anything else hands it to the pane's own
    /// folder, which is what makes the whole list a target rather than only the
    /// folders in it. `..` counts as a folder, so dropping on it moves files up
    /// one level.
    private func destination(at point: NSPoint) -> (url: URL, row: Int?)? {
        guard let index = row(at: point), items[index].isDirectory else {
            return (directory, nil)
        }
        return (items[index].url, index)
    }

    private func operation(for sender: NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        let urls = Self.fileURLs(from: sender)
        guard let destination = destination(at: point) else {
            clearDropFeedback()
            return []
        }
        let effect = dropEffect?(
            urls,
            destination.url,
            Self.modifiers(),
            Self.allowed(sender.draggingSourceOperationMask)
        ) ?? .rejected

        if effect == .rejected {
            clearDropFeedback()
            return []
        }
        // A file row lighting up would read as "into this file", so only a
        // folder row highlights itself; everything else lights the whole pane.
        dropRow = destination.row
        reportPaneTarget(destination.row == nil)
        return effect == .copy ? .copy : .move
    }

    private func clearDropFeedback() {
        dropRow = nil
        reportPaneTarget(false)
    }

    private var reportedPaneTarget = false

    private func reportPaneTarget(_ targeted: Bool) {
        guard reportedPaneTarget != targeted else { return }
        reportedPaneTarget = targeted
        onPaneTargeted?(targeted)
    }

    private static func fileURLs(from info: NSDraggingInfo) -> [URL] {
        let objects = info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
        return (objects as? [URL]) ?? []
    }

    /// Read live rather than from the drag event: the user can press ⌥ or ⌘ at
    /// any point during the drag, and the answer must follow.
    private static func modifiers() -> DropResolver.Modifiers {
        let flags = NSEvent.modifierFlags
        var result: DropResolver.Modifiers = []
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.command) { result.insert(.command) }
        return result
    }

    private static func allowed(_ mask: NSDragOperation) -> DropResolver.Allowed {
        var result: DropResolver.Allowed = []
        if mask.contains(.copy) { result.insert(.copy) }
        if mask.contains(.move) { result.insert(.move) }
        // Some sources advertise only `.generic`; treat that as a copy, which
        // is the interpretation that cannot lose the original.
        if mask.contains(.generic) { result.insert(.copy) }
        return result
    }
}

extension PaneMetrics {
    /// The AppKit font for the secondary columns, so the drawn list matches the
    /// SwiftUI header and footer around it.
    var detailNSFont: NSFont { .systemFont(ofSize: 10 * scale) }
}
