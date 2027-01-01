import SwiftUI

/// Small pieces every vNext row and detail pane shares. Centralised so a pod
/// row and a cronjob row can't drift apart — the design system lives in code
/// once, not per view.

// MARK: - Status pill

/// State as form before number: a tinted capsule with a leading dot. The dot
/// pulses only for in-progress states, so motion means "working", never
/// decoration.
struct StatusPill: View {
    let text: String
    let color: Color
    var pulses = false

    var body: some View {
        HStack(spacing: 5) {
            if pulses {
                PulsingDot(color: color, size: 5, period: 0.9)
            } else {
                Circle().fill(color).frame(width: 5, height: 5)
            }
            Text(text)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
        }
        .fixedSize()
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .background(Theme.badge(color), in: Capsule())
        .accessibilityLabel(text)
    }
}

// MARK: - Metric chip

/// A metric on the row itself: hue answers "what is this number" (blue = CPU,
/// violet = memory) before the number is read; the optional pressure badge
/// answers "should I care".
struct MetricChip: View {
    let icon: String
    let text: String
    /// nil = neutral chip (schedules, hosts); otherwise the metric's hue.
    let hue: Color?
    var pressure: Int? = nil
    /// For unbounded dynamic strings (hostnames, cron schedules): the chip
    /// yields and middle-truncates instead of refusing compression.
    var truncates = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10))
            Text(text)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .truncationMode(truncates ? .middle : .tail)
            if let pressure {
                // Inside its own soft badge, "comfortably below requests" is
                // worth saying in green — unlike a bare number on the canvas,
                // which is where colouring the healthy case went wrong.
                let level = pressure > 85 ? Theme.bad : (pressure > 60 ? Theme.warn : Theme.ok)
                Text("R\(pressure)%")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 0.5)
                    .foregroundStyle(level)
                    .background(Theme.badge(level), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .fixedSize(horizontal: !truncates, vertical: true)
        .foregroundStyle(hue ?? Theme.text3)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line, lineWidth: 1))
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Namespace badge

/// Shown on rows only in All Namespaces scope — the one situation where a row
/// needs to say where it lives.
struct NamespaceBadge: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .foregroundStyle(Theme.text2)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 5))
            .lineLimit(1)
    }
}

// MARK: - Stat card

/// The detail pane's summary row: label above, value below, big and tabular.
struct StatCard: View {
    /// Every stat card is this tall, so a row of them reads as one grid
    /// whatever the label or value.
    static let height: CGFloat = 80
    let label: String
    let value: String
    /// The prototype's `<small>` inside the value — "3 / 5", where the total
    /// is context rather than the number you are reading.
    var suffix: String? = nil
    var mono = false
    var valueColor: Color? = nil
    /// A value that must never be cut: it breaks into lines and the card grows.
    var wraps = false

    /// A long list of minutes has no spaces; it may also break after a comma.
    private var shown: String { wraps ? value.replacingOccurrences(of: ",", with: ",\u{200B}") : value }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            (Text(shown)
                .font(.system(size: 19, weight: .bold, design: mono ? .monospaced : .default))
                .foregroundStyle(valueColor ?? Theme.text)
             + Text(suffix ?? "")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.text3))
                .kerning(-0.3)
                .monospacedDigit()
                .lineLimit(wraps ? nil : 1)
                .minimumScaleFactor(wraps ? 1 : 0.7)
                .fixedSize(horizontal: false, vertical: wraps)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 15)
        .frame(minHeight: Self.height, maxHeight: wraps ? nil : Self.height)
        // No border: the prototype's stat is a raised pane on the canvas, and
        // a hairline around it turned it into a box.
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)\(suffix ?? "")")
        .rowPart("card \(label)")
    }
}

// MARK: - List column chrome (the prototype's listhead / filterrow / rows)

/// Pane header: bold title, muted count subtitle, optional trailing action —
/// the prototype's `.listhead`, living inside the pane instead of the toolbar.
struct PaneHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    /// Set on namespaced lists: the subtitle ("12 in payments") becomes a
    /// button that opens the namespace picker, right where the scope is read.
    var changeScope: (() -> Void)? = nil
    @ViewBuilder var trailing: Trailing

    private var titleText: some View {
        Text(title)
            .font(.system(size: 26, weight: .medium))
            .kerning(-0.39)
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func subtitleText(_ words: String) -> some View {
        let text = Text(verbatim: words)
            .font(.system(size: 14))
            .lineLimit(1)
            .truncationMode(.middle)
        if let changeScope {
            ScopeSubtitleButton(label: text, action: changeScope)
                .accessibilityLabel(subtitle)
        } else {
            text.foregroundStyle(Theme.text3)
        }
    }

    /// "7 in all" where "7 in all namespaces" has no room beside the title.
    private var shortSubtitle: String {
        subtitle.hasSuffix(" in all namespaces") ? String(subtitle.dropLast(11)) : subtitle
    }

    var body: some View {
        // The prototype's `.listhead`: the pane's name is a heading, not a
        // label, with the count beside it. Always one line of one height, so
        // the filter field stands at the same place in every list.
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            titleText.fixedSize()
            ViewThatFits(in: .horizontal) {
                subtitleText(subtitle)
                subtitleText(shortSubtitle)
            }
            .rowPart("subtitle")
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing.fixedSize().rowPart("trailing")
        }
        .frame(height: 32)
        .listEdges()
        .padding(.top, 20)
        .padding(.bottom, 10)
    }
}

/// Overview and Events: the title of the lists at the lists' height, and a line
/// under it that says where one is.
struct PageTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 26, weight: .medium))
                .kerning(-0.39)
                .foregroundStyle(Theme.text)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
                .rowPart("title")
                .frame(height: 32)
            Text(verbatim: subtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
                .truncationMode(.middle)
                .rowPart("subtitle")
                .tip(subtitle)
        }
    }
}

extension PaneHeader where Trailing == EmptyView {
    init(title: String, subtitle: String, changeScope: (() -> Void)? = nil) {
        self.init(title: title, subtitle: subtitle, changeScope: changeScope) { EmptyView() }
    }
}

private struct ScopeSubtitleButton<Label: View>: View {
    let label: Label
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                label
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(hovering ? Theme.text : Theme.text3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .tip("Change namespace")
    }
}

/// The in-pane filter input — an inset well, not a toolbar item.
struct FilterField: View {
    @Environment(\.clusterAccent) private var accent
    @Environment(AppState.self) private var state
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(focused ? accent : Theme.line, lineWidth: 1)
            )
            .background { Color.clear.rowPart("filter") }
            .focused($focused)
            // Esc in the field clears it first, then leaves it — Finder's
            // and Mail's search behaviour.
            .onExitCommand {
                if text.isEmpty { focused = false } else { text = "" }
            }
            .listEdges()
            .padding(.bottom, 8)
            .motion(Motion.stateChange, value: focused)
            .onChange(of: state.filterRequest) { _, _ in focused = true }
            // ⌘F jumps into the list's filter, as in every Mac list app.
            .background {
                // Off while a panel is over the list, so ⌘F there stays the
                // panel's own (find in the YAML editor, say).
                let overlaid = state.panelOpen
                Button("Filter") { focused = true }
                    .disabled(overlaid)
                    .keyboardShortcut("f", modifiers: .command)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
    }
}

/// Row chrome with the prototype's three states: rest, hover (inset), and
/// selected (accent-soft). Applied to row *content*; the List's own selection
/// drawing is disabled with a clear listRowBackground.
struct VNextRow: ViewModifier {
    let isSelected: Bool
    var hoverKey: String? = nil
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                if let hoverKey,
                   ProcessInfo.processInfo.environment["K8SECRET_UITEST_HOVERROW"] == hoverKey {
                    hovering = true
                }
            }
            .padding(.horizontal, ListMetrics.rowPadding)
            .padding(.vertical, 9)
            .background {
                // Prototype selection grammar: sel-row fill + theme-aware
                // ring; hover is the recessed wash. Rounded 12 like the
                // prototype's cards-on-canvas rows.
                if isSelected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.selRow)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Theme.selRing, lineWidth: 1)
                        )
                } else if hovering {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.inset)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .motion(Motion.stateChange, value: hovering)
            // VoiceOver reads a row as one item ("api-gateway, payments, 3 of
            // 3 ready") that opens on activate and says when it's selected,
            // instead of a scatter of loose labels with no action.
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The star that pins a row to the top of its list (issue #11): filled when
/// starred, offered on hover, and in the row's right-click menu. In list rows
/// it sits in its own fixed leading slot, inside the row highlight, so it never
/// touches the name and nothing shifts when it appears. The namespace menu
/// keeps it in the row's leading padding (`inGutter: false`).
struct FavouriteRow: ViewModifier {
    @Environment(AppState.self) private var state
    let kind: Favourites.Kind
    let namespace: String
    let name: String
    var inGutter = true
    @State private var hovering = false

    /// Width the star slot takes in list rows.
    static let gutter: CGFloat = ListMetrics.lead

    func body(content: Content) -> some View {
        let starred = state.isFavourite(kind, namespace: namespace, name: name)
        Group {
            if inGutter {
                HStack(spacing: 0) {
                    star(starred: starred, visible: starred || hovering)
                        .frame(width: Self.gutter, alignment: .leading)
                    content
                }
            } else {
                content
                    .overlay(alignment: .leading) {
                        star(starred: starred, visible: starred || hovering)
                    }
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button {
                state.toggleFavourite(kind, namespace: namespace, name: name)
            } label: {
                Label(starred ? "Remove from Favourites" : "Add to Favourites",
                      systemImage: starred ? "star.slash" : "star")
            }
        }
    }

    @ViewBuilder
    private func star(starred: Bool, visible: Bool) -> some View {
        if visible {
            Button {
                state.toggleFavourite(kind, namespace: namespace, name: name)
            } label: {
                Image(systemName: starred ? "star.fill" : "star")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(starred ? Theme.warn : Theme.text3)
                    .frame(width: 14, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tip(starred ? "Unpin from the top of the list" : "Pin to the top of the list")
            .accessibilityLabel(starred ? "Remove \(name) from favourites" : "Add \(name) to favourites")
        } else {
            Color.clear.frame(width: 14, height: 20)
        }
    }
}

extension View {
    /// The heading of a part of a page: a plain word in sentence case.
    func sectionLabel() -> some View {
        font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
    }

    func vnextRow(isSelected: Bool, hoverKey: String? = nil) -> some View {
        modifier(VNextRow(isSelected: isSelected, hoverKey: hoverKey))
    }

    func favouriteRow(_ kind: Favourites.Kind, namespace: String, name: String,
                      inGutter: Bool = true) -> some View {
        modifier(FavouriteRow(kind: kind, namespace: namespace, name: name, inGutter: inGutter))
    }

    /// Arrow-key selection for the custom lists. The native List selection is
    /// deliberately unused — its focused state paints the system accent over
    /// the row, which is exactly the look the design forbids — so the pane
    /// takes focus itself and moves selection with ↑↓.
    func vnextKeyboardSelection<Item: Identifiable & Equatable>(
        items: @escaping @autoclosure () -> [Item],
        selection: Binding<Item?>
    ) -> some View {
        self
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.downArrow) {
                let list = items()
                guard !list.isEmpty else { return .ignored }
                let i = list.firstIndex { $0.id == selection.wrappedValue?.id }
                selection.wrappedValue = list[min(list.count - 1, (i ?? -1) + 1)]
                return .handled
            }
            .onKeyPress(.upArrow) {
                let list = items()
                guard !list.isEmpty else { return .ignored }
                let i = list.firstIndex { $0.id == selection.wrappedValue?.id }
                selection.wrappedValue = list[max(0, (i ?? 1) - 1)]
                return .handled
            }
    }

    /// The pane-level styling every vNext list column shares.
    func vnextListPane() -> some View {
        self
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
    }
}

/// Compact empty state — the prototype's small-icon center, not the giant
/// native ContentUnavailableView.
struct EmptyPane: View {
    let icon: String
    let title: String
    let message: String
    /// Shows "Try again" under the message.
    var retry: (() -> Void)? = nil
    /// What to ask kubectl next.
    var command: String? = nil

    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 26))
                .foregroundStyle(Theme.text3)
            Text(title)
                .font(.system(size: 14.5, weight: .bold))
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Theme.text2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            if let command { CommandBox(command: command).frame(maxWidth: 420) }
            if let retry {
                Button("Try again", action: retry)
                    .buttonStyle(Theme.SoftPill())
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
        .background(Theme.panel)
    }
}

/// In place of a list that could not be read: which one, where, why, and a way
/// to ask again. Rights are often given while the refusal is on screen.
struct UnreadableListPane: View {
    @Environment(AppState.self) private var state
    let type: ResourceType
    let reason: String

    var body: some View {
        let refused = reason.contains("403")
        EmptyPane(icon: refused ? "lock" : "exclamationmark.triangle", title: "Couldn't read \(type.rawValue)",
                  message: "In \(state.listNamespace ?? "all namespaces"): \(reason)." + (refused ? " This asks the cluster what your login may do:" : ""),
                  retry: { Task { await state.refreshCurrentDestination() } },
                  command: refused ? Kubectl.canList(type, context: state.context, namespace: state.listNamespace) : nil)
    }
}

// MARK: - Underline tabs (the prototype's detail tabs)

struct UnderlineTabBar<Tab: Hashable>: View {
    let tabs: [(Tab, String)]
    @Binding var selection: Tab
    @Namespace private var underline

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.0) { tab, label in
                TabButton(
                    label: label,
                    isActive: selection == tab,
                    namespace: underline
                ) { selection = tab }
            }
            Spacer()
        }
        .padding(.horizontal, DetailMetrics.edge)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
        .motion(Motion.stateChange, value: selection)
    }

    private struct TabButton: View {
        @Environment(\.clusterAccent) private var accent
        let label: String
        let isActive: Bool
        let namespace: Namespace.ID
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                Text(label)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isActive ? Color.primary : (hovering ? Theme.text2 : Theme.text3))
                    .padding(.horizontal, 13)
                    .padding(.top, 7)
                    .padding(.bottom, 9)
                    .overlay(alignment: .bottom) {
                        if isActive {
                            accent
                                .frame(height: 2)
                                .rowPart("tabLine")
                                .matchedGeometryEffect(id: "underline", in: namespace)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
        }
    }
}

/// The prototype's rollout ring: a determinate arc, not a spinner. A rollout
/// has a number — showing a spinner instead throws it away.
struct ProgressRing: View {
    let fraction: Double
    var size: CGFloat = 16
    var lineWidth: CGFloat = 3
    @Environment(\.clusterAccent) private var accent

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.soft(accent), lineWidth: lineWidth)
            Circle()
                // A sliver even at zero, so the ring reads as "started".
                .trim(from: 0, to: max(0.03, min(1, fraction)))
                .stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .motion(Motion.progress, value: fraction)
        .accessibilityHidden(true)
    }
}

/// A name and its sentence on one line while both are whole, otherwise the
/// sentence below the name. One copy of each, moved about: `ViewThatFits`
/// measured both forms, and resizing a window with a banner took twice as long.
struct NameAndSentence: Layout {
    var gap: CGFloat = 8
    var lineGap: CGFloat = 2

    private func onOneLine(_ whole: [CGSize], width: CGFloat) -> Bool {
        whole.map(\.width).reduce(0, +) + gap <= width + 0.5
    }

    /// Both sizes and whether they share a line.
    private func arrange(_ subviews: Subviews, width: CGFloat) -> (sizes: [CGSize], oneLine: Bool) {
        let whole = subviews.map { $0.sizeThatFits(.unspecified) }
        if onOneLine(whole, width: width) { return (whole, true) }
        let offered = ProposedViewSize(width: max(0, width), height: nil)
        return (subviews.map { $0.sizeThatFits(offered) }, false)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let (sizes, oneLine) = arrange(subviews, width: proposal.width ?? .infinity)
        return oneLine
            ? CGSize(width: sizes[0].width + gap + sizes[1].width, height: max(sizes[0].height, sizes[1].height))
            : CGSize(width: max(sizes[0].width, sizes[1].width), height: sizes[0].height + lineGap + sizes[1].height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        // The width that was offered, not the one taken: the sentence is often
        // narrower than its room, and would be broken anew.
        let (sizes, oneLine) = arrange(subviews, width: proposal.width ?? bounds.width)
        let second = oneLine
            ? CGPoint(x: bounds.minX + sizes[0].width + gap, y: bounds.midY - sizes[1].height / 2)
            : CGPoint(x: bounds.minX, y: bounds.minY + sizes[0].height + lineGap)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: oneLine ? bounds.midY - sizes[0].height / 2 : bounds.minY),
                          proposal: ProposedViewSize(sizes[0]))
        subviews[1].place(at: second, proposal: ProposedViewSize(sizes[1]))
    }
}

/// "**api** rolling out — 197 of 300 replicas ready … 62%", to the prototype's
/// `.banner` spec: accent ring, accent border, accent-soft fill.
struct RolloutBanner: View {
    let name: String
    let ready: Int
    let total: Int
    /// Set when the deployment controller has given up on this rollout. The
    /// banner then says so, in the error color, instead of a percentage that
    /// reads as "still going" (a stuck rollout used to sit at "0%" for ever).
    var failure: String? = nil
    /// Pods of it that keep crashing. "Rolling out, 0%" is then not the news.
    var crashing = 0
    var onDismiss: (() -> Void)? = nil
    @Environment(\.clusterAccent) private var clusterAccent

    /// Between 0 and 1 always: while a deployment scales down, more pods are
    /// ready than wanted, and the bar ran out of its row at "167%".
    static func fraction(ready: Int, total: Int) -> Double {
        total > 0 ? min(1, max(0, Double(ready) / Double(total))) : 0
    }

    private var fraction: Double { Self.fraction(ready: ready, total: total) }
    private var isBroken: Bool { failure != nil || crashing > 0 }
    private var accent: Color { isBroken ? Theme.bad : clusterAccent }
    private var crashText: String { "\(crashing) pod\(crashing == 1 ? "" : "s") crash-looping" }

    private var sentence: String {
        if let failure { return "Rollout failed, \(ready) of \(total) replicas ready. \(failure)" }
        if crashing > 0 { return "\(crashText), \(ready) of \(total) replicas ready" }
        return "Rolling out, \(ready) of \(total) replicas ready"
    }

    private var nameText: some View {
        Text(verbatim: name).bold()
            .lineLimit(1)
            .truncationMode(.middle)
            .tip(name)
            .rowPart("rollout name")
    }

    private var sentenceText: some View {
        Text(sentence).rowPart("rollout sentence")
    }

    var body: some View {
        HStack(spacing: 10) {
            ProgressRing(fraction: fraction)
                .environment(\.clusterAccent, accent)

            // Beside each other when both are whole; otherwise the sentence has
            // its own lines. Only the name is ever cut.
            NameAndSentence {
                nameText
                sentenceText
            }
            .font(.system(size: 13.5))
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)

            Group {
                if failure != nil {
                    Text("Failed")
                } else if crashing > 0 {
                    Text("Crash-looping")
                } else {
                    Text("\(Int((fraction * 100).rounded()))%")
                        .contentTransition(.numericText())
                }
            }
            .font(.system(size: 13.5, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(isBroken ? Theme.bad : Theme.text)
            .fixedSize()

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.text3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tip("Stop watching this rollout")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(isBroken ? Theme.badge(accent) : Theme.soft(accent), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(accent, lineWidth: 1)
        )
        // Replica counts arrive in steps from the poll; the banner moves
        // between them rather than snapping.
        .motion(Motion.progress, value: ready)
        .motion(Motion.progress, value: total)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(failure.map { "\(name) rollout failed, \(ready) of \(total) replicas ready. \($0)" }
                            ?? "\(name) \(crashing > 0 ? crashText : "rolling out"), \(ready) of \(total) replicas ready")
    }
}

// MARK: - Detail chrome (the prototype's breadcrumb + SPEC grammar)

/// The line above every detail pane: `ctx / namespace / type` — where am I,
/// answered before the name.
struct DetailBreadcrumb: View {
    @Environment(AppState.self) private var state
    let type: String
    /// The open resource's own namespace. With "All namespaces" chosen the
    /// scope alone said "all", so two same-named resources looked identical
    /// once opened.
    var namespace: String? = nil

    var body: some View {
        let scope = namespace ?? (state.allNamespaces ? "all" : (state.selectedNamespace?.name ?? "—"))
        HStack(spacing: 5) {
            Text(state.context)
            Text("/").fixedSize()
            Text(scope)
            Text("/").fixedSize()
            Text(type).fixedSize()
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.text3)
        .lineLimit(1)
        .truncationMode(.middle)
        .tip("\(state.context) / \(scope) / \(type)")
    }
}

/// The prototype's SPEC/PLACEMENT row: muted label column, mono value.
struct KVDetailRow: View {
    static let labelWidth: CGFloat = 184
    let label: String
    let value: String
    /// For numbers, addresses and versions: "…500m" read as another number, so
    /// they go on below instead of being cut. Names are cut in the middle.
    var whole = false

    /// The two halves of "requests / limits" and of "x% of request, y% of
    /// limit" each start a line of their own when they do not fit on one.
    static func inLines(_ value: String) -> String {
        value.replacingOccurrences(of: "  /  ", with: "  /\n")
            .replacingOccurrences(of: ", ", with: ",\n")
            .replacingOccurrences(of: " per pod", with: " per\u{A0}pod")
    }

    @ViewBuilder private var valueText: some View {
        if whole {
            ViewThatFits(in: .horizontal) {
                Text(value).lineLimit(1)
                Text(Self.inLines(value)).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text(value).lineLimit(1).truncationMode(.middle)
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 13.5))
                .foregroundStyle(Theme.text3)
                .frame(width: Self.labelWidth, alignment: .leading)
            valueText
                .font(.system(size: 13.5, design: .monospaced))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .rowPart("value \(label)")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 3.5)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)")
    }
}

// MARK: - Resource names

enum ResourceNameText {
    /// The name with a zero-width break after each separator ("-", "_",
    /// ".", "/"), for display only. Line breaking won't split "-" before a
    /// digit ("cd-4mm8b"), so pod names broke mid-token, and keys such as
    /// STRIPE_LIVE_WEBHOOK_… had nowhere to break at all. Hover text and
    /// anything copied use the real name.
    static func wrappable(_ name: String) -> String {
        var out = ""
        out.reserveCapacity(name.count + 8)
        for ch in name {
            out.append(ch)
            if ch == "-" || ch == "_" || ch == "." || ch == "/" { out.append("\u{200B}") }
        }
        return out
    }
}

extension View {
    /// One rule for every resource name in a list, menu or row: wrap onto a
    /// second line rather than cut (Kubernetes names break cleanly at their
    /// hyphens), cut in the middle only past two lines, and always show the
    /// whole name on hover. Detail headers use `detailName()` instead.
    func resourceName(_ name: String, lines: Int = 2) -> some View {
        self
            .lineLimit(lines)
            .truncationMode(.middle)
            .fixedSize(horizontal: false, vertical: true)
            .tip(name)
    }
}

extension View {
    /// The name of a cluster where one is chosen: whole, on as many lines as it
    /// needs. Two clusters may differ only in the middle, and cut there they
    /// read the same.
    func wholeClusterName(_ name: String) -> some View {
        self
            .lineLimit(nil)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .rowPart("cluster \(name)")
            .tip(name)
    }
}

/// The middle of a panel: as tall as its content while there is room, and
/// scrolling when there is not, so the title above it and the buttons below it
/// always stay in sight.
struct FitOrScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            FadingScroll { content }
        }
    }
}

/// Scrolls up and down. An always-shown scroll bar takes no width from the
/// content: it stands in the free margin at the right, so the content keeps in
/// line with what is above it and does not move when it grows.
struct SteadyScroll<Content: View>: View {
    /// Where the margin is: inside the content, or beside this view.
    var marginOutside = false
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { view in
            ScrollView {
                content
                    .frame(width: view.size.width)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .background { TracklessScrollBar() }
            }
            .frame(width: view.size.width + (marginOutside ? ListMetrics.scroller : 0))
        }
    }
}

/// The always-shown scroll bar keeps its knob and loses its track, which in
/// light mode was a white strip down the canvas. Put it inside what scrolls, or
/// with `tracklessScrollBar()` behind what does its own scrolling.
struct TracklessScrollBar: NSViewRepresentable {
    final class Bar: NSScroller {
        override class var isCompatibleWithOverlayScrollers: Bool { true }
        override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
    }

    @MainActor static func use(in scroll: NSScrollView) {
        for (old, put) in [(scroll.verticalScroller, { scroll.verticalScroller = $0 }),
                           (scroll.horizontalScroller, { scroll.horizontalScroller = $0 })] as [(NSScroller?, (NSScroller) -> Void)] {
            guard let old, !(old is Bar) else { continue }
            let bar = Bar(frame: old.frame)
            (bar.controlSize, bar.scrollerStyle, bar.knobStyle) = (old.controlSize, old.scrollerStyle, old.knobStyle)
            put(bar)
        }
    }

    final class Finder: NSView {
        private weak var found: NSScrollView?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            swap()
        }
        override func layout() {
            super.layout()
            swap()
        }
        func swap() {
            guard window != nil, let scroll = found ?? enclosing ?? behind else { return }
            found = scroll
            TracklessScrollBar.use(in: scroll)
        }
        private var enclosing: NSScrollView? { enclosingScrollView }

        /// The scroll view drawn where this view is, looked for from here outwards.
        private var behind: NSScrollView? {
            guard bounds.width > 0, bounds.height > 0 else { return nil }
            let middle = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
            func search(_ view: NSView) -> NSScrollView? {
                if let scroll = view as? NSScrollView, scroll.convert(scroll.bounds, to: nil).contains(middle) { return scroll }
                for child in view.subviews { if let hit = search(child) { return hit } }
                return nil
            }
            var outer = superview
            for _ in 0..<4 {
                guard let view = outer else { return nil }
                if let hit = search(view) { return hit }
                outer = view.superview
            }
            return nil
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ finder: Finder, context: Context) { finder.swap() }
}

extension View {
    func tracklessScrollBar() -> some View { background { TracklessScrollBar() } }
}

private struct HiddenBelow: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Scrolls, and fades out over the last 24 while there is more below. Text cut
/// exactly between two lines looked as if it ended there.
struct FadingScroll<Content: View>: View {
    @ViewBuilder let content: Content
    static var fade: CGFloat { 24 }
    @State private var more = true

    /// How much is hidden under the lower edge; a rounding error is nothing.
    static func hasMore(_ below: CGFloat) -> Bool { below > 1 }

    var body: some View {
        GeometryReader { view in
            SteadyScroll(marginOutside: true) {
                content.background {
                    GeometryReader { all in
                        Color.clear.preference(key: HiddenBelow.self,
                                               value: all.frame(in: .named("fading scroll")).maxY - view.size.height)
                    }
                }
            }
            .coordinateSpace(name: "fading scroll")
            .onPreferenceChange(HiddenBelow.self) { more = Self.hasMore($0) }
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, more ? .clear : .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.fade)
                }
                // The bar stands beside the content and must stay visible.
                .padding(.trailing, -ListMetrics.scroller)
            }
        }
    }
}

/// A detail pane with nothing chosen: in the middle of the pane, in one
/// wording for every kind.
struct NothingSelected: View {
    let type: ResourceType

    static func title(_ type: ResourceType) -> String {
        switch type {
        case .deployments: "Select a deployment"
        case .pods: "Select a pod"
        case .cronjobs: "Select a CronJob"
        case .services: "Select a service"
        case .ingresses: "Select an ingress"
        case .secrets: "Select a secret"
        case .configmaps: "Select a ConfigMap"
        }
    }

    var body: some View {
        ContentUnavailableView {
            Label(Self.title(type), systemImage: type.icon).foregroundStyle(Theme.text)
        } description: {
            Text("Choose one from the list to see its details.").foregroundStyle(Theme.text2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .rowPart("nothing selected")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Small windows

extension EnvironmentValues {
    /// Height below the toolbar of the window a small window opens over.
    @Entry var windowHeight: CGFloat = .infinity
}

extension View {
    /// The title of a small window: the system's font, never fixed-width, one
    /// line. A long name in it is cut in the middle and whole on hover.
    func sheetTitle(_ full: String) -> some View {
        font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .truncationMode(.middle)
            .tip(full)
            .rowPart("sheet title")
    }

    /// The frame every small window has: its width, never higher than the
    /// window behind it less 40, on that window's canvas.
    func sheetFrame(width: CGFloat, padding: CGFloat = 24) -> some View {
        modifier(SheetFrame(width: width, padding: padding))
    }
}

private struct SheetFrame: ViewModifier {
    let width: CGFloat
    let padding: CGFloat
    @Environment(AppState.self) private var state
    @Environment(\.windowHeight) private var windowHeight

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(width: width)
            .frame(maxHeight: SheetFrame.greatest(windowHeight))
            // Sheets wear the window's canvas like every other panel, not the
            // system's grey.
            .background(Theme.CanvasBackground(tint: state.clusterTint, hero: false))
            .background { Color.clear.rowPart("sheet") }
    }

    static func greatest(_ windowHeight: CGFloat) -> CGFloat {
        windowHeight.isFinite && windowHeight > 0 ? max(200, windowHeight - 40) : .infinity
    }
}
