import SwiftUI

struct ServiceDetailView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        Group {
            if let svc = state.selectedService {
                detailContent(svc)
            } else {
                // Only prompt for a selection when one is possible. With an empty
                // list this sat beside "No Services" telling the user to choose
                // from nothing — two placeholders contradicting each other.
                if !state.services.isEmpty {
                    NothingSelected(type: .services)
                } else {
                    Color.clear
                }
            }
        }
    }

    enum DetailTab: String, CaseIterable { case overview = "Overview", yaml = "YAML" }
    @State private var tab = DetailTab.overview
    @State private var paneWidth: CGFloat = 0

    private func detailContent(_ svc: K8sService) -> some View {
        VStack(spacing: 0) {
            DetailHeader(type: "services", namespace: svc.namespace, name: svc.name) {
                headerStatus(svc)
            } actions: {
                headerActions(svc)
            }

            if let first = svc.ports.first {
                ServiceForwardLine(
                    forward: forward(svc, first),
                    start: { startForward(svc, first) },
                    stop: { if let fwd = forward(svc, first) { PortForwardManager.shared.stop(id: fwd.id) } },
                    open: { openForward(svc, first) },
                    pathField: PortForwardPathField(context: state.context, namespace: svc.namespace,
                                                    target: "svc/\(svc.name)", remotePort: first.port))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DetailMetrics.edge)
                    .padding(.top, 10)
            }

            UnderlineTabBar(tabs: DetailTab.allCases.map { ($0, $0.rawValue) },
                            selection: $tab)
                .padding(.top, 6)

            switch tab {
            case .yaml:
                ResourceYAMLView(type: .services, namespace: svc.namespace, name: svc.name)
            case .overview:
                SteadyScroll {
            VStack(alignment: .leading, spacing: 20) {

                // Network info
                networkSection(svc)

                // Ports
                if !svc.ports.isEmpty {
                    Divider()
                    portsSection(svc)
                }

                // Selector
                if !svc.selector.isEmpty {
                    Divider()
                    selectorSection(svc)
                    endpointsSection(svc)
                }

                // Labels
                if !svc.labels.isEmpty {
                    Divider()
                    labelsSection(svc.labels)
                }

                // Events
                if !state.events.isEmpty {
                    Divider()
                    eventsSection
                }
            }
            .padding(24)
                }
                // Of the scroll view, which never grows with what is in it.
                .background {
                    GeometryReader { geo in
                        Color.clear.onChange(of: geo.size.width, initial: true) { _, width in paneWidth = width }
                    }
                }
            }
        }
        .tabOnRequest(.services, svc.id) { yaml in tab = yaml ? .yaml : .overview }
        .kubectlLine(.services, svc.namespace, svc.name, tab == .yaml ? .yaml : .overview)
        .navigationTitle(svc.name)
    }

    @ViewBuilder
    private func headerStatus(_ svc: K8sService) -> some View {
        HStack(spacing: 4) {
            Circle().fill(typeColor(svc)).frame(width: 6, height: 6)
            Text(svc.type)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
        }
        .foregroundStyle(typeColor(svc))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(typeColor(svc).opacity(0.12), in: Capsule())
        .fixedSize()

        Label("\(svc.ports.count) port\(svc.ports.count == 1 ? "" : "s")", systemImage: "arrow.left.arrow.right")
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Theme.text2)
            .fixedSize()

        Label(svc.age, systemImage: "clock")
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Theme.text2)
            .fixedSize()
    }

    @ViewBuilder
    private func headerActions(_ svc: K8sService) -> some View {
        Button {
            Task { await state.refreshCurrentResource() }
        } label: {
            Image(systemName: "arrow.clockwise")
        }
        .buttonStyle(Theme.SoftPill())
        .tip("Refresh (⌘R)")
    }

    /// Scoped by cluster and namespace, see PortForwardManager.forward.
    private func forward(_ svc: K8sService, _ port: ServicePort) -> PortForward? {
        PortForwardManager.shared.forward(context: state.context, namespace: svc.namespace,
                                          target: "svc/\(svc.name)", remotePort: port.port)
    }

    private func startForward(_ svc: K8sService, _ port: ServicePort) {
        let mgr = PortForwardManager.shared
        if let failed = forward(svc, port), failed.status == .failed { mgr.stop(id: failed.id) }
        mgr.forwardService(context: state.context, namespace: svc.namespace,
                           serviceName: svc.name, remotePort: port.port)
    }

    private func openForward(_ svc: K8sService, _ port: ServicePort) {
        if let fwd = forward(svc, port) { PortForwardManager.shared.openInBrowser(fwd.localURL) }
    }

    private func networkSection(_ svc: K8sService) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Network", systemImage: "network")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))

            // Side by side in halves; the cluster IP alone has the whole width.
            HStack(spacing: 10) {
                networkInfoRow("Cluster IP", svc.clusterIP, copyable: true)

                if !svc.externalIPs.isEmpty {
                    networkInfoRow("External", svc.externalIPs.joined(separator: ", "), copyable: true)
                } else if svc.type == "LoadBalancer" {
                    networkInfoRow("External", "Pending…", copyable: false)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// One or more IP addresses, "10.0.0.1, fd00::1".
    static func isAddress(_ value: String) -> Bool {
        value.allSatisfy { $0.isHexDigit || ".:, ".contains($0) }
    }

    private func networkInfoRow(_ label: String, _ value: String, copyable: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(Theme.text2)
                Text(value)
                    .font(.system(size: 12, design: .monospaced))
                    // An address goes on below, a host name is cut in the middle.
                    .lineLimit(Self.isAddress(value) ? nil : 1)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .rowPart("value \(label)")
            }

            Spacer()

            if copyable && value != "None" {
                Button {
                    SecretPasteboard.copyPlain(value)
                    state.showToast("Copied")
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(IconButtonStyle())
                .tip("Copy")
                .accessibilityLabel("Copy \(value)")
            }
        }
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 6))
    }

    private func portsSection(_ svc: K8sService) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Ports", systemImage: "arrow.left.arrow.right")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))

            ForEach(svc.ports, id: \.self) { port in
                ServicePortCard(port: port, forward: forward(svc, port),
                                twoLines: ServicePortCard.takesTwoLines(svc.ports, pane: paneWidth),
                                targetBox: ServicePortCard.targetBox(svc.ports),
                                nodePorts: svc.ports.contains { $0.nodePort != nil },
                                start: { startForward(svc, port) }, open: { openForward(svc, port) })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func selectorSection(_ svc: K8sService) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Selector", systemImage: "line.3.horizontal.decrease.circle")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))

            FlowLayout(spacing: 6) {
                ForEach(svc.selector.sorted(by: { $0.key < $1.key }), id: \.key) { key, value in
                    HStack(spacing: 4) {
                        Text(key)
                            .foregroundStyle(Theme.cpu)
                        Text("=")
                            .foregroundStyle(Theme.text3)
                        Text(value)
                            .foregroundStyle(.primary)
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.cpu.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }

    /// The selector resolved to actual pods: "which pods back this service"
    /// is the question routing debugging always ends at. A selector matching
    /// nothing is said out loud — traffic to that service goes nowhere.
    private func endpointsSection(_ svc: K8sService) -> some View {
        let matching = state.pods.filter { pod in
            !svc.selector.isEmpty && svc.selector.allSatisfy { key, value in
                pod.labels[key] == value
            }
        }
        return VStack(alignment: .leading, spacing: 8) {
            Label("Endpoints", systemImage: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))

            if matching.isEmpty {
                Text("No pods match this selector, so traffic to this service goes nowhere.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warn)
            } else {
                VStack(spacing: 2) {
                    ForEach(matching) { pod in
                        Button {
                            jumpToPod(pod)
                        } label: {
                            HStack(spacing: 9) {
                                Circle()
                                    .fill(pod.phase == "Running" ? Theme.ok : Theme.bad)
                                    .frame(width: 7, height: 7)
                                Text(verbatim: ResourceNameText.wrappable(pod.name))
                                    .font(.system(size: 11, design: .monospaced))
                                    .resourceName(pod.name)
                                Spacer()
                                Text(pod.podIP.isEmpty ? "—" : pod.podIP)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(Theme.text3)
                                    .truncationMode(.middle)
                                Text(pod.ready)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .lineLimit(1)
                                    .foregroundStyle(pod.readyCount == pod.totalCount ? Theme.ok : Theme.warn)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .tip("Open pod \(pod.name)")
                    }
                }
            }
        }
    }

    private func jumpToPod(_ pod: K8sPod) {
        Task {
            await state.selectResourceType(.pods)
            state.selectedPod = state.pods.first { $0.id == pod.id }
        }
    }

    private func typeColor(_ svc: K8sService) -> Color {
        switch svc.type.lowercased() {
        case "loadbalancer": return Theme.memory
        case "nodeport": return Theme.warn
        case "clusterip": return Theme.cpu
        default: return .secondary
        }
    }

}

/// The landing path for a forwarded port, e.g. `/admin/queues`.
///
/// A forwarded port is rarely useful at its root — a dashboard lives under a
/// path, an API's docs under another — so opening the tunnel always landed on
/// `/` and left the user to retype the rest. This sets it once per service and
/// remembers it, so every later click on the forward goes straight there.
///
/// It commits on blur and on Return rather than per keystroke: writing a
/// half-typed path to defaults would mean "/adm" is what gets remembered if
/// attention moves elsewhere mid-word.
struct PortForwardPathField: View {
    let context: String
    let namespace: String
    let target: String
    let remotePort: Int

    @State private var text = ""
    @FocusState private var focused: Bool

    private var manager: PortForwardManager { .shared }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 9))
                .foregroundStyle(Theme.text3)
            TextField("/path", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 11, design: .monospaced))
                .frame(maxWidth: .infinity)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { wasFocused, isFocused in
                    if wasFocused && !isFocused { commit() }
                }
                .accessibilityLabel("Path to open for this port forward")
                .tip("Opened after the port, e.g. /admin/queues. Remembered for this service.")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Theme.inset, in: Capsule())
        .overlay(Capsule().strokeBorder(focused ? Theme.cpu.opacity(0.55) : Theme.line, lineWidth: 1))
        .task(id: "\(context)|\(namespace)|\(target)|\(remotePort)") {
            // Keyed on the target: selecting a different service must not leave
            // the previous one's path sitting in the field.
            text = manager.savedPath(context: context, namespace: namespace,
                                     target: target, remotePort: remotePort)
        }
    }

    private func commit() {
        manager.setPath(text, context: context, namespace: namespace,
                        target: target, remotePort: remotePort)
        // Show it back the way it will actually be used, so a typed "admin"
        // visibly becomes "/admin" rather than silently differing from the URL.
        let normalized = PortForward.normalize(text)
        text = normalized.isEmpty ? "" : normalized
    }
}
