import SwiftUI
import XCTest
@testable import K8Secret

/// Overview and Events, measured in a window: one left and one right edge, and
/// nothing cut that must be whole.
@MainActor
final class OverviewAndEventsTests: FakeClusterTestCase {
    private static let longName = "checkout-session-reconciliation-worker-7d9f8b6c5d-europe-x2k9p"
    private static let longSpace = "customer-notifications-production-eu-west"
    private static let message = "Back-off restarting failed container log-forwarder in pod \(longName)_\(longSpace)(0f3c1c5e-1111-2222-3333-444455556666)"

    /// The page beside the sidebar, from windows 660 to 1900 wide.
    private static let widths: [CGFloat] = [660, 780, 860, 979, 980, 1100, 1500, 1900].map {
        $0 - ($0 < 980 ? VNextSidebar.collapsedWidth : VNextSidebar.expandedWidth)
    }

    /// Taller and shorter than what the pages have to show.
    private static let heights: [CGFloat] = [1400, 420]

    private func shop(moreEvents: Int = 0) async throws -> AppState {
        func meta(_ name: String, _ space: String) -> [String: Any] {
            ["name": name, "namespace": space, "uid": name, "creationTimestamp": "2026-01-01T00:00:00Z"]
        }
        let places = [("web", "shop"), (Self.longName, Self.longSpace), ("relay", "payments")]
        let deployments = places.map { name, space -> [String: Any] in
            ["metadata": meta(name, space), "spec": ["replicas": 1200], "status": ["readyReplicas": name == "relay" ? 1200 : 1000]]
        }
        let pods = places.map { name, space -> [String: Any] in
            ["metadata": meta(name + "-pod", space), "spec": ["containers": [["name": "c"]]],
             "status": ["phase": name == "web" ? "Running" : "Pending"]]
        }
        let usage = places.enumerated().map { i, place -> [String: Any] in
            ["metadata": meta(place.0 + "-pod", place.1),
             "containers": [["name": "c", "usage": ["cpu": ["1289m", "45m", "12800m"][i], "memory": "100Mi"]]]]
        }
        let more = (0..<moreEvents).map { ("more-\($0)", "shop") }
        let events = (places + more).map { name, space -> [String: Any] in
            ["metadata": meta(name, space), "type": name == "web" ? "Normal" : "Warning", "reason": name == "web" ? "Pulled" : "FailedCreatePodSandBox",
             "message": name == "web" ? "ok" : Self.message, "count": 128, "lastTimestamp": "2026-01-01T00:00:00Z",
             "involvedObject": ["name": name, "namespace": space, "kind": "Pod"]]
        }
        let cluster = try fake { method, path in
            if path.contains("metrics.k8s.io"), path.hasSuffix("/pods") { return .json(200, FakeCluster.list(usage)) }
            if path.hasSuffix("/deployments") { return .json(200, FakeCluster.list(deployments)) }
            if path.hasSuffix("/pods") { return .json(200, FakeCluster.list(pods)) }
            if path.hasSuffix("/events") { return .json(200, FakeCluster.list(events)) }
            return FakeCluster.openCluster(method, path)
        }
        let context = "arn:aws:eks:eu-west-1:000000000000:cluster/checkout-production-eu-west-1"
        try useContexts([(context, cluster.server, nil)])
        let state = AppState(initialContext: context)
        await state.connect()
        await state.loadOverview()
        state.clusterCPUPercent = 28
        state.clusterMemPercent = 43
        XCTAssertTrue(state.overviewHealthKnown)
        return state
    }

    private func measure(_ view: some View, _ state: AppState, width: CGFloat, height: CGFloat, until part: String) async throws -> [String: RowPartMeter.Reading] {
        let meter = RowPartMeter()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(state).environment(\.rowPartMeter, meter)
            .environment(\.listRowsWidth, width - ListMetrics.scroller)
            .frame(width: width, height: height, alignment: .top))
        defer { window.contentView = nil; window.close() }
        for _ in 0..<100 where !meter.parts.keys.contains(where: { $0.hasPrefix(part) }) {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(ScrollBars.taken(in: window.contentView), height < 1000 ? ListMetrics.scroller : 0, "\(width) x \(height): the bar")
        return meter.parts
    }

    private func whole(_ parts: [String: RowPartMeter.Reading], _ prefixes: [String], _ place: String) {
        for (part, r) in parts where prefixes.contains(where: { part.hasPrefix($0) }) {
            XCTAssertGreaterThanOrEqual(r.frame.width, r.whole.width - 0.6, "\(place): \(part) is cut")
        }
    }

    func testTheOverviewKeepsItsEdgesAndCutsOnlyNames() async throws {
        try await ScrollBars.each { bar in
        for height in Self.heights {
            let state = try await shop()
            defer { state.windowClosed() }
            let left = ListMetrics.edge
            for width in Self.widths {
                let place = "page \(Int(width)) x \(Int(height)), \(bar)", right = width - left - ListMetrics.scroller
                let parts = try await measure(OverviewView(), state, width: width, height: height, until: "cpu name")
                func frames(_ prefix: String) -> [CGRect] { parts.filter { $0.key.hasPrefix(prefix) }.map(\.value.frame) }
                for (part, r) in parts where r.frame.width > 0 {
                    XCTAssertGreaterThanOrEqual(r.frame.minX, left - 0.6, "\(place): \(part)")
                    XCTAssertLessThanOrEqual(r.frame.maxX, right + 0.6, "\(place): \(part)")
                }
                for part in ["title", "subtitle", "ring", "heading Needs attention", "heading Top CPU", "cpu dot"] {
                    XCTAssertFalse(frames(part).isEmpty, "\(place): no \(part)")
                    for f in frames(part) { XCTAssertEqual(f.minX, left, accuracy: 0.6, "\(place): \(part)") }
                }
                whole(parts, ["title", "updated", "refresh", "attention reason", "attention tail", "attention restart", "cpu value"], place)
                XCTAssertEqual(try XCTUnwrap(parts["updated"]).frame.midY, try XCTUnwrap(parts["refresh"]).frame.midY, accuracy: 1, place)

                for prefix in ["attention name", "attention reason", "attention namespace", "cpu name", "cpu namespace"] {
                    XCTAssertGreaterThanOrEqual(frames(prefix).count, 3, "\(place): \(prefix)")
                    for f in frames(prefix) { XCTAssertLessThan(f.height, 19, "\(place): \(prefix) has one line") }
                }
                // Name above reason, reason beside namespace, nothing under the buttons.
                for (part, r) in parts where part.hasPrefix("attention name ") {
                    let id = part.dropFirst("attention name ".count)
                    let reason = try XCTUnwrap(parts["attention reason \(id)"]).frame, space = try XCTUnwrap(parts["attention namespace \(id)"]).frame
                    let tail = try XCTUnwrap(parts["attention tail \(id)"]).frame
                    XCTAssertEqual(reason.minX, r.frame.minX, accuracy: 0.6, place)
                    XCTAssertGreaterThanOrEqual(reason.minY, r.frame.maxY, place)
                    XCTAssertEqual(space.minX - reason.maxX, 10, accuracy: 0.6, place)
                    XCTAssertLessThan(max(space.maxX, r.frame.maxX), tail.minX, place)
                    XCTAssertEqual(tail.midY, (r.frame.minY + reason.maxY) / 2, accuracy: 2, "\(place): buttons in the middle")
                }
                // Columns of Top CPU.
                let values = frames("cpu value").map(\.minX)
                XCTAssertEqual(values.min() ?? 0, values.max() ?? 1, accuracy: 0.6, "\(place): CPU stands at one place")
                for f in frames("cpu namespace") { XCTAssertEqual(f.maxX, right, accuracy: 0.6, "\(place): namespace") }
                XCTAssertTrue(frames("cpu name").allSatisfy { $0.width <= 420.6 }, place)

                let cards = frames("card "), rows = Dictionary(grouping: cards) { $0.minY.rounded() }.values
                XCTAssertEqual(cards.count, 7, place)
                XCTAssertLessThanOrEqual((rows.map(\.count).max() ?? 9) - (rows.map(\.count).min() ?? 0), 1, "\(place): one card alone")
                for row in rows {
                    XCTAssertEqual(row.map(\.minX).min() ?? 0, left, accuracy: 0.6, "\(place): cards")
                    XCTAssertEqual(row.map(\.maxX).max() ?? 0, right, accuracy: 0.6, "\(place): cards")
                }
            }
        }
        }
    }

    func testEventsKeepTheirEdgesAndTheWholeMessage() async throws {
        try await ScrollBars.each { bar in
        for height in Self.heights {
            let state = try await shop(moreEvents: height < 1000 ? 30 : 0)
            defer { state.windowClosed() }
            await state.selectDestination(.events)
            await state.loadClusterEvents()
            let left = ListMetrics.edge
            for width in Self.widths {
                let place = "page \(Int(width)) x \(Int(height)), \(bar)", right = width - left - ListMetrics.scroller
                let parts = try await measure(EventsFeedView(), state, width: width, height: height, until: "message")
                XCTAssertGreaterThanOrEqual(parts.keys.filter { $0.hasPrefix("message") }.count, 3, place)
                XCTAssertEqual(parts.keys.filter { $0.hasPrefix("message") && !$0.contains("more-") }.count, 3, place)
                for (part, r) in parts where r.frame.width > 0 {
                    XCTAssertGreaterThanOrEqual(r.frame.minX, left - 0.6, "\(place): \(part)")
                    XCTAssertLessThanOrEqual(r.frame.maxX, right + 0.6, "\(place): \(part)")
                }
                XCTAssertEqual(try XCTUnwrap(parts["switch"]).frame.maxX, right, accuracy: 0.6, place)
                whole(parts, ["title", "switch", "time", "reason"], place)
                for (part, r) in parts {
                    if part == "title" || part == "subtitle" || part.hasPrefix("time") { XCTAssertEqual(r.frame.minX, left, accuracy: 0.6, "\(place): \(part)") }
                    if part.hasPrefix("bar") { XCTAssertEqual(r.frame.minX, left + 76, accuracy: 0.6, "\(place): \(part)") }
                    if part.hasPrefix("reason") || part.hasPrefix("message") { XCTAssertEqual(r.frame.minX, left + 91, accuracy: 0.6, "\(place): \(part)") }
                    if part.hasPrefix("about") || part.hasPrefix("reason") { XCTAssertLessThan(r.frame.height, 18, "\(place): \(part) has one line") }
                    if part.hasPrefix("message"), r.whole.width > r.frame.width + 1 {
                        XCTAssertGreaterThan(r.frame.height, r.whole.height * 1.8, "\(place): the message breaks and is not cut")
                    }
                }
            }
        }
        }
    }
}
