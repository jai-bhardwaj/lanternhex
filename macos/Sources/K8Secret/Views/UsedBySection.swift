import SwiftUI

/// Which deployments read a secret or a configmap, under its keys.
struct UsedBySection: View {
    @Environment(AppState.self) private var state
    let kind: ResourceType, namespace: String, name: String
    @State private var showsAll = false
    private static let few = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Deployments that use it").sectionLabel()
            if let users = state.usedBy(kind, namespace, name) {
                if users.isEmpty {
                    note("None in \(namespace). Only deployments are checked, not jobs, cron jobs, stateful sets or ingresses.")
                } else {
                    VStack(spacing: 0) {
                        ForEach(showsAll ? users : Array(users.prefix(Self.few))) { row($0) }
                    }
                    if users.count > Self.few, !showsAll {
                        Button("Show all \(users.count)") { showsAll = true }.buttonStyle(Theme.SoftPill())
                    }
                }
            } else if let reason = state.readerFailures[namespace] {
                note("Couldn't read the deployments in \(namespace): \(reason).")
            } else {
                note("Checking the deployments in \(namespace)…")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 24)
        .task(id: "\(state.context)|\(namespace)") { await state.loadReaders(in: namespace) }
        .onChange(of: name) { showsAll = false }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 13))
            .foregroundStyle(Theme.text2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ dep: K8sDeployment) -> some View {
        Button {
            Task { await state.openResource(.deployments, dep.namespace, dep.name) }
        } label: {
            HStack(spacing: 10) {
                Circle().fill(state.needsAttention(dep) ? Theme.bad : dep.readyReplicas < dep.replicas ? Theme.warn : dep.replicas == 0 ? Theme.text3 : Theme.ok)
                    .frame(width: 8, height: 8)
                Text(verbatim: dep.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .resourceName(dep.name, lines: 1)
                    .rowPart("used by \(dep.name)")
                Spacer(minLength: 12)
                Text(verbatim: state.runsOldValues(dep, of: kind, name) ? "runs with the old values"
                     : dep.replicas == 0 ? "stopped" : "\(dep.readyReplicas) of \(dep.replicas) ready")
                    .font(.system(size: 13))
                    .foregroundStyle(state.runsOldValues(dep, of: kind, name) ? Theme.warn : Theme.text2)
                    .fixedSize()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.text3)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }
}

/// After a change made here: who still runs with the values from before it.
struct OldValuesBar: View {
    @Environment(AppState.self) private var state
    let kind: ResourceType, namespace: String, name: String
    private static let few = 3

    var body: some View {
        let old = (state.usedBy(kind, namespace, name) ?? []).filter { state.runsOldValues($0, of: kind, name) }
        if !old.isEmpty {
            NoticeBar(icon: "arrow.triangle.2.circlepath", color: Theme.warn,
                      text: old.count == 1 ? "\(old[0].name) read these values when it started, so it still runs with the old ones."
                          : "\(old.count) deployments read these values when they started, so they still run with the old ones.") {
                ForEach(old.prefix(Self.few)) { dep in
                    Button(old.count == 1 ? "Restart it…" : "Restart \(dep.name)…") { state.requestRestart(dep) }
                        .buttonStyle(Theme.SoftPill())
                        .disabled(state.clusterUnreachable)
                }
                if old.count > Self.few { Text("and \(old.count - Self.few) more, below").font(.system(size: 13)).foregroundStyle(Theme.text2) }
            }
        }
    }
}

/// One sentence over a pane, with what can be done about it.
struct NoticeBar<Actions: View>: View {
    let icon: String
    let color: Color
    let text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 14)).foregroundStyle(color).padding(.top, 1)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: text)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .rowPart("notice")
                FlowLine(spacing: 8) { actions }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DetailMetrics.edge)
        .padding(.vertical, 12)
        .background(Theme.badge(color))
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }
}
