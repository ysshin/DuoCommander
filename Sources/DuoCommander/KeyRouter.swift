import AppKit
import DuoCore

/// Turns key events into `KeyChord`s and dispatches whatever the keymap says.
///
/// A local `NSEvent` monitor is used rather than SwiftUI shortcuts because the
/// keymap is user data: Tab, arrows, bare letters, function keys and ⌘
/// combinations all have to be routable through the same table, and SwiftUI
/// would otherwise claim Tab for focus movement.
///
/// Decoding lives in `DuoCore.KeyEventDecoder`; this type is only the AppKit
/// adapter around it.
@MainActor
final class KeyRouter {

    private let state: AppState
    private var monitor: Any?

    init(state: AppState) {
        self.state = state
    }

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            // Decoded here, outside the actor hop, so the non-Sendable NSEvent
            // never crosses an isolation boundary — only the chords do.
            let chords = KeyRouter.chords(from: event)
            let typed = KeyRouter.typedCharacter(from: event)
            let consumed = MainActor.assumeIsolated { self.handle(chords, typed: typed) }
            return consumed ? nil : event
        }
    }

    func uninstall() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Returns true when the key was consumed.
    private func handle(_ chords: [KeyChord], typed: Character?) -> Bool {
        // A sheet owns the keyboard while it is up; let Escape/Return and text
        // editing reach it untouched.
        guard state.dialog == nil else { return false }
        if state.isBusy { return false }
        // Never swallow keys while the user is typing in a text field.
        if NSApp.keyWindow?.firstResponder is NSTextView { return false }

        // One exception to "a binding always wins": a bare Space while a
        // type-to-select prefix is open belongs to the prefix, because it is
        // part of a filename there. Space is bound to Quick Look by default —
        // as in Finder — and in Finder too it types a space when you are
        // part-way through a name.
        if let typed, typed == " ", state.typeahead.isActive {
            return state.typeToSelect(typed)
        }

        // A binding always wins over type-to-select, so a user who wants a bare
        // letter as a command can just bind it.
        for chord in chords {
            if let action = state.keymap.action(for: chord) {
                state.perform(action)
                return true
            }
        }

        if let typed { return state.typeToSelect(typed) }
        return false
    }

    /// The character to feed type-to-select, or nil when the event is not plain
    /// typing. ⌘/⌃/⌥ combinations are commands, never text.
    static func typedCharacter(from event: NSEvent) -> Character? {
        let flags = event.modifierFlags
        guard !flags.contains(.command),
              !flags.contains(.control),
              !flags.contains(.option),
              !flags.contains(.function)
        else { return nil }
        guard let characters = event.characters, characters.count == 1,
              let character = characters.first
        else { return nil }
        return character
    }

    static func chords(from event: NSEvent) -> [KeyChord] {
        KeyEventDecoder.chords(
            keyCode: event.keyCode,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            modifiers: modifiers(from: event.modifierFlags)
        )
    }

    private static func modifiers(from flags: NSEvent.ModifierFlags) -> KeyChord.Modifiers {
        var modifiers: KeyChord.Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.option)  { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.shift)   { modifiers.insert(.shift) }
        return modifiers
    }
}
