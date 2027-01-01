import SwiftUI

enum DetailMetrics {
    /// Everything in a detail pane starts and ends this far from its sides:
    /// path, name, status, buttons, tabs, banners, cards, headings and lines.
    static let edge: CGFloat = 24
}

/// The top of every detail pane: path, name, status line and buttons. The
/// buttons stand beside the name while both fit, and under the status line
/// when they don't.
struct DetailHeader<Status: View, Actions: View>: View {
    let type: String
    let namespace: String?
    let name: String
    @ViewBuilder let status: Status
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DetailBreadcrumb(type: type, namespace: namespace)
                .rowPart("path")
            NameAndButtons(hasButtons: Actions.self != EmptyView.self) {
                info
                buttons
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DetailMetrics.edge)
        .padding(.top, 16)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: name)
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .kerning(-0.25)
                .foregroundStyle(Theme.text)
                .detailName(name)
                .accessibilityAddTraits(.isHeader)
                .rowPart("name")
            FlowLine(spacing: 12) { status }
                .rowPart("status")
        }
    }

    private var buttons: some View {
        FlowLine(spacing: 8) { actions }
            .rowPart("buttons")
    }
}

/// The name with its status, and the buttons at the right while both fit, else
/// below. One copy of each: `ViewThatFits` kept two of everything, and laying
/// out both made resizing the window three times as slow.
struct NameAndButtons: Layout {
    /// A pane without buttons has no second line.
    var hasButtons = true
    static let gap: CGFloat = 44
    static let lineSpacing: CGFloat = 10

    /// Where name and buttons go: both sizes, and whether they share a line.
    private func parts(_ width: CGFloat?, _ subviews: Subviews) -> (info: CGSize, buttons: CGSize, beside: Bool) {
        let info = subviews[0].sizeThatFits(.unspecified), buttons = subviews[1].sizeThatFits(.unspecified)
        guard let width, width.isFinite, info.width + Self.gap + buttons.width > width else { return (info, buttons, true) }
        let line = ProposedViewSize(width: max(0, width), height: nil)
        return (subviews[0].sizeThatFits(line), subviews[1].sizeThatFits(line), false)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let p = parts(proposal.width, subviews)
        if p.beside {
            let least = p.info.width + Self.gap + p.buttons.width
            let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? least
            return CGSize(width: max(least, width), height: max(p.info.height, p.buttons.height))
        }
        return CGSize(width: max(p.info.width, p.buttons.width),
                      height: p.info.height + (hasButtons ? Self.lineSpacing + p.buttons.height : 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let p = parts(proposal.width ?? bounds.width, subviews)
        if p.beside {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(p.info))
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(p.buttons))
        } else {
            let line = ProposedViewSize(width: proposal.width ?? bounds.width, height: nil)
            subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: line)
            subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + p.info.height + Self.lineSpacing), anchor: .topLeading, proposal: line)
        }
    }
}

extension View {
    /// A resource's name in its detail header: one line, cut in the middle
    /// when there is no room, whole on hover, and selectable for copying.
    func detailName(_ name: String) -> some View {
        self
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .tip(name)
    }
}

/// One line, and a second one only when the first is full, so nothing in it
/// is ever cut or pushed out of the pane.
struct FlowLine: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    private func lines(_ sizes: [CGSize], width: CGFloat) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var start = 0
        var used: CGFloat = 0
        for (i, size) in sizes.enumerated() {
            let needed = i == start ? size.width : used + spacing + size.width
            // Half a point for rounding; a width that is not a number never breaks.
            if i > start, needed > width + 0.5 {
                lines.append(start..<i)
                start = i
                used = size.width
            } else {
                used = needed
            }
        }
        if start < sizes.count { lines.append(start..<sizes.count) }
        return lines
    }

    /// Each part as wide as it wants to be; one wider than the pane is told so.
    private func sizes(_ subviews: Subviews, width: CGFloat) -> [CGSize] {
        subviews.map { part in
            let whole = part.sizeThatFits(.unspecified)
            return whole.width > width + 0.5 ? part.sizeThatFits(ProposedViewSize(width: max(0, width), height: nil)) : whole
        }
    }

    private func height(_ sizes: ArraySlice<CGSize>) -> CGFloat { sizes.map(\.height).max() ?? 0 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let sizes = sizes(subviews, width: width)
        let lines = lines(sizes, width: width)
        let widths = lines.map { line in
            sizes[line].map(\.width).reduce(0, +) + spacing * CGFloat(line.count - 1)
        }
        return CGSize(width: widths.max() ?? 0,
                      height: lines.map { height(sizes[$0]) }.reduce(0, +)
                          + lineSpacing * CGFloat(max(0, lines.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = sizes(subviews, width: bounds.width)
        var y = bounds.minY
        for line in lines(sizes, width: bounds.width) {
            let height = height(sizes[line])
            var x = bounds.minX
            for i in line {
                subviews[i].place(at: CGPoint(x: x, y: y + height / 2), anchor: .leading,
                                  proposal: ProposedViewSize(width: sizes[i].width, height: height))
                x += sizes[i].width + spacing
            }
            y += height + lineSpacing
        }
    }
}
