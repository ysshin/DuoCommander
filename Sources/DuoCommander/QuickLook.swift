import AppKit
import QuickLookUI

/// The Space-bar preview.
///
/// `QLPreviewPanel` — the thing Finder opens — is driven through the responder
/// chain: it asks whoever is first responder to accept control of it, and in a
/// SwiftUI window the first responder is whatever SwiftUI decided it should be.
/// Fighting that means subclassing hosting views to intercept
/// `acceptsPreviewPanelControl`.
///
/// `QLPreviewView` is the same renderer in a view this app owns, so the panel
/// belongs to us: it opens, closes and steps through the selection on our
/// terms. The trade is that it is a normal window rather than Finder's
/// full-screen-capable one, which is a fair price for not depending on
/// responder-chain luck.
@MainActor
final class QuickLook: NSObject, NSWindowDelegate {

    static let shared = QuickLook()

    private var panel: NSPanel?
    private var previewView: QLPreviewView?
    private var urls: [URL] = []
    private var index = 0
    private var countLabel: NSTextField?

    /// Shows `urls`, starting at `startIndex`. Calling again while open swaps
    /// the contents rather than stacking panels.
    func show(_ urls: [URL], startIndex: Int = 0) {
        guard !urls.isEmpty else { return }
        self.urls = urls
        index = min(max(0, startIndex), urls.count - 1)

        if panel == nil { build() }
        panel?.makeKeyAndOrderFront(nil)
        refresh()
    }

    func close() {
        panel?.close()
    }

    var isOpen: Bool { panel?.isVisible == true }

    /// Space toggles, as in Finder.
    func toggle(_ urls: [URL], startIndex: Int = 0) {
        if isOpen {
            close()
        } else {
            show(urls, startIndex: startIndex)
        }
    }

    // MARK: - Panel

    private func build() {
        let preview = QLPreviewView(frame: NSRect(x: 0, y: 0, width: 720, height: 540), style: .normal)
        preview?.autoresizingMask = [.width, .height]
        // The panel is reused, so it must not tear down its renderer when one
        // preview is replaced by the next.
        preview?.shouldCloseWithWindow = false
        previewView = preview

        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Quick Look"
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.center()
        panel.onKeyDown = { [weak self] event in
            self?.handle(event) ?? false
        }

        let container = NSView(frame: panel.contentLayoutRect)
        container.autoresizingMask = [.width, .height]
        if let preview {
            preview.frame = NSRect(
                x: 0,
                y: 20,
                width: container.bounds.width,
                height: container.bounds.height - 20
            )
            container.addSubview(preview)
        }

        // "2 of 7", so stepping through a selection has a position.
        let label = NSTextField(labelWithString: "")
        label.frame = NSRect(x: 10, y: 2, width: 220, height: 16)
        label.font = .systemFont(ofSize: 10)
        label.textColor = .secondaryLabelColor
        label.autoresizingMask = [.maxXMargin, .maxYMargin]
        container.addSubview(label)
        countLabel = label

        panel.contentView = container
        self.panel = panel
    }

    private func refresh() {
        guard urls.indices.contains(index) else { return }
        let url = urls[index]
        previewView?.previewItem = url as QLPreviewItem
        panel?.title = url.lastPathComponent
        countLabel?.stringValue = urls.count > 1 ? "\(index + 1) of \(urls.count)" : ""
    }

    /// Returns true when the key was consumed.
    private func handle(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53, 49:    // Escape, Space — both close, as in Finder
            close()
            return true
        case 125, 124:  // Down, Right
            step(by: 1)
            return true
        case 126, 123:  // Up, Left
            step(by: -1)
            return true
        default:
            return false
        }
    }

    private func step(by delta: Int) {
        guard urls.count > 1 else { return }
        index = (index + delta + urls.count) % urls.count
        refresh()
    }

    func windowWillClose(_ notification: Notification) {
        previewView?.previewItem = nil
    }

    /// A panel that can take keys without the app losing its main window, and
    /// hands them to a closure first.
    private final class KeyablePanel: NSPanel {
        var onKeyDown: ((NSEvent) -> Bool)?

        override var canBecomeKey: Bool { true }

        override func keyDown(with event: NSEvent) {
            if onKeyDown?(event) == true { return }
            super.keyDown(with: event)
        }
    }
}
