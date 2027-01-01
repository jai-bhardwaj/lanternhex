import SwiftUI

struct SecretsListView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state

        Group {
            if state.selectedNamespace == nil && !state.allNamespaces {
                ContentUnavailableView {
                    Label("Select a Namespace", systemImage: "square.stack.3d.up").foregroundStyle(Theme.text)
                } description: {
                    Text("Choose a namespace from the Namespace pill in the toolbar to see its secrets.").foregroundStyle(Theme.text2)
                }
            } else if state.loadingSecrets && state.secrets.isEmpty {
                LoadingPane(type: .secrets)
            } else {
                secretsList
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

    private var secretsList: some View {
        @Bindable var state = state

        return VStack(spacing: 0) {
        PaneHeader(
            title: "Secrets",
            subtitle: state.listSubtitle(for: .secrets),
            changeScope: { state.namespaceMenuOpen = true })
        FilterField(prompt: "Filter secrets…", text: $state.secretSearch)
        ResourceRows(items: state.filteredSecrets, selection: $state.selectedSecret, star: .secret,
                     namespace: \.namespace, name: \.name) { secret, showsNamespace in
            SecretRow(secret: secret, showNamespace: showsNamespace)
        }
        .overlay {
            if let reason = state.listFailure(for: .secrets) {
                UnreadableListPane(type: .secrets, reason: reason)
            } else if state.secrets.isEmpty {
                EmptyPane(icon: "lock.slash", title: "No Secrets",
                           message: state.allNamespaces
                               ? "Nothing in any namespace. Pick a different resource type in the sidebar."
                               : "Nothing here in \(state.selectedNamespace?.name ?? "this namespace"). Pick another namespace from the menu above, or a different resource type in the sidebar.")
            } else if state.filteredSecrets.isEmpty {
                EmptyPane(icon: "magnifyingglass", title: "No matches",
                           message: "No results for “\(state.secretSearch)”. The filter matches anywhere in the name.")
            }
        }
        .onChange(of: state.selectedSecret?.id) { _, _ in
            // Keyed on id, not the whole value. Polling and the watch stream
            // rewrite the selected object in place as its status changes, and
            // reacting to that as if the user had clicked a different row reran
            // selection — which clears the log pane and refetches events out from
            // under someone who is reading them.
            guard let secret = state.selectedSecret else { return }
            Task { await state.selectSecret(secret) }
        }
        }
        .vnextListPane()
    }
}

struct SecretRow: View {
    let secret: K8sSecret
    /// Across all namespaces two rows can share a name ("app-config" in
    /// staging and in prod); the namespace is what tells them apart.
    var showNamespace = false

    /// The type belongs in the detail pane, not repeated down the list.
    var body: some View {
        KeyCountRow(name: secret.name, namespace: showNamespace ? secret.namespace : nil,
                    keys: secret.keyCount, age: secret.age)
    }
}
