import SwiftUI
import XCTest
@testable import K8Secret

/// Pages and panels that stand by themselves, measured in a window.
@MainActor
final class PanelTests: XCTestCase {
    static let longCluster = "arn:aws:eks:eu-west-1:000000000000:cluster/checkout-production-eu-west-1"

    /// What scrolled in the last measured view had this much width beside the bar; nil when nothing scrolled.
    private var beside: CGFloat?

    private func measure(_ view: some View, _ state: AppState, _ size: CGSize, until part: String) async throws -> [String: RowPartMeter.Reading] {
        let meter = RowPartMeter()
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(state).environment(\.rowPartMeter, meter)
            .frame(width: size.width, height: size.height))
        defer { window.contentView = nil; window.close() }
        for _ in 0..<60 where !meter.parts.keys.contains(where: { $0.hasPrefix(part) }) {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(120))
        beside = ScrollBars.free(in: window.contentView)
        return meter.parts
    }

    static let sizes = [CGSize(width: 660, height: 520), .init(width: 1100, height: 720), .init(width: 1500, height: 900)]

    // MARK: - Can't reach the cluster

    func testTheErrorPageKeepsRetryInSightAndOneWidth() async throws {
        try await ScrollBars.each { bar in
            for size in Self.sizes {
                for (count, message) in [(1, "HTTP 401: Unauthorized"), (12, String(repeating: "exec: aws failed with a long reason. ", count: 30))] {
                    let state = AppState()
                    state.context = "prod-eu"
                    state.availableContexts = [Self.longCluster] + (1..<count).map { "\(Self.longCluster)-\($0)" }
                    let place = "\(size), \(count) clusters, \(bar)"
                    let parts = try await measure(DisconnectedView(message: message), state, size, until: "retry")
                    let retry = try XCTUnwrap(parts["retry"], place).frame
                    XCTAssertGreaterThanOrEqual(retry.minY, 24, place)
                    XCTAssertLessThanOrEqual(retry.maxY, size.height - 23.4, "\(place): Retry is whole")
                    let boxes = parts.filter { $0.key.hasPrefix("box ") }
                    XCTAssertEqual(boxes.count, 3, place)
                    for (box, r) in boxes {
                        XCTAssertEqual(r.frame.width, DisconnectedView.width, accuracy: 0.6, "\(place): \(box)")
                        XCTAssertEqual(r.frame.midX, size.width / 2, accuracy: 0.6, "\(place): \(box)")
                    }
                    let icon = try XCTUnwrap(parts["icon"], place).frame
                    XCTAssertGreaterThanOrEqual(icon.minY, 23.4, "\(place): the icon is whole")
                    if size.height > 800, count == 1 {
                        XCTAssertEqual((icon.minY + retry.maxY) / 2, size.height / 2, accuracy: 6, "\(place): centred")
                    }
                }
            }
        }
    }

    // MARK: - Ports and port-forward

    private static let states: [(String, PortForward.Status?)] =
        [("none", nil), ("starting", .starting), ("active", .active), ("reconnecting", .reconnecting), ("failed", .failed)]
    private static let failure = "error: unable to forward port because pod is not running. Current status=Pending; the connection to the server 127.0.0.1:18621 was refused"

    private func forward(_ status: PortForward.Status?, port: Int, path: String = "") -> PortForward? {
        status.map {
            var f = PortForward(context: "c", namespace: "n", target: "svc/s", displayName: "s", remotePort: port, localPort: 54321)
            f.status = $0
            f.path = path
            if $0 == .failed { f.error = Self.failure }
            return f
        }
    }

    func testEveryPortCardHasOneFormInEveryState() async throws {
        for word in ["65535", "http-metrics-ex"] {
        for pane: CGFloat in [360, 420, 509, 510, 541, 560, 900] {
            let ports = Self.states.indices.map { i in
                ServicePort(name: i == 1 ? "" : "http-metrics-ex", protocol_: i == 2 ? "SCTP" : "TCP", port: 31000 + i,
                            targetPort: i == 2 ? word : "65535", nodePort: i == 3 ? nil : 32767)
            }
            let width = pane - 48, two = ServicePortCard.takesTwoLines(ports, pane: pane), box = ServicePortCard.targetBox(ports)
            XCTAssertEqual(box > ServicePortCard.box, word != "65535", "only a word makes the box grow")
            if word == "65535" { XCTAssertEqual(two, pane < ServicePortCard.oneLineFrom) }
            let cards = VStack(spacing: 8) {
                ForEach(Array(Self.states.enumerated()), id: \.offset) { i, state in
                    ServicePortCard(port: ports[i], forward: self.forward(state.1, port: ports[i].port), twoLines: two, targetBox: box,
                                    nodePorts: true, start: {}, open: {})
                }
            }
            let parts = try await measure(cards, AppState(), CGSize(width: width, height: 700), until: "port card")
            func x(_ part: String, _ i: Int) throws -> CGRect { try XCTUnwrap(parts["\(part) \(31000 + i)"], "\(pane): \(part) \(i)").frame }
            for i in Self.states.indices {
                let place = "\(word), pane \(pane), \(Self.states[i].0)"
                XCTAssertEqual(try x("port card", i).width, width, accuracy: 0.6, place)
                XCTAssertEqual(try x("port card", i).height, try x("port card", 0).height, accuracy: 0.6, "\(place): one form")
                for part in ["port Port", "port Target", "port state", "port transport"] + (i == 3 ? [] : ["port Node"]) {
                    let r = try XCTUnwrap(parts["\(part) \(31000 + i)"])
                    XCTAssertGreaterThanOrEqual(r.frame.width, r.whole.width - 0.6, "\(place): \(part) is cut")
                    XCTAssertGreaterThanOrEqual(r.frame.height, r.whole.height - 0.6, "\(place): \(part)")
                    XCTAssertGreaterThanOrEqual(r.frame.minX, 9.4, "\(place): \(part)")
                    XCTAssertLessThanOrEqual(r.frame.maxX, width - 9.4, "\(place): \(part)")
                }
                XCTAssertEqual(try x("port Port", i).midX, try x("port Port", 0).midX, accuracy: 0.6, "\(place): numbers at one place")
                XCTAssertEqual(try x("port Target", i).midX, try x("port Target", 0).midX, accuracy: 0.6, "\(place): targets at one place")
                if !two, i != 1 { XCTAssertGreaterThanOrEqual(try x("port Port", i).minX - 10, 60, "\(place): room for the name") }
                XCTAssertEqual(try x("port transport", i).maxX, width - 10, accuracy: 0.6, place)
                XCTAssertLessThanOrEqual(try x("port state", i).maxX, try x("port transport", i).minX, place)
                if !two { XCTAssertLessThanOrEqual(try x(i == 3 ? "port Target" : "port Node", i).maxX, try x("port state", i).minX, place) }
                let shown = try x("port state", i), number = try x("port Port", i)
                XCTAssertEqual(shown.midY > number.maxY || shown.midY < number.minY, two, "\(place): lines")
            }
        }
        }
    }

    func testTheForwardLineCutsOnlyThePath() async throws {
        for pane: CGFloat in [364, 420, 480, 604, 900] {
            let width = pane - 48
            for (what, status) in Self.states {
                for path in ["", "/admin", "/admin/queues/customer-notifications/production/europe/overview?tab=all"] {
                    let line = ServiceForwardLine(forward: forward(status, port: 80, path: path), start: {}, stop: {}, open: {},
                                                  pathField: PortForwardPathField(context: "none", namespace: "n", target: "svc/none", remotePort: 80))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    let place = "pane \(pane), \(what), \(path.count)"
                    let parts = try await measure(line, AppState(), CGSize(width: width, height: 300), until: "forward field")
                    let field = try XCTUnwrap(parts["forward field"], place).frame
                    XCTAssertGreaterThanOrEqual(field.width, 119.4, place)
                    XCTAssertEqual(field.maxX, width, accuracy: 0.6, "\(place): the field takes the rest")
                    for part in ["forward button", "forward host"] {
                        guard let r = parts[part] else { continue }
                        XCTAssertGreaterThanOrEqual(r.frame.width, r.whole.width - 0.6, "\(place): \(part) is cut")
                        XCTAssertLessThan(r.frame.height, 29, "\(place): \(part)")
                    }
                    XCTAssertEqual(parts["forward host"] != nil, status == .active, place)
                    if let cut = parts["forward path"] { XCTAssertLessThan(cut.frame.height, 16, place); XCTAssertLessThanOrEqual(cut.frame.maxX, width, place) }
                    if status == .failed {
                        let error = try XCTUnwrap(parts["forward error"], place)
                        XCTAssertGreaterThanOrEqual(error.frame.minY, field.maxY, "\(place): on its own line")
                        if error.whole.width > width { XCTAssertGreaterThan(error.frame.height, error.whole.height * 1.8, "\(place): not cut") }
                    }
                }
            }
        }
    }

    func testTheSidebarKeepsTheLocalPortWhole() async throws {
        for (what, status) in Self.states.dropFirst() {
            var f = PortForward(context: "c", namespace: "n", target: "svc/s", displayName: "checkout-session-reconciliation", remotePort: 31000, localPort: 54321)
            f.status = try XCTUnwrap(status)
            let parts = try await measure(PortForwardChip(forward: f), AppState(), CGSize(width: 188, height: 40), until: "chip port")
            let port = try XCTUnwrap(parts["chip port"])
            XCTAssertGreaterThanOrEqual(port.frame.width, port.whole.width - 0.6, what)
            XCTAssertGreaterThan(try XCTUnwrap(parts["chip name"]).frame.width, 60, what)
        }
    }

    // MARK: Part 9: Settings, Welcome and the tour

    func testTitleAndButtonsOfAPanelStayInSightInEveryWindow() async throws {
        try await ScrollBars.each { bar in
            let contexts = (0..<6).map { "arn:aws:eks:eu-west-1:000000000000:cluster/checkout-production-eu-west-\($0)" }
            for height: CGFloat in [520, 600, 720, 900] {
                // What is left below the toolbar.
                let space = CGSize(width: 660, height: height - 52)
                let state = AppState()
                state.context = contexts[0]
                let settings = try await measure(SettingsView().padding(Theme.panelMargin).frame(width: space.width, height: space.height),
                                                 state, space, until: "settings button")
                if height == 520 { XCTAssertNotNil(beside, "Settings scrolls in the small window") }
                XCTAssertGreaterThanOrEqual(beside ?? 460, 460 - 2 * 26, "\(height), \(bar): Settings ends before the bar")
                let welcome = try await measure(FirstRunView(contexts: contexts, onPick: { _ in }, onSkip: {})
                    .padding(Theme.panelMargin).frame(width: space.width, height: space.height), state, space, until: "welcome button")
                for (parts, title, button) in [(settings, "settings title", "settings button"), (welcome, "welcome title", "welcome button")] {
                    let t = try XCTUnwrap(parts[title]), b = try XCTUnwrap(parts[button])
                    XCTAssertGreaterThanOrEqual(t.frame.minY, Theme.panelMargin + 20, "\(height): \(title)")
                    XCTAssertLessThanOrEqual(b.frame.maxY, space.height - Theme.panelMargin - 20, "\(height): \(button)")
                    XCTAssertGreaterThan(b.frame.minY, t.frame.maxY + 100, "\(height): room between them")
                    for r in [t, b] { XCTAssertGreaterThanOrEqual(r.frame.width, r.whole.width - 0.6, "\(height)") }
                }
                // What scrolls between them is as wide with a bar as without one.
                XCTAssertEqual(try XCTUnwrap(settings["settings middle"]).frame.width, 460 - 2 * 26, accuracy: 0.6, "\(height), \(bar)")
                XCTAssertEqual(try XCTUnwrap(settings["settings middle"]).frame.maxX, try XCTUnwrap(settings["settings button"]).frame.maxX, accuracy: 0.6, "\(height), \(bar)")
                let promise = try XCTUnwrap(welcome["welcome promise"])
                XCTAssertGreaterThan(promise.frame.height, promise.whole.height * 1.5, "\(height): the sentence wraps, it is not cut")
            }
        }
    }

    /// The height a text needs at a width when nothing of it is left out.
    private func height(_ text: String, _ font: Font, width: CGFloat) -> CGFloat {
        NSHostingController(rootView: Text(verbatim: ResourceNameText.wrappable(text)).font(font)
            .lineLimit(nil).fixedSize(horizontal: false, vertical: true)).sizeThatFits(in: CGSize(width: width, height: 10_000)).height
    }

    /// Two production clusters read the same when both names were cut in the
    /// middle, and someone could open the wrong one.
    func testClustersThatDifferOnlyInTheMiddleOrAtTheEndAreShownWhole() async throws {
        let arn = "arn:aws:eks:eu-west-1:000000000000:cluster/"
        let long = [arn + "checkout-production-eu-west-1", arn + "payments-production-eu-west-1",   // only the middle
                    arn + "checkout-production-eu-west-2",                                          // only the last letter
                    "gke_made-up-project_europe-west4-a_customer-notifications-and-reconciliation-staging-blue-green"]
        try await ScrollBars.each { bar in
        for size in Self.sizes {
            let state = AppState()
            state.context = long[0]
            state.availableContexts = long + ["lab"]
            let space = CGSize(width: size.width, height: size.height - 52)
            let welcome = try await measure(FirstRunView(contexts: long + ["lab"], onPick: { _ in }, onSkip: {})
                .padding(Theme.panelMargin).frame(width: space.width, height: space.height), state, space, until: "cluster lab")
            let list = try await measure(ClusterSwitcherPanel(), state, space, until: "cluster lab")
            let error = try await measure(DisconnectedView(message: "HTTP 401: Unauthorized"), state, space, until: "cluster lab")
            XCTAssertLessThanOrEqual(try XCTUnwrap(error["retry"]).frame.maxY, space.height - 23.4, "\(size): Retry stays in sight")
            // The window "Open a Cluster" and the jump list, which leaves out the current cluster.
            let cards = try await measure(VStack { ForEach(long + ["lab"], id: \.self) { name in
                ContextCardRow(card: .init(id: name, server: "127.0.0.1:1", tint: .ocean), isCurrent: name == long[0]) {}
            } }, state, CGSize(width: 424, height: 700), until: "cluster lab")
            var jump: [String: RowPartMeter.Reading] = [:]
            for name in long.dropFirst() + ["lab"] {
                let one = AppState()
                one.context = long[0]
                one.availableContexts = [long[0], name]
                jump.merge(try await measure(CommandPaletteView(), one, space, until: "cluster \(name)")) { a, _ in a }
            }
            let places: [([String: RowPartMeter.Reading], Font, String)] = [
                (welcome, .system(size: 14.5, weight: .semibold), "Welcome"), (list, .system(size: 13.5), "list"),
                (error, .system(size: 13, weight: .medium, design: .monospaced), "error page"),
                (cards, .system(size: 14.5, weight: .semibold), "Open a Cluster"), (jump, .body, "jump list"),
            ]
            for (parts, font, place) in places {
                let one = try XCTUnwrap(parts["cluster lab"], "\(place) \(size)").frame.height
                XCTAssertLessThan(one, 20, "\(place): a short name has one line")
                for name in place == "jump list" ? Array(long.dropFirst()) : long {
                    let f = try XCTUnwrap(parts["cluster \(name)"], "\(place) \(size): \(name)").frame
                    let shown = place == "jump list" ? "Switch cluster → \(name)" : name
                    let bold = place == "list" && name == state.context
                    XCTAssertGreaterThan(f.height, one * 1.8, "\(place) \(size): \(name) goes on below")
                    XCTAssertGreaterThanOrEqual(f.height, height(shown, bold ? font.weight(.semibold) : font, width: f.width) - 1,
                                                "\(place) \(size), \(bar): \(name) is whole")
                }
            }
        }
        }
    }

    /// A name that is cut somewhere is whole on hover, in every list, every
    /// detail header and the list of clusters.
    func testTheHoverTextsHoldTheWholeName() async throws {
        let name = "customer-notifications-and-order-reconciliation-worker-production-7c9d8b6f54-xk2vq"
        let space = "a-namespace-with-a-long-name-for-a-whole-team"
        let state = AppState()
        state.context = name
        state.availableContexts = [name]
        let views: [(String, AnyView)] = [
            ("list row", AnyView(KeyCountRow(name: name, namespace: space, keys: 1, age: "1d"))),
            ("detail header", AnyView(Text(verbatim: name).detailName(name))),
            ("clusters", AnyView(ClusterSwitcherPanel())),
            ("welcome", AnyView(FirstRunView(contexts: [name], onPick: { _ in }, onSkip: {}))),
        ]
        for (place, view) in views {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 660, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let meter = RowPartMeter()
            window.contentView = NSHostingView(rootView: view.frame(width: 660, height: 500).tooltipHost()
                .environment(state).environment(\.rowPartMeter, meter))
            defer { window.contentView = nil; window.close() }
            for _ in 0..<50 where !meter.tips.contains(name) {
                window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertTrue(meter.tips.contains(name), "\(place): \(meter.tips)")
        }
    }

    /// The fade once covered the always-shown bar beside Settings. It must be
    /// drawn there, and the mouse wheel must move the content under it.
    func testAPanelThatScrollsShowsItsBarAndFollowsTheWheel() async throws {
        for style in ScrollBars.both {
            ScrollBars.use(style)
            defer { ScrollBars.use(nil) }
            let size = CGSize(width: 100, height: 200), wide: CGFloat = 60
            let host = NSHostingView(rootView: FadingScroll { Color.white.frame(width: wide, height: 900) }.frame(width: wide, height: 200)
                .frame(width: size.width, height: size.height, alignment: .leading).background(Color.black))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            defer { window.contentView = nil; window.close() }
            func settle() async throws { for _ in 0..<10 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) } }
            try await settle()
            func find(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(find).first }
            let scroll = try XCTUnwrap(find(host))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / size.width
            // At the top, where the knob is: the bar has no track (`TracklessScrollBar`).
            let beside = (0..<Int(ListMetrics.scroller)).map { rep.colorAt(x: Int((wide + CGFloat($0) + 0.5) * scale), y: Int(20 * scale))?.usingColorSpace(.sRGB)?.redComponent ?? -1 }
            if style == .legacy {
                XCTAssertEqual(beside.count, 15)
                XCTAssertGreaterThan(beside.max() ?? 0, 0.1, "the bar is drawn beside the content: \(beside)")
            }
            XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 0.6)
            let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -120, wheel2: 0, wheel3: 0))
            scroll.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: wheel)))
            try await settle()
            XCTAssertGreaterThan(scroll.contentView.bounds.minY, 50, "\(style.rawValue): the wheel scrolls")
        }
    }

    /// In the small window Settings scrolls: the part that shows fades while
    /// there is more below, and not at the end.
    func testAPanelThatScrollsFadesOnlyWhileThereIsMore() throws {
        XCTAssertTrue(FadingScroll<Text>.hasMore(40))
        for end in [-20, 0, 0.5] as [CGFloat] { XCTAssertFalse(FadingScroll<Text>.hasMore(end)) }
        /// Brightness of the last rows of a white column, at the start and at the end.
        func edge(content: CGFloat, scrolled: Bool) throws -> (above: CGFloat, last: CGFloat) {
            let size = CGSize(width: 60, height: 200)
            let host = NSHostingView(rootView: FadingScroll { Color.white.frame(width: 60, height: content) }.frame(width: 60, height: 200).background(Color.black))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.contentView = nil; window.close() }
            func settle() { for _ in 0..<10 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
            settle()
            if scrolled {
                func find(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(find).first }
                let scroll = try XCTUnwrap(find(host))
                scroll.contentView.scroll(to: CGPoint(x: 0, y: content - size.height)); scroll.reflectScrolledClipView(scroll.contentView)
                settle()
            }
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            func at(_ y: CGFloat) -> CGFloat { rep.colorAt(x: rep.pixelsWide / 2, y: Int(y / 200 * CGFloat(rep.pixelsHigh)))?.usingColorSpace(.sRGB)?.redComponent ?? -1 }
            return (at(150), at(197))
        }
        let start = try edge(content: 500, scrolled: false)
        XCTAssertGreaterThan(start.above, 0.95)
        XCTAssertLessThan(start.last, 0.5, "more below: it fades")
        XCTAssertGreaterThan(try edge(content: 500, scrolled: true).last, 0.95, "at the end nothing fades")
    }

    func testEveryTourCardIsBelowTheToolbarAndInsideTheWindow() {
        let spots: [CGRect?] = [nil, CGRect(x: 0, y: 52, width: 56, height: 436), CGRect(x: 150, y: 10, width: 200, height: 32),
                                CGRect(x: 550, y: 10, width: 60, height: 32), CGRect(x: 0, y: 330, width: 220, height: 44),
                                CGRect(x: 10, y: 48, width: 640, height: 460), CGRect(x: 100, y: 48, width: 316, height: 400)]
        for window in [CGSize(width: 660, height: 520), CGSize(width: 1100, height: 720), CGSize(width: 1500, height: 900)] {
            for height: CGFloat in [150, 170, 230] {
                for spot in spots {
                    let o = GuidedTourView.cardOrigin(beside: spot, window: window, height: height), place = "\(window), \(String(describing: spot))"
                    XCTAssertGreaterThanOrEqual(o.y, 60, place)
                    XCTAssertGreaterThanOrEqual(o.x, 12, place)
                    XCTAssertLessThanOrEqual(o.x + GuidedTourView.cardWidth, window.width - 12, place)
                    XCTAssertLessThanOrEqual(o.y + height, window.height - 12, place)
                }
            }
        }
    }

    // MARK: Part 10: the rows of a secret

    func testTheRowsOfASecretKeepTheirColumns() async throws {
        let long = "PAYMENT_PROVIDER_LIVE_WEBHOOK_SIGNING_SECRET_EUROPE_NORTH"
        let rows = [DisplayKV(id: "a", key: "A", value: "x", status: .none), DisplayKV(id: "b", key: long, value: "x", status: .modified),
                    DisplayKV(id: "c", key: "C", value: "", status: .added), DisplayKV(id: "d", key: "D", value: "x", status: .deleted),
                    DisplayKV(id: "e", key: "E", value: "x", status: .none, isBinary: true)]
        for width: CGFloat in [312, 360, 432, 560, 900, 1200] {
            let parts = try await measure(VStack(spacing: 0) { ForEach(rows) { KVRow(kv: $0) } }, AppState(),
                                          CGSize(width: width, height: 400), until: "key E")
            func at(_ part: String) throws -> CGRect { try XCTUnwrap(parts[part], "\(width): \(part)").frame }
            for row in rows {
                let key = try at("key \(row.key)")
                XCTAssertEqual(key.minX, 24, accuracy: 0.6, "\(width): \(row.key) starts where the others do")
                XCTAssertLessThan(key.height, 18, "\(width): one line")
                XCTAssertLessThanOrEqual(key.maxX, width * 0.4 + 0.6, "\(width): \(row.key)")
                if !row.isBinary {
                    let dots = try XCTUnwrap(parts["dots \(row.key)"])
                    XCTAssertEqual(dots.frame.minX, width * 0.4 + KVColumns.gap, accuracy: 0.6, "\(width): dots at one line")
                    XCTAssertGreaterThanOrEqual(dots.frame.width, dots.whole.width - 0.6, "\(width): dots of \(row.key)")
                    let first = try at(row.status == .none ? "Reveal value \(row.key)" : "Undo \(row.status == .deleted ? "delete" : "change") \(row.key)")
                    XCTAssertLessThanOrEqual(dots.frame.maxX, first.minX, "\(width): \(row.key)")
                    XCTAssertEqual(try at("Reveal value \(row.key)").maxX, width - 84, accuracy: 0.6, "\(width): the eye never moves")
                    XCTAssertEqual(try at("Copy value \(row.key)").maxX, width - 56, accuracy: 0.6)
                }
                if row.status != .deleted { XCTAssertEqual(try at("Delete key \(row.key)").maxX, width, accuracy: 0.6) }
            }
        }
    }

    // MARK: Part 11: logs

    func testTheLogWindowsHeaderKeepsOneHeightAndEveryCount() async throws {
        let id = LogStreamID(context: "c", namespace: "n", pod: "p", container: "app")
        let logs = LogStreamState(id: id)
        // The window reads when it is shown, and there is no cluster here.
        logs.windowShown()
        for _ in 0..<200 where logs.error == nil { try await Task.sleep(for: .milliseconds(20)) }
        for i in 0..<1200 { for level in ["ERROR", "WARN", "INFO", "DEBUG", "TRACE"] { logs.appendLine("\(level) line \(i)") } }
        for width: CGFloat in [700, 760, 860, 1000, 1400] {
            let parts = try await measure(LogStreamWindow(logID: id, state: logs), AppState(), CGSize(width: width, height: 400), until: "log search")
            let search = try XCTUnwrap(parts["log search"]).frame
            XCTAssertGreaterThanOrEqual(search.width, 159.4, "\(width)")
            var last = search.maxX, names = 0
            for level in LogStreamState.LogLevel.allCases where level != .other {
                XCTAssertEqual(logs.levelCounts[level], 1200, "\(level)")
                let r = try XCTUnwrap(parts["level \(level.rawValue)"], "\(width): \(level)")
                XCTAssertGreaterThanOrEqual(r.frame.width, r.whole.width - 0.6, "\(width): \(level)")
                XCTAssertLessThan(r.frame.height, 16, "\(width): one line")
                XCTAssertGreaterThan(r.frame.minX, last, "\(width): \(level) beside what stands before it")
                XCTAssertLessThan(r.frame.maxY, 40)
                last = r.frame.maxX
                if r.frame.width > 55 { names += 1 }
            }
            XCTAssertTrue(names == 0 || names == 5, "\(width): all names or none")
            // The names go only when the field's shortest form would not make room for them.
            if width >= 860 { XCTAssertEqual(names, 5, "\(width)") }
            if width == 700 { XCTAssertEqual(names, 0) }
            if width == 1400 { XCTAssertEqual(names, 5); XCTAssertEqual(search.width, 300, accuracy: 0.6) }
            XCTAssertLessThan(last, width - 110, "\(width): room for the buttons")
        }
    }

    func testAWrappedLogLineGoesOnUnderItsText() throws {
        let long = String(repeating: "retrying upstream connection ", count: 30)
        let lines = [LogStreamState.LogLine(id: 7, timestamp: "2026-12-26T14:09:36Z", text: long, level: .error, podName: nil, podColor: nil),
                     LogStreamState.LogLine(id: 12345, timestamp: nil, text: long + "✅ 日本", level: .info, podName: "web-77fd7c9b4-q2m4d", podColor: nil),
                     LogStreamState.LogLine(id: 8, timestamp: nil, text: "", level: .other, podName: nil, podColor: nil)]
        let text = SelectableLogView(lines: lines, search: "", wrapLines: true, follow: .constant(true), jumpToken: 0).buildAttributedString()
        let storage = NSTextStorage(attributedString: text), layout = NSLayoutManager(), box = NSTextContainer(size: CGSize(width: 500, height: 1e6))
        layout.addTextContainer(box); storage.addLayoutManager(layout); layout.ensureLayout(for: box)
        var starts: [CGFloat] = [], heights: Set<CGFloat> = []
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { rect, used, _, _, _ in
            starts.append(used.minX); heights.insert(rect.height)
        }
        XCTAssertGreaterThan(starts.count, 10)
        XCTAssertEqual(heights, [SelectableLogView.lineHeight], "one distance between all lines")
        for (line, lead) in [(lines[0], "   7  14:09:36  "), (lines[1], "12345  [q2m4d]  ")] {
            let at = (text.string as NSString).range(of: lead + "retrying")
            XCTAssertNotEqual(at.location, NSNotFound, lead)
            let first = layout.glyphIndexForCharacter(at: at.location + lead.utf16.count)
            let style = try XCTUnwrap(text.attribute(.paragraphStyle, at: at.location, effectiveRange: nil) as? NSParagraphStyle)
            XCTAssertEqual(layout.location(forGlyphAt: first).x, style.headIndent + box.lineFragmentPadding, accuracy: 1.2, "\(line.id)")
        }
    }

    func testTheControlsOfTheLogsTabKeepToTheEdges() async throws {
        for pane: CGFloat in [360, 408, 480, 620, 1000] {
            let state = AppState()
            state.selectedResourceType = .pods
            state.podDetailTab = .logs
            state.selectedPod = K8sPod(id: "n/p", name: "p", namespace: "n", phase: "Running", readyCount: 2, totalCount: 2, restarts: 0, nodeName: "",
                                       podIP: "", hostIP: "", createdAt: Date(), labels: [:],
                                       containers: ["checkout-payment-reconciliation-worker", "sidecar"].map {
                                           ContainerInfo(name: $0, image: "", ready: true, restarts: 0, state: "running", stateReason: "",
                                                         cpuRequest: "", cpuLimit: "", memRequest: "", memLimit: "")
                                       }, ownerKind: "", ownerName: "")
            let parts = try await measure(PodDetailView(), state, CGSize(width: pane, height: 700), until: "log menu")
            for part in ["log menu checkout-payment-reconciliation-worker", "log menu last 200", "log filter", "log follow", "log live tail", "log copy"] {
                let r = try XCTUnwrap(parts[part], "\(pane): \(part)")
                XCTAssertGreaterThanOrEqual(r.frame.minX, 23.4, "\(pane): \(part)")
                XCTAssertLessThanOrEqual(r.frame.maxX, pane - 23.4, "\(pane): \(part)")
                XCTAssertLessThan(r.frame.height, 34, "\(pane): \(part)")
            }
            XCTAssertEqual(parts["log menu checkout-payment-reconciliation-worker"]?.frame.minX ?? 0, 24, accuracy: 0.6, "\(pane)")
        }
    }

    /// In a small window the tab was empty until it was scrolled by hand.
    func testTheLogsTabOpensAtTheNewestLineAndStaysThere() async throws {
        let lines = (0..<400).map { "2026-12-26T14:09:36Z INFO  request number \($0) completed with a long line that has to wrap somewhere" }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 550, height: 230), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: LogLinesView(lines: lines).frame(maxWidth: .infinity, maxHeight: .infinity))
        defer { window.contentView = nil; window.close() }
        func find(_ view: NSView?) -> NSTextView? {
            (view as? NSTextView) ?? view?.subviews.lazy.compactMap { find($0) }.first
        }
        for size in [CGSize(width: 550, height: 230), CGSize(width: 320, height: 400), CGSize(width: 900, height: 120)] {
            window.setContentSize(size)
            for _ in 0..<10 { window.contentView?.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
            let text = try XCTUnwrap(find(window.contentView)), layout = try XCTUnwrap(text.layoutManager), box = try XCTUnwrap(text.textContainer)
            let glyphs = layout.glyphRange(forBoundingRect: text.visibleRect, in: box)
            let shown = (text.string as NSString).substring(with: layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
            XCTAssertTrue(shown.contains("number 399 completed"), "\(size): \(shown.suffix(80))")
            XCTAssertEqual(text.frame.width, size.width, accuracy: 20, "\(size): the lines wrap inside the pane")
        }
    }

    // MARK: - The other detail panes

    func testTheRolloutBannerCutsOnlyTheName() async throws {
        let long = "checkout-payment-reconciliation-worker-europe-north-canary-blue"
        let reason = "ReplicaSet \"checkout-payment-5d8f\" has timed out progressing after 600 seconds."
        for width in [300, 436, 560, 900] as [CGFloat] {
            for (name, failure, crashing) in [("web", nil, 0), (long, nil, 0), (long, nil, 3), (long, reason, 0)] as [(String, String?, Int)] {
                let state = AppState()
                let banner = RolloutBanner(name: name, ready: 0, total: 1000, failure: failure, crashing: crashing, onDismiss: {})
                let parts = try await measure(banner, state, CGSize(width: width, height: 200), until: "rollout sentence")
                let place = "\(width), \(name), \(failure ?? "\(crashing)")"
                let text = try XCTUnwrap(parts["rollout sentence"], place)
                XCTAssertLessThanOrEqual(text.frame.maxX, width - 14, place)
                // Whole: as much area as the one-line text needs, never one short line.
                XCTAssertGreaterThanOrEqual(text.frame.width * text.frame.height, text.whole.width * 15 * 0.98, place)
                XCTAssertLessThan(try XCTUnwrap(parts["rollout name"], place).frame.height, 18, place)
            }
        }
    }

    func testTheScheduleIsNeverCutAndHasItsOwnRow() async throws {
        for width in [318, 436, 596, 1040] as [CGFloat] {
            for schedule in ["@daily", "15,45 8-18/2 1-7,15-21 * 1-5", (0..<30).map { "\($0 * 2)" }.joined(separator: ",") + " * * * *"] {
                let state = AppState()
                state.selectedCronJob = K8sCronJob(id: "n/c", name: "c", namespace: "n", schedule: schedule, suspended: false, active: 0,
                                                   lastScheduleTime: nil, lastSuccessfulTime: nil, createdAt: Date(), timeZone: nil)
                let parts = try await measure(CronJobDetailView(), state, CGSize(width: width, height: 900), until: "card Age")
                let card = try XCTUnwrap(parts["card Schedule"]).frame
                XCTAssertEqual(card.minX, 24, accuracy: 0.6)
                XCTAssertEqual(card.maxX, width - 24, accuracy: 0.6)
                // About 11.1 for each letter of the fixed-width font at 19.
                let lines = (CGFloat(schedule.count) * 11.1 / (card.width - 36)).rounded(.up)
                XCTAssertGreaterThanOrEqual(card.height, max(78, 45 + lines * 21), "\(width), \(schedule.count) letters")
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(parts["card Last run"]).frame.minY, card.maxY + 9.4)
            }
        }
    }

    func testAnIngressPutsEveryRowIntoThreeColumns() async throws {
        let long = "checkout-payment-reconciliation-worker-europe-north-canary-blue"
        for width in [318, 436, 596, 1040] as [CGFloat] {
            let state = AppState()
            state.selectedIngress = K8sIngress(id: "n/i", name: "i", namespace: "n", className: "nginx", rules: [
                .init(host: "shop.example", path: "/", serviceName: "web", servicePort: 80),
                .init(host: "\(long).shop.example", path: "/a/very/long/path/to/one/thing/that/nobody/reads", serviceName: long, servicePort: 65535),
            ], tlsHosts: [], createdAt: Date())
            let parts = try await measure(IngressDetailView(), state, CGSize(width: width, height: 700), until: "backend 1")
            let columns = PathColumns.widths(width - 48)
            for row in 0...1 {
                let host = try XCTUnwrap(parts["host \(row)"]).frame
                let path = try XCTUnwrap(parts["path \(row)"]).frame
                let service = try XCTUnwrap(parts["backend \(row)"]).frame
                XCTAssertEqual(host.minX, 24, accuracy: 0.6, "\(width)")
                XCTAssertEqual(path.minX, 24 + columns[0] + PathColumns.gap, accuracy: 0.6, "\(width)")
                XCTAssertEqual(service.maxX, width - 24, accuracy: 0.6, "\(width)")
                XCTAssertLessThanOrEqual(host.width, columns[0] + 0.6)
                XCTAssertLessThanOrEqual(path.width, columns[1] + 0.6)
                XCTAssertLessThanOrEqual(service.width, columns[2] + 0.6)
                XCTAssertLessThan(max(host.height, path.height, service.height), 24, "\(width): one line")
            }
        }
    }

    func testAnEventsMessageIsWholeAndNothingStandsAboveTheHeading() async throws {
        let message = String(repeating: "Readiness probe failed: context deadline exceeded. ", count: 12)
        let state = AppState()
        state.events = [K8sEvent(id: "e", type: "Warning", reason: "Unhealthy", message: message, count: 42, firstSeen: nil, lastSeen: Date(), source: "kubelet")]
        let parts = try await measure(EventsSectionView(), state, CGSize(width: 430, height: 900), until: "event message")
        let text = try XCTUnwrap(parts["event message"])
        XCTAssertGreaterThanOrEqual(text.frame.width * text.frame.height, text.whole.width * 13 * 0.98)
    }

    func testNothingSelectedStandsInTheMiddle() async throws {
        for size in [CGSize(width: 436, height: 600), .init(width: 900, height: 800)] {
            for type in ResourceType.allCases {
                let parts = try await measure(NothingSelected(type: type), AppState(), size, until: "nothing selected")
                let block = try XCTUnwrap(parts["nothing selected"]).frame
                XCTAssertEqual(block.midX, size.width / 2, accuracy: 1, "\(type)")
                XCTAssertEqual(block.midY, size.height / 2, accuracy: 1, "\(type)")
                XCTAssertLessThan(block.height, 200)
            }
        }
    }

    // MARK: - Widths SwiftUI may offer

    /// A layout that answers with an infinite or impossible size stops the app.
    func testNoLayoutOfOursAnswersWithAnImpossibleSize() {
        func sizes<L: Layout>(_ layout: L, _ name: String, parts: Int = 3) {
            let view = NSHostingView(rootView: layout { ForEach(0..<parts, id: \.self) { Text("part \($0)") } })
            for width in [0, 1, 40, 5000, 1e9, CGFloat.greatestFiniteMagnitude] as [CGFloat] {
                view.frame = CGRect(x: 0, y: 0, width: min(width, 20000), height: 100)
                view.layoutSubtreeIfNeeded()
            }
            let fit = view.fittingSize
            XCTAssertTrue(fit.width.isFinite && fit.height.isFinite && fit.width >= 0 && fit.width < 5000, "\(name): \(fit)")
            XCTAssertGreaterThan(fit.height, 0, "\(name) measured nothing")
        }
        sizes(FlowLayout(), "FlowLayout")
        sizes(FlowLine(), "FlowLine")
        sizes(KVColumns(), "KVColumns")
        sizes(PathColumns(), "PathColumns")
        sizes(StatGrid(), "StatGrid")
        sizes(LogHeaderLayout(), "LogHeaderLayout")
        sizes(NameAndSentence(), "NameAndSentence", parts: 2)
        sizes(NameAndButtons(), "NameAndButtons", parts: 2)
        sizes(NameAndButtons(hasButtons: false), "NameAndButtons without buttons", parts: 2)
        XCTAssertEqual([800, 500, 300, 0, .nan, -5, .infinity].map { LogHeaderLayout.lines(width: $0, pickers: 200, actions: 260) }, [1, 2, 3, 3, 3, 3, 1])
        // More ready than wanted, while a deployment scales down, or nonsense.
        for (ready, total, share) in [(5, 3, 1), (0, 0, 0), (3, 0, 0), (-1, 3, 0), (1, 2, 0.5), (3, -2, 0)] as [(Int, Int, Double)] {
            XCTAssertEqual(RolloutBanner.fraction(ready: ready, total: total), share)
        }
        for width in [-100, 0, 1, .nan, .infinity] as [CGFloat] {
            XCTAssertTrue(PathColumns.widths(width).allSatisfy { $0.isFinite && $0 >= 0 }, "\(width)")
        }
    }

    // MARK: - Small windows

    func testEverySmallWindowFitsAndKeepsItsButtons() async throws {
        let long = "checkout-payment-reconciliation-worker-europe-north-canary-blue"
        let pairs = (0..<40).map { ("KEY_NUMBER_\($0)", "value") }
        for height in [520, 668, 848] as [CGFloat] {
            let sheets: [(String, AnyView)] = [
                ("import", AnyView(BulkImportSheet())),
                ("export", AnyView(EnvExportSheet(title: long, pairs: pairs, covered: true, stagedNote: "includes 2 staged changes not yet saved",
                                                  leftOut: ["keystore.p12", "truststore.jks"]))),
                ("feedback", AnyView(FeedbackSheet())),
                ("add key", AnyView(AddKeySheet { _, _ in })),
                ("edit value", AnyView(EditSheet(key: long.uppercased(), initialValue: "x", isNew: false) { _ in })),
            ]
            for (name, sheet) in sheets {
                // As a sheet does it: the window takes the size its content asks for.
                let meter = RowPartMeter()
                let host = NSHostingView(rootView: sheet.environment(AppState()).environment(\.rowPartMeter, meter).environment(\.windowHeight, height))
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                defer { window.contentView = nil; window.close() }
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(150))
                let place = "\(name), window \(height)"
                XCTAssertLessThanOrEqual(host.fittingSize.height, height - 40 + 0.5, place)
                XCTAssertLessThanOrEqual(host.fittingSize.width, 612, place)
                let title = try XCTUnwrap(meter.parts["sheet title"], place).frame
                XCTAssertGreaterThanOrEqual(title.minY, 19.5, place)
                XCTAssertLessThan(title.height, 22, "\(place): one line")
                if let buttons = meter.parts["sheet buttons"]?.frame {
                    XCTAssertLessThanOrEqual(buttons.maxY, host.fittingSize.height - 19.5, "\(place): buttons inside")
                }
                if name == "import" {
                    let hint = try XCTUnwrap(meter.parts["mode hint"]).frame
                    XCTAssertLessThan(hint.height, 18, "\(place): the hint has one line")
                }
            }
        }
    }

    // MARK: - Start screens

    func testTheStartScreenKeepsALongClusterOnOneLineInsideTheWindow() async throws {
        for size in Self.sizes {
            for context in ["", "lab", Self.longCluster + "-with-a-tail-that-never-ends-in-any-window-of-this-size-at-all"] {
                let parts = try await measure(BootView(context: context, phase: 1), AppState(), size, until: "reaching")
                let line = try XCTUnwrap(parts["reaching"]).frame
                XCTAssertGreaterThanOrEqual(line.minX, 23.4, "\(size) \(context)")
                XCTAssertLessThanOrEqual(line.maxX, size.width - 23.4, "\(size) \(context)")
                XCTAssertLessThan(line.height, 40, "\(size) \(context): one line")
            }
        }
    }

    func testWhatsNewSaysHowLongTheTourTakesOnOneLine() async throws {
        let parts = try await measure(WhatsNewView { _ in }, AppState(), CGSize(width: 660, height: 572), until: "tour length")
        let text = try XCTUnwrap(parts["tour length"])
        XCTAssertLessThan(text.frame.height, 18)
        XCTAssertEqual(text.frame.width, text.whole.width, accuracy: 0.6)
    }

    func testEveryClusterCardOfOneLineHasOneHeight() async throws {
        var heights: Set<CGFloat> = []
        for (name, server, current) in [("lab", "127.0.0.1:1", false), ("prod-eu", "ABCDEF0123456789.gr7.eu-west-1.eks.example", true), ("bare", "", false)] {
            let row = ContextCardRow(card: .init(id: name, server: server, tint: .ocean), isCurrent: current) {}
            let parts = try await measure(row, AppState(), CGSize(width: 424, height: 120), until: "card ")
            heights.insert(try XCTUnwrap(parts["card \(name)"]).frame.height.rounded())
            let label = try XCTUnwrap(parts["cluster \(name)"]).frame
            XCTAssertLessThan(label.height, 20, name)
            XCTAssertLessThanOrEqual(label.maxX, 424 - 14, name)
        }
        XCTAssertEqual(heights.count, 1, "\(heights)")
    }
}
