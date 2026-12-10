import Foundation

/// User settings, read from `~/.config/duo/config.json`.
///
/// Every field is optional in the file — anything absent falls back to the
/// default, so a config can be as small as one key rebinding.
public struct Configuration: Codable, Sendable, Equatable {

    /// Where a pane starts when there is no saved session to restore.
    public var leftPath: String
    public var rightPath: String
    /// Reopen the folders each pane was showing when the app last quit.
    /// Off means `leftPath`/`rightPath` every launch.
    public var restoreLastDirectories: Bool
    public var showHidden: Bool
    public var directoriesFirst: Bool
    public var confirmTrash: Bool
    /// Typing a bare letter jumps to a matching row. Turn off to free bare
    /// letters for command bindings instead.
    public var typeToSelect: Bool
    /// Show the favorites bar above the panes. The slot keys (⌃1…⌃5) work
    /// either way; this only hides the strip.
    public var showFavoritesBar: Bool
    public var editor: ExternalCommand
    public var viewer: ExternalCommand
    public var terminal: ExternalCommand
    /// Compares the focused item in each pane. Receives `{file}` and
    /// `{otherFile}`.
    public var comparer: ExternalCommand
    /// Raw `"chord": "action"` pairs, overlaid on `Keymap.default`.
    public var keys: [String: String]

    public init(
        leftPath: String = "~",
        rightPath: String = "~/Downloads",
        restoreLastDirectories: Bool = true,
        showHidden: Bool = false,
        directoriesFirst: Bool = true,
        confirmTrash: Bool = true,
        typeToSelect: Bool = true,
        showFavoritesBar: Bool = true,
        editor: ExternalCommand = .defaultEditor,
        viewer: ExternalCommand = .defaultViewer,
        terminal: ExternalCommand = .defaultTerminal,
        comparer: ExternalCommand = .defaultComparer,
        keys: [String: String] = [:]
    ) {
        self.leftPath = leftPath
        self.rightPath = rightPath
        self.restoreLastDirectories = restoreLastDirectories
        self.showHidden = showHidden
        self.directoriesFirst = directoriesFirst
        self.confirmTrash = confirmTrash
        self.typeToSelect = typeToSelect
        self.showFavoritesBar = showFavoritesBar
        self.editor = editor
        self.viewer = viewer
        self.terminal = terminal
        self.comparer = comparer
        self.keys = keys
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Configuration()
        leftPath = try container.decodeIfPresent(String.self, forKey: .leftPath) ?? fallback.leftPath
        rightPath = try container.decodeIfPresent(String.self, forKey: .rightPath) ?? fallback.rightPath
        restoreLastDirectories = try container.decodeIfPresent(Bool.self, forKey: .restoreLastDirectories) ?? fallback.restoreLastDirectories
        showHidden = try container.decodeIfPresent(Bool.self, forKey: .showHidden) ?? fallback.showHidden
        directoriesFirst = try container.decodeIfPresent(Bool.self, forKey: .directoriesFirst) ?? fallback.directoriesFirst
        confirmTrash = try container.decodeIfPresent(Bool.self, forKey: .confirmTrash) ?? fallback.confirmTrash
        typeToSelect = try container.decodeIfPresent(Bool.self, forKey: .typeToSelect) ?? fallback.typeToSelect
        showFavoritesBar = try container.decodeIfPresent(Bool.self, forKey: .showFavoritesBar) ?? fallback.showFavoritesBar
        editor = try container.decodeIfPresent(ExternalCommand.self, forKey: .editor) ?? fallback.editor
        viewer = try container.decodeIfPresent(ExternalCommand.self, forKey: .viewer) ?? fallback.viewer
        terminal = try container.decodeIfPresent(ExternalCommand.self, forKey: .terminal) ?? fallback.terminal
        comparer = try container.decodeIfPresent(ExternalCommand.self, forKey: .comparer) ?? fallback.comparer
        keys = try container.decodeIfPresent([String: String].self, forKey: .keys) ?? fallback.keys
    }

    /// `Keymap.default` with this config's `keys` applied. Warnings describe
    /// entries that could not be understood.
    public func resolvedKeymap() -> (keymap: Keymap, warnings: [String]) {
        var map = Keymap.default
        let warnings = map.apply(rawBindings: keys)
        return (map, warnings)
    }

    public var leftURL: URL { Self.expand(leftPath) }
    public var rightURL: URL { Self.expand(rightPath) }

    /// Resolves `~`, relative paths, and falls back to the home directory when
    /// the configured path no longer exists.
    static func expand(_ path: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            return url
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// A starter config containing the full default keymap, so everything that
    /// can be rebound is visible in the file.
    public static var starter: Configuration {
        var config = Configuration()
        config.keys = Keymap.defaultRawBindings
        return config
    }
}

/// Reads and writes the config file. Load never throws: a missing or broken
/// file yields defaults plus a warning, because a file manager that refuses to
/// open over a typo is worse than one that opens with default keys.
public struct ConfigurationStore: Sendable {

    public struct LoadResult: Sendable {
        public var configuration: Configuration
        public var keymap: Keymap
        public var warnings: [String]
        /// nil when no config file exists yet.
        public var sourceURL: URL?
    }

    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL
    }

    public static var defaultDirectoryURL: URL {
        if let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"], !xdg.isEmpty {
            return URL(fileURLWithPath: (xdg as NSString).expandingTildeInPath)
                .appendingPathComponent("duo", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/duo", isDirectory: true)
    }

    public static var defaultFileURL: URL {
        defaultDirectoryURL.appendingPathComponent("config.json")
    }

    public func load() -> LoadResult {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            let (keymap, _) = Configuration().resolvedKeymap()
            return LoadResult(
                configuration: Configuration(),
                keymap: keymap,
                warnings: [],
                sourceURL: nil
            )
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let config = try JSONDecoder().decode(Configuration.self, from: data)
            let (keymap, warnings) = config.resolvedKeymap()
            return LoadResult(
                configuration: config,
                keymap: keymap,
                warnings: warnings,
                sourceURL: fileURL
            )
        } catch {
            let (keymap, _) = Configuration().resolvedKeymap()
            return LoadResult(
                configuration: Configuration(),
                keymap: keymap,
                warnings: ["Could not read the config file; running with defaults: \(error.localizedDescription)"],
                sourceURL: fileURL
            )
        }
    }

    public func save(_ configuration: Configuration) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(configuration)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
    }

    /// Writes the starter config on first launch so there is a real file to
    /// edit. Returns true when a file was created.
    @discardableResult
    public func writeStarterIfMissing() -> Bool {
        guard !FileManager.default.fileExists(atPath: fileURL.path) else { return false }
        do {
            try save(.starter)
            return true
        } catch {
            return false
        }
    }
}
