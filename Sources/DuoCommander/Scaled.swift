import SwiftUI

/// The window's text size multiplier, pushed down the view tree.
///
/// Every font in this app is written at an explicit point size, because a file
/// list has to line up in columns and `.body` is not the right size for a 24px
/// row. That means Dynamic Type never touched it, so zoom is implemented as one
/// environment value that every size is multiplied by.
private struct TextScaleKey: EnvironmentKey {
    static let defaultValue: Double = 1.0
}

extension EnvironmentValues {
    var textScale: Double {
        get { self[TextScaleKey.self] }
        set { self[TextScaleKey.self] = newValue }
    }
}

extension View {

    /// A font written at its 100% size. Use instead of `.font(.system(size:))`
    /// anywhere inside the window, so ⌘+ reaches it.
    func duoFont(
        _ size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design))
    }

    /// A length written at its 100% size — column widths, icon boxes, sheet
    /// widths. Text that grows inside a fixed column just clips, so the boxes
    /// have to grow with it.
    func duoFrame(
        width: CGFloat? = nil,
        height: CGFloat? = nil,
        alignment: Alignment = .center
    ) -> some View {
        modifier(ScaledFrame(width: width, height: height, alignment: alignment))
    }

    /// Padding written at its 100% size. Row height comes from this, so it has
    /// to scale or large text sits shoulder to shoulder.
    func duoPadding(_ edges: Edge.Set = .all, _ length: CGFloat) -> some View {
        modifier(ScaledPadding(edges: edges, length: length))
    }

    /// Minimum size written at its 100% size.
    func duoMinFrame(width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
        modifier(ScaledMinFrame(width: width, height: height))
    }

    /// Maximum size written at its 100% size — for a scroll view that should
    /// stop growing at some point but may well be shorter.
    func duoMaxFrame(width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
        modifier(ScaledMaxFrame(width: width, height: height))
    }
}

private struct ScaledFont: ViewModifier {
    @Environment(\.textScale) private var scale
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(.system(size: size * scale, weight: weight, design: design))
    }
}

private struct ScaledFrame: ViewModifier {
    @Environment(\.textScale) private var scale
    let width: CGFloat?
    let height: CGFloat?
    let alignment: Alignment

    func body(content: Content) -> some View {
        content.frame(
            width: width.map { $0 * scale },
            height: height.map { $0 * scale },
            alignment: alignment
        )
    }
}

private struct ScaledMinFrame: ViewModifier {
    @Environment(\.textScale) private var scale
    let width: CGFloat?
    let height: CGFloat?

    func body(content: Content) -> some View {
        content.frame(
            minWidth: width.map { $0 * scale },
            minHeight: height.map { $0 * scale }
        )
    }
}

private struct ScaledPadding: ViewModifier {
    @Environment(\.textScale) private var scale
    let edges: Edge.Set
    let length: CGFloat

    func body(content: Content) -> some View {
        content.padding(edges, length * scale)
    }
}

private struct ScaledMaxFrame: ViewModifier {
    @Environment(\.textScale) private var scale
    let width: CGFloat?
    let height: CGFloat?

    func body(content: Content) -> some View {
        content.frame(
            maxWidth: width.map { $0 * scale },
            maxHeight: height.map { $0 * scale }
        )
    }
}

/// Point sizes for one pane, worked out once per redraw.
///
/// `duoFont` and friends each read the environment, which costs SwiftUI a
/// dynamic-property node per modifier per view. That is fine for a status bar
/// with twenty labels in it and ruinous for a file list: eight of them on a row
/// in a folder of a thousand files is eight thousand environment-subscribed
/// nodes, rebuilt on every keystroke. Measured at 1.3 seconds per arrow key.
///
/// So the rows do not read the environment at all. The pane reads it once,
/// builds this, and hands it down as a plain value — which is also what lets a
/// row be `Equatable`, so SwiftUI can skip the rows a cursor move did not
/// touch.
struct PaneMetrics: Equatable {

    let scale: CGFloat

    let nameFont: Font
    let nameBoldFont: Font
    let detailFont: Font
    let markerFont: Font
    let symlinkFont: Font

    let iconSize: CGFloat
    let sizeColumnWidth: CGFloat
    let modifiedColumnWidth: CGFloat
    let rowVerticalPadding: CGFloat
    let rowTrailingPadding: CGFloat
    let rowLeadingPadding: CGFloat
    let cursorBarWidth: CGFloat

    init(scale: CGFloat) {
        self.scale = scale
        nameFont = .system(size: 12 * scale)
        nameBoldFont = .system(size: 12 * scale, weight: .semibold)
        detailFont = .system(size: 10 * scale)
        markerFont = .system(size: 7 * scale)
        symlinkFont = .system(size: 8 * scale)
        iconSize = (16 * scale).rounded()
        sizeColumnWidth = (74 * scale).rounded()
        modifiedColumnWidth = (104 * scale).rounded()
        rowVerticalPadding = (3 * scale).rounded()
        rowTrailingPadding = (8 * scale).rounded()
        rowLeadingPadding = (5 * scale).rounded()
        cursorBarWidth = 3
    }

    /// For the one-off lengths a pane still needs, e.g. the column header
    /// indent.
    func length(_ base: CGFloat) -> CGFloat { (base * scale).rounded() }

    func font(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size * scale, weight: weight)
    }
}
