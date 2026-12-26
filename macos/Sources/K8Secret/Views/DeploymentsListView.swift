import SwiftUI

struct DeploymentsListView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state

        Group {
            if state.selectedNamespace == nil && !state.allNamespaces {
                ContentUnavailableView {
                    Label("Select a Namespace", systemImage: "square.stack.3d.up")
                } description: {
                    Text("Choose a namespace to view its deployments.")
                }
            } else if state.loadingDeployments && state.deployments.isEmpty {
                // Only take over the view when there is nothing to show yet.
                // Refreshing content that is already on screen stays in place; the
                // spinner used to replace the list on every refresh, losing scroll
                // position and flashing the rows.
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading deployments...")
                        .foregroundStyle(Theme.text2)
                        .font(.system(size: 12))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                deploymentsList
            }
        }
        // A refresh over existing content shows here instead of replacing the
        // list, so the rows stay put and the work is still visible.
        .overlay(alignment: .topTrailing) {
            if state.isRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .padding(8)
                    .transition(.opacity)
                    .accessibilityLabel("Refreshing")
            }
        }
        .motion(Motion.stateChange, value: state.isRefreshing)
        // A list of names, ages and status pills needs real width. Without a
        // floor this column collapsed next to the detail pane and truncated
        // its own empty-state title to "No Deploy…".
        .navigationSplitViewColumnWidth(min: 320, ideal: 360, max: 560)
    }

    private var deploymentsList: some View {
        @Bindable var state = state

        return VStack(spacing: 0) {
        PaneHeader(
            title: "Deployments",
            subtitle: state.listSubtitle(for: .deployments),
            changeScope: { state.namespaceMenuOpen = true })
        FilterField(prompt: "Filter deployments…", text: $state.deploymentSearch)
        List(state.filteredDeployments) { dep in
            DeploymentRow(deployment: dep, showNamespace: state.allNamespaces)
                .favouriteRow(.deployment, namespace: dep.namespace, name: dep.name)
                .vnextRow(isSelected: state.selectedDeployment?.id == dep.id)
                .onTapGesture { state.selectedDeployment = dep }
                .resourceListRow()
        }
        .id(state.listIdentity(isEmpty: state.filteredDeployments.isEmpty))
        .vnextKeyboardSelection(items: state.filteredDeployments, selection: $state.selectedDeployment)
        .overlay {
            if let reason = state.listFailure(for: .deployments) {
                UnreadableListPane(type: .deployments, reason: reason)
            } else if state.deployments.isEmpty {
                // An empty namespace is a dead end unless it says where to go
                // next. A fresh install lands on `default`, which on most
                // clusters holds nothing, so this was the first screen many
                // people saw.
                EmptyPane(icon: "shippingbox", title: "No Deployments",
                           message: state.allNamespaces
                               ? "Nothing in any namespace. Pick a different resource type in the sidebar."
                               : "Nothing here in \(state.selectedNamespace?.name ?? "this namespace"). Pick another namespace from the menu above, or a different resource type in the sidebar.")
            } else if state.filteredDeployments.isEmpty {
                EmptyPane(icon: "magnifyingglass", title: "No matches",
                           message: "No results for “\(state.deploymentSearch)”. The filter matches anywhere in the name.")
            }
        }
        .onChange(of: state.selectedDeployment?.id) { _, _ in
            // Keyed on id, not the whole value. Polling and the watch stream
            // rewrite the selected object in place as its status changes, and
            // reacting to that as if the user had clicked a different row reran
            // selection — which clears the log pane and refetches events out from
            // under someone who is reading them.
            guard let dep = state.selectedDeployment else { return }
            Task { await state.selectDeployment(dep) }
        }
        }
        .vnextListPane()
    }
}

struct DeploymentRow: View {
    @Environment(\.clusterAccent) private var accent
    @Environment(AppState.self) private var state
    let deployment: K8sDeployment
    var showNamespace = false

    var body: some View {
        let usage = state.aggregateMetrics(of: deployment)
        ListRow(name: deployment.name, age: deployment.age, namespace: showNamespace ? deployment.namespace : nil,
                columnsWidth: ListMetrics.deployments, spoken: spoken(cpu: usage?.cpu, memory: usage?.mem)) {
            RowStatus(text: status.text, color: status.color)
            RowNumber(part: "ready", text: "\(deployment.readyReplicas)/\(deployment.replicas)",
                      color: deployment.replicas == 0 ? Theme.text3
                             : (deployment.readyReplicas == deployment.replicas ? Theme.ok : Theme.warn),
                      width: ListMetrics.replicas)
            // Live CPU and memory, not the image: that is the detail pane's.
            // Without a reading the columns stay empty.
            RowNumber(part: "cpu", text: usage.map { PodMetrics.cpuRowText($0.millis) } ?? "", icon: "cpu",
                      color: Theme.cpu, width: ListMetrics.cpu,
                      hint: usage.map { PodMetrics.cpuExactText($0.millis) } ?? "")
            RowNumber(part: "memory", text: usage?.mem ?? "", icon: "memorychip",
                      color: Theme.memory, width: ListMetrics.memory,
                      hint: usage.map { PodMetrics.memoryExactText($0.ki) } ?? "")
        }
        // Mid-rollout: the prototype's progress minibar, drawn over the row's
        // bottom edge. As a third line it made a rolling row taller than the
        // rest, and the list jumped when a rollout began or finished.
        .overlay(alignment: .bottom) {
            if state.status(of: deployment) == .updating, deployment.replicas > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.inset)
                        Capsule().fill(accent)
                            .frame(width: geo.size.width * RolloutBanner.fraction(ready: deployment.readyReplicas, total: deployment.replicas))
                    }
                }
                .frame(height: 2)
                .offset(y: 5)
                // The prototype's `transition: width .5s ease` — a poll's step
                // becomes a move, not a jump.
                .motion(Motion.progress, value: deployment.readyReplicas)
            }
        }
    }

    private var status: (text: String, color: Color) {
        switch state.status(of: deployment) {
        case .running: ("Running", Theme.ok)
        case .updating: ("Rolling", accent)
        case .failed: ("Failed", Theme.bad)
        case .scaled: ("Stopped", Theme.warn)
        case .crashLooping: ("CrashLoop", Theme.bad)
        case .degraded: ("Degraded", Theme.bad)
        }
    }

    private func spoken(cpu: String?, memory: String?) -> String {
        var words = [deployment.name]
        if showNamespace { words.append(deployment.namespace) }
        words += [status.text, "\(deployment.readyReplicas) of \(deployment.replicas) ready"]
        if let cpu, let memory { words += ["CPU \(cpu)", "memory \(memory)"] }
        return (words + ["age \(deployment.age)"]).joined(separator: ", ")
    }
}
