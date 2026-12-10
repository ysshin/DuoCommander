import AppKit
import Foundation

/// The file clipboard, in Finder's terms.
///
/// Finder's ⌘C does not copy file *contents* — it puts file references on the
/// general pasteboard, and ⌘V copies those files into the folder you are
/// looking at. That is what this does, so copying here and pasting in Finder
/// (or the other way round) works.
enum Clipboard {

    static func write(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects(urls.map { $0 as NSURL })
    }

    /// File URLs currently on the pasteboard, in order.
    static func read() -> [URL] {
        let objects = NSPasteboard.general.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
        return (objects as? [URL]) ?? []
    }

    static var hasFiles: Bool { !read().isEmpty }
}
