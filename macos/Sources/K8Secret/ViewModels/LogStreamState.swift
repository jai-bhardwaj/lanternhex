import SwiftUI

/// Identifies a log stream window
struct LogStreamID: Codable, Hashable {
    let context: String
    let namespace: String
    let pod: String
    let container: String

    /// For deployment-level streaming: comma-separated pod names
    var isMultiPod: Bool { pod.contains(",") }
    var podNames: [String] { pod.split(separator: ",").map(String.init) }
}

// Pod color palette for multi-pod streaming
private let podColors: [NSColor] = [
    .systemCyan, .systemMint, .systemPink, .systemPurple,
    .systemYellow, .systemTeal, .systemIndigo, .systemOrange,
    .systemGreen, .systemBlue
].map { base in
    // Cyan or yellow on the light window can't be read, so there each is mixed
    // with black.
    NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? base : base.blended(withFraction: 0.6, of: .black) ?? base }
}

@MainActor
@Observable
final class LogStreamState {
    let id: LogStreamID
    private(set) var lines: [LogLine] = []
    var search: String = ""
    var levelFilter: LogLevel? = nil
    /// Connected and reading, also while the window is paused.
    var isStreaming = false
    /// Paused: the pods are still read, and what they write waits in `held`,
    /// so that Resume neither repeats a line nor loses one.
    private(set) var isPaused = false
    private(set) var heldCount = 0
    private var held: [(raw: String, podName: String?)] = []
    private var openStreams = 0
    var wrapLines = true
    var error: String?

    private var streamTasks: [Task<Void, Never>] = []
    private let client = K8sClient()
    private var lineCounter = 0
    private var podColorMap: [String: NSColor] = [:]

    /// How many lines scrolled out of the buffer — surfaced so the window can say
    /// the history is truncated instead of quietly pretending it's complete.
    private(set) var droppedLines = 0

    private static let maxLines = 10_000
    private static let trimBatch = 1_000

    struct LogLine: Identifiable {
        let id: Int
        let timestamp: String?
        let text: String
        let level: LogLevel
        let podName: String?
        let podColor: NSColor?
    }

    enum LogLevel: String, CaseIterable, Identifiable {
        case error = "ERROR"
        case warn = "WARN"
        case info = "INFO"
        case debug = "DEBUG"
        case trace = "TRACE"
        case other = "OTHER"

        var id: String { rawValue }

        var color: Color {
            switch self {
            // The app's own, which are dark enough on the light window too.
            // Green stays for "well", so debug isn't green.
            case .error: return Theme.bad
            case .warn: return Theme.warn
            case .info: return Theme.cpu
            case .debug: return Theme.memory
            case .trace, .other: return Theme.text2
            }
        }
    }

    /// Counts and pod names are maintained incrementally rather than recomputed.
    ///
    /// These were computed properties scanning the whole buffer, and every appended
    /// line invalidated the view — so a busy pod made SwiftUI walk up to 10,000
    /// lines three times per line received.
    private(set) var levelCounts: [LogLevel: Int] = [:]
    private var podNames: Set<String> = []
    private(set) var activePods: [String] = []

    var filteredLines: [LogLine] {
        // Still a scan, but only when a filter is actually engaged — and the common
        // case (no filter, no search) now returns the buffer untouched.
        guard levelFilter != nil || !search.isEmpty else { return lines }

        return lines.filter { line in
            if let level = levelFilter, line.level != level { return false }
            if !search.isEmpty, !line.text.localizedCaseInsensitiveContains(search) { return false }
            return true
        }
    }

    init(id: LogStreamID) {
        self.id = id
    }

    /// Counts starts and stops: a start that was still connecting when it was
    /// stopped must not open streams after that.
    private var turn = 0
    private var startTask: Task<Void, Never>?
    /// Read when the window is shown next: at first, and again if it was reading
    /// when it closed. A stream that was paused or has ended stays so.
    private var readsWhenShown = true

    /// May be called again while the window is open.
    func windowShown() {
        guard readsWhenShown else { return }
        readsWhenShown = false
        clear()     // the newest lines come again
        startTask = Task { [weak self] in await self?.start() }
    }

    func windowClosed() {
        if isStreaming, !isPaused { readsWhenShown = true }
        stop()
    }

    func pause() {
        guard isStreaming else { return }
        isPaused = true
    }

    func resume() {
        isPaused = false
        let waiting = held
        held.removeAll()
        heldCount = 0
        for line in waiting { appendLine(line.raw, podName: line.podName) }
    }

    /// After the stream ended or the window was closed while paused: the newest
    /// lines come again, so the old ones go first.
    func readAgain() async {
        guard !isStreaming else { return }
        clear()
        await start()
    }

    func start() async {
        guard !isStreaming else { return }
        isStreaming = true
        isPaused = false
        error = nil
        turn += 1
        let mine = turn

        do {
            _ = try await client.connect(context: id.context)
        } catch {
            guard mine == turn else { return }
            self.error = "Connection failed: \(error.localizedDescription)"
            isStreaming = false
            return
        }

        guard mine == turn else { return }

        if id.isMultiPod {
            // Multi-pod streaming (deployment-level)
            let pods = id.podNames
            openStreams = pods.count
            for (i, podName) in pods.enumerated() {
                podColorMap[podName] = podColors[i % podColors.count]
                let task = Task { [weak self] in
                    guard let self else { return }
                    do {
                        let container = self.id.container.isEmpty ? nil : self.id.container
                        try await self.client.streamPodLogs(
                            namespace: self.id.namespace,
                            name: podName,
                            container: container,
                            tailLines: 50
                        ) { line in
                            Task { @MainActor [weak self] in
                                self?.appendLine(line, podName: podName)
                            }
                        }
                    } catch {
                        if !Task.isCancelled {
                            await MainActor.run {
                                self.appendLine("[stream ended: \(error.localizedDescription)]", podName: podName)
                            }
                        }
                    }
                    await MainActor.run {
                        guard mine == self.turn else { return }
                        self.openStreams -= 1
                        if self.openStreams == 0 { self.ended() }
                    }
                }
                streamTasks.append(task)
            }
        } else {
            // Single pod streaming
            let task = Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.client.streamPodLogs(
                        namespace: self.id.namespace,
                        name: self.id.pod,
                        container: self.id.container,
                        tailLines: 200
                    ) { line in
                        Task { @MainActor [weak self] in
                            self?.appendLine(line)
                        }
                    }
                    await MainActor.run {
                        if mine == self.turn { self.ended() }
                    }
                } catch {
                    if !Task.isCancelled {
                        await MainActor.run {
                            guard mine == self.turn else { return }
                            self.error = error.localizedDescription
                            self.ended()
                        }
                    }
                }
            }
            streamTasks.append(task)
        }
    }

    /// The pod stopped writing. What waited is shown: nothing more will come.
    private func ended() {
        isStreaming = false
        resume()
    }

    func stop() {
        turn += 1
        startTask?.cancel()
        for task in streamTasks { task.cancel() }
        streamTasks.removeAll()
        isStreaming = false
    }

    func clear() {
        lines.removeAll()
        levelCounts.removeAll()
        podNames.removeAll()
        activePods.removeAll()
        lineCounter = 0
        droppedLines = 0
        held.removeAll()
        heldCount = 0
    }

    /// Non-private so buffer accounting can be tested without a live stream.
    func appendLine(_ raw: String, podName: String? = nil) {
        if isPaused {
            held.append((raw, podName))
            if held.count > Self.maxLines + Self.trimBatch {
                let excess = held.count - Self.maxLines
                held.removeFirst(excess)
                droppedLines += excess
            }
            heldCount = held.count
            return
        }
        lineCounter += 1
        let (ts, text) = parseTimestamp(raw)
        let level = detectLevel(text)
        let color = podName.flatMap { podColorMap[$0] }

        lines.append(LogLine(id: lineCounter, timestamp: ts, text: text, level: level, podName: podName, podColor: color))
        levelCounts[level, default: 0] += 1

        if let podName, podNames.insert(podName).inserted {
            activePods = podNames.sorted()
        }

        // Trim in batches. Dropping one line at a time made every append past the
        // cap an O(n) memmove of the whole buffer.
        if lines.count > Self.maxLines + Self.trimBatch {
            let excess = lines.count - Self.maxLines
            for dropped in lines.prefix(excess) {
                if let count = levelCounts[dropped.level] {
                    levelCounts[dropped.level] = count > 1 ? count - 1 : nil
                }
            }
            lines.removeFirst(excess)
            droppedLines += excess
        }
    }

    private func parseTimestamp(_ line: String) -> (String?, String) {
        guard line.count > 30,
              line[line.index(line.startIndex, offsetBy: 4)] == "-",
              line[line.index(line.startIndex, offsetBy: 10)] == "T" else {
            return (nil, line)
        }
        if let spaceIdx = line.firstIndex(of: " ") {
            let ts = String(line[line.startIndex..<spaceIdx])
            let rest = String(line[line.index(after: spaceIdx)...])
            return (ts, rest)
        }
        return (nil, line)
    }

    private func detectLevel(_ text: String) -> LogLevel {
        let upper = text.uppercased()
        let prefix = String(upper.prefix(80))

        if prefix.contains("ERROR") || prefix.contains("FATAL") || prefix.contains("PANIC") { return .error }
        if prefix.contains("WARN") { return .warn }
        if prefix.contains("DEBUG") { return .debug }
        if prefix.contains("TRACE") { return .trace }
        if prefix.contains("INFO") { return .info }
        return .other
    }
}
