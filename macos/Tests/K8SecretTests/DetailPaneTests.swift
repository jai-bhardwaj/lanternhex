import SwiftUI
import XCTest
@testable import K8Secret

/// The seven detail panes, measured in a window: one left edge, one right edge,
/// nothing outside them, no card alone.
@MainActor
final class DetailPaneTests: XCTestCase {
    private static let longName = "checkout-session-reconciliation-worker-7d9f8b6c5d-europe-x2k9p"
    private static let longSpace = "customer-notifications-production-eu-west"

    /// Panes from windows 660 (one column), 780, 860, 980, 1100, 1500 and 1900 wide.
    private static let widths: [CGFloat] = [660, 780, 860, 980, 1100, 1500, 1900].map { window in
        let sidebar = window < 980 ? VNextSidebar.collapsedWidth : VNextSidebar.expandedWidth
        return window < 780 ? window - sidebar : window - sidebar - ListMetrics.listWidth(window: window, sidebar: sidebar)
    }

    private func pane(_ type: ResourceType, name: String, namespace: String) async throws -> (AppState, AnyView) {
        let state = AppState()
        state.context = "prod-eu"
        let made = Date(timeIntervalSinceNow: -412 * 86400)
        let id = "\(namespace)/\(name)"
        switch type {
        case .pods:
            let pod = K8sPod(id: id, name: name, namespace: namespace, phase: "Running", readyCount: 2, totalCount: 3,
                             restarts: 12345, nodeName: "ip-10-20-134-77.eu-west-1.compute.internal", podIP: "10.244.13.207",
                             hostIP: "10.20.134.77", createdAt: made, labels: ["app": name],
                             containers: (0..<3).map {
                                 ContainerInfo(name: "c\($0)", image: "registry.example/\(name):1.2.3", ready: $0 < 2, restarts: 0,
                                               state: $0 < 2 ? "running" : "waiting", stateReason: $0 < 2 ? "" : "CrashLoopBackOff",
                                               cpuRequest: "100m", cpuLimit: "", memRequest: "", memLimit: "1Gi")
                             }, ownerKind: "ReplicaSet", ownerName: name)
            state.podMetrics = [id: PodMetrics(name: name, containers: [.init(name: "c", cpu: "1289m", memory: "1023Mi")], namespace: namespace)]
            state.selectedPod = pod
            return (state, AnyView(PodDetailView()))
        case .deployments:
            state.selectedDeployment = K8sDeployment(
                id: id, name: name, namespace: namespace, replicas: 1200, readyReplicas: 1000, availableReplicas: 1000,
                updatedReplicas: 1000, images: ["registry.example/\(name):1.2.3"], strategy: "RollingUpdate", createdAt: made,
                labels: ["app": name], conditions: [])
            return (state, AnyView(DeploymentDetailView()))
        case .cronjobs:
            state.selectedCronJob = K8sCronJob(
                id: id, name: name, namespace: namespace, schedule: "15,45 8-18/2 1-7,15-21 * 1-5", suspended: true, active: 0,
                lastScheduleTime: made, lastSuccessfulTime: made, createdAt: made, timeZone: nil)
            return (state, AnyView(CronJobDetailView()))
        case .services:
            state.selectedService = K8sService(
                id: id, name: name, namespace: namespace, type: "LoadBalancer", clusterIP: "10.107.198.244", externalIPs: [],
                ports: [ServicePort(name: "metrics", protocol_: "TCP", port: 9090, targetPort: "9090", nodePort: 31080)],
                selector: ["app": name], createdAt: made, labels: [:])
            return (state, AnyView(ServiceDetailView()))
        case .ingresses:
            state.selectedIngress = K8sIngress(
                id: id, name: name, namespace: namespace, className: "nginx",
                rules: [.init(host: "shop.example", path: "/", serviceName: name, servicePort: 80)], tlsHosts: ["shop.example"], createdAt: made)
            return (state, AnyView(IngressDetailView()))
        case .secrets:
            // Values show only once they were read, so this one comes from a server.
            let server = try FakeSecretServer()
            addTeardownBlock { server.stop() }
            server.put("secrets", name, data: ["PAYMENT_PROVIDER_LIVE_WEBHOOK_SIGNING_SECRET": "eA==", "A": "eA=="])
            let connected = try await AppState.connected(to: server)
            await connected.selectSecret(K8sSecret(id: "demo/\(name)", name: name, namespace: "demo",
                                                   type: "kubernetes.io/service-account-token", createdAt: made))
            return (connected, AnyView(SecretDetailView()))
        case .configmaps:
            state.selectedConfigMap = K8sConfigMap(id: id, name: name, namespace: namespace, dataCount: 1, createdAt: made)
            state.configMapData = [K8sKeyValue(id: "K", key: "K", value: "v")]
            return (state, AnyView(ConfigMapDetailView()))
        }
    }

    private func measure(_ type: ResourceType, width: CGFloat, name: String, namespace: String) async throws -> [String: RowPartMeter.Reading] {
        let meter = RowPartMeter()
        let (state, view) = try await pane(type, name: name, namespace: namespace)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(state).environment(\.rowPartMeter, meter)
            .frame(width: width, height: 900, alignment: .top))
        defer { window.contentView = nil; window.close() }
        for _ in 0..<50 where meter.parts["tabLine"] == nil {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(80))
        return meter.parts
    }

    /// The ports have two forms. A pane made narrow while it is open must change to the other one.
    func testAPaneMadeNarrowKeepsItsPortsInside() async throws {
        let meter = RowPartMeter()
        let (state, view) = try await pane(.services, name: "web", namespace: "shop")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(state).environment(\.rowPartMeter, meter)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
        defer { window.contentView = nil; window.close() }
        for width in [900, 360, 480, 479, 900, 408] as [CGFloat] {
            window.setContentSize(NSSize(width: width, height: 900))
            for _ in 0..<10 {
                window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            let card = try XCTUnwrap(meter.parts["port card 9090"]).frame
            XCTAssertEqual(card.minX, DetailMetrics.edge, accuracy: 0.6, "pane \(width)")
            XCTAssertEqual(card.maxX, width - DetailMetrics.edge, accuracy: 0.6, "pane \(width)")
            XCTAssertEqual(card.height > 70, width < ServicePortCard.oneLineFrom, "pane \(width): the form of the card")
        }
    }

    func testEverythingInEveryPaneKeepsToOneLeftAndOneRightEdge() async throws {
        let edge = DetailMetrics.edge
        for type in ResourceType.allCases {
            for width in Self.widths {
                for (name, space) in [("web", "shop"), (Self.longName, Self.longSpace)] {
                    let place = "\(type.rawValue), pane \(Int(width)), \(name.prefix(8))"
                    let parts = try await measure(type, width: width, name: name, namespace: space)
                    for part in ["path", "name", "tabLine"] {
                        let f = try XCTUnwrap(parts[part], "\(place): no \(part)").frame
                        XCTAssertEqual(f.minX, edge, accuracy: 0.6, "\(place): \(part)")
                    }
                    for (part, reading) in parts where reading.frame.width > 0 {
                        XCTAssertGreaterThanOrEqual(reading.frame.minX, edge - 0.6, "\(place): \(part)")
                        XCTAssertLessThanOrEqual(reading.frame.maxX, width - edge + 0.6, "\(place): \(part)")
                    }
                    let title = try XCTUnwrap(parts["name"])
                    XCTAssertLessThan(title.frame.height, 25, "\(place): the name has one line")
                    let buttons = parts["buttons"]?.frame ?? .zero
                    if let status = parts["status"]?.frame, status.width > 0 {
                        XCTAssertEqual(status.minX, edge, accuracy: 0.6, place)
                        XCTAssertGreaterThanOrEqual(status.minY, title.frame.maxY, place)
                        XCTAssertFalse(status.insetBy(dx: 0.5, dy: 0.5).intersects(buttons), "\(place): status and buttons")
                    }
                    if buttons.width > 0 {
                        if buttons.minY < title.frame.maxY {
                            XCTAssertLessThan(buttons.height, 40, "\(place): buttons beside the name stand on one line")
                            XCTAssertEqual(buttons.maxX, width - edge, accuracy: 0.6, "\(place): buttons beside the name")
                            XCTAssertGreaterThanOrEqual(title.frame.width, title.whole.width - 0.6, "\(place): beside a name that is whole")
                        } else {
                            XCTAssertEqual(buttons.minX, edge, accuracy: 0.6, "\(place): buttons under the status")
                        }
                    }
                    try checkCards(parts, from: edge, to: width - edge, place)
                }
            }
        }
    }

    private func show(_ view: AnyView, _ state: AppState, width: CGFloat, until part: String) async throws -> [String: RowPartMeter.Reading] {
        let meter = RowPartMeter()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 1400), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(state).environment(\.rowPartMeter, meter)
            .frame(width: width, height: 1400, alignment: .top))
        defer { window.contentView = nil; window.close() }
        for _ in 0..<50 where meter.parts[part] == nil {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(80))
        return meter.parts
    }

    /// Lines under every key of a ConfigMap, the last one too, that end with
    /// the rows; and one height for a short value, a long one and one of many lines.
    func testTheRowsOfAConfigMapHaveOneHeightAndLinesInsideTheEdges() async throws {
        for width in Self.widths {
            let (state, view) = try await pane(.configmaps, name: "web-config", namespace: "shop")
            let keys = ["FEATURES": "cart,search", "app.yaml": "server:\n  port: 8080\n  workers: 4\n",
                        "A_VERY_LONG_KEY_NAME_THAT_HAS_NO_ROOM_IN_ITS_COLUMN": String(repeating: "word ", count: 80)]
            state.configMapData = keys.sorted { $0.key < $1.key }.map { K8sKeyValue(id: $0.key, key: $0.key, value: $0.value) }
            let parts = try await show(view, state, width: width, until: "line FEATURES")
            for key in keys.keys {
                let row = try XCTUnwrap(parts["row \(key)"], key).frame, line = try XCTUnwrap(parts["line \(key)"], key).frame
                XCTAssertEqual(row.height, try XCTUnwrap(parts["row FEATURES"]).frame.height, accuracy: 0.6, "\(width): \(key)")
                for f in [row, line] {
                    XCTAssertEqual(f.minX, DetailMetrics.edge, accuracy: 0.6, "\(width): \(key)")
                    XCTAssertEqual(f.maxX, width - DetailMetrics.edge, accuracy: 0.6, "\(width): \(key)")
                }
                XCTAssertEqual(line.maxY, row.maxY, accuracy: 0.6, "\(width): \(key)")
            }
        }
    }

    func testReadyAndRestartsStandOverTheirNumbers() async throws {
        for width in Self.widths {
            let (state, view) = try await pane(.deployments, name: "web", namespace: "shop")
            let dep = try XCTUnwrap(state.selectedDeployment)
            state.deployments = [dep]
            state.pods = ["web-7d9f8b6c5d-x2k9p", "web-7d9f8b6c5d-" + String(repeating: "long-", count: 8) + "x"].enumerated().map { i, name in
                K8sPod(id: "shop/\(name)", name: name, namespace: "shop", phase: "Running", readyCount: 1, totalCount: 1,
                       restarts: i * 12345, nodeName: "", podIP: "", hostIP: "", createdAt: .now, labels: ["app": "web"],
                       containers: [], ownerKind: "ReplicaSet", ownerName: "web-7d9f8b6c5d")
            }
            XCTAssertEqual(state.pods(of: dep).count, 2)
            let parts = try await show(view, state, width: width, until: "pods READY")
            for pod in state.pods {
                for (heading, number) in [("pods READY", "pods ready"), ("pods RESTARTS", "pods restarts")] {
                    XCTAssertEqual(try XCTUnwrap(parts["\(number) \(pod.name)"]).frame.minX, try XCTUnwrap(parts[heading]).frame.minX,
                                   accuracy: 0.6, "\(width): \(heading)")
                }
                let open = try XCTUnwrap(parts["pods open \(pod.name)"]).frame
                XCTAssertEqual(open.maxX, width - DetailMetrics.edge, accuracy: 0.6, "\(width)")
                XCTAssertGreaterThanOrEqual(open.minX, try XCTUnwrap(parts["pods restarts \(pod.name)"]).frame.maxX, "\(width)")
            }
        }
    }

    private func checkCards(_ parts: [String: RowPartMeter.Reading], from left: CGFloat, to right: CGFloat, _ place: String) throws {
        // A cron job's schedule has a row of its own, above the grid.
        if let schedule = parts["card Schedule"]?.frame {
            XCTAssertEqual(schedule.minX, left, accuracy: 0.6, "\(place): schedule")
            XCTAssertEqual(schedule.maxX, right, accuracy: 0.6, "\(place): schedule")
        }
        let cards = parts.filter { $0.key.hasPrefix("card ") && $0.key != "card Schedule" }.map(\.value.frame)
        guard !cards.isEmpty else { return }
        let rows = Dictionary(grouping: cards) { $0.minY.rounded() }.sorted { $0.key < $1.key }.map { $0.value.sorted { $0.minX < $1.minX } }
        for (i, row) in rows.enumerated() {
            XCTAssertEqual(row[0].minX, left, accuracy: 0.6, "\(place): cards")
            XCTAssertEqual(row[row.count - 1].maxX, right, accuracy: 0.6, "\(place): cards")
            for (a, b) in zip(row, row.dropFirst()) { XCTAssertEqual(b.minX - a.maxX, 10, accuracy: 0.6, "\(place): cards") }
            XCTAssertGreaterThanOrEqual(row[0].width, 129.9, "\(place): cards")
            XCTAssertFalse(i > 0 && row.count == 1 && rows[i - 1].count >= 3, "\(place): one card alone below three")
        }
        XCTAssertLessThanOrEqual((rows.map(\.count).max() ?? 0) - (rows.map(\.count).min() ?? 0), 1, "\(place): \(rows.map(\.count))")
    }

    func testAFlowLineSurvivesEveryOfferedWidthAndBreaksOnlyWhenFull() {
        let line = FlowLine(spacing: 10) { ForEach(0..<3, id: \.self) { _ in Color.red.frame(width: 50, height: 20) } }
        let host = NSHostingController(rootView: line)
        for width in [CGFloat.infinity, .greatestFiniteMagnitude, 0, 1, 49, 170] {
            let size = host.sizeThatFits(in: CGSize(width: width, height: 1000))
            XCTAssertTrue(size.width.isFinite && size.height.isFinite && size.width >= 0, "\(width): \(size)")
        }
        XCTAssertEqual(host.sizeThatFits(in: CGSize(width: 170, height: 1000)).height, 20)
        XCTAssertEqual(host.sizeThatFits(in: CGSize(width: 169, height: 1000)).height, 48)
    }
}
