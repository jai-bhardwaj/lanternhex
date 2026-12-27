import XCTest
@testable import K8Secret

/// A write whose answer is lost may have been carried out. Sent again, it met its
/// own result, and the app said that someone else had changed the object.
@MainActor
final class WriteOnceTests: FakeClusterTestCase {
    private static let broken = "The connection broke. Your change may have arrived. Reload to see."

    /// Answers every read of one object with something that fits all kinds.
    nonisolated private static func object(version: String = "1", data: [String: String] = ["A": "b25l"]) -> [String: Any] {
        ["apiVersion": "v1", "kind": "ConfigMap",
         "metadata": ["name": "web", "namespace": "shop", "resourceVersion": version, "creationTimestamp": "2026-01-01T00:00:00Z"],
         "data": data, "type": "Opaque",
         "spec": ["replicas": 1, "schedule": "* * * * *", "jobTemplate": ["spec": [:] as [String: Any]]] as [String: Any],
         "status": [:] as [String: Any]]
    }

    private func connected(_ write: @escaping (String) -> FakeCluster.Reply,
                           read: @escaping () -> [String: Any] = { object() }) async throws -> (AppState, FakeCluster) {
        let cluster = try fake { method, path in
            if method != "GET" { return write(path) }
            return path.hasSuffix("/web") ? .json(200, read()) : FakeCluster.openCluster(method, path)
        }
        try useContexts([("a", cluster.server, "shop")])
        let state = AppState(initialContext: "a")
        await state.connect()
        XCTAssertEqual(state.connectionState, .connected)
        return (state, cluster)
    }

    private var secret: K8sSecret { K8sSecret(id: "shop/web", name: "web", namespace: "shop", type: "Opaque", createdAt: Date()) }
    private var configMap: K8sConfigMap { K8sConfigMap(id: "shop/web", name: "web", namespace: "shop", dataCount: 1, createdAt: Date()) }

    private var deployment: K8sDeployment {
        K8sDeployment(id: "shop/web", name: "web", namespace: "shop",
                      replicas: 1, readyReplicas: 1, availableReplicas: 1, updatedReplicas: 1, images: [],
                      strategy: "RollingUpdate", createdAt: Date(), labels: [:], conditions: [])
    }

    /// Everything in the app that writes.
    private var writers: [(String, (AppState) async -> Void)] {
        [("secret", { s in
            await s.selectSecret(self.secret)
            s.stageEdit(key: "A", value: "two")
            await s.saveChanges()
            XCTAssertEqual(s.modifications, ["A": "two"], "the edit stays")
        }), ("config map", { s in
            s.selectedConfigMap = self.configMap
            await s.loadConfigMapData()
            let saved = await s.saveConfigMapKey(namespace: "shop", name: "web", key: "A", value: "two")
            XCTAssertFalse(saved, "or the editor closes with the text in it")
        }), ("config map key deleted", { s in
            s.selectedConfigMap = self.configMap
            await s.loadConfigMapData()
            await s.removeConfigMapKey(namespace: "shop", name: "web", key: "A")
        }), ("new config map", { s in
            let made = await s.createConfigMap(named: "fresh")
            XCTAssertFalse(made)
        }), ("YAML", { s in
            await s.loadRawYAML(apiPath: "/api/v1/namespaces/shop/configmaps/web")
            let applied = await s.applyRawYAML(s.rawYAML)
            XCTAssertFalse(applied)
        }), ("scale", { s in
            await s.scaleDeployment(self.deployment, to: 3)
        }), ("restart", { s in
            await s.restartDeployment(self.deployment)
        }), ("pod deleted", { s in
            await s.deletePod(K8sClient.parsePodStatic(Self.object())!)
        }), ("cron job suspended", { s in
            await s.setCronJobSuspended(K8sClient.parseCronJobStatic(Self.object())!, suspended: true)
        })]
    }

    func testALostAnswerIsNeverSentAgain() async throws {
        for (what, write) in writers {
            let (state, cluster) = try await connected { _ in .hangUp }
            await write(state)
            let message = try XCTUnwrap(state.toastMessage, what)
            XCTAssertTrue(message.hasPrefix(Self.broken), "\(what): \(message)")
            try await Task.sleep(for: .milliseconds(1500))
            XCTAssertEqual(cluster.writes.count, 1, what)
        }
    }

    func testAnAnswerThatLeavesItOpenIsNotSentAgain() async throws {
        for code in [500, 502, 503, 504] {
            let (state, cluster) = try await connected { _ in .json(code, ["message": "upstream went away"]) }
            await writers[0].1(state)
            XCTAssertEqual(state.toastMessage, "HTTP \(code): upstream went away. Your change may have arrived. Reload to see. Your changes are still staged.")
            XCTAssertEqual(cluster.writes.count, 1)
        }
    }

    /// 401 brings no new login and no second try; 403 and 409 are plain answers.
    func testARefusalIsNotSentAgain() async throws {
        for code in [401, 403, 409, 422] {
            let (state, cluster) = try await connected { _ in .json(code, ["message": "no"]) }
            await writers[0].1(state)
            XCTAssertFalse(state.toastMessage?.contains("may have arrived") ?? true)
            XCTAssertEqual(cluster.writes.count, 1, "\(code)")
        }
    }

    /// 429 is said before the server looks at the request.
    func testTooManyRequestsIsTriedAgain() async throws {
        let tries = Counter()
        let (state, cluster) = try await connected { _ in
            tries.next() == 1 ? .json(429, ["message": "slow down"]) : .json(200, Self.object(version: "2"))
        }
        await state.selectSecret(secret)
        state.stageEdit(key: "A", value: "two")
        await state.saveChanges()
        XCTAssertEqual(cluster.writes.count, 2)
        XCTAssertFalse(state.hasChanges)
    }

    func testAServerThatWasNeverReachedIsTriedAgainAndNotCalledPerhapsSaved() async throws {
        let (state, cluster) = try await connected { _ in .json(200, Self.object(version: "2")) }
        await state.selectSecret(secret)
        state.stageEdit(key: "A", value: "two")
        cluster.stop()
        // Until this Mac knows that the old connection is closed, it is open whether a write left.
        try await Task.sleep(for: .milliseconds(500))
        await state.saveChanges()
        let message = try XCTUnwrap(state.toastMessage)
        XCTAssertTrue(message.hasPrefix("Save failed: "), message)
        XCTAssertFalse(message.contains("may have arrived"), message)
        XCTAssertTrue(state.hasChanges)
        XCTAssertEqual(cluster.writes.count, 0)

        try cluster.start()
        await state.saveChanges()
        XCTAssertEqual(cluster.writes.count, 1)
        XCTAssertFalse(state.hasChanges)
    }

    /// The write arrived, only its answer did not.
    func testReloadShowsThatTheChangeHadArrived() async throws {
        let stored = Counter()
        let (state, cluster) = try await connected({ _ in stored.next(); return .hangUp }, read: {
            stored.value == 0 ? Self.object() : Self.object(version: "2", data: ["A": "dHdv"])
        })
        state.selectedResourceType = .secrets
        await writers[0].1(state)
        XCTAssertTrue(state.hasChanges)
        await state.refreshCurrentResource()
        XCTAssertFalse(state.hasChanges, "the cluster has it already")
        XCTAssertEqual(state.secretData.first?.value, "two")
        XCTAssertEqual(state.toastMessage, "Your change had arrived.")
        XCTAssertEqual(cluster.writes.count, 1)
    }

    func testTheNextConflictDoesNotBlameSomeoneElse() async throws {
        let tries = Counter()
        let (state, _) = try await connected { _ in tries.next() == 1 ? .hangUp : .json(409, ["message": "conflict"]) }
        await writers[0].1(state)
        await state.saveChanges()
        XCTAssertTrue(state.toastMessage?.contains("perhaps by your own change") == true, state.toastMessage ?? "")
    }

    func testWhatMayBeRepeated() {
        XCTAssertTrue(K8sClient.mayRepeatWrite(after: .notReached("x")))
        XCTAssertTrue(K8sClient.mayRepeatWrite(after: .requestFailed(429, "")))
        for error in [K8sError.networkError("x"), .writeUnanswered(nil), .requestFailed(500, ""), .requestFailed(503, ""),
                      .requestFailed(504, ""), .requestFailed(401, ""), .requestFailed(409, "")] {
            XCTAssertFalse(K8sClient.mayRepeatWrite(after: error), "\(error)")
        }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    @discardableResult func next() -> Int { lock.withLock { count += 1; return count } }
    var value: Int { lock.withLock { count } }
}
