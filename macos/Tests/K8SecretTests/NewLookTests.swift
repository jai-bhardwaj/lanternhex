import SwiftUI
import XCTest
@testable import K8Secret

/// What stands behind the new screens: rollouts, who reads what, places, letters.
@MainActor
final class NewLookTests: FakeClusterTestCase {
    private func shop(_ answer: @escaping (String, String) -> FakeCluster.Reply = DemoShop.answer) async throws -> (AppState, FakeCluster) {
        let cluster = try fake(answer)
        try useContexts([("lab", cluster.server, nil)])
        let state = AppState(initialContext: "lab")
        await state.connect()
        await state.show(.resource(.deployments), in: nil)
        return (state, cluster)
    }

    func testABrokenDeploymentSaysSinceWhenWhyAndWhatChanged() async throws {
        let (state, _) = try await shop()
        defer { state.windowClosed() }
        await state.openResource(.deployments, "shop", "checkout")
        let dep = try XCTUnwrap(state.selectedDeployment)
        XCTAssertTrue(state.needsAttention(dep))
        await state.loadRolloutsIfNew(of: dep)
        let read = try XCTUnwrap(state.rollouts[dep.id])
        XCTAssertEqual(read.map(\.revision), [12, 11, 10])
        XCTAssertEqual(Rollouts.headline(read, unavailableSince: dep.unavailableSince), "Broke right after 4.0.1 rolled out, 26m ago")
        XCTAssertEqual(state.since(dep), "since 4.0.1, 26m ago")
        await state.loadOverview()
        let pod = try XCTUnwrap(state.brokenPod(of: dep))
        XCTAssertEqual(pod.ending, "exit code 1")
        await state.loadLastWords(of: pod)
        XCTAssertEqual(state.lastWords[pod.id]?.line, "Error: connect ECONNREFUSED payments-api.payments:8080")
        let changes = Rollouts.changes(from: read[1], to: read[0])
        XCTAssertEqual(changes.first?.what, "image")
        XCTAssertEqual(changes.first { $0.what == "env PAYMENTS_URL" }?.to, Rollouts.hidden, "a value whose name may hold a password")
    }

    func testRollingBackAsksFirstAndSendsTheOldTemplate() async throws {
        let (state, cluster) = try await shop()
        defer { state.windowClosed() }
        let dep = try XCTUnwrap(state.deployments.first { $0.name == "checkout" })
        await state.startRollBack(dep)
        let question = try XCTUnwrap(state.confirmAction)
        XCTAssertEqual(question.title, "Roll checkout back to 3.9.4?")
        XCTAssertFalse(cluster.writes.contains { $0.path.contains("deployments") }, "nothing is sent before the answer")
        let before = try XCTUnwrap(state.rollouts[dep.id]?.dropFirst().first)
        await state.rollBack(dep, to: before)
        let sent = try XCTUnwrap(cluster.writes.first { $0.path.hasSuffix("/namespaces/shop/deployments/checkout") })
        XCTAssertEqual(sent.method, "PATCH")
        let patch = try XCTUnwrap(JSONSerialization.jsonObject(with: sent.body) as? [[String: Any]])
        XCTAssertEqual(patch.first?["path"] as? String, "/spec/template")
        let text = String(decoding: sent.body, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
        XCTAssertTrue(text.contains("checkout:3.9.4"))
        XCTAssertFalse(text.contains("pod-template-hash"), "the ReplicaSet's own label stays with it")
    }

    func testWhoReadsASecretAndWhoStillRunsWithTheOldValues() async throws {
        let (state, _) = try await shop()
        defer { state.windowClosed() }
        XCTAssertNil(state.usedBy(.secrets, "shop", "checkout-credentials"), "unknown is not none")
        await state.loadReaders(in: "shop")
        let users = try XCTUnwrap(state.usedBy(.secrets, "shop", "checkout-credentials"))
        XCTAssertEqual(users.map(\.name), ["checkout"])
        XCTAssertEqual(state.usedBy(.configmaps, "shop", "shop-settings")?.count, 4)
        XCTAssertFalse(state.runsOldValues(users[0], of: .secrets, "checkout-credentials"))
        state.changed(.secrets, "shop", "checkout-credentials")
        XCTAssertTrue(state.runsOldValues(users[0], of: .secrets, "checkout-credentials"))
        state.startsAnew(users[0])
        XCTAssertFalse(state.runsOldValues(users[0], of: .secrets, "checkout-credentials"))
    }

    func testBackAndForwardReturnToTheScreenTheNamespaceAndTheOpenRow() async throws {
        let (state, _) = try await shop()
        defer { state.windowClosed() }
        state.settled(at: state.place)
        await state.openResource(.deployments, "shop", "checkout")
        state.settled(at: state.place)
        await state.show(.resource(.pods), in: "payments")
        state.settled(at: state.place)
        XCTAssertEqual(state.selectedNamespace?.name, "payments")
        await state.goBack()
        XCTAssertTrue(state.allNamespaces)
        XCTAssertEqual(state.selectedDestination, .resource(.deployments))
        XCTAssertEqual(state.selectedDeployment?.id, "shop/checkout")
        await state.goForward()
        XCTAssertEqual(state.selectedNamespace?.name, "payments")
        XCTAssertEqual(state.selectedDestination, .resource(.pods))
        XCTAssertFalse(state.canGoForward)
    }

    func testThePaletteReachesEveryNamespaceAndRunsAChain() async throws {
        let (state, _) = try await shop()
        defer { state.windowClosed() }
        await state.show(.resource(.pods), in: "payments")
        await state.loadSearch()
        let index = state.chainIndex()
        let hit = try XCTUnwrap(index.options(links: [], query: "shop checkout restart").first)
        guard case .act(.restart, let thing) = hit.move else { return XCTFail("\(hit.move)") }
        XCTAssertEqual(thing.id, "Deployments/shop/checkout")
        await state.run(hit.move) { _ in }
        XCTAssertEqual(state.confirmAction?.title, "Restart checkout?")
        state.cancelConfirmation()
        await state.run(.act(.history, thing)) { _ in }
        XCTAssertEqual(state.selectedDeployment?.id, "shop/checkout")
        XCTAssertEqual(state.deploymentDetailTab, .history)
        let linked = Set(try XCTUnwrap(state.openThing).related.map { $0.split(separator: "/")[0] })
        XCTAssertTrue(linked.isSuperset(of: ["Pods", "Secrets", "Services"]), "\(linked)")
    }

    func testLettersDoOnlyWhatTheOpenThingCan() async throws {
        let (state, _) = try await shop()
        defer { state.windowClosed() }
        XCTAssertFalse(state.pressed("y") { _ in }, "nothing is open")
        await state.openResource(.deployments, "shop", "checkout")
        XCTAssertFalse(state.pressed("s") { _ in }, "a deployment has no shell")
        XCTAssertTrue(state.pressed("h") { _ in })
        try await eventually("the history tab") { state.deploymentDetailTab == .history }
        XCTAssertTrue(state.pressed("?") { _ in })
        XCTAssertTrue(state.shortcutsOpen)
        XCTAssertFalse(state.pressed("r") { _ in }, "the panel has the keys")
        XCTAssertNil(state.confirmAction)
        XCTAssertTrue(state.pressed("?") { _ in })
        XCTAssertTrue(state.pressed(".") { _ in })
        XCTAssertEqual(state.paletteStart?.links.count, 1)
    }

    func testRowsStandUnderTheirNamespaceAndFavouritesFirst() {
        struct Row: Identifiable { let id: String, space: String }
        let rows = [Row(id: "a", space: "shop"), Row(id: "b", space: "bank"), Row(id: "c", space: "shop")]
        let groups = RowGroup.make(rows, all: true, namespace: \.space) { $0.id == "c" }
        XCTAssertEqual(groups.map(\.title), ["Favourites", "bank", "shop"])
        XCTAssertEqual(groups.flatMap(\.items).map(\.id), ["c", "b", "a"])
        XCTAssertEqual(RowGroup.make(rows, all: false, namespace: \.space).map(\.title), [nil])
    }

    func testEveryLanternIsWhereAClickFindsIt() {
        for (count, radius) in [(1, 28), (7, 28), (150, 13), (300, 8)] as [(Int, CGFloat)] {
            let comb = Comb(count: count, radius: radius)
            for i in 0..<count {
                let c = comb.center(i)
                XCTAssertEqual(comb.index(at: c), i)
                XCTAssertGreaterThanOrEqual(c.x - radius * 0.87, 0)
                XCTAssertLessThanOrEqual(c.x + radius * 0.87, comb.size.width)
                XCTAssertLessThanOrEqual(c.y + radius, comb.size.height)
            }
        }
    }

    func testOnlyARolloutUnderWayCountsAsRolling() {
        func deployment(_ reason: String) -> K8sDeployment {
            K8sDeployment(id: "shop/web", name: "web", namespace: "shop", replicas: 2, readyReplicas: 1, availableReplicas: 1, updatedReplicas: 2,
                          images: [], strategy: "RollingUpdate", createdAt: Date(), labels: [:],
                          conditions: [DeploymentCondition(type: "Progressing", status: "True", reason: reason, message: "", lastTransition: nil)])
        }
        func pod(minutes: Double) -> K8sPod {
            K8sPod(id: "shop/web-1a-x", name: "web-1a-x", namespace: "shop", phase: "Pending", readyCount: 0, totalCount: 1, restarts: 0, nodeName: "",
                   podIP: "", hostIP: "", createdAt: Date().addingTimeInterval(-minutes * 60), labels: [:], containers: [], ownerKind: "ReplicaSet", ownerName: "web-1a")
        }
        let rolling = deployment("ReplicaSetUpdated"), finished = deployment("NewReplicaSetAvailable")
        XCTAssertTrue(OverviewView.isRolling(rolling, pods: [pod(minutes: 30)]))
        XCTAssertTrue(OverviewView.isRolling(finished, pods: [pod(minutes: 1)]), "just scaled up")
        XCTAssertFalse(OverviewView.isRolling(finished, pods: [pod(minutes: 30)]), "nothing is on its way")
        XCTAssertEqual(AppState.status(of: finished, pods: [pod(minutes: 30)]), .degraded)
    }
}
