import Foundation

/// What the current pane state should be substituted into a command.
public struct CommandContext: Sendable {
    public var file: URL?
    public var files: [URL]
    public var directory: URL
    public var otherDirectory: URL
    /// The item the *other* pane has focused. Only a comparison needs it —
    /// every other tool acts on one pane — but it is the whole point of one,
    /// so it travels with the rest of the context rather than in a parallel
    /// mechanism.
    public var otherFile: URL?

    public init(
        file: URL?,
        files: [URL],
        directory: URL,
        otherDirectory: URL,
        otherFile: URL? = nil
    ) {
        self.file = file
        self.files = files
        self.directory = directory
        self.otherDirectory = otherDirectory
        self.otherFile = otherFile
    }
}

/// A user-configured external program, e.g. the editor bound to F3.
///
/// Placeholders inside `args`:
/// - `{file}`     path of the item under the cursor
/// - `{files}`    every selected path, spliced in as separate arguments
///                (the argument must be exactly `{files}`)
/// - `{name}`     file name of the item under the cursor
/// - `{dir}`       active pane's directory
/// - `{otherDir}`  inactive pane's directory
/// - `{otherFile}` path of the item focused in the inactive pane
public struct ExternalCommand: Codable, Sendable, Equatable {
    public var command: String
    public var args: [String]

    public init(command: String, args: [String]) {
        self.command = command
        self.args = args
    }

    /// Sublime Text. Launched via `open -a` rather than the `subl` CLI, which
    /// is not installed by default. `{files}` so a multi-selection opens as
    /// several tabs in one window.
    public static let defaultEditor = ExternalCommand(
        command: "open",
        args: ["-a", "Sublime Text", "{files}"]
    )

    /// Opens in the default application for the file type.
    public static let defaultViewer = ExternalCommand(command: "open", args: ["{file}"])

    /// iTerm2, opened at the pane's directory. Addressed by bundle id rather
    /// than by name because the app ships as "iTerm.app" while calling itself
    /// iTerm2, so `-a iTerm2` would not resolve.
    public static let defaultTerminal = ExternalCommand(
        command: "open",
        args: ["-b", "com.googlecode.iterm2", "{dir}"]
    )

    /// ysDiff, comparing the focused item in each pane.
    ///
    /// Addressed by name through `open` rather than by path, so the app can
    /// live wherever it was installed — and plain `open` (not `open -n`) on
    /// purpose: a second comparison is then handed to the ysDiff already
    /// running, which replaces its window instead of stacking up one process
    /// per comparison.
    public static let defaultComparer = ExternalCommand(
        command: "open",
        args: ["-a", "ysDiff", "{file}", "{otherFile}"]
    )

    public func expandedArgs(in context: CommandContext) -> [String] {
        var out: [String] = []
        for arg in args {
            if arg == "{files}" {
                out.append(contentsOf: context.files.map(\.path))
                continue
            }
            out.append(substitute(arg, context))
        }
        return out
    }

    private func substitute(_ arg: String, _ context: CommandContext) -> String {
        var result = arg
        result = result.replacingOccurrences(of: "{file}", with: context.file?.path ?? "")
        result = result.replacingOccurrences(of: "{name}", with: context.file?.lastPathComponent ?? "")
        result = result.replacingOccurrences(of: "{dir}", with: context.directory.path)
        result = result.replacingOccurrences(of: "{otherDir}", with: context.otherDirectory.path)
        result = result.replacingOccurrences(of: "{otherFile}", with: context.otherFile?.path ?? "")
        return result
    }

    /// True when the command needs an item under the cursor to be meaningful.
    public var requiresFile: Bool {
        args.contains { $0.contains("{file}") || $0.contains("{name}") || $0 == "{files}" }
    }

    /// True when the command needs something focused in the other pane too.
    public var requiresOtherFile: Bool {
        args.contains { $0.contains("{otherFile}") }
    }
}

public enum CommandLauncher {

    public enum LaunchError: LocalizedError {
        case emptyCommand
        case notFound(String)
        case failed(String, String)

        public var errorDescription: String? {
            switch self {
            case .emptyCommand:
                return "No command is configured"
            case .notFound(let command):
                return "Command '\(command)' not found"
            case .failed(let command, let message):
                return "Could not run '\(command)': \(message)"
            }
        }
    }

    /// Launches the command without waiting for it to exit.
    ///
    /// A bare command name (no `/`) is run through `/usr/bin/env` so `PATH`
    /// lookup works for things like `code` or `nvim`; an absolute path is used
    /// as-is.
    public static func launch(_ command: ExternalCommand, context: CommandContext) throws {
        let name = command.command.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw LaunchError.emptyCommand }

        let process = Process()
        let args = command.expandedArgs(in: context)

        if name.contains("/") {
            let url = URL(fileURLWithPath: (name as NSString).expandingTildeInPath)
            guard FileManager.default.isExecutableFile(atPath: url.path) else {
                throw LaunchError.notFound(name)
            }
            process.executableURL = url
            process.arguments = args
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [name] + args
        }
        process.currentDirectoryURL = context.directory

        do {
            try process.run()
        } catch {
            throw LaunchError.failed(name, error.localizedDescription)
        }
    }
}
