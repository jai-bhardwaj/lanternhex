import SwiftUI

/// Stat cards: as few rows as fit with every card at least `minimum` wide,
/// cards spread evenly over the rows, every row the full width.
struct StatGrid: Layout {
    var minimum: CGFloat = 130
    var gap: CGFloat = 10

    /// How many cards stand in each row. SwiftUI may offer a width that is
    /// infinite, not a number or zero while it measures; then it is one column.
    /// Never fewer than one column, never more than there are cards.
    static func rows(count: Int, width: CGFloat, minimum: CGFloat = 130, gap: CGFloat = 10) -> [Int] {
        guard count > 0 else { return [] }
        var columns = 1
        if width.isFinite, width > 0, minimum + gap > 0 {
            // Clamped as a CGFloat, before Int: a huge finite width traps too.
            columns = Int(min(CGFloat(count), max(1, (width + gap) / (minimum + gap))))
        }
        let rows = (count + columns - 1) / columns
        return (0..<rows).map { count / rows + ($0 < count % rows ? 1 : 0) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let offered = proposal.width ?? 600
        let rows = CGFloat(Self.rows(count: subviews.count, width: offered, minimum: minimum, gap: gap).count)
        return CGSize(width: offered.isFinite ? max(0, offered) : minimum,
                      height: rows * StatCard.height + max(0, rows - 1) * gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var index = 0
        var y = bounds.minY
        for cards in Self.rows(count: subviews.count, width: bounds.width, minimum: minimum, gap: gap) {
            let width = max(0, (bounds.width - CGFloat(cards - 1) * gap) / CGFloat(cards))
            for column in 0..<cards {
                subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (width + gap), y: y),
                                      proposal: ProposedViewSize(width: width, height: StatCard.height))
                index += 1
            }
            y += StatCard.height + gap
        }
    }
}
