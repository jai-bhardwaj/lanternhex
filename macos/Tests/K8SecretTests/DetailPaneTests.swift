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
    private static var widths: [CGFloat] { [660, 780, 860, 980, 1100, 1500, 1900].map { window in
        let sidebar = window < 980 ? VNextSidebar.collapsedWidth : VNextSidebar.expandedWidth
        return window < 780 ? window - sidebar : window - sidebar - ListMetrics.listWidth(window: window, sidebar: sidebar)
    } }
    /// Shorter and taller than what every pane has to show.
    private static let heights: [CGFloat] = [330, 2400]

    /// What the panes show where a test wants other values.
    private var image: String?, address: String?, externals: [String] = []

    private func pane(_ type: ResourceType, name: String, namespace: String) async throws -> (AppState, AnyView) {
        let state = AppState()
        state.context = "prod-eu"
        let made = Date(timeIntervalSinceNow: -412 * 86400)
        let id = "\(namespace)/\(name)"
        switch type {
        case .pods:
            let pod = K8sPod(id: id, name: name, namespace: namespace, phase: "Running", readyCount: 2, totalCount: 3,
                             restarts: 12345, nodeName: "ip-10-20-134-77.eu-west-1.compute.internal", podIP: address ?? "10.244.13.207",
                             hostIP: address ?? "10.20.134.77", createdAt: made, labels: ["app": name],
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
                updatedReplicas: 1000, images: [image ?? "registry.example/\(name):1.2.3"], strategy: "RollingUpdate", createdAt: made,
                labels: ["app": name], conditions: [])
            return (state, AnyView(DeploymentDetailView()))
        case .cronjobs:
            state.selectedCronJob = K8sCronJob(
                id: id, name: name, namespace: namespace, schedule: "15,45 8-18/2 1-7,15-21 * 1-5", suspended: true, active: 0,
                lastScheduleTime: made, lastSuccessfulTime: made, createdAt: made, timeZone: nil)
            return (state, AnyView(CronJobDetailView()))
        case .services:
            state.selectedService = K8sService(
                id: id, name: name, namespace: namespace, type: "LoadBalancer", clusterIP: address ?? "10.107.198.244", externalIPs: externals,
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
            // Enough keys to be longer than the short pane, and not than the tall one.
            let more = Dictionary(uniqueKeysWithValues: (0..<12).map { ("K\($0)", "eA==") })
            server.put("secrets", name, data: ["PAYMENT_PROVIDER_LIVE_WEBHOOK_SIGNING_SECRET": "eA==", "A": "eA=="].merging(more) { a, _ in a })
            let connected = try await AppState.connected(to: server)
            await connected.selectSecret(K8sSecret(id: "demo/\(name)", name: name, namespace: "demo",
                                                   type: "kubernetes.io/service-account-token", createdAt: made))
            return (connected, AnyView(SecretDetailView()))
        case .configmaps:
            state.selectedConfigMap = K8sConfigMap(id: id, name: name, namespace: namespace, dataCount: 1, createdAt: made)
            state.configMapData = (0..<12).map { K8sKeyValue(id: "K\($0)", key: "K\($0)", value: "v") }
            return (state, AnyView(ConfigMapDetailView()))
        }
    }

    private func measure(_ type: ResourceType, width: CGFloat, height: CGFloat, name: String, namespace: String) async throws -> [String: RowPartMeter.Reading] {
        let meter = RowPartMeter()
        let (state, view) = try await pane(type, name: name, namespace: namespace)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(state).environment(\.rowPartMeter, meter)
            .frame(width: width, height: height, alignment: .top))
        defer { window.contentView = nil; window.close() }
        for _ in 0..<50 where meter.parts["tabLine"] == nil {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(80))
        checkBar(window, height, "\(type.rawValue), \(width)")
        return meter.parts
    }

    /// The case is only worth something if the bar really was there, or was not.
    private func checkBar(_ window: NSWindow, _ height: CGFloat, _ place: String) {
        XCTAssertEqual(ScrollBars.taken(in: window.contentView), height < 1000 ? ListMetrics.scroller : 0, "\(place) x \(height): the bar")
    }

    /// The ports have two forms. A pane made narrow while it is open must change to the other one.
    func testAPaneMadeNarrowKeepsItsPortsInside() async throws {
        try await ScrollBars.each { bar in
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
                XCTAssertEqual(card.minX, DetailMetrics.edge, accuracy: 0.6, "\(bar), pane \(width)")
                XCTAssertEqual(card.maxX, width - DetailMetrics.edge, accuracy: 0.6, "\(bar), pane \(width)")
                XCTAssertEqual(card.height > 70, width < ServicePortCard.oneLineFrom, "\(bar), pane \(width): the form of the card")
            }
        }
    }

    /// With both kinds of scroll bar, and with a pane shorter and taller than its content.
    func testEverythingInEveryPaneKeepsToOneLeftAndOneRightEdge() async throws {
        try await ScrollBars.each { bar in
            for height in Self.heights { try await checkEveryPane(height, bar) }
        }
    }

    private func checkEveryPane(_ height: CGFloat, _ bar: String) async throws {
        let edge = DetailMetrics.edge
        for type in ResourceType.allCases {
            for width in Self.widths {
                for (name, space) in [("web", "shop"), (Self.longName, Self.longSpace)] {
                    let place = "\(type.rawValue), pane \(Int(width)) x \(Int(height)), \(name.prefix(8)), \(bar)"
                    let parts = try await measure(type, width: width, height: height, name: name, namespace: space)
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

    private func show(_ view: AnyView, _ state: AppState, width: CGFloat, height: CGFloat, until part: String) async throws -> [String: RowPartMeter.Reading] {
        let meter = RowPartMeter()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(state).environment(\.rowPartMeter, meter)
            .frame(width: width, height: height, alignment: .top))
        defer { window.contentView = nil; window.close() }
        for _ in 0..<50 where meter.parts[part] == nil {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(80))
        checkBar(window, height, "\(width)")
        return meter.parts
    }

    /// Lines under every key of a ConfigMap, the last one too, that end with
    /// the rows; and one height for a short value, a long one and one of many lines.
    func testTheRowsOfAConfigMapHaveOneHeightAndLinesInsideTheEdges() async throws {
        try await ScrollBars.each { bar in
        for height in Self.heights {
            for width in Self.widths {
                let (state, view) = try await pane(.configmaps, name: "web-config", namespace: "shop")
                var keys = ["FEATURES": "cart,search", "app.yaml": "server:\n  port: 8080\n  workers: 4\n",
                            "A_VERY_LONG_KEY_NAME_THAT_HAS_NO_ROOM_IN_ITS_COLUMN": String(repeating: "word ", count: 80)]
                // Many keys make the pane longer than the window; the rows come first.
                if height < 1000 { for i in 0..<30 { keys["zz\(i)"] = "v" } }
                state.configMapData = keys.sorted { $0.key < $1.key }.map { K8sKeyValue(id: $0.key, key: $0.key, value: $0.value) }
                let parts = try await show(view, state, width: width, height: height, until: "line FEATURES")
                for key in keys.keys where !key.hasPrefix("zz") {
                    let row = try XCTUnwrap(parts["row \(key)"], key).frame, line = try XCTUnwrap(parts["line \(key)"], key).frame
                    XCTAssertEqual(row.height, try XCTUnwrap(parts["row FEATURES"]).frame.height, accuracy: 0.6, "\(width) x \(height), \(bar): \(key)")
                    for f in [row, line] {
                        XCTAssertEqual(f.minX, DetailMetrics.edge, accuracy: 0.6, "\(width) x \(height), \(bar): \(key)")
                        XCTAssertEqual(f.maxX, width - DetailMetrics.edge, accuracy: 0.6, "\(width) x \(height), \(bar): \(key)")
                    }
                    XCTAssertEqual(line.maxY, row.maxY, accuracy: 0.6, "\(width) x \(height), \(bar): \(key)")
                }
            }
        }
        }
    }

    func testReadyAndRestartsStandOverTheirNumbers() async throws {
        try await ScrollBars.each { bar in
        for height in Self.heights {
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
                let parts = try await show(view, state, width: width, height: height, until: "pods READY")
                for pod in state.pods {
                    for (heading, number) in [("pods READY", "pods ready"), ("pods RESTARTS", "pods restarts")] {
                        XCTAssertEqual(try XCTUnwrap(parts["\(number) \(pod.name)"]).frame.minX, try XCTUnwrap(parts[heading]).frame.minX,
                                       accuracy: 0.6, "\(width) x \(height), \(bar): \(heading)")
                    }
                    let open = try XCTUnwrap(parts["pods open \(pod.name)"]).frame
                    XCTAssertEqual(open.maxX, width - DetailMetrics.edge, accuracy: 0.6, "\(width)")
                    XCTAssertGreaterThanOrEqual(open.minX, try XCTUnwrap(parts["pods restarts \(pod.name)"]).frame.maxX, "\(width)")
                }
            }
        }
        }
    }

    /// "…500m" is another number than "1500m": quantities, percentages, addresses
    /// and image versions go on below when a line is too short for them.
    func testNumbersInAPaneAreNeverCut() async throws {
        let v6 = "2001:0db8:85a3:1234:5678:8a2e:0370:7334"
        let image = "registry.example/team/checkout-session-worker:2026.12.27-rc1"
        (self.image, address, externals) = (image, v6, ["203.0.113.107", "198.51.100.244"])
        try await ScrollBars.each { bar in
        for height in Self.heights {
            for width in Self.widths {
                let place = "\(width) x \(height), \(bar)"
                for (request, limit) in [(["100m", "128Mi"], ["500m", "256Mi"]), (["1500m", "1024Mi"], ["2000m", "2048Mi"])] {
                    let (state, view) = try await pane(.deployments, name: "web", namespace: "shop")
                    let dep = try XCTUnwrap(state.selectedDeployment)
                    state.deployments = [dep]
                    state.pods = [K8sPod(id: "shop/web-7d9f8b6c5d-x2k9p", name: "web-7d9f8b6c5d-x2k9p", namespace: "shop", phase: "Running", readyCount: 1,
                                         totalCount: 1, restarts: 0, nodeName: "", podIP: "", hostIP: "", createdAt: .now, labels: ["app": "web"],
                                         containers: [ContainerInfo(name: "c", image: "", ready: true, restarts: 0, state: "running", stateReason: "",
                                                                    cpuRequest: request[0], cpuLimit: limit[0], memRequest: request[1], memLimit: limit[1])],
                                         ownerKind: "ReplicaSet", ownerName: "web-7d9f8b6c5d")]
                    let whole = "\(request[0]) · \(request[1])  /  \(limit[0]) · \(limit[1]) per pod"
                    XCTAssertEqual(state.requestsSummary(of: dep), whole)
                    let parts = try await show(view, state, width: width, height: height, until: "value Requests / Limits")
                    try checkWhole(parts, "Requests / Limits", whole, pane: width, place)
                    try checkWhole(parts, "Image", image, pane: width, place)
                }

                let (pods, podView) = try await pane(.pods, name: "web", namespace: "shop")
                let parts = try await show(podView, pods, width: width, height: height, until: "value Memory use")
                let pod = try XCTUnwrap(pods.selectedPod), use = try XCTUnwrap(pods.metrics(for: pod))
                for (label, value) in [("Pod IP", v6), ("Host IP", v6), ("CPU use", try XCTUnwrap(use.cpuShare(of: pod))),
                                       ("Memory use", try XCTUnwrap(use.memoryShare(of: pod)))] {
                    try checkWhole(parts, label, value, pane: width, place)
                }

                let (services, serviceView) = try await pane(.services, name: "web", namespace: "shop")
                let network = try await show(serviceView, services, width: width, height: height, until: "value External")
                try checkWhole(network, "Cluster IP", v6, size: 13, pane: width, place)
                try checkWhole(network, "External", "203.0.113.107, 198.51.100.244", size: 13, pane: width, place)
            }
        }
        }
        // A host name keeps its one line, cut in the middle.
        XCTAssertFalse(ServiceDetailView.isAddress("a1b2.eu-west-1.elb.example"))
    }

    /// One line with room for all of it, or as many lines as the text needs in its own width.
    private func checkWhole(_ parts: [String: RowPartMeter.Reading], _ label: String, _ value: String, size: CGFloat = 13.5,
                            pane: CGFloat, _ place: String) throws {
        let shown = try XCTUnwrap(parts["value \(label)"], "\(place): \(label)")
        XCTAssertLessThanOrEqual(shown.frame.maxX, pane - DetailMetrics.edge + 0.6, "\(place): \(label)")
        guard shown.frame.width < shown.whole.width - 0.6 else { return }
        let text = size == 13.5 ? KVDetailRow.inLines(value) : value
        let needed = NSHostingController(rootView: Text(text).font(.system(size: size, design: .monospaced)))
            .sizeThatFits(in: CGSize(width: shown.frame.width + 0.5, height: 10_000))
        XCTAssertGreaterThanOrEqual(shown.frame.height, needed.height - 0.6, "\(place): \(label) is cut")
        XCTAssertGreaterThan(shown.frame.height, 20, "\(place): \(label) has more than one line")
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
