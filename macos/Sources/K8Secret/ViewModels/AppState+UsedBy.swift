import Foundation

/// Which deployments read a secret or a configmap, and which of them still run
/// with the values it had before.
extension AppState {
    private func thing(_ kind: ResourceType, _ namespace: String, _ name: String) -> String {
        Chain.Thing.id(kind, namespace, name)
    }

    func loadReaders(in namespace: String) async {
        let attempt = connectAttempt
        do {
            let read = try await client.listDeployments(namespace: namespace)
            guard attempt == connectAttempt else { return }
            if readers[namespace] != read { readers[namespace] = read }
            if readerFailures[namespace] != nil { readerFailures[namespace] = nil }
        } catch {
            guard attempt == connectAttempt, !Task.isCancelled else { return }
            readerFailures[namespace] = Self.shortReason(error)
        }
    }

    /// Nil until the namespace's deployments were read.
    func usedBy(_ kind: ResourceType, _ namespace: String, _ name: String) -> [K8sDeployment]? {
        readers[namespace]?.filter { $0.reads.contains(References.id(kind, name)) }
    }

    /// True for a deployment whose pods read this only when they start, and
    /// have not started since it was changed here.
    func runsOldValues(_ dep: K8sDeployment, of kind: ResourceType, _ name: String) -> Bool {
        let id = thing(kind, dep.namespace, name)
        return dep.replicas > 0 && changedHere.contains(id) && dep.readsAtStart.contains(References.id(kind, name))
            && !restartedSince.contains("\(id)|\(dep.id)")
    }

    func changed(_ kind: ResourceType, _ namespace: String, _ name: String) {
        let id = thing(kind, namespace, name)
        changedHere.insert(id)
        restartedSince = restartedSince.filter { !$0.hasPrefix(id + "|") }
    }

    /// Every pod of it is being replaced, so it reads everything again.
    func startsAnew(_ dep: K8sDeployment) {
        for id in changedHere { restartedSince.insert("\(id)|\(dep.id)") }
    }

    /// True while the open secret's changes wait on a newer version.
    var secretConflicts: Bool {
        guard let secret = selectedSecret, hasChanges else { return false }
        return conflictedSecret == secretKey(secret)
    }

    /// Reads the secret again and puts the staged changes on top of it.
    func loadLatestKeepingMine() async {
        guard let secret = selectedSecret, hasChanges else { return }
        await loadSecretData()
        guard isStillSelected(kind: "Secret", name: secret.name, namespace: secret.namespace),
              conflictedSecret == nil else { return }
        let stored = Dictionary(secretData.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let mine = modifications.merging(additions) { _, added in added }
        var changes: [String: String] = [:], new: [String: String] = [:]
        for (key, value) in mine {
            guard let now = stored[key] else { new[key] = value; continue }
            if !now.isBinary, now.value != value { changes[key] = value }
        }
        modifications = changes
        additions = new
        deletions = deletions.filter { stored[$0] != nil }
        showToast(hasChanges ? "Loaded the latest \(secret.name). Your \(changeCount) change\(changeCount == 1 ? " is" : "s are") on top of it, not applied yet."
                             : "\(secret.name) already has your changes.")
    }
}
