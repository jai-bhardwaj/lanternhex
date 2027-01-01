import SwiftUI

/// The window's front door: "is anything wrong?" answered before any drilling.
///
/// Deliberately spans every namespace regardless of the toolbar scope — a red
/// deployment hiding behind a namespace filter would make the summary lie.
struct OverviewView: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    @State private var showsAll = false

    private var deps: [K8sDeployment] { state.overviewDeployments }
    private var pods: [K8sPod] { state.overviewPods }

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

    /// The pods of one deployment in this list.
    static func pods(of dep: K8sDeployment, in pods: [K8sPod]) -> [K8sPod] {
        pods.filter { $0.namespace == dep.namespace && $0.deploymentName == dep.name }
    }

    private struct Attention: Identifiable {
        let id: String
        let name: String
        let namespace: String
        let why: String
        let type: ResourceType
        /// A rollout under way that nothing has gone wrong with. The cluster
        /// calls it failed by itself when it takes too long.
        var isRolling = false
        var color: Color { isRolling ? Theme.warn : Theme.bad }
    }

    /// What is broken first, then what is only on its way.
    private var needsAttention: [Attention] {
        let found = Self.attention(deps: deps, pods: pods).map { item in
            let dep = item.type == .deployments ? deps.first { "d/\($0.id)" == item.id } : nil
            let rolling = dep.map { Self.isRolling($0, pods: pods) } ?? false
            return Attention(id: item.id, name: item.name, namespace: item.namespace,
                             why: rolling ? "rolling out, \(item.why)" : item.why, type: item.type, isRolling: rolling)
        }
        return found.filter { !$0.isRolling } + found.filter(\.isRolling)
    }

    static func isRolling(_ dep: K8sDeployment, pods: [K8sPod]) -> Bool {
        AppState.status(of: dep, pods: Self.pods(of: dep, in: pods)) == .updating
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

    /// Why health is unknown, in one sentence; nil when it is known.
    private var unknownReason: String? {
        guard !state.overviewHealthKnown else { return nil }
        guard state.overviewLoaded else { return "Reading deployments and pods \(state.namespaceListRefused ? "in \(state.namespaceScopeName)" : "across every namespace")…" }
        switch (state.overviewDeploymentsError, state.overviewPodsError) {
        case let (d?, p?) where d == p:
            return "Couldn't read deployments or pods: \(d)."
        case let (d?, p?):
            return "Couldn't read deployments (\(d)) or pods (\(p))."
        case let (d?, nil):
            return "Couldn't read deployments: \(d)."
        case let (nil, p?):
            return "Couldn't read pods: \(p)."
        default:
            return nil
        }
    }

    private var verdict: String {
        guard state.overviewHealthKnown else { return state.overviewLoaded ? "Health unknown" : "Checking…" }
        let all = needsAttention, found = all.filter { !$0.isRolling }
        guard !found.isEmpty else {
            return all.isEmpty ? "All systems running" : all.count == 1 ? "1 deployment is rolling out" : "\(all.count) deployments are rolling out"
        }
        let kinds = Set(found.map(\.type))
        let word = kinds == [.deployments] ? "deployment" : kinds == [.pods] ? "pod" : "thing"
        return found.count == 1 ? "1 \(word) needs you" : "\(found.count) \(word)s need you"
    }

    private var heroVerdict: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verdict)
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .rowPart("verdict")
                .accessibilityAddTraits(.isHeader)
            Text(unknownReason ?? "\(podsRunning) of \(pods.count) pods and \(depsReady) of \(deps.filter { $0.replicas > 0 }.count) deployments are where they should be.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.text2)
                .fixedSize(horizontal: false, vertical: true)
                .tip(state.overviewErrorDetail ?? "")
        }
    }

    /// Everything was read, and there is nothing in it.
    private var nothingRuns: Bool { state.overviewHealthKnown && deps.isEmpty && pods.isEmpty }

    var body: some View {
        SteadyScroll {
            VStack(alignment: .leading, spacing: 26) {
                header
                if !state.overviewLoaded, pods.isEmpty, deps.isEmpty {
                    LoadingOverview(sentence: unknownReason ?? "Reading the cluster…")
                } else if nothingRuns {
                    emptyCluster
                } else {
                    if state.overviewHealthKnown, !needsAttention.isEmpty {
                        // What is wrong, and what to do about it, before the
                        // picture: in a small window it stood below the edge.
                        VStack(alignment: .leading, spacing: 16) {
                            heroVerdict
                            findings
                        }
                        if !pods.isEmpty { lanterns }
                    } else {
                        BesideOrBelow {
                            heroVerdict
                            if pods.isEmpty { Color.clear.frame(height: 0) } else { lanterns }
                        }
                    }
                    if state.overviewPodsError == nil {
                        BesideOrBelow(share: 0.58) {
                            busiest
                            capacity
                        }
                    } else if state.overviewPodsError?.contains("403") == true {
                        // Without the pods, "nothing was measured" would be a guess.
                        VStack(alignment: .leading, spacing: 8) {
                            Text("This asks the cluster what your login may do:")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.text2)
                            CommandBox(command: Kubectl.canList(.pods, context: state.context, namespace: state.onlyNamespace))
                                .frame(maxWidth: 660)
                        }
                    }
                    recent
                }
            }
            .listEdges()
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Overview")
        .task { await state.loadOverview() }
        .task(id: "\(state.context)|\(state.lastUpdated?.timeIntervalSince1970 ?? 0)") { await state.loadRecentEvents() }
        // When it broke is in the rollouts, read once for each new one.
        .task(id: broken.map(state.rolloutsKey)) {
            for dep in broken { await state.loadRolloutsIfNew(of: dep) }
        }
        .refreshable { await state.loadOverview() }
    }

    private var lanterns: some View {
        LanternsView(pods: pods) { pod in
            Task { await state.openResource(.pods, pod.namespace, pod.name) }
        } enter: { space in
            Task { await state.show(.resource(.pods), in: space) }
        }
    }

    private var emptyCluster: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nothing runs in \(state.namespaceListRefused ? state.namespaceScopeName : "this cluster") yet")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Theme.text)
            Text("The connection works. Pods and deployments show up here as soon as there are some. To start one:")
                .font(.system(size: 14))
                .foregroundStyle(Theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            CommandBox(command: "kubectl --context \(Kubectl.quoted(state.context)) create deployment hello --image=nginx")
                .frame(maxWidth: 660)
        }
        .padding(.top, 20)
    }

    /// The rows on screen that a rollout may explain.
    private var broken: [K8sDeployment] {
        let ids = Set((showsAll ? needsAttention[...] : needsAttention.prefix(Self.shownFirst)).filter { $0.type == .deployments }.map { "\($0.namespace)/\($0.name)" })
        return deps.filter { ids.contains($0.id) }
    }

    private static let shownFirst = 5

    @ViewBuilder
    private var findings: some View {
        let found = needsAttention
        if state.overviewHealthKnown, !found.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(showsAll ? found[...] : found.prefix(Self.shownFirst)) { attentionRow($0) }
                if found.count > Self.shownFirst {
                    Button(showsAll ? "Show the first \(Self.shownFirst)" : "Show all \(found.count)") { showsAll.toggle() }
                        .buttonStyle(Theme.SoftPill())
                        .padding(.top, 4)
                }
            }
        }
    }

    private var busiest: some View {
        section("Busiest pods") {
            if topCPU.isEmpty {
                Text("No CPU use has been measured. That needs metrics-server in the cluster.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 2) {
                    ForEach(topCPU, id: \.pod.id) { topCPURow($0.pod, cpu: $0.cpu) }
                }
            }
        }
    }

    @ViewBuilder
    private var capacity: some View {
        section("Cluster") {
            if state.clusterCPUPercent > 0 || state.clusterMemPercent > 0 {
                VStack(alignment: .leading, spacing: 14) {
                    meter("CPU in use", state.clusterCPUPercent, of: state.clusterCPUTotal, Theme.cpu)
                    meter("Memory in use", state.clusterMemPercent, of: state.clusterMemTotal, Theme.memory)
                }
                .padding(.top, 4)
            } else {
                Text("The cluster doesn't say how much is in use.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text2)
            }
        }
    }

    private func meter(_ label: String, _ percent: Int, of total: String, _ hue: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label).foregroundStyle(Theme.text2)
                Spacer(minLength: 8)
                Text(verbatim: "\(percent)%").fontWeight(.semibold).foregroundStyle(Theme.pressure(percent))
                if !total.isEmpty { Text(verbatim: "of \(total)").foregroundStyle(Theme.text3) }
            }
            .font(.system(size: 13.5))
            .monospacedDigit()
            .lineLimit(1)
            Capsule().fill(Theme.lineStrong)
                .frame(height: 5)
                .overlay(alignment: .leading) {
                    GeometryReader { geo in
                        Capsule().fill(hue).frame(width: geo.size.width * CGFloat(min(100, max(0, percent))) / 100)
                    }
                }
        }
        .accessibilityElement(children: .combine)
        .rowPart("meter \(label)")
    }

    @ViewBuilder
    private var recent: some View {
        if !state.clusterEvents.isEmpty {
            section("Just now") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(state.clusterEvents.prefix(3)) { event in
                        HStack(spacing: 10) {
                            Text(verbatim: event.lastSeen.map { formatAge($0) } ?? "—")
                                .foregroundStyle(Theme.text3)
                                .monospacedDigit()
                                .frame(width: 39, alignment: .leading)
                            Text(verbatim: event.about)
                                .foregroundStyle(Theme.text)
                                .truncationMode(.middle)
                                .frame(maxWidth: 260, alignment: .leading)
                            Text(verbatim: event.message)
                                .foregroundStyle(event.type == "Normal" ? Theme.text2 : Theme.warn)
                                .tip(event.message)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .frame(height: 24)
                        .accessibilityElement(children: .combine)
                    }
                    Button("All events") { Task { await state.selectDestination(.events) } }
                        .buttonStyle(Theme.SoftPill())
                        .padding(.top, 6)
                }
            }
        }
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
                        .font(.system(size: 12.5))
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
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(Theme.SoftPill())
            .rowPart("refresh")
            .tip("Refresh now (⌘R). The Overview also refreshes every 10 seconds.")
            .accessibilityLabel("Refresh")
        }
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).sectionLabel().rowPart("heading \(title)")
            content()
        }
    }

    /// One finding: what, why, where, and the action that usually fixes or
    /// explains it, right on the row. Clicking the row opens it.
    private func attentionRow(_ item: Attention) -> some View {
        // Two lines at every width; only the names are shortened.
        let dep = item.type == .deployments ? deps.first { $0.name == item.name && $0.namespace == item.namespace } : nil
        return HStack(spacing: 9) {
            Button {
                jump(to: item)
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(item.color)
                        .frame(width: 8, height: 8)
                        .rowPart("attention dot \(item.id)")
                        .padding(.top, 5)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: item.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .rowPart("attention name \(item.id)")
                            .tip(item.name)
                            .frame(height: 18)
                        HStack(spacing: 10) {
                            Text(verbatim: item.why)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(item.color)
                                .fixedSize()
                                .rowPart("attention reason \(item.id)")
                            Text(verbatim: item.namespace)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.text2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .rowPart("attention namespace \(item.id)")
                                .tip(item.namespace)
                            if let since = dep.flatMap({ state.since($0) }) {
                                Text(verbatim: since)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.text2)
                                    .lineLimit(1)
                                    .layoutPriority(-1)
                                    .tip(since)
                            }
                        }
                        .frame(height: 16)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.name) in \(item.namespace): \(item.why). Open.")

            Button("Live logs") { openLogs(for: item) }
                .buttonStyle(Theme.SoftPill())
                .fixedSize()
                .rowPart("attention tail \(item.id)")
                .tip("Open live logs for \(item.name)")
            if let dep {
                Group {
                    if let before = state.rollouts[dep.id]?.dropFirst().first, state.since(dep) != nil {
                        Button("Roll back…") { state.requestRollBack(dep, to: before) }
                            .tip("Go back to \(before.tag ?? "revision \(before.revision)"), which ran before this one")
                    } else {
                        Button("Restart…") { state.requestRestart(dep) }
                            .tip("Rolling restart: replaces every pod, one batch at a time")
                    }
                }
                .buttonStyle(Theme.SoftPill())
                .fixedSize()
                .disabled(state.clusterUnreachable)
                .rowPart("attention restart \(item.id)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Theme.badge(item.color), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(item.color.opacity(0.35), lineWidth: 1))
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
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .rowPart("cpu name \(pod.id)")
                    .tip(pod.name)
                    .frame(maxWidth: 420, alignment: .leading)
                    .layoutPriority(1)
                RowNumber(part: "cpu value \(pod.id)", text: PodMetrics.cpuRowText(cpu), icon: "cpu",
                          color: Theme.text2, width: ListMetrics.cpu, hint: "CPU now: \(PodMetrics.cpuText(cpu))")
                Text(verbatim: pod.namespace)
                    .font(.system(size: 12))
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

    private func jump(to item: Attention) {
        Task { await state.openResource(item.type, item.namespace, item.name) }
    }
}
