import SwiftUI

struct PodsListView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state

        Group {
            if state.selectedNamespace == nil && !state.allNamespaces {
                ContentUnavailableView {
                    Label("Select a Namespace", systemImage: "square.stack.3d.up")
                } description: {
                    Text("Choose a namespace to view its pods.")
                }
            } else if state.loadingPods && state.pods.isEmpty {
                // Only take over the view when there is nothing to show yet.
                // Refreshing content that is already on screen stays in place; the
                // spinner used to replace the list on every refresh, losing scroll
                // position and flashing the rows.
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading pods...")
                        .foregroundStyle(Theme.text2)
                        .font(.system(size: 12))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                podsList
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

    private var podsList: some View {
        @Bindable var state = state

        return VStack(spacing: 0) {
        PaneHeader(
            title: "Pods",
            subtitle: state.listSubtitle(for: .pods),
            changeScope: { state.namespaceMenuOpen = true })
        FilterField(prompt: "Filter pods…", text: $state.podSearch)
        if state.podsUnhealthyOnly {
            HStack(spacing: 6) {
                Text("Showing unhealthy pods only")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.text2)
                Spacer()
                Button("Show all") { state.podsUnhealthyOnly = false }
                    .buttonStyle(Theme.SoftPill())
            }
            .padding(.horizontal, ListMetrics.edge)
            .padding(.bottom, 6)
        }
        List(state.filteredPods) { pod in
            PodRow(pod: pod, metrics: state.metrics(for: pod),
                   showNamespace: state.allNamespaces)
                .vnextRow(isSelected: state.selectedPod?.id == pod.id, hoverKey: pod.name)
                .onTapGesture { state.selectedPod = pod }
                .resourceListRow()
        }
        .id(state.listIdentity(isEmpty: state.filteredPods.isEmpty))
        .vnextKeyboardSelection(items: state.filteredPods, selection: $state.selectedPod)
        .overlay {
            if let reason = state.listFailure(for: .pods) {
                UnreadableListPane(type: .pods, reason: reason)
            } else if state.pods.isEmpty {
                // An empty namespace is a dead end unless it says where to go
                // next. A fresh install lands on `default`, which on most
                // clusters holds nothing, so this was the first screen many
                // people saw.
                EmptyPane(icon: "circle.hexagongrid", title: "No Pods",
                           message: state.allNamespaces
                               ? "Nothing in any namespace. Pick a different resource type in the sidebar."
                               : "Nothing here in \(state.selectedNamespace?.name ?? "this namespace"). Pick another namespace from the menu above, or a different resource type in the sidebar.")
            } else if state.filteredPods.isEmpty {
                EmptyPane(icon: "magnifyingglass", title: "No matches",
                           message: "No results for “\(state.podSearch)”. The filter matches anywhere in the name.")
            }
        }
        .onChange(of: state.selectedPod?.id) { _, _ in
            // Keyed on id, not the whole value. Polling and the watch stream
            // rewrite the selected object in place as its status changes, and
            // reacting to that as if the user had clicked a different row reran
            // selection — which clears the log pane and refetches events out from
            // under someone who is reading them.
            guard let pod = state.selectedPod else { return }
            Task { await state.selectPod(pod) }
        }
        }
        .vnextListPane()
    }
}

struct PodRow: View {
    let pod: K8sPod
    let metrics: PodMetrics?
    var showNamespace = false

    var body: some View {
        let live = pod.phase.lowercased() == "running" ? metrics : nil
        let cpuShare = live?.cpuShare(of: pod)
        let memoryShare = live?.memoryShare(of: pod)
        ListRow(name: pod.name, age: pod.age, namespace: showNamespace ? pod.namespace : nil,
                dot: dotColor, columnsWidth: ListMetrics.pods,
                spoken: spoken(live, cpuShare: cpuShare, memoryShare: memoryShare)) {
            RowStatus(text: status, color: statusColor)
            RowNumber(part: "ready", text: pod.ready, color: readyColor, width: ListMetrics.ready)
            RowNumber(part: "restarts", text: pod.restarts == 0 ? "" : pod.restarts > 999 ? "999+" : String(pod.restarts),
                      icon: "arrow.clockwise", color: pod.restarts > 5 ? Theme.bad : Theme.warn,
                      width: ListMetrics.restarts, hint: pod.restarts > 999 ? "\(pod.restarts) restarts" : "")
            RowNumber(part: "cpu", text: live.map { PodMetrics.cpuRowText($0.cpuMillis) } ?? "", icon: "cpu",
                      color: Theme.cpu, width: ListMetrics.cpu,
                      hint: [live.map { PodMetrics.cpuExactText($0.cpuMillis) }, cpuShare].compactMap { $0 }.joined(separator: ", "))
            RowNumber(part: "memory", text: live?.totalMemory ?? "", icon: "memorychip",
                      color: Theme.memory, width: ListMetrics.memory,
                      hint: [live.map { PodMetrics.memoryExactText($0.memoryKi) }, memoryShare].compactMap { $0 }.joined(separator: ", "))
        }
    }

    private var status: String { pod.isRestartLooping ? "CrashLoop" : pod.phase }

    private var statusColor: Color {
        if pod.isRestartLooping { return Theme.bad }
        switch pod.phase.lowercased() {
        case "running": return Theme.ok
        case "succeeded": return Theme.cpu
        case "pending": return Theme.warn
        case "failed": return Theme.bad
        default: return Theme.text3
        }
    }

    /// The row's one dot. A running pod that is not wholly ready is yellow
    /// here although its status word is green.
    private var dotColor: Color {
        pod.phase == "Running" && !pod.isRestartLooping && pod.readyCount < pod.totalCount ? Theme.warn : statusColor
    }

    private var readyColor: Color {
        // A finished job pod has 0 ready containers by design.
        if pod.phase == "Succeeded" || pod.totalCount == 0 { return Theme.text3 }
        return pod.readyCount == pod.totalCount ? Theme.ok : Theme.warn
    }

    private func spoken(_ live: PodMetrics?, cpuShare: String?, memoryShare: String?) -> String {
        var words = [pod.name]
        if showNamespace { words.append(pod.namespace) }
        words += [status, "\(pod.readyCount) of \(pod.totalCount) ready"]
        if pod.restarts > 0 { words.append(pod.restarts == 1 ? "1 restart" : "\(pod.restarts) restarts") }
        if pod.containers.count > 1 { words.append("\(pod.containers.count) containers") }
        if let live {
            words += ["CPU \(live.totalCPU)", cpuShare, "memory \(live.totalMemory)", memoryShare].compactMap { $0 }
        }
        return (words + ["age \(pod.age)"]).joined(separator: ", ")
    }
}
