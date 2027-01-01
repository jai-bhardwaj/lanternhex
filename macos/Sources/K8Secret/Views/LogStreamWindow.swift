import SwiftUI

struct LogStreamWindow: View {
    @Environment(\.colorScheme) private var scheme
    let logID: LogStreamID

    /// Its own window, so nothing hands it the cluster accent — it reads the
    /// tint saved for the context whose logs it is streaming.
    private var accent: Color {
        let raw = UserDefaults.standard.string(forKey: "clusterTint.\(logID.context)") ?? ""
        return (Theme.ClusterTint(rawValue: raw) ?? .default).accent(scheme)
    }
    @State private var state: LogStreamState

    init(logID: LogStreamID, state: LogStreamState? = nil) {
        self.logID = logID
        self._state = State(initialValue: state ?? LogStreamState(id: logID))
    }

    /// The saved tint of the cluster this stream belongs to, so this window
    /// wears the same canvas as its parent — no per-theme code.
    private var contextTint: Theme.ClusterTint {
        let raw = UserDefaults.standard.string(forKey: "clusterTint.\(logID.context)") ?? ""
        return Theme.ClusterTint(rawValue: raw) ?? .default
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            logContent
            Divider()
            statusBar
        }
        .background(Theme.CanvasBackground(tint: contextTint, hero: false))
        .overlay {
            if let toast = copyToast {
                VStack {
                    Text(toast)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        // LiveMaterial, not a stock one: a stock material greys
                        // out whenever this window isn't frontmost.
                        .background(LiveMaterial(material: .popover)
                            .clipShape(RoundedRectangle(cornerRadius: 6)))
                        .transition(.opacity)
                    Spacer()
                }
                .padding(.top, 50)
                .onAppear {
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        withAnimation { copyToast = nil }
                    }
                }
            }
        }
        .frame(minWidth: 700, minHeight: 400)
        .navigationTitle("\(logID.pod) (\(logID.container))")
        .background(WindowLife(shown: { state.windowShown() }, closed: { state.windowClosed() }))
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            // Search
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text3)
                TextField("Search logs", text: Binding(
                    get: { state.search },
                    set: { state.search = $0 }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .focused($searchFocused)
                // Esc clears; ⌘F jumps here — same as the lists' filters.
                .onExitCommand { state.search = "" }
                .background {
                    Button("Search") { searchFocused = true }
                        .keyboardShortcut("f", modifiers: .command)
                        .opacity(0)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }

                if !state.search.isEmpty {
                    Button {
                        state.search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text3)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            .rowPart("log search")
            .frame(minWidth: 160, maxWidth: 300)

            // First the search field shrinks to its 160, then the level names go.
            ViewThatFits(in: .horizontal) {
                levelFilters(names: true)
                levelFilters(names: false)
            }
            .layoutPriority(1)

            Spacer(minLength: 0).layoutPriority(-1)

            // Wrap toggle
            Button {
                state.wrapLines.toggle()
            } label: {
                Image(systemName: "text.word.spacing")
                    .font(.system(size: 13))
                    .foregroundStyle(state.wrapLines ? Theme.text : Theme.text3)
            }
            .buttonStyle(.plain)
            .tip(state.wrapLines ? "Disable line wrap" : "Enable line wrap")
            .accessibilityLabel(state.wrapLines ? "Disable line wrap" : "Enable line wrap")

            // Jump to bottom
            // Shown once you scroll up, which pauses following; it scrolls
            // back down and resumes following new lines.
            if !followTail {
                Button {
                    jumpToken += 1
                } label: {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 13))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .tip("Jump to bottom and follow new lines")
                .accessibilityLabel("Jump to bottom and follow new lines")
            }

            Divider().frame(height: 16)

            // Copy filtered logs
            Button {
                let text = state.filteredLines.map { line in
                    let ts = line.timestamp.map { "\($0) " } ?? ""
                    return "\(ts)\(line.text)"
                }.joined(separator: "\n")
                SecretPasteboard.copyPlain(text)
                copyToast = "Copied \(state.filteredLines.count) lines"
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .tip("Copy all visible logs")
            .accessibilityLabel("Copy all visible logs")

            // Clear
            Button {
                state.clear()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .tip("Clear this window. The pod keeps its logs.")
            .accessibilityLabel("Clear this window")

            streamButton
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.inset)
    }

    /// In words: a bare pause icon did not say what it would pause.
    private var streamButton: some View {
        let (title, icon, tip) = !state.isStreaming
            ? ("Reload", "arrow.clockwise", "Read the newest lines and follow them again")
            : state.isPaused
                ? ("Resume", "play.fill", "Show the lines that came in while paused, then go on")
                : ("Pause", "pause.fill", "Hold new lines back while you read. None are lost.")
        return Button {
            if !state.isStreaming {
                Task { await state.readAgain() }
            } else if state.isPaused {
                state.resume()
            } else {
                state.pause()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(Theme.text)
            .fixedSize()
            .frame(width: 74, height: 24)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tip(tip)
        .accessibilityLabel(title)
        .rowPart("log stream")
    }

    private var streamStatus: (text: String, color: Color) {
        if !state.isStreaming { return ("Ended", Theme.text3) }
        guard state.isPaused else { return ("Live", Theme.ok) }
        return (state.heldCount == 0 ? "Paused" : "Paused, \(state.heldCount) new", Theme.warn)
    }

    // MARK: - Level filters

    private func levelFilters(names: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(LogStreamState.LogLevel.allCases.filter { $0 != .other }) { level in
                let count = state.levelCounts[level] ?? 0
                let isActive = state.levelFilter == level

                Button {
                    state.levelFilter = isActive ? nil : level
                } label: {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(level.color)
                            .frame(width: 6, height: 6)
                        if names {
                            Text(level.rawValue)
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        }
                        if count > 0 {
                            Text(verbatim: "\(count)")
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(level.color)
                        }
                    }
                    .fixedSize()
                    .rowPart("level \(level.rawValue)")
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 20)
                    .contentShape(Rectangle())
                    .background(
                        isActive ? level.color.opacity(0.15) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(isActive ? level.color.opacity(0.3) : Color.clear, lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
                .foregroundStyle(isActive ? Theme.text : Theme.text2)
                .tip(names ? "" : level.rawValue)
                .accessibilityLabel("\(level.rawValue), \(count) lines")
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
    }

    // MARK: - Log content

    @State private var copyToast: String?
    @FocusState private var searchFocused: Bool

    /// True while the view sticks to the newest line. Scrolling up turns it
    /// off; scrolling back to the end or Jump to bottom turns it on again.
    @State private var followTail = true
    @State private var jumpToken = 0

    private var logContent: some View {
        SelectableLogView(
            lines: state.filteredLines,
            search: state.search,
            wrapLines: state.wrapLines,
            follow: $followTail,
            jumpToken: jumpToken
        )
        // Darker than the window in the dark, lighter in the light. It was dark in
        // both, and red on that grey could not be read.
        .background(scheme == .dark ? Color.black.opacity(0.3) : Color.white.opacity(0.5))
    }

    // MARK: - Status bar

    private var statusBar: some View {
        HStack(spacing: 12) {
            // Stream status
            HStack(spacing: 5) {
                Circle()
                    .fill(streamStatus.color)
                    .frame(width: 6, height: 6)
                Text(verbatim: streamStatus.text)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            }
            .fixedSize()

            Rectangle().fill(.quaternary).frame(width: 1, height: 12)

            // Line count
            Text(verbatim: state.filteredLines.count == 1 ? "1 line" : "\(state.filteredLines.count) lines")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.text2)
                .fixedSize()

            if state.filteredLines.count != state.lines.count {
                Text(verbatim: "(\(state.lines.count) total)")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.text3)
                    .fixedSize()
            }

            // The buffer is capped, so say when history has scrolled out of it
            // rather than presenting a truncated view as if it were complete.
            if state.droppedLines > 0 {
                Text("· \(state.droppedLines) earlier lines dropped")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.text3)
                    .lineLimit(1)
                    .layoutPriority(-1)
                    .tip("The log buffer holds the most recent lines only. Older output is no longer in memory.")
                    .accessibilityLabel("\(state.droppedLines) earlier lines dropped from the buffer")
            }

            Spacer()

            // Error
            if let err = state.error {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.bad)
                    Text(err)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.bad)
                        .lineLimit(1)
                        .tip(err)
                }
            }

            // Pod info
            Text(verbatim: "\(logID.namespace)/\(logID.pod)")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.text3)
                .lineLimit(1)
                .truncationMode(.middle)
                .tip("\(logID.namespace)/\(logID.pod)")

            Text(verbatim: logID.container)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
                .truncationMode(.middle)
                .tip(logID.container)
        }
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(Theme.inset)
    }
}

// MARK: - Native selectable log view backed by NSTextView

struct SelectableLogView: NSViewRepresentable {
    let lines: [LogStreamState.LogLine]
    let search: String
    let wrapLines: Bool
    @Binding var follow: Bool
    let jumpToken: Int

    static func makeScrollView(inset: NSSize) -> NSScrollView {
        // AppKit's own factory sets the text view up to grow with its text
        // (vertically resizable, width-tracking, unbounded max size). A bare
        // NSTextView() kept its first frame, so the scroll range stayed a few
        // lines tall and "scroll to end" landed near the top.
        let scrollView = NSTextView.scrollableTextView()
        let textView = scrollView.documentView as! NSTextView

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.isRichText = true
        textView.usesFontPanel = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.textContainerInset = inset
        scrollView.hasVerticalScroller = true
        TracklessScrollBar.use(in: scrollView)
        scrollView.drawsBackground = false
        return scrollView
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = Self.makeScrollView(inset: NSSize(width: 8, height: 4))
        let textView = scrollView.documentView as! NSTextView

        if wrapLines {
            textView.textContainer?.widthTracksTextView = true
            textView.isHorizontallyResizable = false
        } else {
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = true
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }

        scrollView.hasHorizontalScroller = !wrapLines

        context.coordinator.textView = textView
        context.coordinator.observe(scrollView) { atEnd in
            if follow != atEnd { follow = atEnd }
        }

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = context.coordinator.textView else { return }

        // Update wrap mode
        if wrapLines {
            textView.textContainer?.widthTracksTextView = true
            textView.isHorizontallyResizable = false
            scrollView.hasHorizontalScroller = false
        } else {
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = true
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            scrollView.hasHorizontalScroller = true
        }

        // Only rebuild text if lines changed
        let newCount = lines.count
        // Not the count alone: another level can have just as many lines.
        let ends = [lines.first?.id, lines.last?.id]
        if newCount != context.coordinator.lastLineCount || ends != context.coordinator.lastEnds || search != context.coordinator.lastSearch {
            let attributed = buildAttributedString()
            textView.textStorage?.setAttributedString(attributed)
            context.coordinator.lastLineCount = newCount
            context.coordinator.lastEnds = ends
            context.coordinator.lastSearch = search

            if follow { context.coordinator.scrollToEnd() }
        }

        if jumpToken != context.coordinator.lastJumpToken {
            context.coordinator.lastJumpToken = jumpToken
            context.coordinator.scrollToEnd()
            if !follow { DispatchQueue.main.async { follow = true } }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var textView: NSTextView?
        var lastLineCount = 0
        var lastEnds: [Int?] = [nil, nil]
        var lastLines: [String] = []
        var staysAtEnd = false
        var lastSearch = ""
        var lastJumpToken = 0
        private weak var scrollView: NSScrollView?
        private var onUserScroll: ((Bool) -> Void)?
        private var scrollingProgrammatically = false
        private var token: NSObjectProtocol?
        private var sizeToken: NSObjectProtocol?

        deinit { for token in [token, sizeToken].compactMap({ $0 }) { NotificationCenter.default.removeObserver(token) } }

        /// Keeps the newest line in sight when the pane gets its size or
        /// changes it. Not for the log window, whose buffer is far longer.
        func followSize() {
            guard let scrollView else { return }
            scrollView.postsFrameChangedNotifications = true
            sizeToken = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: scrollView, queue: nil
            ) { [weak self] _ in
                guard let self, self.staysAtEnd else { return }
                self.scrollToEnd()
            }
        }

        /// Watches the clip view so a scroll by the user decides whether the
        /// view keeps following: away from the end pauses, back to it resumes.
        func observe(_ scrollView: NSScrollView, onUserScroll: @escaping (Bool) -> Void) {
            self.scrollView = scrollView
            self.onUserScroll = onUserScroll
            // Live-scroll notifications come only from the user (trackpad,
            // wheel, scroller), never from new text arriving or from our own
            // scroll to the end, so appending lines can't pause following.
            token = NotificationCenter.default.addObserver(
                forName: NSScrollView.didLiveScrollNotification, object: scrollView, queue: nil
            ) { [weak self] _ in
                guard let self, !self.scrollingProgrammatically else { return }
                let atEnd = self.isAtEnd
                DispatchQueue.main.async { self.onUserScroll?(atEnd) }
            }
        }

        var isAtEnd: Bool {
            guard let scrollView, let doc = scrollView.documentView else { return true }
            let visible = scrollView.contentView.bounds
            return visible.maxY >= doc.frame.height - 24
        }

        func scrollToEnd() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let textView = self.textView else { return }
                self.scrollingProgrammatically = true
                if let container = textView.textContainer {
                    textView.layoutManager?.ensureLayout(for: container)
                }
                let end = (textView.string as NSString).length
                textView.scrollRangeToVisible(NSRange(location: end, length: 0))
                self.scrollingProgrammatically = false
            }
        }
    }

    /// One distance between all lines, whatever fonts stand in them.
    static let lineHeight: CGFloat = 17

    /// A line that wraps goes on under its own text, not under the number.
    static func paragraph(indent: CGFloat, height: CGFloat = lineHeight) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = height
        style.maximumLineHeight = height
        style.headIndent = indent
        return style
    }

    func buildAttributedString() -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        let monoFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let lineNumFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let tsFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

        let defaultAttrs: [NSAttributedString.Key: Any] = [
            .font: monoFont,
            .foregroundColor: NSColor.textColor
        ]
        let lineNumAttrs: [NSAttributedString.Key: Any] = [
            .font: lineNumFont,
            .foregroundColor: NSColor(Theme.text3)
        ]
        let tsAttrs: [NSAttributedString.Key: Any] = [
            .font: tsFont,
            .foregroundColor: NSColor(Theme.text3)
        ]
        let errorAttrs: [NSAttributedString.Key: Any] = [
            .font: monoFont,
            .foregroundColor: NSColor(Theme.bad)
        ]
        let warnAttrs: [NSAttributedString.Key: Any] = [
            .font: monoFont,
            .foregroundColor: NSColor(Theme.warn)
        ]
        let highlightAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .bold),
            .foregroundColor: NSColor.textColor,
            .backgroundColor: NSColor.systemYellow.withAlphaComponent(0.4),
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ]

        let podFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)

        // The parts before the text have one font of fixed width, so their width
        // depends only on their length.
        var paragraphs: [Int: NSParagraphStyle] = [:]
        let letter = ("0" as NSString).size(withAttributes: [.font: lineNumFont]).width

        for (i, line) in lines.enumerated() {
            let start = result.length
            let lineNum = NSAttributedString(string: String(format: "%4d  ", line.id), attributes: lineNumAttrs)
            result.append(lineNum)

            // Pod name prefix for multi-pod streams
            if let podName = line.podName {
                let shortName = shortenPodName(podName)
                let podAttrs: [NSAttributedString.Key: Any] = [
                    .font: podFont,
                    .foregroundColor: line.podColor ?? NSColor.secondaryLabelColor
                ]
                result.append(NSAttributedString(string: "[\(shortName)]  ", attributes: podAttrs))
            }

            if let ts = line.timestamp {
                let formatted = formatTimestamp(ts)
                result.append(NSAttributedString(string: "\(formatted)  ", attributes: tsAttrs))
            }

            let lead = result.length - start
            let paragraph = paragraphs[lead] ?? Self.paragraph(indent: ceil(CGFloat(lead) * letter))
            paragraphs[lead] = paragraph

            let textAttrs: [NSAttributedString.Key: Any]
            switch line.level {
            case .error: textAttrs = errorAttrs
            case .warn: textAttrs = warnAttrs
            default: textAttrs = defaultAttrs
            }

            if !search.isEmpty {
                appendHighlighted(to: result, text: line.text, search: search, baseAttrs: textAttrs, highlightAttrs: highlightAttrs)
            } else {
                result.append(NSAttributedString(string: line.text, attributes: textAttrs))
            }

            if i < lines.count - 1 {
                result.append(NSAttributedString(string: "\n", attributes: defaultAttrs))
            }
            result.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: start, length: result.length - start))
        }

        return result
    }

    private func appendHighlighted(to result: NSMutableAttributedString, text: String, search: String, baseAttrs: [NSAttributedString.Key: Any], highlightAttrs: [NSAttributedString.Key: Any]) {
        var remaining = text[text.startIndex...]

        while let range = remaining.range(of: search, options: .caseInsensitive) {
            if range.lowerBound > remaining.startIndex {
                result.append(NSAttributedString(string: String(remaining[remaining.startIndex..<range.lowerBound]), attributes: baseAttrs))
            }
            result.append(NSAttributedString(string: String(remaining[range]), attributes: highlightAttrs))
            remaining = remaining[range.upperBound...]
        }

        if !remaining.isEmpty {
            result.append(NSAttributedString(string: String(remaining), attributes: baseAttrs))
        }
    }

    private func formatTimestamp(_ ts: String) -> String {
        guard ts.count >= 19,
              let tIdx = ts.firstIndex(of: "T") else { return ts }
        let timeStart = ts.index(after: tIdx)
        let timeEnd = ts.index(timeStart, offsetBy: 8, limitedBy: ts.endIndex) ?? ts.endIndex
        return String(ts[timeStart..<timeEnd])
    }

    /// Shorten pod name to just the unique suffix (e.g., "app-6f7b8c9d-x4k2p" → "x4k2p")
    private func shortenPodName(_ name: String) -> String {
        let parts = name.split(separator: "-")
        if parts.count >= 3 {
            return String(parts.suffix(1).joined())
        }
        return String(name.suffix(8))
    }
}

