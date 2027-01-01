import SwiftUI

/// Why something does not run: when it broke, what it said last, what the
/// rollout before that changed, and the way back.
struct WhyPanel: View {
    @Environment(AppState.self) private var state
    /// Nil for a pod without a deployment, or one this login may not read.
    let deployment: K8sDeployment?
    /// The pod that says most about it.
    let pod: K8sPod?
    let readLog: () -> Void
    /// Nil where the history has no tab.
    var showHistory: (() -> Void)? = nil

    private static let changesShown = 4

    var body: some View {
        let read = deployment.flatMap { state.rollouts[$0.id] } ?? []
        let before = read.dropFirst().first
        let changes = before.map { Rollouts.changes(from: $0, to: read[0]) } ?? []
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: headline(read))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .rowPart("why headline")
                if let facts {
                    Text(verbatim: facts)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.bad)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let words = pod.flatMap({ state.lastWords[$0.id] }) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Last line of its log").font(.system(size: 12.5)).foregroundStyle(Theme.text2)
                    Text(verbatim: words.line)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                        .lineLimit(4)
                        .truncationMode(.tail)
                        .tip(words.line.count > 200 ? String(words.line.prefix(2000)) : "")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .rowPart("why last line")
                }
            }
            if let before {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "What \(Rollouts.title(of: read[0], before: before)) changed")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.text2)
                    RolloutChanges(changes: changes, most: Self.changesShown)
                }
            }
            FlowLine(spacing: 8, lineSpacing: 8) {
                if let deployment, let before {
                    Button("Roll back to \(name(before, in: read))…") { state.requestRollBack(deployment, to: before) }
                        .buttonStyle(Theme.PrimaryPill())
                        .disabled(state.clusterUnreachable)
                        .rowPart("why roll back")
                }
                if pod != nil {
                    Button("Read the log", action: readLog).buttonStyle(Theme.SoftPill())
                }
                if let showHistory, read.count > 1 {
                    Button("All rollouts", action: showHistory).buttonStyle(Theme.SoftPill())
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.badge(Theme.bad), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.bad.opacity(0.35), lineWidth: 1))
        .task(id: deployment.map(state.rolloutsKey)) {
            if let deployment { await state.loadRolloutsIfNew(of: deployment) }
        }
        .task(id: pod.map { "\(state.context)|\($0.id)|\($0.restarts)" }) {
            if let pod { await state.loadLastWords(of: pod) }
        }
    }

    private func name(_ rollout: Rollout, in read: [Rollout]) -> String {
        Rollouts.title(of: rollout, before: read.first { $0.revision < rollout.revision })
    }

    private func headline(_ read: [Rollout]) -> String {
        if let deployment, !read.isEmpty { return Rollouts.headline(read, unavailableSince: deployment.unavailableSince) }
        if pod?.isRestartLooping == true { return "It keeps crashing" }
        return deployment == nil ? "This pod is not running" : "Not all of its pods run"
    }

    /// "Exit code 1, 7 restarts", or the deployment's own reason.
    private var facts: String? {
        var parts: [String] = []
        if let ending = pod?.ending { parts.append(ending) }
        if let restarts = pod?.restarts, restarts > 0 { parts.append(restarts == 1 ? "1 restart" : "\(restarts) restarts") }
        if parts.isEmpty, let reason = deployment?.failureReason { parts.append(reason) }
        let text = parts.joined(separator: ", ")
        return text.isEmpty ? nil : text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// What a rollout set differently, old and new. A long value goes on below.
struct RolloutChanges: View {
    let changes: [RolloutChange]
    var most = Int.max

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if changes.isEmpty {
                Text("Nothing: both have the same pod template.")
            }
            ForEach(changes.prefix(most)) { change in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: change.what)
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .tip(change.what)
                        .frame(width: 162, alignment: .leading)
                    Text(value(change))
                        .font(.system(size: 13, design: .monospaced))
                        .lineLimit(3)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .tip([change.from, change.to].compactMap(\.self).joined(separator: "  →  "))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
            if changes.count > most {
                Text("and \(changes.count - most) more").foregroundStyle(Theme.text2)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Theme.text2)
    }

    private func value(_ change: RolloutChange) -> AttributedString {
        if change.what == Rollouts.restartSetting { return AttributedString("restarted by hand") }
        if change.from == Rollouts.hidden, change.to == Rollouts.hidden { return AttributedString("changed, value hidden") }
        // The same image with another tag: only the tags, the rest is no news.
        let short = change.what == "image" || change.what.hasSuffix(" image") ? Rollouts.tagsOnly(change.from, change.to) : nil
        var old = AttributedString(shown(short?.from ?? change.from))
        old.foregroundColor = Theme.text2
        old.strikethroughStyle = change.from == nil ? nil : .single
        var new = AttributedString(shown(short?.to ?? change.to))
        new.foregroundColor = Theme.text
        // Short old values get one width, so that the arrows stand in a column.
        let gap = String(repeating: " ", count: max(0, oldWidth - old.characters.count))
        return old + AttributedString(gap + "  →  ") + new
    }

    private var oldWidth: Int {
        changes.prefix(most).map { change in
            let short = change.what == "image" || change.what.hasSuffix(" image") ? Rollouts.tagsOnly(change.from, change.to) : nil
            return shown(short?.from ?? change.from).count
        }.filter { $0 <= 12 }.max() ?? 0
    }

    private func shown(_ value: String?) -> String {
        guard let value else { return "not set" }
        return value.isEmpty ? "empty" : value
    }
}
