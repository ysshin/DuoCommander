import Foundation

/// Key -> action table. Built from `Keymap.default` then overlaid with the
/// user's config, so a config only has to mention what it changes.
public struct Keymap: Sendable, Equatable {

    /// Config value that removes a default binding: `"tab": "none"`.
    public static let unboundToken = "none"

    public private(set) var bindings: [KeyChord: Action]

    public init(bindings: [KeyChord: Action] = [:]) {
        self.bindings = bindings
    }

    public func action(for chord: KeyChord) -> Action? {
        bindings[chord]
    }

    /// Chords bound to `action`, in canonical order — for showing shortcuts in
    /// menus and the help sheet.
    public func chords(for action: Action) -> [KeyChord] {
        bindings
            .filter { $0.value == action }
            .keys
            .sorted { $0.description < $1.description }
    }

    /// First chord bound to `action`, for labelling menus and the status bar.
    ///
    /// Bare letters win over function keys: macOS reserves F1–F12 for system
    /// features unless the user opts out, so a label of "F5" is a promise the
    /// keyboard may not keep, while "C" always works.
    public func primaryChord(for action: Action) -> KeyChord? {
        let all = chords(for: action)
        if let letter = all.first(where: { $0.modifiers.isEmpty && $0.isCharacter }) {
            return letter
        }
        // ⌃ + letter is this app's house style for commands, so prefer it over
        // the ⌘ aliases when labelling.
        if let control = all.first(where: { $0.modifiers == .control && $0.isCharacter }) {
            return control
        }
        // Any modifier combination is still more dependable than a function key.
        if let combo = all.first(where: { !$0.modifiers.isEmpty && !$0.isFunctionKey }) {
            return combo
        }
        return all.first
    }

    public mutating func bind(_ chord: KeyChord, to action: Action) {
        bindings[chord] = action
    }

    public mutating func unbind(_ chord: KeyChord) {
        bindings.removeValue(forKey: chord)
    }

    // MARK: - Defaults

    /// Commands live on ⌃, and bare letters are left free for type-to-select.
    ///
    /// Typing a letter in any macOS list jumps to a matching row, so bare
    /// letters cannot be commands without fighting muscle memory — and a key
    /// that moves files deserves a modifier. ⌃ rather than ⌘ because ⌘C/⌘V
    /// already mean clipboard copy and paste to every Mac user, which is not
    /// what "copy to the other pane" does.
    ///
    /// F1–F12 only reach the app when the user turns off the system media keys,
    /// so the Total Commander function keys are aliases, never the only way in.
    public static let `default`: Keymap = {
        var map = Keymap()
        let pairs: [(String, Action)] = [
            // Primary: ⌃ + letter.
            ("ctrl+c",          .copyToOtherPane),
            ("ctrl+e",          .edit),
            ("ctrl+m",          .moveToOtherPane),
            ("ctrl+r",          .rename),
            ("ctrl+n",          .newFolder),
            ("ctrl+d",          .trash),
            ("ctrl+v",          .view),
            ("ctrl+h",          .toggleHidden),
            ("ctrl+o",          .openInFinder),
            ("ctrl+t",          .openTerminal),
            // ⌃S for sync: the focused pane follows the other one.
            ("ctrl+s",          .syncPanes),
            // ⌃= reads as the question a diff answers: are these equal?
            ("ctrl+equal",      .compare),

            // Finder's keys for the things Finder also has. ⌘C/⌘V are the
            // clipboard, which is why this app's "copy to the other pane" is
            // on ⌃C and not there.
            ("cmd+c",           .copyToClipboard),
            ("cmd+v",           .pasteFromClipboard),
            ("cmd+i",           .getInfo),
            // Space, as in every Finder window. While a type-to-select prefix
            // is open it goes to the prefix instead; `KeyRouter` owns that one
            // exception.
            ("space",           .quickLook),

            // Navigation
            ("up",              .cursorUp),
            ("down",            .cursorDown),
            ("pageup",          .cursorPageUp),
            ("pagedown",        .cursorPageDown),
            ("home",            .cursorTop),
            ("end",             .cursorBottom),
            ("enter",           .openItem),
            ("right",           .openItem),
            ("left",            .goParent),
            ("cmd+up",          .goParent),
            ("tab",             .switchPane),

            // Favorites. ⌃ + digit matches the ⌃ + letter house style, and
            // macOS leaves ⌃1…⌃9 alone (unlike ⌃← and friends).
            ("ctrl+1",          .goFavorite1),
            ("ctrl+2",          .goFavorite2),
            ("ctrl+3",          .goFavorite3),
            ("ctrl+4",          .goFavorite4),
            ("ctrl+5",          .goFavorite5),
            // ⌘D is "bookmark this" in every browser, which is the same idea.
            ("cmd+d",           .addFavorite),

            // Typing a path. ⇧⌘G is Finder's "Go to Folder", ⌘L is the
            // location bar everywhere else.
            ("cmd+shift+g",     .goToPath),
            ("cmd+l",           .goToPath),

            // Search. ⌘F is find in every app on the Mac; ⌃F matches this
            // app's own ⌃ + letter house style.
            ("ctrl+f",          .findInFolder),
            ("cmd+f",           .findInFolder),

            // ⌫ deletes. Finder leaves a bare ⌫ doing nothing and reserves
            // deletion for ⌘⌫, but a key labelled "delete" that instead jumps
            // to the parent folder is the more surprising of the two, and
            // deletion here is always recoverable from the Trash.
            ("backspace",       .trash),
            ("delete",          .trash),

            // Selection — Shift extends, as in Finder and every list on macOS.
            ("shift+up",        .cursorUpExtend),
            ("shift+down",      .cursorDownExtend),
            ("shift+pageup",    .cursorPageUpExtend),
            ("shift+pagedown",  .cursorPageDownExtend),
            ("shift+home",      .cursorTopExtend),
            ("shift+end",       .cursorBottomExtend),
            ("cmd+a",           .selectAll),
            ("escape",          .collapseSelection),

            // Aliases: Total Commander function keys. These only reach the app
            // when "Use F1, F2, etc. as standard function keys" is enabled.
            ("f2",              .rename),
            ("f3",              .edit),
            ("f4",              .view),
            ("f5",              .copyToOtherPane),
            ("f6",              .moveToOtherPane),
            ("f7",              .newFolder),
            ("f8",              .trash),
            ("f9",              .compare),

            // Aliases: macOS-native equivalents
            ("cmd+shift+c",     .copyToOtherPane),
            ("cmd+shift+m",     .moveToOtherPane),
            ("cmd+shift+n",     .newFolder),
            ("cmd+backspace",   .trash),
            ("cmd+r",           .rename),

            // Tools / view
            ("cmd+e",           .edit),
            ("cmd+y",           .view),
            ("cmd+o",           .openInFinder),
            ("cmd+shift+period", .toggleHidden),
            ("cmd+shift+r",     .refresh),
            ("cmd+shift+comma", .reloadConfig),

            // Zoom, as in every editor and browser. ⌘+ on a US keyboard is
            // physically ⇧⌘=, so both spellings are bound — which is also why
            // ⇧⌘= is no longer an alias for syncPanes (⌃G still is).
            ("cmd+equal",       .zoomIn),
            ("cmd+shift+equal", .zoomIn),
            ("cmd+minus",       .zoomOut),
            ("cmd+0",           .zoomReset),
        ]
        for (raw, action) in pairs {
            guard let chord = KeyChord(parsing: raw) else {
                assertionFailure("Default keymap has an unparsable chord: \(raw)")
                continue
            }
            map.bind(chord, to: action)
        }
        return map
    }()

    /// Applies raw `chord: action` strings from a config file on top of this
    /// map. Unrecognized entries are returned as warnings rather than throwing,
    /// so one typo cannot stop the app from launching.
    public mutating func apply(rawBindings: [String: String]) -> [String] {
        var warnings: [String] = []
        // Sorted so warnings come out in a stable order.
        for (rawChord, rawAction) in rawBindings.sorted(by: { $0.key < $1.key }) {
            guard let chord = KeyChord(parsing: rawChord) else {
                warnings.append("Unknown key: '\(rawChord)'")
                continue
            }
            if rawAction.trimmingCharacters(in: .whitespaces).lowercased() == Self.unboundToken {
                unbind(chord)
                continue
            }
            guard let action = Action(rawValue: rawAction) else {
                warnings.append("Unknown action: '\(rawAction)' (key '\(rawChord)')")
                continue
            }
            bind(chord, to: action)
        }
        return warnings
    }

    /// The default map as config-file content, for generating a starter file.
    public static var defaultRawBindings: [String: String] {
        Dictionary(
            uniqueKeysWithValues: `default`.bindings.map { ($0.key.description, $0.value.rawValue) }
        )
    }
}
