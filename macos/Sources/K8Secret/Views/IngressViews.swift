import SwiftUI

// MARK: - List

struct IngressesListView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        VStack(spacing: 0) {
        PaneHeader(
            title: "Ingresses",
            subtitle: state.listSubtitle(for: .ingresses),
            changeScope: { state.namespaceMenuOpen = true })
        FilterField(prompt: "Filter ingresses…", text: $state.ingressSearch)
        List(state.filteredIngresses) { ing in
            IngressRow(ingress: ing, showNamespace: state.allNamespaces)
                .favouriteRow(.ingress, namespace: ing.namespace, name: ing.name)
                .vnextRow(isSelected: state.selectedIngress?.id == ing.id)
                .onTapGesture { state.selectedIngress = ing }
                .resourceListRow()
        }
        .id(state.listIdentity(isEmpty: state.filteredIngresses.isEmpty))
        .vnextKeyboardSelection(items: state.filteredIngresses, selection: $state.selectedIngress)
        .overlay {
            if state.isInitialLoad {
                ProgressView()
            } else if let reason = state.listFailure(for: .ingresses) {
                UnreadableListPane(type: .ingresses, reason: reason)
            } else if state.ingresses.isEmpty {
                EmptyPane(icon: "globe", title: "No Ingresses",
                          message: state.allNamespaces ? "No ingresses in any namespace." : "No ingresses in this namespace.")
            } else if state.filteredIngresses.isEmpty {
                EmptyPane(icon: "magnifyingglass", title: "No matches",
                          message: "No results for “\(state.ingressSearch)”.")
            }
        }
        }
        .vnextListPane()
        .motion(Motion.listChange, value: state.ingresses)
    }
}

struct IngressRow: View {
    let ingress: K8sIngress
    var showNamespace = false

    var body: some View {
        let words = [ingress.name, showNamespace ? ingress.namespace : "", "host \(ingress.primaryHost)",
                     ingress.tls ? "TLS" : "no TLS", "age \(ingress.age)"]
        ListRow(name: ingress.name, age: ingress.age, namespace: showNamespace ? ingress.namespace : nil,
                columnsWidth: ListMetrics.ingresses,
                spoken: words.filter { !$0.isEmpty }.joined(separator: ", ")) {
            RowStatus(text: ingress.tls ? "TLS" : "No TLS", color: ingress.tls ? Theme.ok : Theme.warn)
            RowText(part: "host", text: ingress.primaryHost, cut: .middle, width: nil)
        }
    }
}

// MARK: - Detail

struct IngressDetailView: View {
    @Environment(AppState.self) private var state

    enum DetailTab: String, CaseIterable { case overview = "Overview", yaml = "YAML" }
    @State private var tab = DetailTab.overview

    var body: some View {
        if let ing = state.selectedIngress {
            VStack(spacing: 0) {
                DetailHeader(type: "ingresses", namespace: ing.namespace, name: ing.name) {
                    StatusPill(text: ing.tls ? "TLS terminated" : "no TLS",
                               color: ing.tls ? Theme.ok : Theme.warn)
                } actions: {}

                UnderlineTabBar(tabs: DetailTab.allCases.map { ($0, $0.rawValue) }, selection: $tab)
                    .padding(.top, 6)

                switch tab {
                case .yaml:
                    ResourceYAMLView(type: .ingresses, namespace: ing.namespace, name: ing.name)
                case .overview:
                    SteadyScroll {
                VStack(alignment: .leading, spacing: 20) {
                    section("Routing") {
                        KVGrid(rows: [
                            ("Host", ing.primaryHost, true),
                            ("Class", ing.className.isEmpty ? "—" : ing.className, false),
                            ("TLS", ing.tls ? "Terminated at ingress — \(ing.tlsHosts.joined(separator: ", "))" : "None", false),
                            ("Age", ing.age, false),
                        ])
                    }

                    section("Paths") {
                        pathsTable(ing)
                    }
                }
                .padding(DetailMetrics.edge)
                .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .navigationTitle(ing.name)
        } else {
            NothingSelected(type: .ingresses)
        }
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .kerning(0.8)
                .foregroundStyle(Theme.text3)
            content()
        }
    }

    private func pathsTable(_ ing: K8sIngress) -> some View {
        VStack(spacing: 0) {
            PathColumns {
                Text("HOST")
                Text("PATH")
                Text("SERVICE")
            }
            .font(.system(size: 10.5, weight: .semibold))
            .kerning(0.5)
            .foregroundStyle(Theme.text3)
            .padding(.bottom, 6)
            ForEach(Array(ing.rules.enumerated()), id: \.offset) { i, rule in
                if i > 0 { Divider() }
                PathColumns {
                    Text(verbatim: rule.host)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .tip(rule.host)
                        .rowPart("host \(i)")
                    Text(verbatim: rule.path)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .tip(rule.path)
                        .rowPart("path \(i)")
                    // The backend service is a link, not a label: routing
                    // questions end at the service, so take the user there.
                    Button {
                        jumpToService(rule.serviceName)
                    } label: {
                        Text("\(rule.serviceName):\(String(rule.servicePort))")
                            .font(.system(size: 11, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .buttonStyle(Theme.ChipButton())
                    .tip("Open service \(rule.serviceName), port \(String(rule.servicePort))")
                    .rowPart("backend \(i)")
                }
                .padding(.vertical, 7)
            }
            if ing.rules.isEmpty {
                Text("No rules — this ingress routes nothing.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warn)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 7)
            }
        }
    }

    /// The backend lives in the ingress's own namespace; matching by name
    /// alone could open a same-named service somewhere else.
    private func jumpToService(_ name: String) {
        let namespace = state.selectedIngress?.namespace
        Task {
            await state.selectResourceType(.services)
            if let svc = state.services.first(where: {
                $0.name == name && (namespace == nil || $0.namespace == namespace)
            }) {
                state.selectedService = svc
            } else {
                state.showToast("Service \(name) isn't in the current namespace scope", isError: true)
            }
        }
    }
}

/// The three columns of an ingress's paths, the same for headings and rows:
/// the service at the right with 30 %, the path 25 %, the host the rest.
struct PathColumns: Layout {
    static let gap: CGFloat = 12

    static func widths(_ width: CGFloat) -> [CGFloat] {
        guard width.isFinite, width > 2 * gap else { return [0, 0, 0] }
        let path = width * 0.25, service = width * 0.30
        return [max(0, width - path - service - 2 * gap), path, service]
    }

    private func full(_ proposal: ProposedViewSize) -> CGFloat {
        guard let width = proposal.width, width.isFinite else { return 480 }
        return max(0, width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = full(proposal)
        let height = zip(subviews, Self.widths(width)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (i, (part, width)) in zip(subviews, Self.widths(bounds.width)).enumerated() {
            let last = i == 2
            part.place(at: CGPoint(x: last ? bounds.maxX : x, y: bounds.midY), anchor: last ? .trailing : .leading,
                       proposal: ProposedViewSize(width: width, height: nil))
            x += width + Self.gap
        }
    }
}

/// Label/value rows for detail panes — the prototype's `.kv` grid.
struct KVGrid: View {
    /// (label, value, monospaced)
    let rows: [(String, String, Bool)]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 7) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    Text(row.0)
                        .foregroundStyle(Theme.text2)
                        .font(.system(size: 12))
                        .gridColumnAlignment(.leading)
                    Text(row.1)
                        .font(row.2 ? .system(.callout, design: .monospaced) : .callout)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }
}
