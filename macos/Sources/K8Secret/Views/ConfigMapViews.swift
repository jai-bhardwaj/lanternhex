import SwiftUI

// MARK: - List

struct ConfigMapsListView: View {
    @Environment(AppState.self) private var state
    @State private var creatingNew = false
    @State private var newName = ""

    var body: some View {
        @Bindable var state = state
        VStack(spacing: 0) {
        PaneHeader(
            title: "ConfigMaps",
            subtitle: state.listSubtitle(for: .configmaps),
            changeScope: { state.namespaceMenuOpen = true }) {
            // The prototype's "+ New" — only when a namespace is scoped.
            if !state.allNamespaces, state.selectedNamespace != nil, state.listFailure(for: .configmaps) == nil {
                Button("+ New") { creatingNew = true }
                    .buttonStyle(Theme.SoftPill())
                    .tip("Create an empty configmap in this namespace")
            }
        }
        FilterField(prompt: "Filter configmaps…", text: $state.configMapSearch)
        ResourceRows(items: state.filteredConfigMaps, selection: $state.selectedConfigMap, star: .configmap,
                     namespace: \.namespace, name: \.name) { cm, showsNamespace in
            KeyCountRow(name: cm.name, namespace: showsNamespace ? cm.namespace : nil, keys: cm.dataCount, age: cm.age)
        }
        .overlay {
            if state.isInitialLoad {
                LoadingList(what: "configmaps").background(Theme.panel)
            } else if let reason = state.listFailure(for: .configmaps) {
                UnreadableListPane(type: .configmaps, reason: reason)
            } else if state.configMaps.isEmpty {
                EmptyPane(icon: "slider.horizontal.3", title: "No ConfigMaps",
                          message: state.allNamespaces ? "No configmaps in any namespace." : "No configmaps in this namespace.")
            } else if state.filteredConfigMaps.isEmpty {
                EmptyPane(icon: "magnifyingglass", title: "No matches",
                          message: "No results for “\(state.configMapSearch)”.")
            }
        }
        .onChange(of: state.selectedConfigMap?.id) { _, _ in
            guard let cm = state.selectedConfigMap else { return }
            Task { await state.selectConfigMap(cm) }
        }
        }
        .vnextListPane()
        .motion(Motion.listChange, value: state.configMaps)
        .sheet(isPresented: $creatingNew) { newConfigMapSheet.tooltipHost() }
    }

    // MARK: New configmap

    @State private var creating = false

    /// Kubernetes names are DNS-1123 subdomains: lower-case letters, digits,
    /// "-" and ".", starting and ending with a letter or digit, at most 253.
    /// Checked here so a typo is caught before the round trip, not after.
    static func isValidName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 253,
              let first = name.first, let last = name.last,
              first.isLetter || first.isNumber, last.isLetter || last.isNumber else { return false }
        return name.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "-" || $0 == "." }
    }

    private var trimmedNewName: String { newName.trimmingCharacters(in: .whitespaces) }
    private var newNameTaken: Bool {
        state.configMaps.contains { $0.name == trimmedNewName && $0.namespace == state.selectedNamespace?.name }
    }
    private var canCreate: Bool {
        Self.isValidName(trimmedNewName) && !newNameTaken && !creating
    }

    private var newConfigMapSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New ConfigMap in \(state.selectedNamespace?.name ?? "—")")
                .sheetTitle("New ConfigMap in \(state.selectedNamespace?.name ?? "—")")
            TextField("name", text: $newName)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13.5, design: .monospaced))
                .onSubmit { create() }
            Text(newNameTaken ? "A configmap with this name already exists here."
                 : (trimmedNewName.isEmpty || Self.isValidName(trimmedNewName)
                    ? "Created empty; add keys from its detail pane."
                    : "Use lower-case letters, digits, “-” and “.”, starting and ending with a letter or digit."))
                .font(.system(size: 12))
                .foregroundStyle(newNameTaken || !(trimmedNewName.isEmpty || Self.isValidName(trimmedNewName))
                                 ? Theme.bad : Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { creatingNew = false }
                    .buttonStyle(Theme.SoftPill())
                    .keyboardShortcut(.cancelAction)
                Button("Create") { create() }
                    .buttonStyle(Theme.PrimaryPill())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCreate)
            }
        }
        .sheetFrame(width: 460, padding: 20)
    }

    private func create() {
        guard canCreate else { return }
        let name = trimmedNewName
        creating = true
        Task {
            // The sheet stays open, with the name, if the API refuses it.
            if await state.createConfigMap(named: name) {
                newName = ""
                creatingNew = false
            }
            creating = false
        }
    }
}

// MARK: - Detail

/// The secret editor's sibling with masking off: ConfigMaps aren't sensitive,
/// so values show in full — but the same editor, the same confirm-before-write,
/// and the same .env round-trip apply.
struct ConfigMapDetailView: View {
    @Environment(AppState.self) private var state
    @State private var editingKey: K8sKeyValue?
    @State private var editValue = ""
    @State private var showExport = false
    @State private var addingKey = false
    @State private var newKey = ""
    @State private var newValue = ""

    enum DetailTab: String, CaseIterable { case overview = "Overview", yaml = "YAML" }
    @State private var tab = DetailTab.overview

    var body: some View {
        if let cm = state.selectedConfigMap {
            VStack(alignment: .leading, spacing: 0) {
                header(cm)
                UnderlineTabBar(tabs: DetailTab.allCases.map { ($0, $0.rawValue) }, selection: $tab)
                if tab == .yaml {
                    ResourceYAMLView(type: .configmaps, namespace: cm.namespace, name: cm.name)
                } else if state.loadingConfigMapData && state.configMapData.isEmpty {
                    LoadingKeys(what: cm.name)
                } else if state.configMapData.isEmpty, let error = state.configMapLoadError {
                    ContentUnavailableView {
                        Label("Could not load", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.text)
                    } description: {
                        Text("\(cm.name) was not read. \(error)").foregroundStyle(Theme.text2)
                    } actions: {
                        Button("Try again") { Task { await state.loadConfigMapData() } }
                            .buttonStyle(Theme.PrimaryPill())
                    }
                } else if state.configMapData.isEmpty {
                    ContentUnavailableView {
                        Label("Empty ConfigMap", systemImage: "slider.horizontal.3").foregroundStyle(Theme.text)
                    } description: { Text("No keys yet.").foregroundStyle(Theme.text2) }
                } else {
                    OldValuesBar(kind: .configmaps, namespace: cm.namespace, name: cm.name)
                    SteadyScroll {
                        LazyVStack(spacing: 1) {
                            ForEach(state.configMapData) { row(cm, $0) }
                            UsedBySection(kind: .configmaps, namespace: cm.namespace, name: cm.name)
                        }
                        .padding(.horizontal, DetailMetrics.edge)
                        .padding(.bottom, DetailMetrics.edge)
                    }
                }
            }
            .tabOnRequest(.configmaps, cm.id) { yaml in tab = yaml ? .yaml : .overview }
            .kubectlLine(.configmaps, cm.namespace, cm.name, tab == .yaml ? .yaml : .overview)
            .navigationTitle(cm.name)
            .sheet(item: $editingKey) { kv in
                editSheet(cm, kv)
                    .tooltipHost()
            }
            .sheet(isPresented: $addingKey) {
                addKeySheet(cm)
                    .tooltipHost()
            }
            .sheet(isPresented: $showExport) {
                EnvExportSheet(
                    title: cm.name,
                    pairs: state.configMapData.map { ($0.key, $0.value) },
                    covered: false,
                    stagedNote: nil
                )
                    .tooltipHost()
            }
        } else {
            NothingSelected(type: .configmaps)
        }
    }

    private var notLoaded: Bool { state.configMapData.isEmpty && state.configMapLoadError != nil }
    private var keyCount: String {
        let n = state.configMapData.count
        return notLoaded ? "not loaded" : "\(n) key\(n == 1 ? "" : "s")"
    }

    private func header(_ cm: K8sConfigMap) -> some View {
        DetailHeader(type: "configmaps", namespace: cm.namespace, name: cm.name) {
            Text("\(keyCount) · ConfigMap · created \(cm.age) ago")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.text3)
                .lineLimit(1)
        } actions: {
            // Same labels, icons and shortcut as the secret pane's actions.
            Button { addingKey = true } label: { Label("Add Key", systemImage: "plus") }
                .buttonStyle(Theme.SoftPill())
                .keyboardShortcut("n", modifiers: [.command, .option])
                .tip("Add a key (⌥⌘N)")
                .disabled(notLoaded)
            Button { showExport = true } label: { Label("Export .env", systemImage: "square.and.arrow.up") }
                .buttonStyle(Theme.SoftPill())
                .tip("Export every key as a .env file")
                .disabled(state.configMapData.isEmpty)
        }
        .padding(.bottom, 6)
    }

    private var keyExists: Bool {
        let key = newKey.trimmingCharacters(in: .whitespaces)
        return !key.isEmpty && state.configMapData.contains { $0.key == key }
    }

    private func addKeySheet(_ cm: K8sConfigMap) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add key to \(cm.name)").sheetTitle("Add key to \(cm.name)")
            TextField("KEY_NAME", text: $newKey)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13.5, design: .monospaced))
            TextField("value", text: $newValue)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13.5, design: .monospaced))
            // Add writes straight to the cluster, so a key that already
            // exists would be overwritten without a word. Say so and stop;
            // the pencil on that row is the way to change it.
            if keyExists {
                Text("\(newKey.trimmingCharacters(in: .whitespaces)) already exists. Edit it from its row instead.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.bad)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { addingKey = false }
                    .buttonStyle(Theme.SoftPill())
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    let key = newKey.trimmingCharacters(in: .whitespaces)
                    guard !key.isEmpty else { return }
                    Task {
                        // Cleared and closed only once the key is saved: a
                        // refused write used to throw away what was typed.
                        if await state.saveConfigMapKey(namespace: cm.namespace, name: cm.name,
                                                        key: key, value: newValue) {
                            newKey = ""; newValue = ""
                            addingKey = false
                        }
                    }
                }
                .buttonStyle(Theme.PrimaryPill())
                .keyboardShortcut(.defaultAction)
                .disabled(newKey.trimmingCharacters(in: .whitespaces).isEmpty || keyExists)
            }
        }
        .sheetFrame(width: 460, padding: 20)
    }

    /// The row of the Secret screen: one height for every key, and a line under
    /// each of them that ends where the row ends.
    private func row(_ cm: K8sConfigMap, _ kv: K8sKeyValue) -> some View {
        KVColumns {
            Text(verbatim: kv.key)
                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.text)
                .resourceName(kv.key, lines: 1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(kv.value)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
                .truncationMode(.tail)
                .tip(kv.value)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                icon("doc.on.doc", "Copy value of \(kv.key)") {
                    SecretPasteboard.copyPlain(kv.value)
                    state.showToast("\(kv.key) copied")
                }
                icon("pencil", "Edit \(kv.key)") {
                    editValue = kv.value
                    editingKey = kv
                }
                icon("trash", "Delete \(kv.key)") { deleteKey(cm, kv) }
            }
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1).rowPart("line \(kv.key)") }
        .background { Color.clear.rowPart("row \(kv.key)") }
    }

    private func icon(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name) }
            .buttonStyle(IconButtonStyle(color: Theme.text2))
            .frame(width: 28)
            .tip(label)
            .accessibilityLabel(label)
    }

    private func editSheet(_ cm: K8sConfigMap, _ kv: K8sKeyValue) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit \(kv.key)").sheetTitle("Edit \(kv.key)")
            TextEditor(text: $editValue)
                .tracklessScrollBar()
                .font(.system(size: 13.5, design: .monospaced))
                .frame(minHeight: 60, idealHeight: 160)
                .padding(4)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                .scrollContentBackground(.hidden)
            HStack {
                Spacer()
                Button("Cancel") { editingKey = nil }
                    .buttonStyle(Theme.SoftPill())
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    let newValue = editValue
                    editingKey = nil
                    // Declining the confirmation, or a refused write, brings
                    // the editor back with the value typed — it used to be lost.
                    let reopen = { editValue = newValue; editingKey = kv }
                    state.confirm(
                        title: "Save \(kv.key)?",
                        message: "Writes the new value to \(cm.name) in \(cm.namespace). Pods read it on their next restart.",
                        confirmLabel: "Save",
                        destructive: false,
                        onCancel: reopen
                    ) { [state] in
                        if !(await state.saveConfigMapKey(
                            namespace: cm.namespace, name: cm.name, key: kv.key, value: newValue)) {
                            reopen()
                        }
                    }
                }
                .buttonStyle(Theme.PrimaryPill())
                .keyboardShortcut(.defaultAction)
                .disabled(editValue == kv.value)
            }
        }
        .sheetFrame(width: 460, padding: 20)
    }

    private func deleteKey(_ cm: K8sConfigMap, _ kv: K8sKeyValue) {
        state.confirm(
            title: "Delete \(kv.key)?",
            message: "Removes the key from \(cm.name) in \(cm.namespace). Pods keep their current value until restarted.",
            confirmLabel: "Delete key"
        ) { [state] in
            await state.removeConfigMapKey(namespace: cm.namespace, name: cm.name, key: kv.key)
        }
    }
}
