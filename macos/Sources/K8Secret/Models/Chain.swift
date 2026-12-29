import Foundation

/// ⌘K as a chain: cluster › namespace › type › resource › what to do with it.
///
/// Every step narrows the next one. Tab adds the highlighted row as a step;
/// typing the steps as words ("shop checkout logs") reaches the same row
/// without it. This file only finds rows and says what each one does. It knows
/// nothing of the window, so all of it can be tested without one.
enum Chain {
    /// A resource as the palette sees it: names and states, never a value.
    struct Thing: Identifiable, Hashable {
        enum State { case fine, starting, broken }

        let kind: ResourceType
        let namespace: String
        let name: String
        var state: State = .fine
        /// What is wrong with it, in a few words. Empty when nothing is.
        var note = ""
        /// Key names of a secret or configmap.
        var keys: [String] = []
        /// Wanted replicas of a deployment.
        var replicas = 0
        /// The service's first port, or nil without one.
        var port: Int? = nil
        var suspended = false
        /// The ids of what belongs to it: a deployment's pods, services and secrets.
        var related: Set<String> = []

        var id: String { Self.id(kind, namespace, name) }
        static func id(_ kind: ResourceType, _ namespace: String, _ name: String) -> String {
            "\(kind.rawValue)/\(namespace)/\(name)"
        }
    }

    enum Action: Hashable {
        case open, logs, shell, liveTail, restart, rollBack, history, scale
        case portForward, runNow, suspend, resume, copyKey(String), events, yaml, copyCommand, delete

        var title: String {
            switch self {
            case .open: "Open"
            case .logs: "Logs"
            case .shell: "Shell"
            case .liveTail: "Live logs"
            case .restart: "Restart…"
            case .rollBack: "Roll back…"
            case .history: "History"
            case .scale: "Scale"
            case .portForward: "Port forward"
            case .runNow: "Run now"
            case .suspend: "Suspend"
            case .resume: "Resume"
            case .copyKey(let key): "Copy \(key)"
            case .events: "Events"
            case .yaml: "YAML"
            case .copyCommand: "Copy kubectl command"
            case .delete: "Delete…"
            }
        }

        /// Other words people type for it.
        var also: [String] {
            switch self {
            case .open: ["show", "view"]
            case .logs: ["tail"]
            case .shell: ["exec", "terminal"]
            case .liveTail: ["tail"]
            case .restart: ["rollout"]
            case .rollBack: ["undo", "revert"]
            case .history: ["rollouts", "changes", "diff"]
            case .scale: ["replicas"]
            case .portForward: ["localhost"]
            case .runNow: ["trigger", "start"]
            case .suspend: ["pause", "stop"]
            case .resume: ["unpause"]
            case .copyKey, .events: []
            case .yaml: ["manifest"]
            case .copyCommand: ["terminal"]
            case .delete: ["remove", "kill"]
            }
        }

        var icon: String {
            switch self {
            case .open: "arrow.up.right"
            case .logs, .liveTail: "text.alignleft"
            case .shell: "terminal"
            case .restart: "arrow.clockwise"
            case .rollBack: "arrow.uturn.backward"
            case .history: "clock.arrow.circlepath"
            case .scale: "arrow.up.and.down"
            case .portForward: "cable.connector"
            case .runNow, .resume: "play"
            case .suspend: "pause"
            case .copyKey, .copyCommand: "doc.on.doc"
            case .events: "waveform.path.ecg"
            case .yaml: "curlybraces"
            case .delete: "trash"
            }
        }

        /// Changes the cluster, so it waits until there is a connection.
        var writes: Bool {
            switch self {
            case .restart, .rollBack, .scale, .runNow, .suspend, .resume, .delete: true
            default: false
            }
        }
    }

    enum Link: Hashable {
        case cluster(String), namespace(String), kind(ResourceType), thing(Thing), scale(Thing)

        var title: String {
            switch self {
            case .cluster(let name), .namespace(let name): name
            case .kind(let kind): kind.rawValue
            case .thing(let thing): thing.name
            case .scale: "Scale"
            }
        }
    }

    /// What Return does with a row.
    enum Move: Equatable {
        /// A nil cluster is the one on screen, a nil namespace all of them, and
        /// a nil kind the Overview.
        case go(cluster: String?, namespace: String?, kind: ResourceType?)
        case act(Action, Thing)
        case scale(Thing, to: Int)
        /// Connects to another cluster first and then asks it for these words.
        case search(cluster: String, words: String)
        case screen(AppDestination)
    }

    struct Option: Identifiable, Equatable {
        let id: String
        var group = ""
        let trail: [String]
        var note = ""
        let icon: String
        var state = Thing.State.fine
        /// The steps Tab adds. Empty when there is nothing further.
        var links: [Link] = []
        let move: Move
        var score = 0.0
        /// The cluster this row switches to: its name is never cut.
        var cluster: String? = nil
    }

    struct Cluster: Hashable {
        let name: String
        var production = false
    }

    static let most = 60
    static let replicas = 0...500

    // MARK: How well a word fits

    /// Whole 6, start 4, start of a part 3, inside 1, one typo away 0.5.
    static func fit(_ word: [UInt8], _ text: [UInt8], loose: Bool) -> Double {
        guard !word.isEmpty, !text.isEmpty else { return 0 }
        if word == text { return 6 }
        if let at = firstPlace(of: word, in: text) {
            if at == 0 { return 4 }
            if !isLetterOrDigit(text[at - 1]) { return 3 }
            if startsPart(word, text) { return 3 }
            if word.count > 2 { return 1 }
            return 0
        }
        guard loose, word.count > 3 else { return 0 }
        for part in text.split(whereSeparator: { !isLetterOrDigit($0) }) {
            if oneOff(word, Array(part)) || oneOff(word, Array(part.prefix(word.count))) { return 0.5 }
        }
        return 0
    }

    static func fit(_ word: String, _ text: String, loose: Bool = false) -> Double {
        fit(Array(word.lowercased().utf8), Array(text.lowercased().utf8), loose: loose)
    }

    private static func isLetterOrDigit(_ c: UInt8) -> Bool {
        (97...122).contains(c) || (48...57).contains(c) || c > 127
    }

    private static func matches(_ word: [UInt8], _ text: [UInt8], at start: Int) -> Bool {
        guard start + word.count <= text.count else { return false }
        for i in 0..<word.count where text[start + i] != word[i] { return false }
        return true
    }

    private static func firstPlace(of word: [UInt8], in text: [UInt8]) -> Int? {
        guard word.count <= text.count else { return nil }
        for start in 0...(text.count - word.count) where text[start] == word[0] && matches(word, text, at: start) {
            return start
        }
        return nil
    }

    /// "api" stands inside "capi-api": the later, better place counts.
    private static func startsPart(_ word: [UInt8], _ text: [UInt8]) -> Bool {
        for start in 1..<text.count where !isLetterOrDigit(text[start - 1]) && matches(word, text, at: start) {
            return true
        }
        return false
    }

    /// One letter more, less, different or swapped with its neighbour.
    static func oneOff(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard abs(a.count - b.count) <= 1 else { return false }
        var i = 0
        while i < a.count, i < b.count, a[i] == b[i] { i += 1 }
        func rest(_ x: [UInt8], _ from: Int) -> ArraySlice<UInt8> { x[min(from, x.count)...] }
        if rest(a, i + 1).elementsEqual(rest(b, i + 1)) { return true }
        if rest(a, i).elementsEqual(rest(b, i + 1)) || rest(a, i + 1).elementsEqual(rest(b, i)) { return true }
        return i + 1 < a.count && i + 1 < b.count && a[i] == b[i + 1] && a[i + 1] == b[i]
            && rest(a, i + 2).elementsEqual(rest(b, i + 2))
    }

    static func words(_ query: String) -> [String] {
        query.lowercased().split { $0.isWhitespace || $0 == "/" || $0 == ">" || $0 == "›" }.map(String.init)
    }

    // MARK: What can be done with a resource

    static func actions(for thing: Thing) -> [Action] {
        let copies = thing.keys.map(Action.copyKey)
        switch thing.kind {
        case .pods:
            return [.open, .logs, .shell, .events, .yaml, .copyCommand, .delete]
        case .deployments:
            return [.open, .liveTail, .restart, .rollBack, .history, .scale, .events, .yaml, .copyCommand]
        case .services:
            return [.open] + (thing.port == nil ? [] : [.portForward]) + [.yaml, .copyCommand]
        case .cronjobs:
            return [.open] + (thing.suspended ? [.resume] : [.runNow, .suspend]) + [.yaml, .copyCommand]
        case .ingresses:
            return [.open, .yaml, .copyCommand]
        case .secrets, .configmaps:
            return [.open] + copies + [.yaml, .copyCommand]
        }
    }

    static func note(of action: Action, on thing: Thing) -> String {
        switch action {
        case .scale: "Now \(thing.replicas)"
        case .portForward: thing.port.map { "Port \($0)" } ?? ""
        case .copyKey: thing.kind == .secrets ? "Leaves the clipboard in 45 seconds" : ""
        default: ""
        }
    }
}

extension ResourceType {
    var singular: String {
        switch self {
        case .deployments: "Deployment"
        case .pods: "Pod"
        case .cronjobs: "CronJob"
        case .services: "Service"
        case .ingresses: "Ingress"
        case .secrets: "Secret"
        case .configmaps: "ConfigMap"
        }
    }

    /// kubectl's own short name.
    var short: String {
        switch self {
        case .deployments: "deploy"
        case .pods: "po"
        case .cronjobs: "cj"
        case .services: "svc"
        case .ingresses: "ing"
        case .secrets: "secret"
        case .configmaps: "cm"
        }
    }
}

/// Everything the palette can reach, with its text made ready once. A cluster
/// with thousands of pods is searched again at every letter.
struct ChainIndex {
    typealias Option = Chain.Option
    typealias Thing = Chain.Thing

    private struct Entry {
        let thing: Thing
        let name: [UInt8], namespace: [UInt8]
        let note: [[UInt8]], keys: [[UInt8]]
    }

    private static func text(_ s: String) -> [UInt8] { Array(s.lowercased().utf8) }
    private static let kindTexts: [ResourceType: [[UInt8]]] = Dictionary(uniqueKeysWithValues: ResourceType.allCases.map {
        ($0, [text($0.rawValue), text($0.short)])
    })
    private static let actionTexts: [Chain.Action: [[UInt8]]] = {
        let all: [Chain.Action] = [.open, .logs, .shell, .liveTail, .restart, .rollBack, .history, .scale, .portForward,
                                   .runNow, .suspend, .resume, .events, .yaml, .copyCommand, .delete]
        return Dictionary(uniqueKeysWithValues: all.map { ($0, texts(uncached: $0)) })
    }()
    private static func texts(uncached action: Chain.Action) -> [[UInt8]] { ([action.title] + action.also).map(text) }
    private static func texts(_ action: Chain.Action) -> [[UInt8]] { actionTexts[action] ?? texts(uncached: action) }
    /// Every word an action answers to, to pass quickly over resources when no
    /// typed word is one.
    private static let verbs: [[UInt8]] = actionTexts.values.flatMap { $0 } + [text("copy")]

    let cluster: String
    let clusters: [Chain.Cluster]
    let namespaces: [String]
    private let entries: [Entry]
    private let byID: [String: Int]
    private let counts: [String: Int]

    init(cluster: String, clusters: [Chain.Cluster], namespaces: [String], things: [Thing]) {
        self.cluster = cluster
        self.clusters = clusters
        self.namespaces = namespaces
        entries = things.map { t in
            Entry(thing: t, name: Self.text(t.name), namespace: Self.text(t.namespace),
                  note: t.note.split(separator: " ").map { Self.text(String($0)) }, keys: t.keys.map(Self.text))
        }
        byID = Dictionary(things.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var counts: [String: Int] = [:]
        for t in things {
            counts[t.kind.rawValue, default: 0] += 1
            counts["\(t.kind.rawValue)/\(t.namespace)", default: 0] += 1
        }
        self.counts = counts
    }

    func thing(_ kind: ResourceType, _ namespace: String, _ name: String) -> Thing? {
        byID[Thing.id(kind, namespace, name)].map { entries[$0].thing }
    }

    /// The rows for these steps and words, best first, at most `Chain.most`.
    func options(links: [Chain.Link], query: String) -> [Option] {
        if case .scale(let thing)? = links.last { return scales(thing, query) }
        let words = Chain.words(query)
        var found = find(links, words, loose: false)
        if found.isEmpty, !words.isEmpty { found = find(links, words, loose: true) }
        // Swift's sort may swap equal rows, so their order is part of it.
        let numbered = found.enumerated()
        if !words.isEmpty {
            return numbered.sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }
                .prefix(Chain.most).map(\.element)
        }
        let order = Self.order(links)
        func rank(_ o: Option) -> Int { order.firstIndex(of: o.group) ?? order.count }
        return numbered.sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .prefix(Chain.most).map(\.element)
    }

    private static func order(_ links: [Chain.Link]) -> [String] {
        guard let last = links.last else { return ["Needs attention", "Go to", "Clusters", "Namespaces"] }
        if case .thing = last { return ["Do", "Connected to it"] }
        let kind = links.contains { if case .kind = $0 { true } else { false } }
        return kind ? ["", "Resources", "Types", "Namespaces"] : ["", "Types", "Namespaces", "Resources"]
    }

    // MARK: Finding

    private func best(_ word: [UInt8], _ texts: [[UInt8]], _ loose: Bool) -> Double {
        var top = 0.0
        for t in texts { top = max(top, Chain.fit(word, t, loose: loose)) }
        return top
    }

    private func scales(_ thing: Thing, _ query: String) -> [Option] {
        let now = thing.replicas, typed = query.trimmingCharacters(in: .whitespaces)
        let numbers: [Int]
        if typed.isEmpty {
            numbers = [now + 1, now + 2] + (now > 1 ? [now - 1] : []) + [0]
        } else if typed.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(typed) {
            numbers = [n]
        } else {
            numbers = []
        }
        return numbers.filter { $0 != now && Chain.replicas.contains($0) }.map { n in
            Option(id: "scale:\(n)", group: "\(thing.name) has \(now) now",
                   trail: [n == 0 ? "Stop every pod…" : "\(n) \(n == 1 ? "replica" : "replicas")"],
                   icon: Chain.Action.scale.icon, move: .scale(thing, to: n))
        }
    }

    private func resource(_ t: Thing, group: String, score: Double = 0) -> Option {
        Option(id: t.id, group: group, trail: [t.name], note: "\(t.kind.singular) in \(t.namespace)", icon: t.kind.icon,
               state: t.state, links: [.thing(t)], move: .act(.open, t), score: score)
    }

    private func option(_ action: Chain.Action, on t: Thing, group: String, whole: Bool, score: Double) -> Option {
        var links: [Chain.Link] = []
        if action == .scale { links = (whole ? [.thing(t)] : []) + [.scale(t)] }
        return Option(id: whole ? "\(t.id):\(action.title)" : "do:\(action.title)", group: group,
                      trail: (whole ? [t.name] : []) + [action.title],
                      note: whole ? "\(t.kind.singular) in \(t.namespace)" : Chain.note(of: action, on: t),
                      icon: action.icon, state: whole ? t.state : .fine, links: links, move: .act(action, t), score: score)
    }

    private func find(_ links: [Chain.Link], _ typed: [String], loose: Bool) -> [Option] {
        let words = typed.map(Self.text)
        if case .thing(let thing)? = links.last { return about(thing, words, loose) }

        var cluster: String?, namespace: String?, kind: ResourceType?
        for link in links {
            switch link {
            case .cluster(let name): cluster = name
            case .namespace(let name): namespace = name
            case .kind(let k): kind = k
            case .thing, .scale: break
            }
        }
        if let cluster { return elsewhere(cluster, typed, words, kind, loose) }

        var out: [Option] = []
        if words.isEmpty, !links.isEmpty {
            let title = kind.map { "Show \($0.rawValue)" } ?? "Show the \(namespace ?? "") namespace"
            out.append(Option(id: "here", trail: [title], note: kind != nil ? namespace.map { "in \($0)" } ?? "" : "",
                              icon: kind?.icon ?? AppDestination.overview.icon,
                              move: .go(cluster: nil, namespace: namespace, kind: kind ?? (namespace == nil ? nil : .pods))))
        }
        out += scopes(words, namespace, kind, loose)
        if links.isEmpty { out += otherClusters(typed, words, loose) }
        out += resources(words, namespace, kind, loose)
        return out
    }

    /// The actions of one resource, and what belongs to it.
    private func about(_ thing: Thing, _ words: [[UInt8]], _ loose: Bool) -> [Option] {
        var out: [Option] = []
        func score(_ texts: [[UInt8]]) -> Double? {
            var sum = 0.0
            for w in words {
                let f = best(w, texts, loose)
                if f == 0 { return nil }
                sum += f
            }
            return sum
        }
        for action in Chain.actions(for: thing) {
            guard let fits = score(Self.texts(action)) else { continue }
            out.append(option(action, on: thing, group: "Do", whole: false, score: fits + 1))
        }
        let near = thing.related.compactMap { byID[$0] }.sorted()
        for i in near {
            let e = entries[i]
            guard let fits = score([e.name] + (Self.kindTexts[e.thing.kind] ?? [])) else { continue }
            out.append(resource(e.thing, group: "Connected to it", score: fits))
        }
        return out
    }

    /// Any mix of namespace and type that the typed words name, and the screens.
    private func scopes(_ words: [[UInt8]], _ inNamespace: String?, _ inKind: ResourceType?, _ loose: Bool) -> [Option] {
        var out: [Option] = []
        func said(_ texts: [[UInt8]]) -> Bool { words.isEmpty || words.contains { best($0, texts, loose) > 0 } }
        let spaces = inNamespace != nil ? [] : namespaces.filter { said([Self.text($0)]) }
        let kinds = inKind != nil ? [] : ResourceType.allCases.filter { said(Self.kindTexts[$0] ?? []) }

        if inNamespace == nil, inKind == nil {
            for screen in [AppDestination.overview, .events] {
                let text = Self.text(screen.title)
                let fits = words.map { Chain.fit($0, text, loose: loose) }
                guard fits.allSatisfy({ $0 > 0 }) else { continue }
                out.append(Option(id: "go:\(screen.title)", group: words.isEmpty ? "Go to" : "", trail: [screen.title],
                                  icon: screen.icon, move: .screen(screen), score: fits.reduce(0, +) * 1.5))
            }
        }
        for n in [nil] + spaces.map(Optional.some) {
            for k in [nil] + kinds.map(Optional.some) {
                var parts: [[[UInt8]]] = []
                if let n { parts.append([Self.text(n)]) }
                if let k { parts.append(Self.kindTexts[k] ?? []) }
                guard !parts.isEmpty, !(words.isEmpty && parts.count > 1) else { continue }
                let fits = words.map { w in parts.map { best(w, $0, loose) } }
                if !words.isEmpty {
                    // Every word names a part, and every part is named best by a word of its own.
                    guard words.count >= parts.count, fits.allSatisfy({ $0.contains { $0 > 0 } }),
                          parts.indices.allSatisfy({ i in fits.contains { $0[i] > 0 && $0[i] == $0.max() } }) else { continue }
                }
                let space = n ?? inNamespace
                let count = k.map { counts[[$0.rawValue, space].compactMap { $0 }.joined(separator: "/")] ?? 0 } ?? 0
                if k != nil, count == 0, parts.count > 1 { continue }
                var links: [Chain.Link] = []
                if let n { links.append(.namespace(n)) }
                if let k { links.append(.kind(k)) }
                let group = !words.isEmpty ? "" : n != nil ? "Namespaces" : inNamespace == nil && inKind == nil ? "Go to" : "Types"
                out.append(Option(id: "to:\(n ?? ""):\(k?.rawValue ?? "")", group: group,
                                  trail: [n, k?.rawValue].compactMap { $0 },
                                  note: k == nil ? "Namespace" : count == 0 ? "" : count.formatted(),
                                  icon: k?.icon ?? "folder", links: links,
                                  move: .go(cluster: nil, namespace: space, kind: k ?? inKind ?? .pods),
                                  score: fits.reduce(0) { $0 + ($1.max() ?? 0) } * 1.5))
            }
        }
        return out
    }

    /// Only the cluster on screen has been read. A word that names another one
    /// offers to go there and take the other words along.
    private func otherClusters(_ typed: [String], _ words: [[UInt8]], _ loose: Bool) -> [Option] {
        var out: [Option] = []
        for c in clusters where c.name != cluster {
            let text = Self.text(c.name)
            let fits = words.map { Chain.fit($0, text, loose: loose) }
            let kind = c.production ? "Production cluster" : "Cluster"
            if fits.allSatisfy({ $0 > 0 }) {
                out.append(Option(id: "cluster:\(c.name)", group: words.isEmpty ? "Clusters" : "",
                                  trail: ["Switch cluster → \(c.name)"], note: kind, icon: "arrow.left.arrow.right",
                                  links: [.cluster(c.name)], move: .go(cluster: c.name, namespace: nil, kind: nil),
                                  score: fits.reduce(0, +) * 1.5, cluster: c.name))
            } else if zip(words, fits).contains(where: { $0.count > 2 && $1 >= 4 }) {
                let rest = zip(typed, fits).filter { $1 < 4 }.map(\.0)
                out += elsewhere(c.name, rest, rest.map(Self.text), nil, loose, whole: true)
                    .map { var o = $0; o.score += fits.reduce(0, +); return o }
            }
        }
        return out
    }

    /// Steps inside a cluster that has not been read yet.
    private func elsewhere(_ name: String, _ typed: [String], _ words: [[UInt8]], _ inKind: ResourceType?,
                           _ loose: Bool, whole: Bool = false) -> [Option] {
        var out: [Option] = []
        if words.isEmpty {
            out.append(Option(id: "here", trail: [inKind.map { "Show \($0.rawValue)" } ?? "Switch to \(name)"],
                              note: inKind == nil ? "" : "on \(name)", icon: inKind?.icon ?? "arrow.left.arrow.right",
                              move: .go(cluster: name, namespace: nil, kind: inKind), cluster: inKind == nil ? name : nil))
        }
        if inKind == nil {
            for kind in ResourceType.allCases {
                let fits = words.map { best($0, Self.kindTexts[kind] ?? [], loose) }
                guard fits.allSatisfy({ $0 > 0 }) else { continue }
                out.append(Option(id: "to:\(name):\(kind.rawValue)", group: words.isEmpty ? "Types" : "",
                                  trail: (whole ? [name] : []) + [kind.rawValue], note: "Connects first", icon: kind.icon,
                                  links: (whole ? [.cluster(name)] : []) + [.kind(kind)],
                                  move: .go(cluster: name, namespace: nil, kind: kind), score: fits.reduce(0, +) * 1.5))
            }
        }
        if !words.isEmpty {
            let all = (inKind.map { [$0.short] } ?? []) + typed
            out.append(Option(id: "search:\(name)", trail: (whole ? [name] : []) + ["Look for “\(typed.joined(separator: " "))”"],
                              note: "Connects first", icon: "magnifyingglass",
                              move: .search(cluster: name, words: all.joined(separator: " ")), score: 1))
        }
        return out
    }

    /// Resources, and a resource with something to do. Only the best become
    /// rows; a large cluster has thousands that fit.
    private func resources(_ words: [[UInt8]], _ inNamespace: String?, _ inKind: ResourceType?, _ loose: Bool) -> [Option] {
        if words.isEmpty {
            let scoped = inNamespace != nil || inKind != nil
            return entries.lazy.filter { e in
                (inNamespace == nil || e.thing.namespace == inNamespace) && (inKind == nil || e.thing.kind == inKind)
                    && (scoped || e.thing.state == .broken)
            }
            .prefix(scoped ? Chain.most : 5)
            .map { resource($0.thing, group: scoped ? "Resources" : "Needs attention") }
        }
        let anyVerb = words.map { best($0, Self.verbs, loose) > 0 }
        var hits: [(score: Double, entry: Int, action: Chain.Action?)] = []
        var name = [Double](repeating: 0, count: words.count), about = name, does = name
        for (i, e) in entries.enumerated() {
            if let inNamespace, e.thing.namespace != inNamespace { continue }
            if let inKind, e.thing.kind != inKind { continue }
            let kinds = Self.kindTexts[e.thing.kind] ?? []
            var named = false, all = true
            for w in words.indices {
                name[w] = Chain.fit(words[w], e.name, loose: loose) * 2
                named = named || name[w] > 0
                about[w] = max(name[w], Chain.fit(words[w], e.namespace, loose: loose), best(words[w], kinds, loose),
                               best(words[w], e.note, loose))
                all = all && about[w] > 0
            }
            if all {
                let whole = typedName(words) == e.name ? 4.0 : 0
                hits.append((about.reduce(0, +) + whole, i, nil))
            }
            let inKeys = !e.keys.isEmpty && words.contains { w in w.count > 2 && e.keys.contains { Chain.fit(w, $0, loose: false) > 0 } }
            guard named || inKeys, words.count > 1 || inKeys,
                  inKeys || words.indices.contains(where: { about[$0] == 0 && anyVerb[$0] }) else { continue }
            for action in Chain.actions(for: e.thing) {
                let texts = Self.texts(action)
                var fits = true, needed = false, score = 0.0
                for w in words.indices {
                    does[w] = words[w].count > 1 ? best(words[w], texts, loose) : 0
                    fits = fits && (does[w] > 0 || about[w] > 0)
                    needed = needed || (does[w] > 0 && about[w] == 0)
                    score += max(does[w], about[w])
                }
                if fits, needed { hits.append((score, i, action)) }
            }
        }
        return hits.enumerated().sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }
            .prefix(Chain.most).map { _, hit in
                let thing = entries[hit.entry].thing
                return hit.action.map { option($0, on: thing, group: "", whole: true, score: hit.score) }
                    ?? resource(thing, group: "", score: hit.score)
            }
    }

    private func typedName(_ words: [[UInt8]]) -> [UInt8] { Array(words.joined(separator: [45])) }
}
