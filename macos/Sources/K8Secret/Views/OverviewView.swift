import SwiftUI

/// The window's front door: "is anything wrong?" answered before any drilling.
///
/// Deliberately spans every namespace regardless of the toolbar scope — a red
/// deployment hiding behind a namespace filter would make the summary lie.
struct OverviewView: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow

    private var deps: [K8sDeployment] { state.overviewDeployments }
    private var pods: [K8sPod] { state.overviewPods }

    private var depsReadable: Bool { state.overviewLoaded && state.overviewDeploymentsError == nil }
    private var podsReadable: Bool { state.overviewLoaded && state.overviewPodsError == nil }

    private var depsReady: Int { deps.filter { $0.readyReplicas == $0.replicas && $0.replicas > 0 }.count }
    /// Pods that are where they should be: running and not crash-looping, or
    /// finished (a completed job pod is done, not broken). A crash-looping pod
    /// reports phase Running between restarts, so phase alone counted it as
    /// healthy.
    private var podsRunning: Int { pods.filter(Self.podIsHealthy).count }

    static func podIsHealthy(_ p: K8sPod) -> Bool { p.isHealthy }

    /// The deployment a pod belongs to, through its ReplicaSet
    /// (`<deployment>-<hash>`), when that deployment is in this list.
    static func owningDeployment(of pod: K8sPod, in deps: [K8sDeployment]) -> K8sDeployment? {
        guard pod.ownerKind == "ReplicaSet",
              let dash = pod.ownerName.lastIndex(of: "-") else { return nil }
        let depName = String(pod.ownerName[..<dash])
        return deps.first { $0.name == depName && $0.namespace == pod.namespace }
    }

    private struct Attention: Identifiable {
        let id: String
        let name: String
        let namespace: String
        let why: String
        let type: ResourceType
    }

    private var needsAttention: [Attention] {
        Self.attention(deps: deps, pods: pods).map {
            Attention(id: $0.id, name: $0.name, namespace: $0.namespace, why: $0.why, type: $0.type)
        }
    }

    /// One row per broken thing. A pod whose deployment is already listed is
    /// folded into that deployment's row ("2 pods crash-looping") instead of
    /// getting rows of its own, so one broken app no longer shows as three.
    static func attention(deps: [K8sDeployment], pods: [K8sPod])
        -> [(id: String, name: String, namespace: String, why: String, type: ResourceType)] {
        let listedDeps = deps.filter { $0.readyReplicas < $0.replicas }
        func problem(_ p: K8sPod) -> String? {
            if p.isRestartLooping { return "crash-looping" }
            if p.phase != "Running" && p.phase != "Succeeded" { return p.phase }
            if p.phase == "Running" && p.restartsRecently() { return "\(p.restarts) restarts" }
            return nil
        }
        var out: [(id: String, name: String, namespace: String, why: String, type: ResourceType)] = []
        for d in listedDeps {
            var why = d.status == .failed ? "rollout failed" : "\(d.readyReplicas)/\(d.replicas) ready"
            let crashing = pods.filter {
                $0.isRestartLooping && owningDeployment(of: $0, in: [d]) != nil
            }.count
            if crashing > 0 {
                why += " · \(crashing) pod\(crashing == 1 ? "" : "s") crash-looping"
            }
            out.append(("d/\(d.id)", d.name, d.namespace, why, .deployments))
        }
        for p in pods {
            guard let why = problem(p) else { continue }
            if owningDeployment(of: p, in: listedDeps) != nil { continue }
            let detail = p.isRestartLooping ? "crash-looping · \(p.restarts) restarts" : why
            out.append(("p/\(p.id)", p.name, p.namespace, detail, .pods))
        }
        return out
    }

    /// The pods using most CPU now; empty where the cluster doesn't measure.
    static func topCPU(pods: [K8sPod], readings: [String: PodMetrics]) -> [(pod: K8sPod, cpu: Int)] {
        pods.compactMap { pod in
            readings[pod.id].map { (pod, $0.cpuMillis) }
        }
        .filter { $0.1 > 0 }
        .sorted { ($1.1, $0.0.id) < ($0.1, $1.0.id) } // equal ones must not swap places
        .prefix(5)
        .map { $0 }
    }

    private var topCPU: [(pod: K8sPod, cpu: Int)] {
        Self.topCPU(pods: pods, readings: state.overviewPodMetrics)
    }

    /// Cluster health as one number: ready deployments and running pods as a
    /// fraction of everything that should be. The hero ring renders it.
    ///
    /// Nil when it cannot be known — before the first read answers, or when
    /// either list could not be read. An unreadable cluster is not a healthy
    /// one, and the ring must not say 100% for it.
    private var healthPercent: Int? {
        guard state.overviewHealthKnown else { return nil }
        let total = deps.count + pods.count
        guard total > 0 else { return 100 }
        return Int((Double(depsReady + podsRunning) / Double(total) * 100).rounded())
    }

    /// Why health is unknown, in one sentence; nil when it is known.
    private var unknownReason: String? {
        guard !state.overviewHealthKnown else { return nil }
        guard state.overviewLoaded else { return "Reading deployments and pods \(state.namespaceListRefused ? "in \(state.namespaceScopeName)" : "across every namespace")…" }
        switch (state.overviewDeploymentsError, state.overviewPodsError) {
        case let (d?, p?) where d == p:
            return "Couldn't read deployments or pods — \(d)."
        case let (d?, p?):
            return "Couldn't read deployments (\(d)) or pods (\(p))."
        case let (d?, nil):
            return "Couldn't read deployments — \(d)."
        case let (nil, p?):
            return "Couldn't read pods — \(p)."
        default:
            return nil
        }
    }

    private var verdict: String {
        guard let healthPercent else {
            return state.overviewLoaded ? "Health unknown" : "Checking…"
        }
        return healthPercent >= 100 ? "All systems running"
            : (healthPercent >= 70 ? "Mostly healthy" : "Needs attention")
    }

    /// Beside the ring: the verdict and the one sentence behind it. The three
    /// "doorway" tiles that used to sit here only repeated the sidebar and
    /// pushed the real findings below the fold.
    private var heroVerdict: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verdict)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Theme.text)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            Text(unknownReason ?? "\(depsReady) of \(deps.count) deployments and \(podsRunning) of \(pods.count) pods are where they should be.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.text2)
                .lineLimit(2)
                .tip(state.overviewErrorDetail ?? "")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header

                // Ring and verdict, compact: the answer to "is it OK?" at a
                // glance, without taking the whole first screen.
                HStack(spacing: 22) {
                    HealthRing(percent: healthPercent, numberSize: 28)
                        .frame(width: 112, height: 112)
                        .rowPart("ring")
                    heroVerdict
                    Spacer(minLength: 0)
                }

                // What to do about it comes first.
                section("Needs attention") {
                    if !state.overviewHealthKnown {
                        // "Everything is running" is a finding; it can only be
                        // made from lists that were actually read.
                        Label(state.overviewLoaded
                              ? "Unknown — the cluster couldn't be read."
                              : "Checking…",
                              systemImage: state.overviewLoaded ? "exclamationmark.triangle" : "hourglass")
                            .font(.system(size: 12))
                            .foregroundStyle(state.overviewLoaded ? Theme.warn : Theme.text3)
                    } else if needsAttention.isEmpty {
                        Label("Everything is running.", systemImage: "checkmark.circle")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.ok)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(needsAttention) { item in
                                attentionRow(item)
                            }
                        }
                    }
                }

                // One grid: no card alone in a row, equal heights.
                StatGrid {
                    // A list that could not be read shows "—", not "0 / 0".
                    statLink(help: "Open Deployments") {
                        Task { await state.selectDestination(.resource(.deployments)) }
                    } card: {
                        StatCard(label: "Deployments",
                                 value: depsReadable ? "\(depsReady)" : "—",
                                 suffix: depsReadable ? " / \(deps.count) ready" : nil,
                                 valueColor: depsReadable && depsReady < deps.count ? Theme.warn : nil)
                    }
                    statLink(help: podsRunning < pods.count ? "Show the unhealthy pods" : "Open Pods") {
                        let onlyUnhealthy = podsReadable && podsRunning < pods.count
                        Task {
                            await state.selectDestination(.resource(.pods))
                            state.podsUnhealthyOnly = onlyUnhealthy
                        }
                    } card: {
                        StatCard(label: "Pods",
                                 value: podsReadable ? "\(podsRunning)" : "—",
                                 suffix: podsReadable ? " / \(pods.count) healthy" : nil,
                                 valueColor: podsReadable && podsRunning < pods.count ? Theme.warn : nil)
                    }
                    statLink(help: "Choose a namespace") {
                        state.namespaceMenuOpen = true
                    } card: {
                        StatCard(label: "Namespaces", value: state.namespaceListRefused ? "—" : "\(state.namespaces.count)")
                    }
                    StatCard(label: "Kubernetes", value: state.k8sVersion.isEmpty ? "—" : state.k8sVersion, mono: true)
                    StatCard(label: "Port forwards",
                             value: "\(PortForwardManager.shared.forwards.filter { $0.context == state.context }.count)")
                    if state.clusterCPUPercent > 0 {
                        StatCard(label: "CPU", value: "\(state.clusterCPUPercent)%",
                                 valueColor: Theme.pressure(state.clusterCPUPercent))
                    }
                    if state.clusterMemPercent > 0 {
                        StatCard(label: "Memory", value: "\(state.clusterMemPercent)%",
                                 valueColor: Theme.pressure(state.clusterMemPercent))
                    }
                }

                if !topCPU.isEmpty {
                    section("Top CPU") {
                        VStack(spacing: 2) {
                            ForEach(topCPU, id: \.pod.id) { entry in
                                topCPURow(entry.pod, cpu: entry.cpu)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, ListMetrics.edge)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Overview")
        .task { await state.loadOverview() }
        .refreshable { await state.loadOverview() }
    }

    /// Crumb and title on the left; when it was last read and a refresh on the
    /// right, the way Mail shows "Updated Just Now". This replaces the floating
    /// Scan button, which repeated the 10-second auto refresh and never said so.
    private var header: some View {
        HStack {
            PageTitle(title: "Overview",
                      subtitle: "\(state.context) · \(state.namespaceListRefused ? state.namespaceScopeName : "all namespaces")")
            Spacer(minLength: 12)
            if let updated = state.lastUpdated {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(Date().timeIntervalSince(updated) < 3 ? "Updated just now"
                         : "Updated \(formatAge(updated)) ago")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.text3)
                        .monospacedDigit()
                        .fixedSize()
                        .rowPart("updated")
                }
            }
            Button {
                Task { await state.loadOverview() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(Theme.SoftPill())
            .rowPart("refresh")
            .tip("Refresh now (⌘R). The Overview also refreshes every 10 seconds.")
            .accessibilityLabel("Refresh")
        }
    }

    /// A stat card that opens the list behind its number.
    private func statLink(help: String, action: @escaping () -> Void,
                          @ViewBuilder card: () -> some View) -> some View {
        Button(action: action) { card().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .tip(help)
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .rowPart("heading \(title)")
                .font(.system(size: 10, weight: .semibold))
                .kerning(0.8)
                .foregroundStyle(Theme.text3)
            content()
        }
    }

    /// One finding: what, why, where, and the action that usually fixes or
    /// explains it, right on the row. Clicking the row opens it.
    private func attentionRow(_ item: Attention) -> some View {
        // Two lines at every width; only the names are shortened.
        HStack(spacing: 9) {
            Button {
                jump(to: item)
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(Theme.bad)
                        .frame(width: 8, height: 8)
                        .rowPart("attention dot \(item.id)")
                        .padding(.top, 5)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: item.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .rowPart("attention name \(item.id)")
                            .tip(item.name)
                            .frame(height: 18)
                        HStack(spacing: 10) {
                            Text(verbatim: item.why)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.bad)
                                .fixedSize()
                                .rowPart("attention reason \(item.id)")
                            Text(verbatim: item.namespace)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.text2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .rowPart("attention namespace \(item.id)")
                                .tip(item.namespace)
                        }
                        .frame(height: 14)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.name) in \(item.namespace): \(item.why). Open.")

            Button("Live Tail") { openLogs(for: item) }
                .buttonStyle(Theme.SoftPill())
                .fixedSize()
                .rowPart("attention tail \(item.id)")
                .tip("Open live logs for \(item.name)")
            if item.type == .deployments,
               let dep = deps.first(where: { $0.name == item.name && $0.namespace == item.namespace }) {
                Button("Restart") {
                    state.confirm(
                        title: "Restart \(dep.name)?",
                        message: "In \(dep.namespace). A rolling restart replaces every pod in this deployment, one batch at a time.",
                        confirmLabel: "Restart",
                        destructive: false
                    ) { await state.restartDeployment(dep) }
                }
                .buttonStyle(Theme.SoftPill())
                .fixedSize()
                .rowPart("attention restart \(item.id)")
                .tip("Rolling restart: replaces every pod, one batch at a time")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Theme.soft(Theme.bad), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.bad.opacity(0.5), lineWidth: 1))
    }

    /// A deployment's logs are its pods' logs, streamed together.
    private func openLogs(for item: Attention) {
        let podNames: [String]
        switch item.type {
        case .deployments:
            podNames = pods.filter {
                $0.namespace == item.namespace &&
                Self.owningDeployment(of: $0, in: deps.filter { $0.name == item.name }) != nil
            }.map(\.name)
        default:
            podNames = [item.name]
        }
        guard !podNames.isEmpty else {
            state.showToast("No pods to show logs for in \(item.name)", isError: true)
            return
        }
        openWindow(id: "log-stream", value: LogStreamID(
            context: state.context, namespace: item.namespace,
            pod: podNames.joined(separator: ","), container: ""))
    }

    private func topCPURow(_ pod: K8sPod, cpu: Int) -> some View {
        Button {
            jump(to: Attention(id: pod.id, name: pod.name, namespace: pod.namespace, why: "", type: .pods))
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(pod.phase == "Running" ? Theme.ok : Theme.bad)
                    .frame(width: 8, height: 8)
                    .rowPart("cpu dot \(pod.id)")
                Text(verbatim: pod.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .rowPart("cpu name \(pod.id)")
                    .tip(pod.name)
                    .frame(maxWidth: 420, alignment: .leading)
                    .layoutPriority(1)
                RowNumber(part: "cpu value \(pod.id)", text: PodMetrics.cpuRowText(cpu), icon: "cpu",
                          color: Theme.cpu, width: ListMetrics.cpu, hint: "CPU now: \(PodMetrics.cpuText(cpu))")
                Text(verbatim: pod.namespace)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .rowPart("cpu namespace \(pod.id)")
                    .tip(pod.namespace)
                    .frame(minWidth: ListMetrics.namespaceBeside, maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(pod.name) in \(pod.namespace), \(pod.phase), CPU \(PodMetrics.cpuText(cpu)). Open.")
    }

    /// Jumping scopes into the item's namespace first, so the destination list
    /// and detail are always unambiguous — same rule as All Namespaces rows.
    private func jump(to item: Attention) {
        Task {
            await state.enterNamespace(item.namespace)
            await state.selectResourceType(item.type)
            switch item.type {
            case .deployments:
                state.selectedDeployment = state.deployments.first { $0.name == item.name }
            case .pods:
                state.selectedPod = state.pods.first { $0.name == item.name }
            default: break
            }
        }
    }
}

/// The hero health ring: a trimmed arc with a soft glow, counting up on
/// appear (numeric content transition). Green while healthy, amber when
/// anything needs attention — the color answers before the number does.
struct HealthRing: View {
    /// Nil draws the bare track with "—": health that could not be measured.
    let percent: Int?
    /// The number's point size; the Overview's compact ring uses a smaller one.
    var numberSize: CGFloat = 44
    /// The ring counts up once on appear; after that it tracks `percent`
    /// directly. Mirroring the value into @State went stale whenever
    /// ViewThatFits swapped hero layouts — the ring kept saying 100%.
    @State private var appeared = false
    /// The sheen's angle. It turns once when the ring appears. It used to turn
    /// forever, and redrawing the blurred ring every frame kept the app at
    /// about a third of a CPU core while the Overview sat idle.
    @State private var sheen = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shown: Int { appeared ? (percent ?? 0) : 0 }

    /// The prototype's tiers: green at 100, amber from 70, red below.
    private var tierColors: [Color] {
        let percent = percent ?? 0
        if percent >= 100 { return [Color(hex: 0x2FC392), Color(hex: 0x63F0C8)] }
        if percent >= 70 { return [Color(hex: 0xE5A93D), Color(hex: 0xF5C468)] }
        return [Color(hex: 0xE5564F), Color(hex: 0xF58F8A)]
    }

    /// Track, arc and highlight run on one line, inside the frame.
    private static let band: CGFloat = 13

    var body: some View {
        ZStack {
            Circle()
                .inset(by: Self.band / 2)
                .stroke(Color.white.opacity(scheme == .dark ? 0.10 : 0.35), lineWidth: Self.band)
            Circle()
                .inset(by: Self.band / 2)
                .trim(from: 0, to: CGFloat(shown) / 100)
                .stroke(
                    AngularGradient(colors: tierColors, center: .center),
                    style: StrokeStyle(lineWidth: Self.band, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tierColors[0].opacity(0.55), radius: 12)
            // The prototype's slow highlight travelling around the band: a
            // narrow white wedge in a conic gradient, turning once every 5.5s.
            Circle()
                .strokeBorder(
                    AngularGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .clear, location: 0.78),
                            .init(color: .white.opacity(scheme == .dark ? 0.20 : 0.34), location: 0.88),
                            .init(color: .clear, location: 0.96),
                            .init(color: .clear, location: 1),
                        ],
                        center: .center),
                    lineWidth: Self.band)
                .rotationEffect(.degrees(sheen ? 360 : 0))
                .allowsHitTesting(false)
            VStack(spacing: 2) {
                Text(percent == nil ? "—" : "\(shown)%")
                    .font(.system(size: numberSize, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text)
                    .contentTransition(.numericText(value: Double(shown)))
                Text(percent == nil ? "unknown" : "healthy")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text3)
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.9)) { appeared = true }
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.4 * Motion.scale)) {
                sheen = true
            }
        }
        .animation(Theme.easeOut, value: percent)
        .accessibilityLabel(percent.map { "Cluster health \($0) percent" } ?? "Cluster health unknown")
    }
}


