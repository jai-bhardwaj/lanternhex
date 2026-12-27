import Foundation

/// Where this window is: a screen, its namespace, and what is open there.
struct Place: Equatable {
    /// Nil is every namespace.
    var namespace: String?
    var screen: AppDestination
    /// The id of the open resource, "namespace/name".
    var open: String?
}

/// Back and forward, and going straight to one resource.
extension AppState {
    var place: Place {
        Place(namespace: allNamespaces ? nil : selectedNamespace?.name, screen: selectedDestination,
              open: { if case .resource(let kind) = selectedDestination { return openID(kind) } else { return nil } }())
    }

    func openID(_ kind: ResourceType) -> String? {
        switch kind {
        case .secrets: selectedSecret?.id
        case .deployments: selectedDeployment?.id
        case .pods: selectedPod?.id
        case .services: selectedService?.id
        case .configmaps: selectedConfigMap?.id
        case .cronjobs: selectedCronJob?.id
        case .ingresses: selectedIngress?.id
        }
    }

    var canGoBack: Bool { !backPlaces.isEmpty }
    var canGoForward: Bool { !forwardPlaces.isEmpty }

    /// The window has settled here. Opening a row of the list already on
    /// screen takes that list's place, so Back never only closes a pane.
    func settled(at new: Place) {
        guard !travelling, connectionState == .connected, new != currentPlace else { return }
        if let old = currentPlace {
            let sameList = old.namespace == new.namespace && old.screen == new.screen && old.open == nil
            if !sameList { backPlaces = Array((backPlaces + [old]).suffix(50)) }
            forwardPlaces = []
        }
        currentPlace = new
    }

    func goBack() async {
        guard !travelling, let to = backPlaces.popLast() else { return }
        if let currentPlace { forwardPlaces.append(currentPlace) }
        await go(to)
    }

    func goForward() async {
        guard !travelling, let to = forwardPlaces.popLast() else { return }
        if let currentPlace { backPlaces.append(currentPlace) }
        await go(to)
    }

    private func go(_ to: Place) async {
        let attempt = connectAttempt
        travelling = true
        defer { travelling = false }
        await show(to.screen, in: to.namespace)
        guard attempt == connectAttempt else { return }
        if case .resource(let kind) = to.screen, let id = to.open, !(await select(kind, id: id)) {
            showToast("\(id.split(separator: "/").last ?? "") is no longer there.")
        }
        guard attempt == connectAttempt else { return }
        currentPlace = place
    }

    /// A screen in one namespace, or in all of them. Reads that screen only,
    /// not the one left behind in the new namespace first.
    func show(_ screen: AppDestination, in namespace: String?) async {
        let scope = currentScopeKey
        if let namespace {
            selectedNamespace = namespaces.first { $0.name == namespace } ?? K8sNamespace(id: namespace, name: namespace, status: "Unknown")
            allNamespaces = false
        } else if !namespaceListRefused {
            allNamespaces = true
        }
        let moved = scope != currentScopeKey
        guard moved || screen != selectedDestination else { return }
        if moved, namespaceListRefused { dropSingleNamespaceScreens() }
        stopDestinationPolling()
        if case .resource(let kind) = screen {
            await selectResourceType(kind)
        } else {
            await selectDestination(screen)
            if moved { refreshSidebarCounts() }
        }
    }

    /// Opens a row of the list on screen. False when it is not in it.
    func select(_ kind: ResourceType, id: String) async -> Bool {
        switch kind {
        case .deployments: selectedDeployment = deployments.first { $0.id == id }
        case .pods: selectedPod = pods.first { $0.id == id }
        case .services: selectedService = services.first { $0.id == id }
        case .cronjobs: selectedCronJob = cronJobs.first { $0.id == id }
        case .ingresses: selectedIngress = ingresses.first { $0.id == id }
        case .secrets:
            guard let hit = secrets.first(where: { $0.id == id }) else { return false }
            await selectSecret(hit)
        case .configmaps:
            guard let hit = configMaps.first(where: { $0.id == id }) else { return false }
            if selectedConfigMap?.id != id { await selectConfigMap(hit) }
        }
        return openID(kind) != nil
    }

    enum Tab { case overview, history, logs, events, yaml }

    /// Goes to one resource, and stays in "all namespaces" when that is the
    /// scope. Says so when it is gone.
    func openResource(_ kind: ResourceType, _ namespace: String, _ name: String, tab: Tab = .overview) async {
        let attempt = connectAttempt
        let id = "\(namespace)/\(name)"
        if kind == .pods {
            podDetailTab = switch tab { case .logs: .logs; case .events: .events; case .yaml: .yaml; default: .overview }
        }
        if kind == .deployments {
            deploymentDetailTab = switch tab { case .history: .history; case .events: .events; case .yaml: .yaml; default: .overview }
        }
        await show(.resource(kind), in: allNamespaces ? nil : namespace)
        guard attempt == connectAttempt, selectedDestination == .resource(kind) else { return }
        if await select(kind, id: id) { return }
        await loadResourcesForCurrentType()
        guard attempt == connectAttempt, selectedDestination == .resource(kind) else { return }
        if await select(kind, id: id) { return }
        if let reason = listFailure(for: kind) {
            showToast("Couldn't read \(kind.rawValue): \(reason).", isError: true)
        } else {
            showToast("\(name) is no longer in \(namespace).", isError: true)
        }
    }

    /// The open resource, for ⌘K's first step and the letter shortcuts.
    var openThing: Chain.Thing? {
        guard case .resource(let kind) = selectedDestination, let id = openID(kind),
              let slash = id.firstIndex(of: "/") else { return nil }
        return thing(kind, String(id[..<slash]), String(id[id.index(after: slash)...]))
    }
}
