import Foundation

/// The last thing a container wrote before it stopped.
struct LastWords: Equatable {
    let container: String
    /// With the count, so that the next crash is read again.
    let restarts: Int
    let line: String
}

/// Why it broke, what changed, and the way back.
extension AppState {
    // MARK: Reading

    /// Reads a deployment's rollouts. Old ones stay on screen when it fails.
    func loadRollouts(of dep: K8sDeployment) async {
        let attempt = connectAttempt
        do {
            let read = try await client.listRollouts(of: dep)
            guard attempt == connectAttempt else { return }
            if rollouts[dep.id] != read { rollouts[dep.id] = read }
            if rolloutFailures[dep.id] != nil { rolloutFailures[dep.id] = nil }
        } catch {
            guard attempt == connectAttempt, !Task.isCancelled else { return }
            rolloutFailures[dep.id] = Self.shortReason(error)
        }
    }

    /// Read again when any of this changes: a new rollout, or its pods coming up.
    func rolloutsKey(_ dep: K8sDeployment) -> String {
        "\(context)|\(dep.id)|\(dep.revision)|\(dep.readyReplicas)|\(dep.updatedReplicas)"
    }

    func loadRolloutsIfNew(of dep: K8sDeployment) async {
        let key = rolloutsKey(dep)
        guard rolloutKeys[dep.id] != key else { return }
        rolloutKeys[dep.id] = key
        await loadRollouts(of: dep)
        // Asked again when it was broken off or refused.
        if Task.isCancelled || rolloutFailures[dep.id] != nil { rolloutKeys[dep.id] = nil }
    }

    /// The deployment a pod belongs to, from whichever list has it.
    func deployment(of pod: K8sPod) -> K8sDeployment? {
        OverviewView.owningDeployment(of: pod, in: deployments) ?? OverviewView.owningDeployment(of: pod, in: overviewDeployments)
    }

    /// The pod that says most about why a deployment does not run.
    func brokenPod(of dep: K8sDeployment) -> K8sPod? {
        let broken = OverviewView.pods(of: dep, in: podsKnown(in: dep.namespace)).filter { !$0.isHealthy }
        return broken.max { ($0.isRestartLooping ? 1 : 0, $0.restarts) < ($1.isRestartLooping ? 1 : 0, $1.restarts) }
    }

    /// The freshest list with this namespace's pods: the one on screen, else
    /// the Overview's.
    func podsKnown(in namespace: String) -> [K8sPod] {
        let covers = allNamespaces || selectedNamespace?.name == namespace
        return covers && listScopeStamp[.pods] == currentScopeKey ? pods : overviewPods
    }

    /// The last line of the run that crashed; of the present run when the
    /// cluster no longer has that one.
    func loadLastWords(of pod: K8sPod) async {
        guard let container = pod.failing, lastWords[pod.id]?.restarts != pod.restarts else { return }
        let attempt = connectAttempt
        for previous in [true, false] {
            guard let log = try? await client.getPodLogs(namespace: pod.namespace, name: pod.name, container: container.name,
                                                         tailLines: 20, previous: previous) else { continue }
            guard attempt == connectAttempt, !Task.isCancelled else { return }
            let last = log.split(whereSeparator: \.isNewline).last { !$0.allSatisfy(\.isWhitespace) }
            guard let last else { continue }
            let words = LogLine.parts(String(last)).text.trimmingCharacters(in: .whitespaces)
            lastWords[pod.id] = LastWords(container: container.name, restarts: pod.restarts, line: words)
            return
        }
    }

    /// "since 4.0.1, 26m ago" beside a broken deployment. Only when it broke
    /// with that rollout: within ten minutes, or while the one before still runs.
    func since(_ dep: K8sDeployment, now: Date = Date()) -> String? {
        guard let read = rollouts[dep.id], let current = read.first, let at = current.rolledOutAt else { return nil }
        let brokeWithIt = dep.unavailableSince.map { $0.timeIntervalSince(at) < 600 } ?? false
        let othersRun = current.readyReplicas == 0 && read.dropFirst().contains { $0.readyReplicas > 0 }
        guard brokeWithIt || othersRun else { return nil }
        let name = Rollouts.title(of: current, before: read.dropFirst().first)
        return "since \(name), \(Rollouts.age(now.timeIntervalSince(at))) ago"
    }

    // MARK: Writing

    /// The one question before a rolling restart, wherever it is asked from.
    func requestRestart(_ dep: K8sDeployment) {
        confirm(title: "Restart \(dep.name)?",
                message: "In \(dep.namespace). A rolling restart replaces every pod in this deployment, one batch at a time." + productionWarning,
                confirmLabel: "Restart", destructive: false) { [weak self] in
            await self?.restartDeployment(dep)
        }
    }

    /// Back to the rollout before this one, as `kubectl rollout undo`.
    func startRollBack(_ dep: K8sDeployment) async {
        let attempt = connectAttempt
        await loadRollouts(of: dep)
        guard attempt == connectAttempt else { return }
        if let reason = rolloutFailures[dep.id] {
            showToast("Couldn't read the rollouts of \(dep.name): \(reason).", isError: true)
        } else if let before = rollouts[dep.id]?.dropFirst().first {
            requestRollBack(dep, to: before)
        } else {
            showToast("\(dep.name) has no earlier rollout to go back to.", isError: true)
        }
    }

    func requestRollBack(_ dep: K8sDeployment, to rollout: Rollout) {
        guard !dep.paused else {
            showToast("\(dep.name) is paused. Resume its rollouts first: kubectl rollout resume deployment/\(dep.name)", isError: true)
            return
        }
        let read = rollouts[dep.id] ?? []
        guard let current = read.first, current.revision != rollout.revision else { return }
        let before = read.first { $0.revision < rollout.revision }
        let back = Rollouts.summary(Rollouts.changes(from: current, to: rollout))
        var message = "In \(dep.namespace). Kubernetes replaces the pods one batch at a time with those of revision \(rollout.revision)."
        message += back.isEmpty ? "\n\nThe two are the same but for a restart." : "\n\nThis changes \(back)."
        message += "\n\nSecrets and configmaps keep their present values."
        confirm(title: "Roll \(dep.name) back to \(Rollouts.title(of: rollout, before: before))?", message: message + productionWarning,
                confirmLabel: "Roll back", destructive: false) { [weak self] in
            await self?.rollBack(dep, to: rollout)
        }
    }

    func rollBack(_ dep: K8sDeployment, to rollout: Rollout) async {
        do {
            try await client.rollBackDeployment(namespace: dep.namespace, name: dep.name, to: rollout)
            showToast("Rolling \(dep.name) back to revision \(rollout.revision)")
            startsAnew(dep)
            startRolloutPolling(deploymentId: dep.id)
            await loadRollouts(of: dep)
        } catch {
            reportFailedWrite("Roll back failed", error)
        }
    }
}

extension K8sPod {
    /// The container to ask about: the one that crashed, else one not ready.
    var failing: ContainerInfo? {
        containers.first { $0.stateReason == "CrashLoopBackOff" }
            ?? containers.first { !$0.ready && $0.restarts > 0 } ?? containers.first { !$0.ready && $0.state != "terminated" }
            ?? containers.first { ($0.exitCode ?? 0) != 0 }
    }

    /// "exit code 1", or what Kubernetes says when there was none.
    var ending: String? {
        guard let c = failing else { return nil }
        if c.exitReason == "OOMKilled" { return "ran out of memory" + (c.memLimit.isEmpty ? "" : " (limit \(c.memLimit))") }
        if let code = c.exitCode, code != 0 { return "exit code \(code)" }
        return ["", "CrashLoopBackOff", "ContainerCreating"].contains(c.stateReason) ? nil : c.stateReason
    }
}
