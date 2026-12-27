import Foundation
import Network
import XCTest

/// A pretend API server on 127.0.0.1, for tests that must see which requests
/// arrive, and in which cluster. Plain HTTP, one queue, invented data only.
final class FakeCluster: @unchecked Sendable {
    enum Reply {
        case json(Int, [String: Any])
        /// A log.
        case text(String)
        /// Never answer; the client has to give up or be cut off.
        case silence
        /// Take the request, then close the connection without a word.
        case hangUp
        /// Answer after a delay.
        case late(Double, [String: Any])
    }

    struct Request {
        let method: String, path: String, authorization: String?, watching: Bool, body: Data
        let at = Date()
    }

    private var listener: NWListener!
    private let port: NWEndpoint.Port
    private var frozen = false
    private var held: [() -> Void] = []
    private let queue = DispatchQueue(label: "fake-cluster")
    private var seen: [Request] = []
    private var open: [NWConnection] = []
    private let answer: (String, String) -> Reply
    /// Lists are answered, but watching them is refused.
    var refusesWatch = false
    /// Watches stay open this long and then end the normal way, as a real
    /// server's do. Without it they end at once.
    var watchLasts: Double?

    /// Followed logs stay open and get a line now and then, until the client goes.
    private var following: Set<ObjectIdentifier> = []
    var openLogStreams: Int { queue.sync { following.count } }

    /// `answer` gets the method and the path without its query.
    init(_ answer: @escaping (String, String) -> Reply) throws {
        self.answer = answer
        // A free port, kept for the life of this cluster so that it can come back on it.
        let probe = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in(sin_len: 16, sin_family: sa_family_t(AF_INET), sin_port: 0,
                                  sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
        var size = socklen_t(16)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(probe, $0, size); _ = getsockname(probe, $0, &size) }
        }
        close(probe)
        port = NWEndpoint.Port(rawValue: UInt16(bigEndian: address.sin_port))!
        try start()
    }

    /// Listen, also again after `stop()`, on the same port.
    func start() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.open.append(connection)
            connection.start(queue: self.queue)
            self.read(connection, Data())
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success else {
            throw NSError(domain: "FakeCluster", code: 1)
        }
    }

    /// Like a paused virtual machine: connections stay open and requests are
    /// taken, but nothing is answered until `thaw()`.
    func freeze() { queue.sync { frozen = true } }
    func thaw() { queue.sync { frozen = false; held.forEach { $0() }; held = [] } }

    var server: String { "http://127.0.0.1:\(port.rawValue)" }
    var requests: [Request] { queue.sync { seen } }
    var paths: [String] { requests.map(\.path) }
    var writes: [Request] { requests.filter { $0.method != "GET" } }

    /// Returns once nothing is accepted any more.
    func stop() {
        if case .cancelled = listener.state {} else {
            let gone = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { if case .cancelled = $0 { gone.signal() } }
            listener.cancel()
            _ = gone.wait(timeout: .now() + 5)
        }
        queue.sync { open.forEach { $0.cancel() }; open = []; held = []; frozen = false }
    }

    private func read(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self else { return }
            guard let data, error == nil else { self.following.remove(ObjectIdentifier(connection)); return }
            var buffer = buffer + data
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let lines = String(decoding: buffer[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                func header(_ name: String) -> String? {
                    lines.first { $0.lowercased().hasPrefix(name + ":") }
                        .map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) }
                }
                let length = Int(header("content-length") ?? "") ?? 0
                if buffer.distance(from: end.upperBound, to: buffer.endIndex) >= length {
                    let body = Data(buffer[end.upperBound...].prefix(length))
                    buffer = Data(buffer[end.upperBound...].dropFirst(length))
                    let words = lines[0].split(separator: " ").map(String.init)
                    let path = words[1].components(separatedBy: "?")[0]
                    self.seen.append(Request(method: words[0], path: path, authorization: header("authorization"),
                                             watching: words[1].contains("watch=true"), body: body))
                    let watching = words[1].contains("watch=true")
                    let answer = { [weak self] in
                        guard let self else { return }
                        if words[1].contains("follow=true") { return self.follow(on: connection) }
                        if watching, !self.refusesWatch, let lasts = self.watchLasts {
                            return self.watch(for: lasts, on: connection)
                        }
                        self.reply(self.refusesWatch && watching ? Self.forbidden : self.answer(words[0], path), on: connection)
                    }
                    if self.frozen { self.held.append(answer) } else { answer() }
                }
            }
            if !done { self.read(connection, buffer) }
        }
    }

    private func follow(on connection: NWConnection) {
        following.insert(ObjectIdentifier(connection))
        let line = String(repeating: "x", count: 1023)      // macOS holds a few bytes back
        connection.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nTransfer-Encoding: chunked\r\n\r\n400\r\n\(line)\n\r\n".utf8),
                        completion: .contentProcessed { _ in })
    }

    private func watch(for seconds: Double, on connection: NWConnection) {
        let bookmark = #"{"type":"BOOKMARK","object":{"metadata":{"resourceVersion":"2"}}}"# + "\n"
        let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\n\r\n"
        connection.send(content: Data((head + String(bookmark.utf8.count, radix: 16) + "\r\n" + bookmark + "\r\n").utf8),
                        completion: .contentProcessed { _ in })
        queue.asyncAfter(deadline: .now() + seconds) {
            connection.send(content: Data("0\r\n\r\n".utf8), completion: .contentProcessed { _ in })
        }
    }

    private func reply(_ reply: Reply, on connection: NWConnection) {
        func send(_ code: Int, _ body: [String: Any]) {
            let data = try! JSONSerialization.data(withJSONObject: body)
            let head = "HTTP/1.1 \(code) X\r\nContent-Type: application/json\r\nContent-Length: \(data.count)\r\n\r\n"
            connection.send(content: Data(head.utf8) + data, completion: .contentProcessed { _ in })
        }
        switch reply {
        case .json(let code, let body): send(code, body)
        case .text(let text):
            let data = Data(text.utf8)
            let head = "HTTP/1.1 200 X\r\nContent-Type: text/plain\r\nContent-Length: \(data.count)\r\n\r\n"
            connection.send(content: Data(head.utf8) + data, completion: .contentProcessed { _ in })
        case .silence: break
        case .hangUp: connection.cancel()
        case .late(let seconds, let body): queue.asyncAfter(deadline: .now() + seconds) { send(200, body) }
        }
    }

    // MARK: - Canned answers

    static func list(_ items: [[String: Any]] = []) -> [String: Any] {
        ["metadata": ["resourceVersion": "1"], "items": items]
    }

    static func namespaces(_ names: String...) -> [String: Any] {
        list(names.map { ["metadata": ["name": $0], "status": ["phase": "Active"]] })
    }

    static func deployment(_ name: String, in namespace: String) -> [String: Any] {
        ["metadata": ["name": name, "namespace": namespace, "creationTimestamp": "2026-01-01T00:00:00Z"],
         "spec": ["replicas": 1], "status": [:] as [String: Any]]
    }

    static let forbidden: Reply = .json(403, ["kind": "Status", "code": 403, "message": "forbidden"])

    /// A cluster where everything may be read and every list is empty.
    static func openCluster(_ method: String, _ path: String) -> Reply {
        if path == "/api/v1/namespaces" { return .json(200, namespaces("default", "shop")) }
        if path == "/version" { return .json(200, ["major": "1", "minor": "30"]) }
        return .json(200, list())
    }
}

/// Runs each test with a kubeconfig of its own and puts the environment and
/// the remembered cluster back afterwards.
class FakeClusterTestCase: XCTestCase {
    private var directory: URL!
    private var savedKubeconfig: String?
    private var savedDefaults: [String: Any] = [:]
    private var clusters: [FakeCluster] = []
    static let lastContextKey = "K8Secret.lastContext"
    private static let keys = [lastContextKey, "cluster.recentContexts"]

    override func setUpWithError() throws {
        try super.setUpWithError()
        savedKubeconfig = ProcessInfo.processInfo.environment["KUBECONFIG"]
        for key in Self.keys {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("fake-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try useContexts([])
    }

    override func tearDownWithError() throws {
        clusters.forEach { $0.stop() }
        clusters = []
        for key in Self.keys { UserDefaults.standard.set(savedDefaults[key], forKey: key) }
        if let savedKubeconfig { setenv("KUBECONFIG", savedKubeconfig, 1) } else { unsetenv("KUBECONFIG") }
        try FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    func fake(_ answer: @escaping (String, String) -> FakeCluster.Reply = FakeCluster.openCluster) throws -> FakeCluster {
        let cluster = try FakeCluster(answer)
        clusters.append(cluster)
        return cluster
    }

    /// Write the kubeconfig. The first context is the file's current one unless
    /// `current` says otherwise. Each context has its own token, "token-<name>".
    func useContexts(_ contexts: [(name: String, server: String, namespace: String?)],
                     current: String? = nil) throws {
        var yaml = "apiVersion: v1\nkind: Config\n"
        if let current = current ?? contexts.first?.name { yaml += "current-context: \(current)\n" }
        yaml += "clusters:\n"
        for c in contexts { yaml += "- name: \(c.name)\n  cluster:\n    server: \(c.server)\n" }
        yaml += "contexts:\n"
        for c in contexts {
            yaml += "- name: \(c.name)\n  context:\n    cluster: \(c.name)\n    user: \(c.name)\n"
            if let ns = c.namespace { yaml += "    namespace: \(ns)\n" }
        }
        yaml += "users:\n"
        for c in contexts { yaml += "- name: \(c.name)\n  user:\n    token: token-\(c.name)\n" }
        let file = directory.appendingPathComponent("config")
        try yaml.write(to: file, atomically: true, encoding: .utf8)
        setenv("KUBECONFIG", file.path, 1)
    }

    /// Wait for something to become true instead of sleeping a guess.
    @MainActor
    func eventually(_ what: String, within seconds: Double = 5, _ condition: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return XCTFail("timed out waiting for: \(what)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
