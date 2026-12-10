import Foundation

/// Path formatting for display. Shared so the pane header, the favorites bar
/// and the go-to-folder prompt all shorten paths the same way.
public enum DisplayPath {

    /// `/Users/me/src` -> `~/src`. Left alone when it is not under home.
    public static func abbreviate(_ url: URL) -> String {
        abbreviate(url.standardizedFileURL.path)
    }

    public static func abbreviate(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// Short name for a folder, for a bar chip or a menu item. The root and the
    /// home directory get names rather than `/` and the user's login name,
    /// which carry no meaning in a list of places.
    public static func folderName(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        if path == "/" { return "Macintosh HD" }
        if path == FileManager.default.homeDirectoryForCurrentUser.path { return "Home" }
        let name = url.lastPathComponent
        return name.isEmpty ? path : name
    }
}

/// Turns text a user typed into a folder to go to.
///
/// Kept out of the UI because the interesting part is the input handling —
/// `~`, relative names, trailing slashes, a quoted path pasted from a terminal
/// — and that deserves tests rather than a careful read.
public enum PathResolver {

    public enum Resolution: Sendable, Equatable {
        /// Go here.
        case directory(URL)
        /// The text named a file: show its folder with the file focused.
        case file(URL)
        /// Nothing at that path. Carries the cleaned-up path, for the message.
        case missing(String)
        /// The text was blank, or only separators — do nothing at all.
        case empty
    }

    /// Resolves `input` against `base`, which is the folder the pane is showing
    /// — so `..`, `subfolder`, and `../sibling` all mean what they would in a
    /// shell sitting in that folder.
    public static func resolve(_ input: String, relativeTo base: URL) -> Resolution {
        let cleaned = clean(input)
        guard !cleaned.isEmpty else { return .empty }

        let expanded = (cleaned as NSString).expandingTildeInPath
        let url: URL
        if expanded.hasPrefix("/") {
            url = URL(fileURLWithPath: expanded).standardizedFileURL
        } else {
            // `isDirectory: true` is load-bearing: without it the base's last
            // component is treated as a file name and *replaced*, so "child"
            // typed in ~/work would resolve to ~/child.
            let baseDirectory = URL(
                fileURLWithPath: base.standardizedFileURL.path,
                isDirectory: true
            )
            url = URL(fileURLWithPath: expanded, relativeTo: baseDirectory).standardizedFileURL
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return .missing(DisplayPath.abbreviate(url))
        }
        // Rebuilt from the path so the result does not depend on how the input
        // was spelled: `~/src`, `src/` and an absolute path all give one URL
        // that compares equal.
        return isDirectory.boolValue
            ? .directory(URL(fileURLWithPath: url.path, isDirectory: true))
            : .file(URL(fileURLWithPath: url.path, isDirectory: false))
    }

    /// Trims whitespace, surrounding quotes, a `file://` scheme, and a trailing
    /// slash. All four turn up constantly in paths that were pasted rather
    /// than typed, and rejecting them would look like the field was broken.
    static func clean(_ input: String) -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)

        for quote in ["\"", "'"] where text.count >= 2 && text.hasPrefix(quote) && text.hasSuffix(quote) {
            text = String(text.dropFirst().dropLast())
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if text.lowercased().hasPrefix("file://") {
            let withoutScheme = String(text.dropFirst("file://".count))
            text = withoutScheme.removingPercentEncoding ?? withoutScheme
        }

        // A shell escapes spaces as "\ "; the filesystem wants them plain.
        text = text.replacingOccurrences(of: "\\ ", with: " ")

        while text.count > 1 && text.hasSuffix("/") {
            text = String(text.dropLast())
        }
        return text
    }
}
