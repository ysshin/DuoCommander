import Foundation

/// How much bigger or smaller than its written size the whole interface is
/// drawn, as a multiplier.
///
/// Zoom moves between fixed steps rather than adding a percentage each press.
/// Multiplying by 1.1 repeatedly lands on values no one chose (1.21, 1.331) and
/// never returns to exactly 1.0, so ⌘- after ⌘+ would leave the window subtly
/// off its default. Stepping through a list means every zoom level is one the
/// app was laid out at, and ⌘+ followed by ⌘- is always a no-op.
public enum TextScale {

    public static let `default`: Double = 1.0

    /// The ladder zoom walks. Roughly 15% apart — small enough that a press
    /// feels like an adjustment, large enough that it is visible.
    public static let steps: [Double] = [0.75, 0.85, 1.0, 1.15, 1.3, 1.45, 1.6]

    public static var minimum: Double { steps.first! }
    public static var maximum: Double { steps.last! }

    /// Pulls any value — including one hand-edited into the session file — onto
    /// the nearest step, so the app never runs at a size it was not laid out at.
    public static func normalize(_ value: Double) -> Double {
        guard value.isFinite else { return `default` }
        let clamped = min(max(value, minimum), maximum)
        return steps.min { abs($0 - clamped) < abs($1 - clamped) } ?? `default`
    }

    /// The next step up, or the same value when already at the top — so holding
    /// ⌘+ stops rather than wrapping around to tiny text.
    public static func zoomedIn(from value: Double) -> Double {
        let current = normalize(value)
        return steps.first { $0 > current } ?? current
    }

    public static func zoomedOut(from value: Double) -> Double {
        let current = normalize(value)
        return steps.last { $0 < current } ?? current
    }

    /// "115%", for the indicator that only appears away from 100%.
    public static func label(_ value: Double) -> String {
        "\(Int((normalize(value) * 100).rounded()))%"
    }
}
