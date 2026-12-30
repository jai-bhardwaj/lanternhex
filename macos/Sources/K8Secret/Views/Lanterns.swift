import SwiftUI

/// Where the hexagons of one honeycomb stand. Odd rows are half a cell further
/// right, so every hexagon touches the ones around it.
struct Comb: Equatable {
    let count: Int
    let radius: CGFloat
    let columns: Int

    init(count: Int, radius: CGFloat, columns: Int? = nil) {
        self.count = count
        self.radius = radius
        self.columns = max(1, columns ?? min(count, Int((Double(count) * 2.4).squareRoot().rounded(.up))))
    }

    /// Fewer pods, larger lanterns.
    static func radius(for pods: Int) -> CGFloat { pods <= 40 ? 28 : pods <= 200 ? 13 : 8 }

    private var across: CGFloat { radius * 3.0.squareRoot() + 4 }
    private var down: CGFloat { radius * 1.5 + 3.5 }
    private var rows: Int { max(1, (count + columns - 1) / columns) }

    var size: CGSize {
        // The second row stands half a lantern further right, if it is that long.
        let second = min(max(count - columns, 0), columns)
        let wide = max(CGFloat(min(max(count, 1), columns)), second > 0 ? CGFloat(second) + 0.5 : 0)
        return CGSize(width: wide * across, height: CGFloat(rows - 1) * down + radius * 2 + 4)
    }

    func center(_ i: Int) -> CGPoint {
        let row = i / columns
        return CGPoint(x: (CGFloat(i % columns) + 0.5 + CGFloat(row % 2) / 2) * across, y: radius + 2 + CGFloat(row) * down)
    }

    /// The hexagon under a point: the nearest one, when the point is on it.
    func index(at point: CGPoint) -> Int? {
        let guess = Int(((point.y - radius - 2) / down).rounded())
        var best: (i: Int, distance: CGFloat)?
        for row in max(0, guess - 1)...max(0, guess + 1) where row < rows {
            for i in row * columns..<min(count, (row + 1) * columns) {
                let c = center(i), d = hypot(c.x - point.x, c.y - point.y)
                if d < best?.distance ?? radius { best = (i, d) }
            }
        }
        return best?.i
    }

    static func hexagon(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path { path in
            path.addLines((0..<6).map { i in
                let angle = CGFloat.pi / 3 * CGFloat(i) - .pi / 2
                return CGPoint(x: c.x + r * cos(angle), y: c.y + r * sin(angle))
            })
            path.closeSubpath()
        }
    }
}

/// One hexagon: a pod, or a whole namespace in a large cluster.
struct Lantern: Identifiable, Equatable {
    let id: String
    let name: String
    let note: String
    var state = Chain.Thing.State.fine
    /// Stands in the hexagon instead of its light or its cross.
    var number: Int? = nil
}

/// Every pod of the cluster: lit when it runs, dark and outlined when not.
struct LanternsView: View {
    let pods: [K8sPod]
    let open: (K8sPod) -> Void
    let enter: (String) -> Void
    @State private var under: Lantern?

    /// Past this many one lantern stands for a namespace.
    static let most = 300
    static let mostSpaces = 12

    static func bySpace(_ pods: [K8sPod]) -> [(space: String, pods: [K8sPod])] {
        Dictionary(grouping: pods, by: \.namespace).sorted { $0.key < $1.key }
            .map { ($0.key, $0.value.sorted { $0.name < $1.name }) }
    }

    static func lantern(_ pod: K8sPod) -> Lantern {
        let broken = pod.isRestartLooping || pod.phase == "Failed"
        let note = pod.isHealthy ? (pod.phase == "Succeeded" ? "finished" : "running")
            : pod.isRestartLooping ? "crash-looping, \(pod.restarts) restarts" : pod.phase == "Running" ? "starting" : pod.phase.lowercased()
        return Lantern(id: pod.id, name: pod.name, note: note, state: pod.isHealthy ? .fine : broken ? .broken : .starting)
    }

    static func lantern(_ space: String, _ pods: [K8sPod]) -> Lantern {
        let broken = pods.filter { lantern($0).state == .broken }.count
        let waiting = pods.contains { !$0.isHealthy }
        return Lantern(id: space, name: space, note: "\(pods.count) pod\(pods.count == 1 ? "" : "s")" + (broken > 0 ? ", \(broken) broken" : ""),
                       state: broken > 0 ? .broken : waiting ? .starting : .fine, number: broken > 0 ? broken : nil)
    }

    var body: some View {
        let groups = Self.bySpace(pods)
        VStack(alignment: .leading, spacing: 8) {
            if pods.count > Self.most || groups.count > Self.mostSpaces {
                CombView(lanterns: groups.map { Self.lantern($0.space, $0.pods) }, radius: 22, columns: 10, under: $under) { i in
                    enter(groups[i].space)
                }
            } else {
                FlowLayout(spacing: 18) {
                    ForEach(groups, id: \.space) { group in
                        VStack(spacing: 5) {
                            CombView(lanterns: group.pods.map(Self.lantern), radius: Comb.radius(for: pods.count), under: $under) { i in
                                open(group.pods[i])
                            }
                            Text(verbatim: group.space)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.text2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .tip(group.space)
                                .frame(maxWidth: 150)
                        }
                    }
                }
            }
            // Always there, so that nothing moves when the pointer comes in.
            Text(verbatim: caption(byNamespace: pods.count > Self.most || groups.count > Self.mostSpaces))
                .font(.system(size: 12.5))
                .foregroundStyle(under?.state == .broken ? Theme.bad : Theme.text3)
                .lineLimit(1)
                .truncationMode(.middle)
                .rowPart("lantern caption")
        }
        .rowPart("lanterns")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(pods.filter(\.isHealthy).count) of \(pods.count) pods are where they should be")
    }

    private func caption(byNamespace: Bool) -> String {
        if let under { return "\(under.name): \(under.note)" }
        return byNamespace ? "Each lantern is a namespace. A number is its broken pods." : "Each lantern is a pod. Click one to open it."
    }
}

private struct CombView: View {
    let lanterns: [Lantern]
    let radius: CGFloat
    var columns: Int? = nil
    @Binding var under: Lantern?
    let click: (Int) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let comb = Comb(count: lanterns.count, radius: radius, columns: columns)
        Canvas { context, _ in
            for (i, lantern) in lanterns.enumerated() { draw(lantern, comb.center(i), &context) }
        }
        .frame(width: comb.size.width, height: comb.size.height)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            var now: Lantern?
            if case .active(let point) = phase { now = comb.index(at: point).map { lanterns[$0] } }
            // Another comb may have taken over already.
            if now != nil || lanterns.contains(where: { $0.id == under?.id }) { if under != now { under = now } }
        }
        .onTapGesture { point in
            if let i = comb.index(at: point) { click(i) }
        }
    }

    private func draw(_ lantern: Lantern, _ c: CGPoint, _ context: inout GraphicsContext) {
        let dark = scheme == .dark, hovered = under?.id == lantern.id
        let shape = Comb.hexagon(c, radius)
        func circle(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
        switch lantern.state {
        case .fine:
            context.fill(shape, with: .color(.white.opacity(dark ? (hovered ? 0.38 : 0.20) : (hovered ? 0.85 : 0.62))))
            context.stroke(shape, with: .color(dark ? .white.opacity(0.5) : Color(hex: 0x241640).opacity(0.34)), lineWidth: 1)
            // The glow is two soft discs, not a blur, which three hundred of
            // them would pay for at every redraw.
            context.fill(circle(radius * 0.62), with: .radialGradient(Gradient(colors: [.white.opacity(0.75), .white.opacity(0)]),
                                                                    center: c, startRadius: radius * 0.2, endRadius: radius * 0.62))
            context.fill(circle(radius * 0.28), with: .color(.white))
        case .starting:
            context.fill(shape, with: .color(.black.opacity(hovered ? 0.28 : 0.16)))
            context.stroke(shape, with: .color(Theme.warn), lineWidth: 1.5)
            context.fill(circle(radius * 0.28), with: .color(Theme.warn))
        case .broken:
            context.fill(shape, with: .color(.black.opacity(dark ? (hovered ? 0.44 : 0.28) : (hovered ? 0.26 : 0.16))))
            context.stroke(shape, with: .color(Theme.bad), lineWidth: 1.5)
            if let number = lantern.number {
                context.draw(Text(verbatim: number > 999 ? "999+" : "\(number)").font(.system(size: number > 99 ? 11.5 : 15, weight: .semibold))
                    .foregroundStyle(Theme.text), at: c)
            } else {
                let arm = radius * 0.24
                var cross = Path()
                cross.move(to: CGPoint(x: c.x - arm, y: c.y - arm)); cross.addLine(to: CGPoint(x: c.x + arm, y: c.y + arm))
                cross.move(to: CGPoint(x: c.x + arm, y: c.y - arm)); cross.addLine(to: CGPoint(x: c.x - arm, y: c.y + arm))
                context.stroke(cross, with: .color(Theme.bad), style: StrokeStyle(lineWidth: radius > 20 ? 2 : 1.5, lineCap: .round))
            }
        }
    }
}

/// Two parts beside each other while there is room, else one under the other.
struct BesideOrBelow: Layout {
    /// The least width for both beside each other.
    var least: CGFloat = 700
    /// The first part's share of it.
    var share: CGFloat = 0.4
    var gap: CGFloat = 32

    private func frames(_ width: CGFloat, _ parts: Subviews) -> [CGRect] {
        guard parts.count == 2 else { return parts.map { _ in .zero } }
        func size(_ i: Int, _ width: CGFloat) -> CGSize {
            CGSize(width: width, height: parts[i].sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
        }
        if width >= least {
            let first = size(0, ((width - gap) * share).rounded()), second = size(1, width - gap - ((width - gap) * share).rounded())
            return [CGRect(origin: .zero, size: first), CGRect(origin: CGPoint(x: first.width + gap, y: 0), size: second)]
        }
        let first = size(0, width), second = size(1, width)
        return [CGRect(origin: .zero, size: first), CGRect(origin: CGPoint(x: 0, y: first.height + 20), size: second)]
    }

    private func full(_ proposal: ProposedViewSize) -> CGFloat {
        guard let width = proposal.width, width.isFinite else { return least }
        return max(0, width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = full(proposal)
        return CGSize(width: width, height: frames(width, subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (part, f) in zip(subviews, frames(bounds.width, subviews)) {
            part.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
}
