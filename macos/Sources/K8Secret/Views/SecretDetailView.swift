import SwiftUI

struct SecretDetailView: View {
    @Environment(AppState.self) private var state
    @State private var tab = DetailTab.overview

    private var stagedNote: String? {
        let staged = state.modifications.count + state.additions.count + state.deletions.count
        guard staged > 0 else { return nil }
        return "includes \(staged) staged \(staged == 1 ? "change" : "changes") not yet saved to the cluster"
    }

    var body: some View {
        @Bindable var state = state

        Group {
            if state.selectedSecret == nil {
                // Only prompt for a selection when one is possible. With an empty
                // list this sat beside "No Secrets" telling the user to choose
                // from nothing — two placeholders contradicting each other.
                if !state.secrets.isEmpty {
                    NothingSelected(type: .secrets)
                } else {
                    Color.clear
                }
            } else if state.loadingData || (!state.secretIsLoaded && state.secretLoadError == nil) {
                LoadingKeys(what: state.selectedSecret?.name ?? "the secret")
            } else if let error = state.secretLoadError {
                ContentUnavailableView {
                    Label("Could not load", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("\(state.selectedSecret?.name ?? "This secret") was not read. \(error)")
                } actions: {
                    Button("Try again") {
                        Task { await state.unlockSecrets() }
                    }
                    .buttonStyle(Theme.PrimaryPill())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.isLocked {
                lockedView
            } else {
                detailContent
            }
        }
        // Any interaction with the window counts as activity and pushes the
        // auto-lock back out.
        .onHover { _ in state.noteUserActivity() }
        .sheet(item: $state.editingKey) { kv in
            EditSheet(
                key: kv.key,
                initialValue: currentValue(for: kv.key),
                isNew: false
            ) { value in
                state.stageEdit(key: kv.key, value: value)
            }
                .tooltipHost()
        }
        .sheet(isPresented: $state.isAddingKey) {
            AddKeySheet { key, value in
                state.stageAdd(key: key, value: value)
            }
                .tooltipHost()
        }
    }

    private var lockedView: some View {
        ContentUnavailableView {
            Label("Values hidden", systemImage: "lock.fill")
        } description: {
            Text("\(state.selectedSecret?.name ?? "This secret") was cleared from memory after \(Int(AppState.autoLockInterval / 60)) minutes of inactivity.")
        } actions: {
            Button("Show values") {
                Task { await state.unlockSecrets() }
            }
            .buttonStyle(Theme.PrimaryPill())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func currentValue(for key: String) -> String {
        if let mod = state.modifications[key] { return mod }
        if let add = state.additions[key] { return add }
        return state.secretData.first(where: { $0.key == key })?.value ?? ""
    }

    enum DetailTab: String, CaseIterable { case overview = "Overview", yaml = "YAML" }

    private var detailContent: some View {
        @Bindable var state = state

        return VStack(spacing: 0) {
            DetailHeader(type: "secrets", namespace: state.selectedSecret?.namespace,
                         name: state.selectedSecret?.name ?? "") {
                // The prototype's meta line: keys · type · age · rv.
                Text(metaLine)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.text3)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .tip(metaLine)
            } actions: {}
            .padding(.bottom, 6)

            UnderlineTabBar(tabs: DetailTab.allCases.map { ($0, $0.rawValue) }, selection: $tab)
                .padding(.bottom, 2)

            if tab == .yaml, let secret = state.selectedSecret {
                ResourceYAMLView(type: .secrets, namespace: secret.namespace, name: secret.name,
                                 onEdit: { state.showYAMLEditor = true })
            } else {
            if state.secretConflicts {
                NoticeBar(icon: "arrow.triangle.branch", color: Theme.warn,
                          text: "Someone else changed this secret after you opened it, so nothing of yours was applied.") {
                    Button("Load the latest and keep mine") { Task { await state.loadLatestKeepingMine() } }
                        .buttonStyle(Theme.PrimaryPill())
                }
            }
            if let secret = state.selectedSecret {
                OldValuesBar(kind: .secrets, namespace: secret.namespace, name: secret.name)
            }
            // Change summary bar
            if state.hasChanges {
                changeSummaryBar
            }

            // KV search bar — always visible; at narrow widths the actions
            // drop to their own row instead of crushing the field.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    kvSearchField
                    kvActions()
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { kvSearchField }
                    HStack(spacing: 8) { kvActions() }
                }
                // The narrowest pane has no room for the longest labels.
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { kvSearchField }
                    HStack(spacing: 8) { kvActions(short: true) }
                }
            }
            .padding(.horizontal, DetailMetrics.edge)
            .padding(.vertical, 8)
            .background(Theme.inset)
            .overlay(alignment: .bottom) { Divider().overlay(Theme.line) }

            // KV list
            SteadyScroll {
                LazyVStack(spacing: 1) {
                    ForEach(state.displayedKVs) { kv in
                        KVRow(kv: kv)
                    }
                    if let secret = state.selectedSecret, !state.displayedKVs.isEmpty, state.kvSearch.isEmpty {
                        UsedBySection(kind: .secrets, namespace: secret.namespace, name: secret.name)
                    }
                }
                .padding(.horizontal, DetailMetrics.edge)
                .padding(.bottom, DetailMetrics.edge)
            }
            .overlay {
                if state.secretData.isEmpty && state.additions.isEmpty {
                    ContentUnavailableView {
                        Label("Empty Secret", systemImage: "tray")
                    } description: {
                        Text("This secret has no data. Add a key to get started.")
                    }
                } else if !state.kvSearch.isEmpty && state.displayedKVs.isEmpty {
                    ContentUnavailableView.search(text: state.kvSearch)
                }
            }
            }
        }
        .tabOnRequest(.secrets, state.selectedSecret?.id) { yaml in tab = yaml ? .yaml : .overview }
        .kubectlLine(.secrets, state.selectedSecret?.namespace ?? "", state.selectedSecret?.name ?? "", tab == .yaml ? .yaml : .overview)
        .navigationTitle(state.selectedSecret?.name ?? "")
        .sheet(isPresented: $state.secretExportOpen) {
            EnvExportSheet(
                title: state.selectedSecret?.name ?? "secret",
                pairs: state.secretExportPairs,
                covered: true,
                stagedNote: stagedNote,
                leftOut: state.secretExportLeftOut
            )
                .tooltipHost()
        }
        .sheet(isPresented: $state.showBulkImport) {
            BulkImportSheet()
                .tooltipHost()
        }
    }

    @ViewBuilder
    private var kvSearchField: some View {
        @Bindable var state = state
        Image(systemName: "magnifyingglass")
            .foregroundStyle(Theme.text2)
        TextField("Search keys and values", text: $state.kvSearch)
            .textFieldStyle(.plain)
            .font(.system(size: 13.5, design: .monospaced))
            .onExitCommand { state.kvSearch = "" }   // Esc clears, as in list filters
        if !state.kvSearch.isEmpty {
            Button {
                state.kvSearch = ""
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Theme.text2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear search")

            Text(verbatim: "\(state.displayedKVs.count) result\(state.displayedKVs.count == 1 ? "" : "s")")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func kvActions(short: Bool = false) -> some View {
        // Whole-secret actions, in the pane they act on — the titlebar
        // belongs to scope and search alone. Add Key lives here rather than
        // floating over the last row, where it hid that row's actions.
        Button { state.isAddingKey = true } label: {
            Label(short ? "Add" : "Add Key", systemImage: "plus")
        }
        .buttonStyle(Theme.SoftPill())
        .keyboardShortcut("n", modifiers: [.command, .option])
        .tip("Add a key (⌥⌘N)")
        Button { state.showBulkImport = true } label: {
            Label("Import", systemImage: "square.and.arrow.down")
        }
        .buttonStyle(Theme.SoftPill())
        .tip("Paste keys from a .env or JSON file to stage them")
        Button { state.secretExportOpen = true } label: {
            Label(short ? "Export" : "Export .env", systemImage: "square.and.arrow.up")
        }
        .buttonStyle(Theme.SoftPill())
        .disabled(state.secretData.isEmpty && state.additions.isEmpty)
        .tip("Export every key as a .env file")
    }

    private var metaLine: String {
        var bits: [String] = []
        bits.append("\(state.secretData.count) key\(state.secretData.count == 1 ? "" : "s")")
        if let sec = state.selectedSecret {
            bits.append(sec.type)
            bits.append("created \(sec.age) ago")
        }
        if let rv = state.secretResourceVersion {
            bits.append("rv \(rv)")
        }
        return bits.joined(separator: " · ")
    }

    private var changeSummaryBar: some View {
        ViewThatFits(in: .horizontal) {
            changeBarRow(stacked: false, counts: true)
            changeBarRow(stacked: false, counts: false)
            changeBarRow(stacked: true, counts: false)
        }
    }

    @ViewBuilder
    private func changeBarRow(stacked: Bool, counts: Bool) -> some View {
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) { changeStatus(counts: counts) }
                    HStack(spacing: 10) {
                        Spacer()
                        changeActions
                    }
                }
            } else {
                HStack(spacing: 16) {
                    changeStatus(counts: counts)
                    Spacer()
                    changeActions
                }
            }
        }
        .padding(.horizontal, DetailMetrics.edge)
        .padding(.vertical, 10)
        .background(Theme.warn.opacity(0.06))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    @ViewBuilder
    private func changeStatus(counts: Bool) -> some View {
        Image(systemName: "pencil.circle.fill")
            .foregroundStyle(Theme.warn)

        Text(verbatim: "\(state.changeCount) unsaved change\(state.changeCount == 1 ? "" : "s")")
            .font(.system(size: 13, weight: .medium, design: .default))
            .fixedSize()
            .tip(changesInWords)

        if counts { changeBadges }
    }

    /// What the badges say, for when there is no room for them.
    private var changesInWords: String {
        [(state.modifications.count, "changed"), (state.additions.count, "new"), (state.deletions.count, "deleted")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }

    @ViewBuilder
    private var changeBadges: some View {
        if !state.modifications.isEmpty {
            badge("~\(state.modifications.count)", color: Theme.warn)
        }
        if !state.additions.isEmpty {
            badge("+\(state.additions.count)", color: Theme.ok)
        }
        if !state.deletions.isEmpty {
            badge("-\(state.deletions.count)", color: Theme.bad)
        }
    }

    @ViewBuilder
    private var changeActions: some View {
        Button("Discard…") {
            state.requestDiscardChanges()
        }
        .buttonStyle(Theme.SoftPill())
        .fixedSize()

        Button {
            state.requestSaveChanges()
        } label: {
            if state.saving {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.small)
                    Text("Applying…")
                }
            } else {
                Text("Apply…")
            }
        }
        .buttonStyle(Theme.PrimaryPill())
        .controlSize(.small)
        .fixedSize()
        .disabled(state.saving || state.secretConflicts || state.clusterUnreachable)
        .motion(Motion.stateChange, value: state.saving)
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .fixedSize()
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.badge(color), in: RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - KV Row

struct KVRow: View {
    @Environment(AppState.self) private var state
    let kv: DisplayKV

    @State private var showCopied = false

    /// Values start hidden. Reveal is per-row and resets whenever the row is
    /// rebuilt (different secret, namespace or context).
    @State private var isRevealed = false
    /// What is left of `revealDuration`, shown beside the value.
    @State private var secondsLeft = 0
    @State private var showsAll = false

    /// A revealed value hides itself again after this long, so a value left
    /// open doesn't stay on screen for the next screen share.
    static let revealDuration: Duration = .seconds(30)

    /// What stands in for a covered value: the same twelve dots for every
    /// value, so neither a character of it nor its length shows. Only an empty
    /// value says so, because dots would claim there is one.
    nonisolated static func mask(_ value: String) -> String {
        value.isEmpty ? "(empty)" : "••••••••••••"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            columns
            // Under its key with the row's whole width: beside it there is
            // room for a dozen letters in a narrow pane.
            if isRevealed, !kv.isBinary {
                RevealedValue(value: kv.value, isDeleted: kv.status == .deleted, secondsLeft: secondsLeft, showsAll: $showsAll)
                    .rowPart("revealed \(kv.key)")
                    .contentShape(Rectangle())
                    // Only the eye button reveals. A click on a masked value
                    // does nothing, since the editor would show it in plain
                    // text; once it is revealed, a click opens the editor (so
                    // does the pencil button).
                    .onTapGesture {
                        if kv.status != .deleted { state.editingKey = K8sKeyValue(id: kv.key, key: kv.key, value: kv.value) }
                    }
            }
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    private var columns: some View {
        KVColumns {
            HStack(spacing: 8) {
                // One width for all, so a changed key does not start further
                // right than the others.
                statusIcon.frame(width: 16)

                Text(verbatim: kv.key)
                    .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(keyColor)
                    .resourceName(kv.key, lines: 1)
                    .rowPart("key \(kv.key)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            value

            actions
        }
    }

    /// Masked until explicitly revealed, so screen shares, screenshots and
    /// shoulder-surfing don't leak every secret in the namespace just because
    /// someone opened the app.
    private var value: some View {
        HStack(spacing: 0) {
                if kv.isBinary {
                    // Not `kv.value`: its description names the size.
                    ViewThatFits(in: .horizontal) {
                        ForEach(["Binary value · locked, can't be edited here", "Binary value · locked", "Binary"], id: \.self) {
                            Label($0, systemImage: "lock.fill").fixedSize()
                        }
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text3)
                    .strikethrough(kv.status == .deleted)
                    .tip("Binary value, locked: it can't be edited here")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Binary value, locked: it can't be edited here")
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if isRevealed {
                    Color.clear.frame(height: 0)
                } else {
                    // Twelve dots, or four where a narrow row has no room for
                    // them: that depends on the window, never on the value.
                    ViewThatFits(in: .horizontal) {
                        Text(Self.mask(kv.value)).fixedSize().rowPart("dots \(kv.key)")
                        Text(kv.value.isEmpty ? "–" : "••••").fixedSize().rowPart("dots \(kv.key)")
                    }
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Theme.text2)
                        .strikethrough(kv.status == .deleted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Value hidden for \(kv.key)")
                }
            }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: isRevealed) {
            showsAll = false
            guard isRevealed else { return }
            for left in stride(from: Int(Self.revealDuration.components.seconds), to: 0, by: -1) {
                secondsLeft = left
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            isRevealed = false
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch kv.status {
        case .modified:
            Image(systemName: "pencil.circle.fill")
                .foregroundStyle(Theme.warn)
                .font(.system(size: 15))
        case .added:
            Image(systemName: "plus.circle.fill")
                .foregroundStyle(Theme.ok)
                .font(.system(size: 15))
        case .deleted:
            Image(systemName: "minus.circle.fill")
                .foregroundStyle(Theme.bad)
                .font(.system(size: 15))
        case .none:
            Image(systemName: "key.fill")
                .foregroundStyle(Theme.text2)
                .font(.system(size: 13))
        }
    }

    private var keyColor: Color {
        switch kv.status {
        case .modified: return Theme.warn
        case .added: return Theme.ok
        case .deleted: return Theme.bad
        case .none: return Theme.text
        }
    }

    /// Always in the same four places at the right, "undo" to the left of them:
    /// what a row cannot do leaves its place empty, so nothing moves.
    private var actions: some View {
        HStack(spacing: 0) {
            if kv.status != .none {
                icon("arrow.uturn.backward", kv.status == .deleted ? "Undo delete" : "Undo change") { state.undoChange(key: kv.key) }
            }
            // Nothing to reveal, copy or edit in a binary value: what is held
            // here is a description of it.
            if !kv.isBinary {
                icon(isRevealed ? "eye.slash" : "eye", isRevealed ? "Hide value" : "Reveal value",
                     tip: isRevealed ? "Hide value" : "Reveal value (hides again after 30 s)") { isRevealed.toggle() }
                icon(showCopied ? "checkmark" : "doc.on.doc", "Copy value", color: showCopied ? Theme.ok : Theme.text2,
                     tip: "Copy value (hidden from clipboard history, cleared after \(Int(SecretPasteboard.clearAfter))s)") {
                    SecretPasteboard.copySecret(kv.value)
                    showCopied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { showCopied = false }
                }
                .disabled(kv.status == .deleted)
            }
            if kv.status == .deleted {
                Color.clear.frame(width: 56, height: 1)
            } else {
                if !kv.isBinary {
                    icon("pencil", "Edit value") { state.editingKey = K8sKeyValue(id: kv.key, key: kv.key, value: kv.value) }
                }
                icon("trash", "Delete key") { state.stageDelete(key: kv.key) }
            }
        }
    }

    private func icon(_ name: String, _ label: String, color: Color = Theme.text2, tip: String? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name) }
            .buttonStyle(IconButtonStyle(color: color))
            .frame(width: 28)
            .rowPart("\(label) \(kv.key)")
            .tip(tip ?? label)
            .accessibilityLabel("\(label) for \(kv.key)")
    }
}

/// A secret held up to the light: dark ink on white, so that nobody overlooks
/// that it is open, with the seconds until it closes by itself.
struct RevealedValue: View {
    let value: String
    var isDeleted = false
    let secondsLeft: Int
    @Binding var showsAll: Bool
    /// Longer than this the value starts out shortened.
    static let long = 160
    /// A text field of a megabyte would stop the window; the editor has it all.
    static let most = 20_000
    private static let ink = Color(red: 27 / 255, green: 20 / 255, blue: 54 / 255)
    private static let faint = Color(red: 84 / 255, green: 78 / 255, blue: 112 / 255)
    private static let light = RadialGradient(colors: [.white, Color(red: 233 / 255, green: 239 / 255, blue: 250 / 255)],
                                              center: .leading, startRadius: 40, endRadius: 420)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: value.isEmpty ? "(empty)" : showsAll ? String(value.prefix(Self.most)) : value)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(isDeleted ? Self.faint : Self.ink)
                    .strikethrough(isDeleted)
                    .lineLimit(showsAll ? nil : 2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: "\(secondsLeft) s")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Self.faint)
                    .fixedSize()
                    .tip("Covered again in \(secondsLeft) seconds")
            }
            if value.count > Self.long, !showsAll {
                Button("Show all \(value.count) characters") { showsAll = true }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Self.ink)
                    .underline()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Self.light, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .shadow(color: .white.opacity(0.25), radius: 10)
        .environment(\.colorScheme, .light)
    }
}

/// A key's row: the key has 40 % of it, so the values of all rows start at one
/// line; the icons take what they need at the right, the value has the rest.
struct KVColumns: Layout {
    static let gap: CGFloat = 7

    private func widths(_ width: CGFloat, _ parts: Subviews) -> [CGFloat] {
        let actions = parts[2].sizeThatFits(.unspecified).width
        let key = max(0, width * 0.4)
        return [key, max(0, width - key - actions - 2 * Self.gap), actions]
    }

    private func full(_ proposal: ProposedViewSize) -> CGFloat {
        guard let width = proposal.width, width.isFinite else { return 480 }
        return max(0, width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = full(proposal)
        let height = zip(subviews, widths(width, subviews)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (part, width) in zip(subviews, widths(bounds.width, subviews)) {
            part.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: nil))
            x += width + Self.gap
        }
    }
}

// MARK: - Edit Sheet

struct EditSheet: View {
    @Environment(AppState.self) private var state
    let key: String
    let initialValue: String
    let isNew: Bool
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var value: String = ""
    @FocusState private var isFocused: Bool
    @State private var confirmingDiscard = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "pencil.circle.fill")
                    .foregroundStyle(Theme.warn)
                Text("Edit Value").sheetTitle("Edit Value")
                Spacer()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Key")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.text2)
                Text(verbatim: key)
                    .font(.system(size: 13.5, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Value")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.text2)
                    Spacer()
                    Text(verbatim: "\(value.count) chars")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.text3)
                }
                TextEditor(text: $value)
                    .tracklessScrollBar()
                    .font(.system(size: 13.5, design: .monospaced))
                    .frame(minHeight: 60, idealHeight: 160)
                    .padding(4)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    .scrollContentBackground(.hidden)
                    .focused($isFocused)
            }

            HStack {
                if value != initialValue {
                    Text("Modified")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.warn)
                }
                Spacer()
                // Escape no longer throws a typed value away unasked.
                Button("Cancel") {
                    if value != initialValue { confirmingDiscard = true } else { dismiss() }
                }
                    .buttonStyle(Theme.SoftPill())
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(value)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(Theme.PrimaryPill())
                .disabled(value == initialValue)
            }
        }
        .sheetFrame(width: 580)
        .onAppear {
            value = initialValue
            isFocused = true
        }
        .alert("Discard your edit to \(key)?", isPresented: $confirmingDiscard) {
            Button("Keep Editing", role: .cancel) {}
            Button("Discard", role: .destructive) { dismiss() }
        } message: {
            Text("The new value hasn't been staged.")
        }
    }
}

// MARK: - Add Key Sheet

struct AddKeySheet: View {
    let onAdd: (String, String) -> Void

    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var value = ""
    @FocusState private var keyFieldFocused: Bool
    @FocusState private var valueFieldFocused: Bool
    @State private var confirmingDiscard = false

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespaces) }
    private var isDuplicate: Bool { !trimmedKey.isEmpty && state.keyExists(trimmedKey) }
    private var canAdd: Bool { !trimmedKey.isEmpty && !isDuplicate }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(Theme.ok)
                Text("Add Key").sheetTitle("Add Key")
                Spacer()
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Key")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.text2)
                    Spacer()
                    if isDuplicate {
                        Label("Key already exists", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.bad)
                    }
                }
                TextField("e.g. DATABASE_URL, API_KEY", text: $key)
                    .font(.system(size: 13.5, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .focused($keyFieldFocused)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(isDuplicate ? Theme.bad.opacity(0.5) : Color.clear, lineWidth: 1)
                    )
                    .onSubmit { valueFieldFocused = true }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Value")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.text2)
                    Spacer()
                    if !value.isEmpty {
                        Text(verbatim: "\(value.count) chars")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.text3)
                    }
                }
                TextEditor(text: $value)
                    .tracklessScrollBar()
                    .font(.system(size: 13.5, design: .monospaced))
                    .frame(minHeight: 60, idealHeight: 140)
                    .padding(4)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    .scrollContentBackground(.hidden)
                    .focused($valueFieldFocused)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    if !key.isEmpty || !value.isEmpty { confirmingDiscard = true } else { dismiss() }
                }
                    .buttonStyle(Theme.SoftPill())
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    onAdd(trimmedKey, value)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(Theme.PrimaryPill())
                .disabled(!canAdd)
            }
        }
        .sheetFrame(width: 580)
        .onAppear { keyFieldFocused = true }
        .alert("Discard this new key?", isPresented: $confirmingDiscard) {
            Button("Keep Editing", role: .cancel) {}
            Button("Discard", role: .destructive) { dismiss() }
        } message: {
            Text("It hasn't been staged.")
        }
    }
}
