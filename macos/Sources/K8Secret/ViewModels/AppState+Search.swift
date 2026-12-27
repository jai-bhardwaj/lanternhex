import AppKit

/// The lists ⌘K needs beside deployments and pods, from every namespace this
/// login may read. Names only: no value of a secret or configmap is kept.
struct SearchLists {
    var services: [K8sService]?
    var secrets: [K8sSecret]?
    var configMaps: [K8sConfigMap]?
    var cronJobs: [K8sCronJob]?
    var ingresses: [K8sIngress]?
    var readAt: Date?
}

/// What ⌘K finds, and what its rows do.
extension AppState {
    // MARK: Finding

    /// The list on screen, or kept beside it, already has every namespace.
    private func hasAll(_ kind: ResourceType) -> Bool {
        (allNamespaces || namespaceListRefused) && listScopeStamp[kind] == currentScopeKey
    }

    /// Reads what ⌘K searches and this window does not hold yet. Half a minute
    /// old is new enough for names.
    func loadSearch() async {
        async let overview: Void = loadOverview()
        let attempt = connectAttempt, only = onlyNamespace
        if elsewhere.readAt.map({ Date().timeIntervalSince($0) > 30 }) ?? true {
            async let services = hasAll(.services) ? nil : try? client.listServices(namespace: only)
            async let secrets = hasAll(.secrets) ? nil : try? client.listSecrets(namespace: only)
            async let configMaps = hasAll(.configmaps) ? nil : try? client.listConfigMaps(namespace: only)
            async let cronJobs = hasAll(.cronjobs) ? nil : try? client.listCronJobs(namespace: only)
            async let ingresses = hasAll(.ingresses) ? nil : try? client.listIngresses(namespace: only)
            let read = await SearchLists(services: services, secrets: secrets, configMaps: configMaps,
                                         cronJobs: cronJobs, ingresses: ingresses, readAt: Date())
            if attempt == connectAttempt, only == onlyNamespace { elsewhere = read }
        }
        await overview
    }

    private var searchDeployments: [K8sDeployment] { overviewDeployments.isEmpty ? deployments : overviewDeployments }
    private var searchPods: [K8sPod] { overviewPods.isEmpty ? pods : overviewPods }

    func chainIndex() -> ChainIndex {
        ChainIndex(cluster: context,
                   clusters: availableContexts.map { Chain.Cluster(name: $0, production: Self.looksLikeProduction($0)) },
                   namespaces: namespaces.map(\.name), things: chainThings())
    }

    func thing(_ kind: ResourceType, _ namespace: String, _ name: String) -> Chain.Thing? {
        let id = Chain.Thing.id(kind, namespace, name)
        return chainThings().first { $0.id == id }
    }

    private func chainThings() -> [Chain.Thing] {
        let deps = searchDeployments, pods = searchPods
        let services = hasAll(.services) ? self.services : elsewhere.services ?? self.services
        let secrets = hasAll(.secrets) ? self.secrets : elsewhere.secrets ?? self.secrets
        let configMaps = hasAll(.configmaps) ? self.configMaps : elsewhere.configMaps ?? self.configMaps
        let cronJobs = hasAll(.cronjobs) ? self.cronJobs : elsewhere.cronJobs ?? self.cronJobs
        let ingresses = hasAll(.ingresses) ? self.ingresses : elsewhere.ingresses ?? self.ingresses

        var related: [String: Set<String>] = [:]
        func join(_ a: String, _ b: String) {
            related[a, default: []].insert(b)
            related[b, default: []].insert(a)
        }
        let podsOf = Dictionary(grouping: pods) { "\($0.namespace)/\($0.deploymentName ?? "")" }
        for d in deps {
            let id = Chain.Thing.id(.deployments, d.namespace, d.name)
            for p in podsOf[d.id] ?? [] { join(id, Chain.Thing.id(.pods, p.namespace, p.name)) }
            for read in d.reads {
                // "Secrets/name" becomes "Secrets/namespace/name".
                guard let slash = read.firstIndex(of: "/"), let kind = ResourceType(rawValue: String(read[..<slash])) else { continue }
                join(id, Chain.Thing.id(kind, d.namespace, String(read[read.index(after: slash)...])))
            }
        }
        let depsIn = Dictionary(grouping: deps, by: \.namespace)
        for s in services where !s.selector.isEmpty {
            for d in depsIn[s.namespace] ?? [] {
                let labels = podsOf[d.id]?.first?.labels ?? d.selector
                if s.selector.allSatisfy({ labels[$0.key] == $0.value }) {
                    join(Chain.Thing.id(.services, s.namespace, s.name), Chain.Thing.id(.deployments, d.namespace, d.name))
                }
            }
        }

        var out: [Chain.Thing] = []
        func add(_ kind: ResourceType, _ namespace: String, _ name: String, _ more: (inout Chain.Thing) -> Void) {
            var t = Chain.Thing(kind: kind, namespace: namespace, name: name)
            t.related = related[t.id] ?? []
            more(&t)
            out.append(t)
        }
        for d in deps {
            add(.deployments, d.namespace, d.name) {
                let own = podsOf[d.id] ?? [], crashing = own.filter(\.isRestartLooping).count
                let status = Self.status(of: d, pods: own)
                $0.replicas = d.replicas
                if crashing > 0, d.readyReplicas < d.replicas {
                    $0.state = .broken
                    $0.note = "\(crashing) of \(d.replicas) crash-looping"
                } else if status == .failed || status == .degraded {
                    $0.state = .broken
                    $0.note = status == .failed ? "rollout failed" : "\(d.readyReplicas) of \(d.replicas) ready"
                } else if status == .updating {
                    $0.state = .starting
                    $0.note = "\(d.readyReplicas) of \(d.replicas) ready"
                }
            }
        }
        for p in pods {
            add(.pods, p.namespace, p.name) {
                guard !p.isHealthy else { return }
                $0.state = p.isRestartLooping || p.phase == "Failed" ? .broken : .starting
                $0.note = p.isRestartLooping ? "crash-looping" : p.phase == "Running" ? "starting" : p.phase.lowercased()
            }
        }
        for s in services { add(.services, s.namespace, s.name) { $0.port = s.ports.first?.port } }
        for i in ingresses { add(.ingresses, i.namespace, i.name) { _ in } }
        for c in cronJobs {
            add(.cronjobs, c.namespace, c.name) {
                $0.suspended = c.suspended
                if !c.lastRunSucceeded, !c.suspended, c.active == 0 { $0.state = .broken; $0.note = "last run failed" }
            }
        }
        for s in secrets { add(.secrets, s.namespace, s.name) { $0.keys = s.keys } }
        for c in configMaps { add(.configmaps, c.namespace, c.name) { $0.keys = c.keys } }
        return out
    }

    // MARK: Doing

    func openPalette(links: [Chain.Link] = [], words: String = "") {
        paletteStart = (links, words)
        paletteOpen = true
    }

    /// Return on a row. `openLogs` opens the log window, which only a view can.
    func run(_ move: Chain.Move, openLogs: @escaping (LogStreamID) -> Void) async {
        switch move {
        case .screen(let screen):
            await selectDestination(screen)
        case .go(let cluster, let namespace, let kind):
            if let cluster, cluster != context { await switchContext(cluster) }
            guard connectionState == .connected else { return }
            await show(kind.map(AppDestination.resource) ?? .overview, in: namespace)
        case .search(let cluster, let words):
            await switchContext(cluster)
            guard connectionState == .connected, context == cluster else { return }
            openPalette(words: words)
        case .scale(let thing, let replicas):
            guard let dep = deployment(thing), writable() else { return }
            requestScale(dep, to: replicas)
        case .act(let action, let thing):
            await act(action, on: thing, openLogs: openLogs)
        }
    }

    private func deployment(_ thing: Chain.Thing) -> K8sDeployment? {
        let id = "\(thing.namespace)/\(thing.name)"
        return deployments.first { $0.id == id } ?? overviewDeployments.first { $0.id == id }
    }

    /// No answer from the cluster: nothing is sent that would change it.
    func writable() -> Bool {
        if clusterUnreachable { showToast("\(context) isn't answering, so nothing was changed.", isError: true) }
        return !clusterUnreachable
    }

    private func act(_ action: Chain.Action, on t: Chain.Thing, openLogs: (LogStreamID) -> Void) async {
        if action.writes, !writable() { return }
        switch action {
        case .open:
            await openResource(t.kind, t.namespace, t.name)
            if t.kind != .pods, t.kind != .deployments, openID(t.kind) == "\(t.namespace)/\(t.name)" {
                wantsTab = TabWish(thing: t.id, yaml: false)
            }
        case .logs: await openResource(t.kind, t.namespace, t.name, tab: .logs)
        case .events: await openResource(t.kind, t.namespace, t.name, tab: .events)
        case .history: await openResource(t.kind, t.namespace, t.name, tab: .history)
        case .yaml:
            if t.kind == .pods || t.kind == .deployments {
                await openResource(t.kind, t.namespace, t.name, tab: .yaml)
            } else {
                await openResource(t.kind, t.namespace, t.name)
                if openID(t.kind) == "\(t.namespace)/\(t.name)" { wantsTab = TabWish(thing: t.id, yaml: true) }
            }
        case .liveTail:
            guard let dep = deployment(t) else { return }
            if let id = await liveTail(of: dep) { openLogs(id) }
        case .restart:
            if let dep = deployment(t) { requestRestart(dep) }
        case .rollBack:
            if let dep = deployment(t) { await startRollBack(dep) }
        case .scale:
            openPalette(links: [.thing(t), .scale(t)])
        case .shell:
            openShell(t.namespace, t.name, container: nil)
        case .delete:
            if let pod = searchPods.first(where: { $0.namespace == t.namespace && $0.name == t.name }) { requestDelete(pod) }
        case .portForward:
            await openResource(t.kind, t.namespace, t.name)
            if let port = t.port, openID(.services) == "\(t.namespace)/\(t.name)" {
                PortForwardManager.shared.forwardService(context: context, namespace: t.namespace, serviceName: t.name, remotePort: port)
            }
        case .runNow, .suspend, .resume:
            let id = "\(t.namespace)/\(t.name)"
            guard let job = cronJobs.first(where: { $0.id == id }) ?? elsewhere.cronJobs?.first(where: { $0.id == id }) else { return }
            if action == .runNow { await runCronJobNow(job) } else { await setCronJobSuspended(job, suspended: action == .suspend) }
            elsewhere.readAt = nil
        case .copyKey(let key): await copyValue(of: key, in: t)
        case .copyCommand:
            SecretPasteboard.copyPlain(Kubectl.command(t.kind, t.namespace, t.name, context: context))
            showToast("kubectl command copied")
        }
    }

    /// Straight from the cluster to the clipboard: the value is not kept or shown.
    private func copyValue(of key: String, in t: Chain.Thing) async {
        let attempt = connectAttempt
        do {
            let items = t.kind == .secrets ? try await client.getSecretData(namespace: t.namespace, name: t.name).items
                                           : try await client.getConfigMapData(namespace: t.namespace, name: t.name).items
            guard attempt == connectAttempt else { return }
            guard let item = items.first(where: { $0.key == key }) else { return showToast("\(t.name) has no \(key) any more.", isError: true) }
            guard !item.isBinary else { return showToast("\(key) is binary and can't be copied as text.", isError: true) }
            if t.kind == .secrets { SecretPasteboard.copySecret(item.value) } else { SecretPasteboard.copyPlain(item.value) }
            showToast(t.kind == .secrets ? "\(key) copied. It leaves the clipboard in \(Int(SecretPasteboard.clearAfter)) seconds." : "\(key) copied")
        } catch {
            guard attempt == connectAttempt else { return }
            showToast("Couldn't read \(t.name): \(Self.shortReason(error)).", isError: true)
        }
    }

    /// Pods are matched by owner (their ReplicaSet), from a fresh read of the
    /// namespace. Matching by name prefix pulled in other deployments' pods
    /// ("api" took "api-gateway-…") and could read a stale list.
    func liveTail(of dep: K8sDeployment) async -> LogStreamID? {
        let context = self.context, attempt = connectAttempt
        let all = (try? await client.listPods(namespace: dep.namespace)) ?? []
        guard attempt == connectAttempt else { return nil }
        let mine = OverviewView.pods(of: dep, in: all)
        guard !mine.isEmpty else {
            showToast("No pods found for \(dep.name)", isError: true)
            return nil
        }
        return LogStreamID(context: context, namespace: dep.namespace, pod: mine.map(\.name).joined(separator: ","), container: "")
    }

    func openShell(_ namespace: String, _ pod: String, container: String?) {
        do {
            try PodShell.open(context: context, namespace: namespace, pod: pod, container: container)
        } catch {
            showToast("Couldn't open a shell: \(error.localizedDescription)", isError: true)
        }
    }

    func requestDelete(_ pod: K8sPod) {
        confirm(title: "Delete \(pod.name)?",
                message: "In \(pod.namespace). If a controller owns this pod, Kubernetes will start a replacement immediately.",
                confirmLabel: "Delete") { [weak self] in
            await self?.deletePod(pod)
        }
    }
}

extension K8sPod {
    /// Its deployment, through its ReplicaSet, "<deployment>-<hash>".
    var deploymentName: String? {
        guard ownerKind == "ReplicaSet", let dash = ownerName.lastIndex(of: "-") else { return nil }
        return String(ownerName[..<dash])
    }
}
