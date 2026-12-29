import SwiftUI

/// Every rollout the cluster still keeps of a deployment, newest first: what
/// each one changed, and the way back to it.
struct RolloutHistoryView: View {
    @Environment(AppState.self) private var state
    let deployment: K8sDeployment

    var body: some View {
        SteadyScroll {
            VStack(alignment: .leading, spacing: 0) {
                if let read = state.rollouts[deployment.id] {
                    if read.isEmpty {
                        note("The cluster keeps no rollouts of \(deployment.name).")
                    } else {
                        rows(read)
                        note(read.count == 1 ? "This is its only rollout, so there is nothing to go back to."
                             : "Kubernetes keeps the newest rollouts only: 10 beside the current one, unless the deployment says otherwise.")
                            .padding(.top, 16)
                    }
                } else if let reason = state.rolloutFailures[deployment.id] {
                    VStack(alignment: .leading, spacing: 10) {
                        note("Couldn't read the rollouts: \(reason). They are kept as ReplicaSets, which your login may need permission for.")
                        HStack(spacing: 8) {
                            Button("Try again") { Task { await state.loadRolloutsIfNew(of: deployment) } }
                                .buttonStyle(Theme.SoftPill())
                        }
                        CommandBox(command: Kubectl.command(.deployments, deployment.namespace, deployment.name, context: state.context, view: .history))
                    }
                } else {
                    VStack(alignment: .leading, spacing: 26) {
                        ForEach(0..<3, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 10) {
                                SkeletonBar(width: 120, height: 12)
                                SkeletonBar(width: 260, height: 8)
                            }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Reading the rollouts")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DetailMetrics.edge)
        }
        .task(id: state.rolloutsKey(deployment)) { await state.loadRolloutsIfNew(of: deployment) }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 12))
            .foregroundStyle(Theme.text2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func rows(_ read: [Rollout]) -> some View {
        ForEach(Array(read.enumerated()), id: \.element.id) { i, rollout in
            let before = i + 1 < read.count ? read[i + 1] : nil
            if i > 0 { Theme.line.frame(height: 1) }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    FlowLine(spacing: 10) {
                        Text(verbatim: Rollouts.title(of: rollout, before: before))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .tip(rollout.images.joined(separator: "\n"))
                            .rowPart("rollout \(rollout.revision)")
                        Text(verbatim: when(rollout))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text2)
                        if i == 0 {
                            StatusPill(text: "Current", color: rollout.readyReplicas < rollout.replicas ? (rollout.readyReplicas == 0 ? Theme.bad : Theme.warn) : Theme.ok)
                        }
                    }
                    if let before {
                        RolloutChanges(changes: Rollouts.changes(from: before, to: rollout), most: 8)
                    } else {
                        note("The oldest one kept, so there is nothing to compare it with.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if i > 0 {
                    Button("Roll back…") { state.requestRollBack(deployment, to: rollout) }
                        .buttonStyle(Theme.SoftPill())
                        .fixedSize()
                        .disabled(state.clusterUnreachable)
                        .accessibilityLabel("Roll back to \(Rollouts.title(of: rollout, before: before))")
                }
            }
            .padding(.vertical, 16)
        }
    }

    private func when(_ rollout: Rollout) -> String {
        let pods = rollout.replicas == 0 ? "" : ", \(rollout.readyReplicas) of \(rollout.replicas) ready"
        guard let at = rollout.rolledOutAt else { return "revision \(rollout.revision), used again since" + pods }
        return "revision \(rollout.revision), \(Rollouts.age(Date().timeIntervalSince(at))) ago" + pods
    }
}
