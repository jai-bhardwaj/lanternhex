import SwiftUI

/// What a screen looks like before its first answer: its own shapes, empty.
/// They stand still, for a moving placeholder draws the eye to nothing.
struct SkeletonBar: View {
    var width: CGFloat? = nil
    var height: CGFloat = 10

    var body: some View {
        RoundedRectangle(cornerRadius: height / 2, style: .continuous)
            .fill(Theme.lineStrong)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// A list that is being read for the first time.
struct LoadingList: View {
    let what: String
    private static let widths: [CGFloat] = [172, 120, 208, 146, 188, 132, 160, 196]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Reading \(what)…")
                .font(.system(size: 13))
                .foregroundStyle(Theme.text2)
                .padding(.bottom, 14)
            ForEach(Self.widths.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 10) {
                    SkeletonBar(width: Self.widths[i])
                    SkeletonBar(width: Self.widths[Self.widths.count - 1 - i] * 0.7, height: 7)
                }
                .padding(.vertical, 13)
                .opacity(1 - Double(i) * 0.1)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 24)
        .listEdges()
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading \(what)")
    }
}

/// A whole list pane before its first answer: the title stays where it will be.
struct LoadingPane: View {
    @Environment(AppState.self) private var state
    let type: ResourceType

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: type.rawValue, subtitle: "in \(state.listNamespace ?? "all namespaces")",
                       changeScope: { state.namespaceMenuOpen = true })
            LoadingList(what: type.rawValue.lowercased())
        }
    }
}

/// The Overview before its first answer.
struct LoadingOverview: View {
    let sentence: String

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            BesideOrBelow {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Checking…")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(Theme.text)
                    Text(sentence)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.text2)
                }
                Canvas { context, _ in
                    let comb = Comb(count: 18, radius: 22)
                    for i in 0..<18 {
                        context.fill(Comb.hexagon(comb.center(i), 22), with: .color(Theme.raised))
                        context.stroke(Comb.hexagon(comb.center(i), 22), with: .color(Theme.lineStrong), lineWidth: 1)
                    }
                }
                .frame(width: Comb(count: 18, radius: 22).size.width, height: Comb(count: 18, radius: 22).size.height)
            }
            VStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.raised).frame(height: 50)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sentence)
    }
}

/// The keys of a secret or a configmap before they were read.
struct LoadingKeys: View {
    let what: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "Reading \(what)…").font(.system(size: 13)).foregroundStyle(Theme.text2).padding(.bottom, 14)
            ForEach(0..<5, id: \.self) { i in
                HStack(spacing: 40) {
                    SkeletonBar(width: [130, 96, 150, 110, 84][i])
                    SkeletonBar(width: 120, height: 8)
                }
                .padding(.vertical, 14)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(DetailMetrics.edge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading \(what)")
    }
}
