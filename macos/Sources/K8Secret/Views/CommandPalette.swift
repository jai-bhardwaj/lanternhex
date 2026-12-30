import SwiftUI

/// ⌘K: cluster, namespace, type, resource and what to do with it, in one line.
/// Typed as words ("shop checkout logs"), or step by step with Tab.
/// `ChainIndex` finds the rows; `AppState.run` does what they say.
struct CommandPaletteView: View {
    @Environment(AppState.self) private var state
    @Environment(\.clusterAccent) private var accent
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""
    @State private var links: [Chain.Link] = []
    @State private var index: ChainIndex?
    @State private var options: [Chain.Option] = []
    @State private var highlighted = 0
    @State private var reading = true
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            field
            Theme.line.frame(height: 1)
            if options.isEmpty {
                Text(verbatim: nothing)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .padding(24)
            } else {
                rows
            }
            Theme.line.frame(height: 1)
            footer
        }
        .frame(maxWidth: 600)
        .popGlass(radius: 18)
        .padding(.horizontal, 20)
        .background(KeyDownMonitor(handle: key))
        .onAppear(perform: open)
        .task {
            await state.loadSearch()
            guard !Task.isCancelled else { return }
            index = state.chainIndex()
            reading = false
            find(keeping: true)
        }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.escape) { state.paletteOpen = false; return .handled }
    }

    // MARK: The line at the top

    private var field: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(Theme.text3)
            ForEach(Array(links.enumerated()), id: \.offset) { i, link in
                Text(verbatim: link.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .tip(link.title)
                    .frame(maxWidth: 170)
                    .fixedSize(horizontal: links.count < 3, vertical: false)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.soft(accent), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .rowPart("step \(i)")
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Theme.text3)
            }
            TextField(prompt, text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($fieldFocused)
                .frame(minWidth: 120)
                .onSubmit(runHighlighted)
                .onChange(of: query) { _, _ in find() }
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
    }

    private var prompt: String {
        switch links.last {
        case nil: "Try “shop checkout logs”"
        case .cluster(let name): "What to open on \(name)"
        case .namespace: "A type, a name or both"
        case .kind(let kind): "Which \(kind.singular.lowercased())"
        case .thing: "What to do with it"
        case .scale: "How many replicas"
        }
    }

    private var nothing: String {
        if index == nil || reading, !query.isEmpty { return "Still reading the names in \(state.context)…" }
        if case .scale? = links.last { return "Type a number from \(Chain.replicas.lowerBound) to \(Chain.replicas.upperBound)." }
        return query.isEmpty ? "Nothing here." : "Nothing fits “\(query)”. Try fewer words, or only a part of the name."
    }

    // MARK: The rows

    private var rows: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(options.enumerated()), id: \.element.id) { i, option in
                        if !option.group.isEmpty, i == 0 || options[i - 1].group != option.group {
                            Text(verbatim: option.group)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.text2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .padding(.horizontal, 12)
                                .padding(.top, i == 0 ? 6 : 12)
                                .padding(.bottom, 3)
                        }
                        row(option, isHighlighted: i == highlighted)
                            .onTapGesture { run(option) }
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 360)
            .onChange(of: highlighted) { _, now in
                if options.indices.contains(now) { scroll.scrollTo(options[now].id) }
            }
        }
    }

    private func row(_ option: Chain.Option, isHighlighted: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: option.icon)
                .font(.system(size: 14))
                .frame(width: 20)
                .foregroundStyle(isHighlighted ? accent : Theme.text2)
            if let cluster = option.cluster {
                Text(verbatim: ResourceNameText.wrappable(option.trail.joined(separator: " › ")))
                    .wholeClusterName(cluster)
            } else {
                Text(trail(option))
                    .resourceName(option.trail.joined(separator: " › "))
            }
            if option.state != .fine {
                Circle().fill(option.state == .broken ? Theme.bad : Theme.warn).frame(width: 7, height: 7)
                    .accessibilityLabel(option.state == .broken ? "Broken" : "Starting")
            }
            Spacer(minLength: 8)
            if !option.note.isEmpty {
                Text(verbatim: option.note)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(isHighlighted ? Theme.soft(accent) : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isHighlighted ? [.isButton, .isSelected] : .isButton)
    }

    /// The last step in full ink, what leads to it quieter.
    private func trail(_ option: Chain.Option) -> AttributedString {
        var out = AttributedString()
        for (i, part) in option.trail.enumerated() {
            let last = i == option.trail.count - 1
            var text = AttributedString(ResourceNameText.wrappable(part) + (last ? "" : "  ›  "))
            text.foregroundColor = last ? Theme.text : Theme.text2
            out += text
        }
        return out
    }

    private var footer: some View {
        HStack(spacing: 14) {
            hint("return", returnDoes)
            if let option = current, !option.links.isEmpty { hint("tab", "Next step") }
            if !links.isEmpty { hint("delete", "Step back") }
            Spacer(minLength: 0)
            if reading {
                Text("Reading names…").foregroundStyle(Theme.text3)
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(Theme.text2)
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 36)
    }

    private func hint(_ icon: String, _ does: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon == "tab" ? "arrow.right.to.line" : icon == "delete" ? "delete.left" : "return")
                .font(.system(size: 11.5))
            Text(does)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(icon.capitalized): \(does)")
    }

    private var returnDoes: String {
        guard let option = current else { return "Run" }
        if opensNextStep(option) { return "Choose how many" }
        return switch option.move {
        case .go(let cluster, _, _): cluster == nil ? "Show" : "Connect and show"
        case .search: "Connect and look"
        case .screen: "Show"
        case .scale: "Scale"
        case .act(.open, _): "Open"
        case .act(let action, _): action.title
        }
    }

    // MARK: What the keys do

    private var current: Chain.Option? { options.indices.contains(highlighted) ? options[highlighted] : nil }

    private func open() {
        fieldFocused = true
        if let start = state.paletteStart {
            links = start.links
            query = start.words
            state.paletteStart = nil
        }
        index = state.chainIndex()
        find()
    }

    private func find(keeping: Bool = false) {
        let before = current?.id
        options = index?.options(links: links, query: query) ?? []
        highlighted = keeping ? options.firstIndex { $0.id == before } ?? 0 : 0
    }

    private func key(_ event: NSEvent) -> Bool {
        guard event.isPlain, event.editor?.hasMarkedText() != true else { return false }
        switch event.keyCode {
        case 48:
            if event.modifierFlags.contains(.shift) { stepBack() } else if let current { add(current) }
            return true
        case 124:
            guard let editor = event.editor, editor.selectedRange().location == (editor.string as NSString).length,
                  let current, !current.links.isEmpty else { return false }
            add(current)
            return true
        case 51:
            guard query.isEmpty, !links.isEmpty else { return false }
            stepBack()
            return true
        default: return false
        }
    }

    private func add(_ option: Chain.Option) {
        guard !option.links.isEmpty else { return }
        // A resource stands for the steps before it, and Scale for its resource.
        if case .thing? = option.links.first { links = [] }
        if case .scale? = option.links.last { links = [] }
        links += option.links
        query = ""
        find()
    }

    private func stepBack() {
        guard !links.isEmpty else { return }
        if case .scale(let thing)? = links.last { links = [.thing(thing)] } else { links.removeLast() }
        find()
    }

    private func move(_ delta: Int) {
        guard !options.isEmpty else { return }
        highlighted = max(0, min(options.count - 1, highlighted + delta))
    }

    private func opensNextStep(_ option: Chain.Option) -> Bool {
        if case .act(.scale, _) = option.move { return true }
        return false
    }

    private func runHighlighted() {
        guard let current else { return }
        run(current)
    }

    private func run(_ option: Chain.Option) {
        if opensNextStep(option) { return add(option) }
        state.paletteOpen = false
        let open = openWindow
        Task { [state] in await state.run(option.move) { open(id: "log-stream", value: $0) } }
    }
}
