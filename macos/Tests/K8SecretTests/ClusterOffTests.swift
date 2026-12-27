import SwiftUI
import XCTest
@testable import K8Secret

/// The status bar stayed at a green "Connected" and "Live updates" while the
/// cluster was off. Each test has a server of its own on 127.0.0.1.
@MainActor
final class ClusterOffTests: FakeClusterTestCase {
    private var windows: [AppState] = []

    override func tearDown() async throws {
        windows.forEach { $0.windowClosed() }
        windows = []
        try await super.tearDown()
    }

    /// A window: a connected state, with its watch over the cluster running.
    private func window(_ context: String? = nil, quiet: Duration = .milliseconds(400)) async -> AppState {
        let state = openWindow(context, quiet: quiet)
        await state.connect()
        return state
    }

    /// The same, before it connects.
    private func openWindow(_ context: String?, quiet: Duration) -> AppState {
        let state = AppState(initialContext: context)
        state.watchTimes = .init(tick: .milliseconds(20), quiet: quiet, probe: 0.4, secondLook: .milliseconds(50),
                                 firstPause: .milliseconds(100), lastPause: .milliseconds(400))
        windows.append(state)
        state.windowShown()
        return state
    }

    /// True if it never holds during the time given.
    private func never(for seconds: Double, _ condition: () -> Bool) async throws -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return false }
            try await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    /// A cluster with one pod and one secret whose names can be changed.
    private final class Names: @unchecked Sendable { var pod = "first", secret = "old" }
    private func named(_ names: Names) throws -> FakeCluster {
        try fake { method, path in
            func item(_ name: String) -> [String: Any] {
                ["metadata": ["name": name, "namespace": "shop", "creationTimestamp": "2026-01-01T00:00:00Z"]]
            }
            if path.hasSuffix("/pods"), !path.contains("metrics") { return .json(200, FakeCluster.list([item(names.pod)])) }
            if path.hasSuffix("/secrets") { return .json(200, FakeCluster.list([item(names.secret)])) }
            if path.hasSuffix("/events") {
                return .json(200, FakeCluster.list([["metadata": ["name": "e"], "reason": "Pulled", "message": "m"]]))
            }
            return FakeCluster.openCluster(method, path)
        }
    }

    private func podWatches(_ cluster: FakeCluster, since: Date) -> Int {
        cluster.requests.filter { $0.at >= since && $0.watching }.count
    }

    private func assertOff(_ state: AppState, line: UInt = #line) {
        XCTAssertEqual(state.connectionText, "Not reachable · \(state.context)", line: line)
        XCTAssertEqual(state.liveUpdatesProblem, "Trying again", "no claim of live updates", line: line)
        XCTAssertEqual(state.connectionState, .connected, "the window keeps its lists", line: line)
    }

    private func assertOn(_ state: AppState, line: UInt = #line) {
        XCTAssertEqual(state.connectionText, "Connected · \(state.context)", line: line)
        XCTAssertNil(state.liveUpdatesProblem, line: line)
    }

    // MARK: - Off, and back

    func testAStoppedClusterIsSaidAndComesBackWithFreshLists() async throws {
        let names = Names()
        let cluster = try named(names)
        cluster.watchLasts = 60
        try useContexts([("lab", cluster.server, "shop")])
        let state = await window()
        await state.selectDestination(.resource(.pods))
        assertOn(state)
        XCTAssertEqual(state.pods.map(\.name), ["first"])

        cluster.stop()
        try await eventually("not reachable", within: 10) { state.clusterUnreachable }
        assertOff(state)
        let stamp = state.lastUpdated
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(state.pods.map(\.name), ["first"], "the old list stays")
        XCTAssertEqual(state.lastUpdated, stamp, "nothing was refreshed")

        names.pod = "second"
        names.secret = "new"
        try cluster.start()
        try await eventually("reachable, without a click") { !state.clusterUnreachable }
        try await eventually("a fresh list") { state.pods.map(\.name) == ["second"] }
        try await eventually("fresh lists behind the other screens") { state.secrets.map(\.name) == ["new"] }
        let back = Date()
        try await eventually("a new watch") { self.podWatches(cluster, since: back.addingTimeInterval(-2)) > 0 }
        assertOn(state)
        XCTAssertNil(state.toastMessage, "nobody asked, so nothing pops up")
    }

    func testAFailedRefreshSaysIt() async throws {
        let cluster = try named(Names())
        try useContexts([("lab", cluster.server, "shop")])
        // Silence alone is not looked at here: only the refresh can tell.
        let state = await window(quiet: .seconds(600))
        await state.selectDestination(.resource(.secrets))
        cluster.stop()
        await state.refreshCurrentDestination()
        try await eventually("not reachable", within: 2) { state.clusterUnreachable }
        assertOff(state)
        XCTAssertEqual(state.secrets.map(\.name), ["old"])
        // And a refresh that gets through ends it at once.
        state.watchTimes.firstPause = .seconds(600)
        try cluster.start()
        await state.refreshCurrentDestination()
        try await eventually("reachable", within: 2) { !state.clusterUnreachable }
    }

    func testABrokenWatchThatCannotBeMadeAgainSaysIt() async throws {
        let cluster = try named(Names())
        cluster.watchLasts = 60
        try useContexts([("lab", cluster.server, "shop")])
        let state = await window(quiet: .seconds(600))
        await state.selectDestination(.resource(.pods))
        try await eventually("the watch") { cluster.requests.filter { $0.path.hasSuffix("/pods") }.count >= 4 }
        cluster.stop()
        try await eventually("not reachable", within: 12) { state.clusterUnreachable }
        assertOff(state)
    }

    /// An account for one namespace reads nothing every 15 seconds, so nothing
    /// but the question itself can notice.
    func testALimitedLoginOnAScreenAtRestNoticesToo() async throws {
        let cluster = try fake { method, path in
            path == "/api/v1/namespaces" || path == "/api/v1/nodes" ? FakeCluster.forbidden : FakeCluster.openCluster(method, path)
        }
        try useContexts([("limited", cluster.server, "shop")])
        let state = await window()
        await state.selectDestination(.resource(.secrets))
        XCTAssertTrue(state.namespaceListRefused)
        cluster.stop()
        try await eventually("not reachable") { state.clusterUnreachable }
        try cluster.start()
        try await eventually("reachable") { !state.clusterUnreachable }
    }

    // MARK: - A server that goes silent, like a paused virtual machine

    func testAFrozenClusterIsSaidAndAWaitingRefreshEnds() async throws {
        let names = Names()
        let cluster = try named(names)
        try useContexts([("lab", cluster.server, "shop")])
        let state = await window()
        await state.selectDestination(.resource(.secrets))
        cluster.freeze()
        let began = Date()
        await state.refreshCurrentDestination()
        XCTAssertLessThan(Date().timeIntervalSince(began), 5, "it used to wait for an hour")
        try await eventually("not reachable") { state.clusterUnreachable }
        assertOff(state)
        XCTAssertEqual(state.secrets.map(\.name), ["old"])

        names.secret = "new"
        cluster.thaw()
        try await eventually("reachable") { !state.clusterUnreachable }
        try await eventually("a fresh list") { state.secrets.map(\.name) == ["new"] }
        assertOn(state)
    }

    /// A write may have arrived. It is neither broken off nor sent twice.
    func testAWriteToAFrozenClusterIsLeftAlone() async throws {
        let cluster = try fake()
        try useContexts([("lab", cluster.server, "shop")])
        let state = await window()
        cluster.freeze()
        let write = Task { try await state.client.deletePod(namespace: "shop", name: "p") }
        try await eventually("not reachable") { state.clusterUnreachable }
        try await Task.sleep(for: .seconds(1))
        cluster.thaw()
        try await write.value
        XCTAssertEqual(cluster.writes.count, 1)
    }

    // MARK: - Tries are modest, without a token, and end with the window

    func testThePauseGrowsToItsLimitAndTheTriesEndWithTheWindow() async throws {
        let cluster = try fake()
        try useContexts([("lab", cluster.server, "shop")])
        let state = await window()
        await state.selectDestination(.overview)
        cluster.freeze()
        try await eventually("not reachable") { state.clusterUnreachable }
        let off = Date()
        try await Task.sleep(for: .seconds(11))   // longer than the 10 s of the Overview's poll
        let tries = cluster.requests.filter { $0.at > off }
        XCTAssertEqual(Set(tries.map(\.path)), ["/version"], "everything else waits")
        XCTAssertTrue(tries.allSatisfy { $0.authorization == nil }, "no token goes along")
        let gaps = zip(tries.dropFirst(), tries).map { $0.at.timeIntervalSince($1.at) - 0.4 }   // less the time limit
        XCTAssertGreaterThan(gaps.count, 3)
        XCTAssertLessThan(gaps[0], 0.35, "the first comes soon")
        XCTAssertGreaterThan(gaps.last!, 0.38, "later ones do not")
        XCTAssertLessThan(gaps.max()!, 0.7, "and there is an upper limit")

        state.windowClosed()
        try await Task.sleep(for: .seconds(1))
        let count = cluster.requests.count
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(cluster.requests.count, count)
    }

    /// SwiftUI keeps the state of a closed window, and its polls went on.
    func testAClosedWindowAsksNothingMore() async throws {
        let cluster = try named(Names())
        cluster.watchLasts = 0.2
        try useContexts([("lab", cluster.server, "shop")])
        let state = await window(quiet: .seconds(600))
        await state.selectDestination(.resource(.pods))
        try await eventually("the watch goes on") { self.podWatches(cluster, since: .distantPast) > 2 }

        state.windowClosed()
        try await Task.sleep(for: .milliseconds(300))
        let asked = cluster.requests.count
        try await Task.sleep(for: .seconds(11))   // longer than the 10 s of the metrics poll
        XCTAssertEqual(cluster.requests.count, asked)

        // Should the same window be shown again, it is live again.
        let shown = Date()
        state.windowShown()
        try await eventually("a new watch") { self.podWatches(cluster, since: shown) > 1 }
    }

    func testAWindowClosedWhileItConnectsStartsNoPolls() async throws {
        try await closeOnTheWay { state, _ in await state.connect() }
    }

    func testAWindowClosedDuringASwitchStartsNoPolls() async throws {
        try await closeOnTheWay { state, target in
            await state.connect()
            await state.switchContext(target)
        }
    }

    /// Three windows close before their cluster has answered. It answers then, and
    /// they must stay quiet. Shown again, they are live and hold fresh lists.
    private func closeOnTheWay(_ arrive: @escaping @MainActor (AppState, String) async -> Void) async throws {
        let screens: [(name: String, screen: AppDestination)] = [
            ("overview", .overview), ("pods", .resource(.pods)), ("deployments", .resource(.deployments))]
        let switching = !name.contains("WhileItConnects")
        let old = try fake()
        var all: [(state: AppState, cluster: FakeCluster, names: Names, arriving: Task<Void, Never>)] = []
        var clusters: [(FakeCluster, Names)] = []
        for _ in screens {
            let names = Names()
            let cluster = try named(names)
            cluster.watchLasts = 0.2
            cluster.freeze()
            clusters.append((cluster, names))
        }
        try useContexts([("old", old.server, "shop")] + zip(screens, clusters).map { ($0.name, $1.0.server, "shop") })
        for (item, (cluster, names)) in zip(screens, clusters) {
            let state = openWindow(switching ? "old" : item.name, quiet: .seconds(600))
            await state.selectDestination(item.screen)
            all.append((state, cluster, names, Task { await arrive(state, item.name) }))
        }
        for one in all { try await eventually("the connect is under way") { !one.cluster.requests.isEmpty } }

        all.forEach { $0.state.windowClosed() }
        all.forEach { $0.cluster.thaw() }
        for one in all { await one.arriving.value }
        try await Task.sleep(for: .seconds(1))           // what was on its way still arrives
        var asked = all.map(\.cluster.requests.count)
        let before = old.requests.count
        try await Task.sleep(for: .seconds(16))          // longer than the slowest poll, 15 s
        XCTAssertEqual(all.map(\.cluster.requests.count), asked, "\(screens.map(\.name))")
        XCTAssertEqual(old.requests.count, before)

        all.forEach { $0.names.pod = "second"; $0.names.secret = "new" }
        all.forEach { $0.state.windowShown() }
        for one in all {
            try await eventually("connected") { one.state.connectionState == .connected && !one.state.k8sVersion.isEmpty }
            try await eventually("namespaces") { one.state.namespaces.map(\.name) == ["default", "shop"] }
            try await eventually("fresh lists") { one.state.secrets.map(\.name) == ["new"] && one.state.pods.map(\.name) == ["second"] }
        }
        XCTAssertEqual(all[0].state.overviewPods.map(\.name), ["second"])
        try await eventually("the pod watch") { self.podWatches(all[1].cluster, since: Date().addingTimeInterval(-2)) > 1 }
        try await Task.sleep(for: .seconds(1))
        asked = all.map(\.cluster.requests.count)
        try await Task.sleep(for: .seconds(16))
        for (now, then) in zip(all.map(\.cluster.requests.count), asked) { XCTAssertGreaterThan(now, then, "its polls run") }
    }

    /// Shown again before the cluster has answered: the connect starts the polls itself.
    func testAWindowShownAgainWhileItConnectsIsLive() async throws {
        let cluster = try named(Names())
        cluster.watchLasts = 0.2
        cluster.freeze()
        try useContexts([("lab", cluster.server, "shop")])
        let state = openWindow("lab", quiet: .seconds(600))
        await state.selectDestination(.resource(.pods))
        let connecting = Task { await state.connect() }
        try await eventually("the connect is under way") { !cluster.requests.isEmpty }
        state.windowClosed()
        state.windowShown()
        cluster.thaw()
        await connecting.value
        try await eventually("the pod watch") { self.podWatches(cluster, since: .distantPast) > 2 }
        assertOn(state)
    }

    func testAWindowTellsWhenItClosesAndIsShownAgain() {
        var said: [String] = []
        let probe = WindowLife.Probe()
        (probe.shown, probe.closed) = ({ said.append("shown") }, { said.append("closed") })
        /// Shown for a moment, but never on a display.
        final class Hidden: NSWindow {
            override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
        }
        let window = Hidden(contentRect: .init(x: -20_000, y: 0, width: 40, height: 40), styleMask: [.titled, .closable],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(probe)
        XCTAssertEqual(said, ["shown"])
        window.close()
        XCTAssertEqual(said, ["shown", "closed"])
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertEqual(said, ["shown", "closed"], "closing also changes what can be seen of it")
        window.orderFront(nil)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        XCTAssertEqual(said.dropFirst(2).first, "shown")
        window.close()
        XCTAssertEqual(said.last, "closed")
    }

    func testTheTimesInTheApp() {
        let times = AppState.WatchTimes()
        XCTAssertEqual(times.firstPause, .seconds(2))
        XCTAssertEqual(times.lastPause, .seconds(30))
        XCTAssertEqual(times.quiet, .seconds(20))
        XCTAssertEqual(times.probe, 10)
    }

    // MARK: - No false alarms

    func testWatchesThatEndNormallyDoNotFlicker() async throws {
        let cluster = try named(Names())
        cluster.watchLasts = 0.1
        try useContexts([("lab", cluster.server, "shop")])
        let state = await window()
        await state.selectDestination(.resource(.pods))
        let quiet = try await never(for: 3) { state.clusterUnreachable || state.liveUpdatesProblem != nil }
        XCTAssertTrue(quiet)
        XCTAssertGreaterThan(cluster.paths.filter { $0.hasSuffix("/pods") }.count, 20, "many watches came and went")
    }

    func testARefusalAMissingKindOrAnExpiredLoginIsAnAnswer() async throws {
        for code in [401, 403, 404, 500] {
            nonisolated(unsafe) var refuse = false
            let cluster = try fake { method, path in
                refuse ? .json(code, ["kind": "Status", "message": "no"]) : FakeCluster.openCluster(method, path)
            }
            try useContexts([("lab", cluster.server, "shop")])
            let state = await window()
            await state.selectDestination(.resource(.secrets))
            refuse = true
            async let refresh: Void = state.refreshCurrentDestination()
            let reached = try await never(for: code == 500 ? 6 : 2) { state.clusterUnreachable }
            await refresh
            XCTAssertTrue(reached, "\(code)")
            XCTAssertEqual(state.connectionText, "Connected · lab", "\(code)")
            if code == 401 { XCTAssertEqual(state.listFailure(for: .secrets), "not authorised (401)") }
            state.windowClosed()
        }
    }

    /// Requests for one list fail in the network, but the cluster answers.
    func testOneListThatFailsIsNoOutage() async throws {
        let cluster = try fake { method, path in
            path.hasSuffix("/secrets") ? .hangUp : FakeCluster.openCluster(method, path)
        }
        try useContexts([("lab", cluster.server, "shop")])
        let state = await window()
        async let refresh: Void = state.selectDestination(.resource(.secrets))
        let reached = try await never(for: 7) { state.clusterUnreachable }
        await refresh
        XCTAssertTrue(reached)
        XCTAssertEqual(state.listFailure(for: .secrets), "the API server can't be reached")
    }

    func testACancelledRequestIsNoFailure() async throws {
        // Broken off in its last try, where nothing but the cancelling tells it from a failure.
        let last = 4
        final class Tries: @unchecked Sendable { var count = 0 }
        let tries = Tries()
        let cluster = try fake { method, path in
            guard path == "/api/v1/namespaces/shop/secrets" else { return FakeCluster.openCluster(method, path) }
            tries.count += 1
            return tries.count < last ? .json(503, [:]) : .silence
        }
        try useContexts([("lab", cluster.server, "default")])
        // The client alone: a window would ask at once, and the answer would hide it.
        let client = K8sClient()
        _ = try await client.connect(context: "lab")
        let reading = Task { _ = try? await client.listSecrets(namespace: "shop") }
        try await eventually("the last try", within: 15) {
            tries.count == last
        }
        reading.cancel()
        await reading.value
        let signs = await client.signs(quietAfter: .seconds(600))
        XCTAssertEqual(signs, .answering)
    }

    // MARK: - Each window, and each cluster, for itself

    func testOneClusterGoingOffLeavesTheOtherWindowAlone() async throws {
        let one = try fake(), two = try fake()
        try useContexts([("one", one.server, "shop"), ("two", two.server, "shop")])
        let first = await window("one"), second = await window("two")
        one.stop()
        try await eventually("not reachable") { first.clusterUnreachable }
        let unmoved = try await never(for: 1) { second.clusterUnreachable }
        XCTAssertTrue(unmoved)
        assertOff(first)
        assertOn(second)
    }

    func testSwitchingClustersLeavesTheStateBehind() async throws {
        let one = try fake(), two = try fake()
        try useContexts([("one", one.server, "shop"), ("two", two.server, "shop")])
        let state = await window("one")
        one.freeze()
        try await eventually("not reachable") { state.clusterUnreachable }
        // At once, and not only when the watch looks again.
        let tick = state.watchTimes.tick
        state.watchTimes.tick = .seconds(3)
        try await Task.sleep(for: .milliseconds(600))
        await state.switchContext("two")
        assertOn(state)
        state.watchTimes.tick = tick
        // The old one's late answers, and then its end, say nothing about the new one.
        one.thaw()
        one.stop()
        var unmoved = try await never(for: 1) { state.clusterUnreachable }
        XCTAssertTrue(unmoved)

        // The other way round: a question to the old one is still open at the switch.
        two.freeze()
        try await Task.sleep(for: .milliseconds(600))
        try one.start()
        await state.switchContext("one")
        unmoved = try await never(for: 1) { state.clusterUnreachable }
        XCTAssertTrue(unmoved)
        two.thaw()
        assertOn(state)
    }

    /// An answer from the old cluster must not call the new one, which is off, reachable.
    func testAnAnswerFromTheOldClusterDoesNotCountForTheNew() async throws {
        let one = try fake { method, path in
            path.hasSuffix("/configmaps") ? .late(1.5, FakeCluster.list()) : FakeCluster.openCluster(method, path)
        }
        let two = try fake()
        try useContexts([("one", one.server, "shop"), ("two", two.server, "shop")])
        let state = await window("one")
        let late = Task { try? await state.client.listConfigMaps(namespace: "shop") }
        try await eventually("the read is under way") { one.paths.contains { $0.hasSuffix("/configmaps") } }
        await state.switchContext("two")
        two.freeze()
        try await eventually("not reachable") { state.clusterUnreachable }
        let unmoved = try await never(for: 2) { !state.clusterUnreachable }
        XCTAssertTrue(unmoved)
        _ = await late.value
    }

    // MARK: - What else must stay true

    func testTheOverviewIsNotCalledRefreshedWhenNothingWasRead() async throws {
        let cluster = try fake()
        try useContexts([("lab", cluster.server, nil)])
        let state = await window(quiet: .seconds(600))
        let stamp = try XCTUnwrap(state.lastUpdated)
        cluster.stop()
        await state.loadOverview()
        XCTAssertNotNil(state.overviewDeploymentsError)
        XCTAssertEqual(state.lastUpdated, stamp)
    }

    func testEventsStayOnScreen() async throws {
        let cluster = try named(Names())
        try useContexts([("lab", cluster.server, nil)])
        let state = await window(quiet: .seconds(600))
        await state.selectDestination(.events)
        XCTAssertEqual(state.clusterEvents.count, 1)
        cluster.stop()
        await state.refreshCurrentDestination()
        XCTAssertEqual(state.clusterEvents.count, 1)
    }
}
