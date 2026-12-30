import SwiftUI
import XCTest
@testable import K8Secret

/// The rows of the seven lists, measured in the real List inside a window.
@MainActor
final class ListRowTests: XCTestCase {
    static let name63 = "checkout-payment-reconciliation-worker-europe-north-canary-blue"
    static let ns40 = "team-blue-integration-tests-europe-north"

    private struct Sized { let window: CGFloat; let rows: CGFloat; let height: CGFloat; let list: CGFloat }

    /// The windows the lists were designed for, with the sidebar as it is there.
    private static var sizes: [Sized] { [sized(660, 520), sized(860, 620), sized(1100, 720), sized(1500, 900)] }
    private static func sized(_ window: CGFloat, _ height: CGFloat) -> Sized {
        let sidebar = window < 980 ? VNextSidebar.collapsedWidth : VNextSidebar.expandedWidth
        let list = window < 780 ? window - sidebar : ListMetrics.listWidth(window: window, sidebar: sidebar)
        return Sized(window: window, rows: list - ListMetrics.scroller, height: height, list: list)
    }

    // MARK: Content: the longest, the shortest and the missing

    private func pod(_ name: String, ns: String, phase: String = "Running", ready: Int = 1, total: Int = 1,
                     restarts: Int = 0, ago: TimeInterval = 5) -> K8sPod {
        K8sPod(id: "\(ns)/\(name)", name: name, namespace: ns, phase: phase, readyCount: ready, totalCount: total,
               restarts: restarts, nodeName: "node-a", podIP: "", hostIP: "", createdAt: Date(timeIntervalSinceNow: -ago),
               labels: [:],
               containers: (0..<total).map {
                   ContainerInfo(name: "c\($0)", image: "", ready: $0 < ready, restarts: 0, state: "running",
                                 stateReason: "", cpuRequest: "100m", cpuLimit: "", memRequest: "", memLimit: "1Gi")
               },
               ownerKind: "", ownerName: "")
    }

    private var day: TimeInterval { 86400 }

    private func rows(of type: ResourceType, all: Bool) -> [(id: String, view: AnyView)] {
        func date(_ ago: TimeInterval) -> Date { Date(timeIntervalSinceNow: -ago) }
        let names: [(String, String, TimeInterval)] = [
            ("web", "shop", 5), (Self.name63, Self.ns40, 9999 * day), ("api-7d9f8b6c5d-x2k9p", "kube-system", 400 * day),
        ]
        switch type {
        case .pods:
            let usage: [PodMetrics?] = [
                nil, .init(name: "", containers: [.init(name: "c", cpu: "128", memory: "1023Gi")]),
                .init(name: "", containers: [.init(name: "c", cpu: "999m", memory: "999Ki")]),
                .init(name: "", containers: [.init(name: "c", cpu: "0", memory: "0")]),
            ]
            let pods = [
                pod("web", ns: "shop", phase: "Pending", ready: 0),
                pod(Self.name63, ns: Self.ns40, ready: 9, total: 12, restarts: 12345, ago: 9999 * day),
                pod("api-7d9f8b6c5d-x2k9p", ns: "kube-system", ready: 100, total: 100, restarts: 7, ago: 400 * day),
                pod("job", ns: "a", phase: "Succeeded", ready: 0, ago: 3600),
            ]
            return zip(pods, usage).map { ($0.id, AnyView(PodRow(pod: $0, metrics: $1, showNamespace: all))) }
        case .deployments:
            return names.enumerated().map { i, n in
                (n.0, AnyView(DeploymentRow(deployment: K8sDeployment(
                    id: n.0, name: n.0, namespace: n.1, replicas: [0, 1200, 3][i], readyReplicas: [0, 1000, 3][i],
                    availableReplicas: 0, updatedReplicas: [0, 1000, 3][i], images: [], strategy: "", createdAt: date(n.2),
                    labels: [:], conditions: []), showNamespace: all)))
            }
        case .cronjobs:
            return names.enumerated().map { i, n in
                (n.0, AnyView(CronJobRow(cronJob: K8sCronJob(
                    id: n.0, name: n.0, namespace: n.1, schedule: ["0 2 * * *", "15,45 8-18/2 1-7,15-21 * 1-5", "@hourly"][i],
                    suspended: i == 1, active: 0, lastScheduleTime: i == 0 ? nil : date(400 * day),
                    lastSuccessfulTime: i == 0 ? nil : date(n.2), createdAt: date(n.2), timeZone: nil), showNamespace: all)))
            }
        case .services:
            return names.enumerated().map { i, n in
                (n.0, AnyView(ServiceRow(service: K8sService(
                    id: n.0, name: n.0, namespace: n.1, type: ["ClusterIP", "LoadBalancer", "ExternalName"][i],
                    clusterIP: ["None", "10.107.198.244", "fd00:10:43:1234:5678:9abc:def0:1234"][i], externalIPs: [],
                    ports: (0..<[0, 6, 1][i]).map { ServicePort(name: "", protocol_: "TCP", port: 9090 + $0, targetPort: "", nodePort: nil) },
                    selector: [:], createdAt: date(n.2), labels: [:]), showNamespace: all)))
            }
        case .ingresses:
            return names.enumerated().map { i, n in
                (n.0, AnyView(IngressRow(ingress: K8sIngress(
                    id: n.0, name: n.0, namespace: n.1, className: "",
                    rules: [K8sIngress.Rule(host: ["a.io", "reconciliation.payments.europe-north.internal.shop.example", "*"][i],
                                        path: "/", serviceName: "", servicePort: 80)],
                    tlsHosts: i == 1 ? ["a"] : [], createdAt: date(n.2)), showNamespace: all)))
            }
        case .secrets, .configmaps:
            return names.enumerated().map { i, n in
                (n.0, AnyView(KeyCountRow(name: n.0, namespace: all ? n.1 : nil, keys: [0, 12345, 1][i], age: formatAge(date(n.2)))))
            }
        }
    }

    /// The deployment with the long name has a pod that uses 128 cores.
    private static let stateWithReadings: AppState = {
        let state = AppState()
        let id = "\(ns40)/p"
        state.pods = [K8sPod(id: id, name: "p", namespace: ns40, phase: "Running", readyCount: 1, totalCount: 1, restarts: 0,
                             nodeName: "", podIP: "", hostIP: "", createdAt: Date(), labels: [:], containers: [],
                             ownerKind: "ReplicaSet", ownerName: name63 + "-5d9f")]
        state.podMetrics = [id: PodMetrics(name: "p", containers: [.init(name: "c", cpu: "128", memory: "1000Mi")], namespace: ns40)]
        return state
    }()

    // MARK: Measuring

    private struct Measured { let id: String; let row: CGRect; let parts: [String: RowPartMeter.Reading] }

    private func measure(_ type: ResourceType, _ size: Sized, all: Bool, long: Bool = false) async throws -> [Measured] {
        let rows = rows(of: type, all: all)
        let meters = rows.map { _ in RowPartMeter() }
        // A long list has 40 more rows under the measured ones.
        let shown = rows + (long ? (0..<40).map { ("more \($0)", rows[0].view) } : [])
        let list = List(Array(shown.enumerated()), id: \.offset) { i, row in
            Group {
                if let kind = type.starKind {
                    row.view.favouriteRow(kind, namespace: "x", name: row.id)
                } else {
                    row.view
                }
            }
            .vnextRow(isSelected: false)
            .rowPart("row")
            .resourceListRow()
            .environment(\.rowPartMeter, i < meters.count ? meters[i] : nil)
        }
        .vnextListPane()
        .environment(\.listRowsWidth, size.rows)
        .environment(Self.stateWithReadings)
        .frame(width: size.list, height: size.height)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: size.list, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: list)
        defer { window.contentView = nil; window.close() }
        for _ in 0..<100 where meters.contains(where: { $0.parts["name"] == nil }) {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(ScrollBars.taken(in: window.contentView), long ? ListMetrics.scroller : 0, "\(type.rawValue): the bar this case is about")
        return try zip(rows, meters).map { row, meter in
            Measured(id: row.id, row: try XCTUnwrap(meter.parts["row"], "\(type.rawValue) \(row.id)").frame,
                     parts: meter.parts.filter { $0.key != "row" })
        }
    }

    /// Parts that may be shortened; everything else must be there as a whole.
    private static let mayBeCut: Set<String> = ["name", "namespace", "schedule", "ip", "ports", "host"]
    private static let columns: [ResourceType: [String]] = [
        .pods: ["dot", "status", "ready", "restarts", "cpu", "memory"], .deployments: ["status", "ready", "cpu", "memory"],
        .cronjobs: ["status", "schedule", "lastRun"], .services: ["type", "ip", "ports"], .ingresses: ["status", "host"],
        .secrets: ["keys"], .configmaps: ["keys"],
    ]

    /// With both kinds of scroll bar, and with a list shorter and longer than the window.
    func testNothingIsCutOffOverlapsOrWandersInAnyListAtAnyWidth() async throws {
        try await ScrollBars.each { bar in
            for type in ResourceType.allCases {
                for size in Self.sizes {
                    for all in [false, true] {
                        for long in [false, true] { try await check(type, size, all: all, long: long, bar) }
                    }
                }
            }
        }
    }

    private func check(_ type: ResourceType, _ size: Sized, all: Bool, long: Bool, _ bar: String) async throws {
        let place = "\(type.rawValue) at \(Int(size.window)), \(all ? "all namespaces" : "one namespace"), \(long ? "long" : "short"), \(bar)"
        let rows = try await measure(type, size, all: all, long: long)
        for row in rows {
            let missing = Set(["name", "age"] + (all ? ["namespace"] : [])).subtracting(row.parts.keys)
            XCTAssertTrue(missing.isEmpty, "\(place): \(row.id) lacks \(missing)")
            for (part, reading) in row.parts {
                let f = reading.frame
                XCTAssertGreaterThanOrEqual(f.minX, ListMetrics.edge - 0.6, "\(place): \(part) of \(row.id)")
                XCTAssertLessThanOrEqual(f.maxX, size.rows - ListMetrics.edge + 0.6, "\(place): \(part) of \(row.id)")
                XCTAssertGreaterThanOrEqual(f.minY, row.row.minY, "\(place): \(part) of \(row.id)")
                XCTAssertLessThanOrEqual(f.maxY, row.row.maxY, "\(place): \(part) of \(row.id)")
                XCTAssertLessThan(f.height, 19, "\(place): \(part) of \(row.id) has more than one line")
                if !Self.mayBeCut.contains(part) {
                    // Set a little smaller is still whole; a cut word loses more.
                    XCTAssertGreaterThanOrEqual(f.width, reading.whole.width * 0.93 - 0.6, "\(place): \(part) of \(row.id) is cut")
                }
            }
            let parts = row.parts.sorted { $0.key < $1.key }
            for (i, a) in parts.enumerated() {
                for b in parts[(i + 1)...] {
                    let common = a.value.frame.intersection(b.value.frame)
                    XCTAssertFalse(!common.isNull && common.width > 0.5 && common.height > 0.5,
                                   "\(place): \(a.key) and \(b.key) of \(row.id) overlap by \(common.size)")
                }
            }
        }
        // Each column stands at the same place in every row that has it.
        for column in (Self.columns[type] ?? []) + ["name"] {
            let starts = Set(rows.compactMap { $0.parts[column]?.frame.minX.rounded() })
            XCTAssertEqual(starts.count, 1, "\(place): \(column) starts at \(starts.sorted())")
        }
        let ages = Set(rows.compactMap { $0.parts["age"]?.frame.maxX.rounded() })
        XCTAssertEqual(ages, [(size.rows - ListMetrics.edge).rounded()], "\(place): age")
        // The selected or hovered background keeps 8 from both sides.
        XCTAssertEqual(rows[0].row.minX.rounded(), 8, place)
        XCTAssertEqual(rows[0].row.maxX.rounded(), (size.rows - 8).rounded(), place)
        if all {
            let lines = Set(rows.compactMap { row in row.parts["namespace"].map { ($0.frame.minY - row.row.minY).rounded() } })
            XCTAssertEqual(lines.count, 1, "\(place): the namespace stands on one line in every row")
        }
        XCTAssertEqual(Set(rows.map { $0.row.height.rounded() }).count, 1, "\(place): rows are equally high")
        XCTAssertEqual(rows[0].parts["name"]?.frame.minX.rounded(), ListMetrics.textStart, place)
    }

    func testAShortNameIsNeverCutAndALongOneOnlyWithoutRoom() async throws {
        for size in Self.sizes {
            let rows = try await measure(.pods, size, all: true)
            for row in rows where row.id != "\(Self.ns40)/\(Self.name63)" {
                let name = try XCTUnwrap(row.parts["name"])
                XCTAssertGreaterThanOrEqual(name.frame.width, name.whole.width - 0.6, "\(row.id) at \(size.window)")
            }
        }
        let long = try await measure(.pods, Self.sizes[0], all: true)[1].parts["name"]
        XCTAssertEqual(try XCTUnwrap(long).frame.width, try XCTUnwrap(long).whole.width, accuracy: 0.6,
                       "604 points are enough for 63 letters")
    }

    func testALongStatusIsCutAndKeepsToItsColumn() async throws {
        let meter = RowPartMeter()
        let host = NSHostingView(rootView: RowStatus(text: "ContainerCreating", color: .red).environment(\.rowPartMeter, meter))
        XCTAssertEqual(host.fittingSize.width, ListMetrics.status)
        host.frame = NSRect(x: 0, y: 0, width: 200, height: 20)
        host.layoutSubtreeIfNeeded()
        let status = try XCTUnwrap(meter.parts["status"])
        XCTAssertLessThanOrEqual(status.frame.width, ListMetrics.status)
        XCTAssertGreaterThan(status.whole.width, 90)
    }

    // MARK: The title line

    private func header(_ title: String, _ subtitle: String, button: Bool = false) throws -> (height: CGFloat, meter: RowPartMeter) {
        let meter = RowPartMeter()
        let host = NSHostingView(rootView: PaneHeader(title: title, subtitle: subtitle, changeScope: {}) {
            if button { Button("+ New") {}.buttonStyle(Theme.SoftPill()) }
        }
        .environment(\.rowPartMeter, meter)
        .frame(width: ListMetrics.narrowest + ListMetrics.scroller))
        host.frame = NSRect(x: 0, y: 0, width: ListMetrics.narrowest + ListMetrics.scroller, height: 100)
        host.layoutSubtreeIfNeeded()
        return (host.fittingSize.height, meter)
    }

    func testTheTitleLineIsOneLineOfOneHeightInEveryList() async throws {
        var heights: Set<CGFloat> = []
        try await ScrollBars.each { _ in
        for type in ResourceType.allCases {
            for subtitle in ["1234 in all namespaces", "not readable in all namespaces", "7 in shop", "1234 in \(Self.ns40)"] {
                let (height, meter) = try header(type.rawValue, subtitle, button: type == .configmaps)
                heights.insert(height)
                let place = "\(type.rawValue), \(subtitle)"
                let words = try XCTUnwrap(meter.parts["subtitle"], place)
                XCTAssertLessThanOrEqual(words.frame.maxX, ListMetrics.narrowest - ListMetrics.edge + 0.6, place)
                if subtitle == "7 in shop" {
                    XCTAssertGreaterThanOrEqual(words.frame.width, words.whole.width - 0.6, place)
                }
                if type == .configmaps {
                    let button = try XCTUnwrap(meter.parts["trailing"], place)
                    XCTAssertEqual(button.frame.width, button.whole.width, accuracy: 0.6, place)
                    XCTAssertLessThanOrEqual(words.frame.maxX, button.frame.minX, place)
                }
            }
        }
        }
        XCTAssertEqual(heights.count, 1, "\(heights)")
    }

    // MARK: The place in the list

    func testAnotherNamespaceOpensAtTheFirstRowAndARefreshKeepsThePlace() async throws {
        func pods(_ ns: String) -> [K8sPod] { (0..<80).map { pod("p-\($0)", ns: ns) } }
        let state = AppState()
        state.allNamespaces = false
        state.selectedNamespace = K8sNamespace(id: "shop", name: "shop", status: "Active")
        state.selectedResourceType = .pods
        state.pods = pods("shop")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: ListMetrics.narrowest, height: 500), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: PodsListView().environment(state).frame(width: ListMetrics.narrowest, height: 500))
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        func settle() async throws {
            for _ in 0..<15 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
        }
        func scroll() throws -> NSScrollView {
            func find(_ view: NSView) -> NSScrollView? {
                if let scroll = view as? NSScrollView, scroll.documentView is NSTableView { return scroll }
                return view.subviews.lazy.compactMap(find).first
            }
            return try XCTUnwrap(find(host))
        }
        try await settle()
        let top = try scroll().contentView.bounds.minY
        try scroll().contentView.scroll(to: NSPoint(x: 0, y: top + 600))
        try await settle()

        state.pods = pods("shop").map { pod($0.name, ns: "shop", restarts: 1) }
        try await settle()
        XCTAssertEqual(try scroll().contentView.bounds.minY, top + 600, accuracy: 1, "a refresh keeps the place")

        state.selectedNamespace = K8sNamespace(id: "bank", name: "bank", status: "Active")
        state.pods = pods("bank")
        try await settle()
        XCTAssertEqual(try scroll().contentView.bounds.minY, top, accuracy: 1, "another namespace opens at the top")
    }

    /// A list that grows longer than the window, and a mouse plugged in while
    /// it is open: names, columns, ages and the filter field above stay in line.
    func testNothingMovesWhenAListGrowsOrTheKindOfBarChanges() async throws {
        defer { ScrollBars.use(nil) }
        let state = AppState(), meter = RowPartMeter()
        state.allNamespaces = false
        state.selectedNamespace = K8sNamespace(id: "shop", name: "shop", status: "Active")
        state.selectedResourceType = .pods
        struct Pane: View {
            var body: some View {
                PodsListView().environment(\.listRowsWidth, ListMetrics.narrowest).frame(width: ListMetrics.narrowest + ListMetrics.scroller, height: 500)
            }
        }
        ScrollBars.use(.overlay)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Pane().environment(state).environment(\.rowPartMeter, meter)
            .frame(width: 400, height: 500, alignment: .leading))
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        var ends: Set<CGFloat> = []
        for style in [NSScroller.Style.overlay, .legacy, .overlay, .legacy] {
            ScrollBars.use(style)
            for count in [1, 80, 1] {
                state.pods = (0..<count).map { pod("p-\($0)", ns: "shop") }
                for _ in 0..<15 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
                let place = "\(count) pods, \(style == .legacy ? "always shown" : "hides")"
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(ScrollBars.free(in: host)), ListMetrics.narrowest, "\(place): the rows end before the bar")
                XCTAssertEqual(ScrollBars.taken(in: host), style == .legacy && count > 1 ? 15 : 0, place)
                XCTAssertEqual(try XCTUnwrap(meter.parts["age"], place).frame.maxX, ListMetrics.narrowest - ListMetrics.edge, accuracy: 0.6, place)
                XCTAssertEqual(try XCTUnwrap(meter.parts["filter"], place).frame.maxX, ListMetrics.narrowest - ListMetrics.edge, accuracy: 0.6, place)
                ends.insert(try XCTUnwrap(meter.parts["status"], place).frame.minX.rounded())
            }
        }
        XCTAssertEqual(ends.count, 1, "columns at \(ends)")
    }

    // MARK: Widths

    func testTheListTakesItsShareOfTheWindow() async {
        await ScrollBars.each { _ in
        let bar = ListMetrics.scroller
        XCTAssertEqual(bar, NSScroller.preferredScrollerStyle == .legacy ? 15 : 0)
        for (window, sidebar, width) in [(860, 56, 364), (1100, 216, 364), (1100, 56, 418), (1500, 216, 514),
                                         (1600, 216, 520), (2560, 216, 520)] as [(CGFloat, CGFloat, CGFloat)] {
            XCTAssertEqual(ListMetrics.listWidth(window: window, sidebar: sidebar), width + bar, "\(window)")
        }
        }
    }

    func testEveryColumnFitsTheNarrowestList() {
        let room = ListMetrics.narrowest - ListMetrics.textStart - ListMetrics.edge
        for columns in [ListMetrics.pods, ListMetrics.deployments, ListMetrics.cronJobs, ListMetrics.services, ListMetrics.ingresses] {
            XCTAssertLessThanOrEqual(columns, room)
        }
    }

    // MARK: Words

    func testNumbersTakeTheirFormAfterRounding() {
        for (millis, row, text) in [(0, "0m", "0m"), (999, "999m", "999m"), (1000, "1.0", "1.0 cores"), (1912, "1.9", "1.9 cores"),
                                    (9949, "9.9", "9.9 cores"), (9950, "10", "10 cores"), (9960, "10", "10 cores"),
                                    (10_000, "10", "10 cores"), (128_000, "128", "128 cores")] {
            XCTAssertEqual(PodMetrics.cpuRowText(millis), row)
            XCTAssertEqual(PodMetrics.cpuText(millis), text)
        }
        let mi = 1024, gi = 1024 * 1024
        for (ki, text) in [(0, "0Ki"), (604, "604Ki"), (999, "999Ki"), (1000, "1Mi"), (1023, "1Mi"), (999 * mi, "999Mi"),
                           (1000 * mi, "1.0Gi"), (1023 * mi, "1.0Gi"), (1024 * mi, "1.0Gi"), (Int(9.94 * Double(gi)), "9.9Gi"),
                           (Int(9.95 * Double(gi)) + 1, "10Gi"), (10 * gi, "10Gi"), (Int(15.5 * Double(gi)), "16Gi"),
                           (999 * gi, "999Gi"), (1000 * gi, "1.0Ti"), (1024 * gi, "1.0Ti"), (12 * 1024 * gi, "12Ti")] {
            XCTAssertEqual(PodMetrics.memoryText(ki), text, "\(ki)")
            XCTAssertLessThanOrEqual(PodMetrics.memoryText(ki).count, 5)
        }
    }

    func testTheHoverTextKeepsTheExactNumber() {
        XCTAssertEqual(PodMetrics.cpuExactText(245), "245m")
        XCTAssertEqual(PodMetrics.cpuExactText(1250), "1.25 cores")
        XCTAssertEqual(PodMetrics.cpuExactText(128_004), "128.004 cores")
        XCTAssertEqual(PodMetrics.cpuExactText(10_000), "10 cores")
        XCTAssertEqual(PodMetrics.memoryExactText(604), "604Ki")
        XCTAssertEqual(PodMetrics.memoryExactText(1536), "1.5Mi")
        XCTAssertEqual(PodMetrics.memoryExactText(Int(15.47 * 1024 * 1024)), "15.47Gi")
        XCTAssertEqual(PodMetrics.memoryExactText(100 * 1024 * 1024), "100Gi")
    }

    func testTheShareIsSaidInWords() {
        let usage = PodMetrics(name: "", containers: [.init(name: "c", cpu: "122m", memory: "512Mi")])
        let pod = pod("a", ns: "b")
        XCTAssertEqual(usage.cpuShare(of: pod), "122% of request")
        XCTAssertEqual(usage.memoryShare(of: pod), "50% of limit")
        XCTAssertNil(usage.cpuShare(of: self.pod("a", ns: "b", total: 0)))
    }
}

private extension ResourceType {
    var starKind: Favourites.Kind? {
        switch self {
        case .pods: nil
        case .deployments: .deployment
        case .cronjobs: .cronjob
        case .services: .service
        case .ingresses: .ingress
        case .secrets: .secret
        case .configmaps: .configmap
        }
    }
}
