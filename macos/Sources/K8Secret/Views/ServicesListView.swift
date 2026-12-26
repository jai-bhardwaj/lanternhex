import SwiftUI

struct ServicesListView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state

        Group {
            if state.selectedNamespace == nil && !state.allNamespaces {
                ContentUnavailableView {
                    Label("Select a Namespace", systemImage: "square.stack.3d.up")
                } description: {
                    Text("Choose a namespace to view its services.")
                }
            } else if state.loadingServices && state.services.isEmpty {
                // Only take over the view when there is nothing to show yet.
                // Refreshing content that is already on screen stays in place; the
                // spinner used to replace the list on every refresh, losing scroll
                // position and flashing the rows.
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading services...")
                        .foregroundStyle(Theme.text2)
                        .font(.system(size: 12))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                servicesList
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

    private var servicesList: some View {
        @Bindable var state = state

        return VStack(spacing: 0) {
        PaneHeader(
            title: "Services",
            subtitle: state.listSubtitle(for: .services),
            changeScope: { state.namespaceMenuOpen = true })
        FilterField(prompt: "Filter services…", text: $state.serviceSearch)
        List(state.filteredServices) { svc in
            ServiceRow(service: svc, showNamespace: state.allNamespaces)
                .favouriteRow(.service, namespace: svc.namespace, name: svc.name)
                .vnextRow(isSelected: state.selectedService?.id == svc.id)
                .onTapGesture { state.selectedService = svc }
                .resourceListRow()
        }
        .id(state.listIdentity(isEmpty: state.filteredServices.isEmpty))
        .vnextKeyboardSelection(items: state.filteredServices, selection: $state.selectedService)
        .overlay {
            if let reason = state.listFailure(for: .services) {
                UnreadableListPane(type: .services, reason: reason)
            } else if state.services.isEmpty {
                // An empty namespace is a dead end unless it says where to go
                // next. A fresh install lands on `default`, which on most
                // clusters holds nothing, so this was the first screen many
                // people saw.
                EmptyPane(icon: "network", title: "No Services",
                           message: state.allNamespaces
                               ? "Nothing in any namespace. Pick a different resource type in the sidebar."
                               : "Nothing here in \(state.selectedNamespace?.name ?? "this namespace"). Pick another namespace from the menu above, or a different resource type in the sidebar.")
            } else if state.filteredServices.isEmpty {
                EmptyPane(icon: "magnifyingglass", title: "No matches",
                           message: "No results for “\(state.serviceSearch)”. The filter matches anywhere in the name.")
            }
        }
        .onChange(of: state.selectedService?.id) { _, _ in
            // Keyed on id, not the whole value. Polling and the watch stream
            // rewrite the selected object in place as its status changes, and
            // reacting to that as if the user had clicked a different row reran
            // selection — which clears the log pane and refetches events out from
            // under someone who is reading them.
            guard let svc = state.selectedService else { return }
            Task { await state.selectService(svc) }
        }
        }
        .vnextListPane()
    }
}

struct ServiceRow: View {
    let service: K8sService
    /// Across all namespaces two rows can share a name ("app-config" in
    /// staging and in prod); the namespace is what tells them apart.
    var showNamespace = false

    var body: some View {
        // A headless service has no address of its own.
        let address = service.clusterIP == "None" ? "—" : service.clusterIP
        let ports = service.ports.map { String($0.port) }.joined(separator: ", ")
        let words = [service.name, showNamespace ? service.namespace : "", service.type,
                     address == "—" ? "no cluster IP" : address, ports.isEmpty ? "no ports" : "ports \(ports)",
                     "age \(service.age)"]
        ListRow(name: service.name, age: service.age, namespace: showNamespace ? service.namespace : nil,
                columnsWidth: ListMetrics.services,
                spoken: words.filter { !$0.isEmpty }.joined(separator: ", ")) {
            RowText(part: "type", text: service.type, width: ListMetrics.serviceType, mayCutFrom: 13)
            RowText(part: "ip", text: address, mono: true, cut: .middle, width: ListMetrics.clusterIP, mayCutFrom: 16)
            RowText(part: "ports", text: ports, mono: true, width: ListMetrics.ports, mayCutFrom: 15)
        }
    }
}
