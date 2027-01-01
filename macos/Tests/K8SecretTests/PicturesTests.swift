import SwiftUI
import XCTest
@testable import K8Secret

/// Draws the whole window in the states people meet, with an invented cluster,
/// into the folder LANTERNHEX_PICTURES. Does nothing without it. CI keeps them.
@MainActor
final class PicturesTests: FakeClusterTestCase {
    private var folder: URL!
    private var saved: [String: Any?] = [:]

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["LANTERNHEX_PICTURES"] else { throw XCTSkip("no folder for pictures") }
        try super.setUpWithError()
        // XCTest calls this on the main thread, but its signature doesn't say so.
        try MainActor.assumeIsolated {
            folder = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (key, value) in [(Welcome.firstRunKey, true as Any), (Welcome.seenVersionKey, AppConstants.version), (Welcome.tourVersionKey, AppConstants.version)] {
                saved[key] = UserDefaults.standard.object(forKey: key)
                UserDefaults.standard.set(value, forKey: key)
            }
            LaunchCeremony.played = true
        }
    }

    override func tearDownWithError() throws {
        let drew = MainActor.assumeIsolated {
            for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
            return folder != nil
        }
        if drew { try super.tearDownWithError() }
    }

    private final class Stage {
        let state: AppState, window: NSWindow, meter: RowPartMeter
        init(state: AppState, window: NSWindow, meter: RowPartMeter) { self.state = state; self.window = window; self.meter = meter }
    }

    private func stage(_ width: CGFloat, _ height: CGFloat, dark: Bool, context: String = "lab", _ state: AppState? = nil, showing root: AnyView? = nil) -> Stage {
        let state = state ?? AppState(initialContext: context), meter = RowPartMeter()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // As Settings does it: for the whole app, not for one window.
        NSApplication.shared.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.appearance = NSApplication.shared.appearance
        let host = NSHostingController(rootView: (root ?? AnyView(ContentView())).environment(state).environment(\.rowPartMeter, meter).tooltipHost()
            .frame(minWidth: 420, maxWidth: .infinity, minHeight: 400, maxHeight: .infinity))
        host.sceneBridgingOptions = .all
        window.contentViewController = host
        window.setContentSize(NSSize(width: width, height: height))
        window.makeKeyAndOrderFront(nil)
        return Stage(state: state, window: window, meter: meter)
    }

    private func rest(_ seconds: Double = 0.8) async throws { try await Task.sleep(for: .seconds(seconds)) }

    private func draw(_ stage: Stage, _ name: String, after seconds: Double = 0.8) async throws {
        try await rest(seconds)
        // A sheet is a window of its own.
        let view = try XCTUnwrap((stage.window.attachedSheet ?? stage.window).contentView?.superview)
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
    }

    private func close(_ stage: Stage) {
        stage.state.windowClosed()
        stage.window.contentViewController = nil
        stage.window.close()
    }

    private func click(_ part: String, _ stage: Stage) throws {
        let f = try XCTUnwrap(stage.meter.parts[part], "\(part) of \(stage.meter.parts.keys.sorted())").frame
        let height = try XCTUnwrap(stage.window.contentView).bounds.height
        let at = NSPoint(x: f.midX, y: height - f.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: stage.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            stage.window.sendEvent(try XCTUnwrap(event))
        }
    }

    func testTheWindowInEveryState() async throws {
        let cluster = try fake(DemoShop.answer)
        try useContexts([("lab", cluster.server, nil), ("shop-production", cluster.server, nil)])
        for dark in [true, false] {
            let mode = dark ? "dark" : "light"
            let s = stage(1320, 860, dark: dark), state = s.state
            defer { close(s) }
            try await eventually("the overview", within: 20) { state.overviewHealthKnown }
            try await draw(s, "01-overview-\(mode)", after: 2.5)
            await state.show(.resource(.deployments), in: nil)
            try await draw(s, "02-deployments-\(mode)")
            await state.openResource(.deployments, "shop", "checkout")
            try await draw(s, "03-why-\(mode)", after: 1.5)
            await state.openResource(.deployments, "shop", "checkout", tab: .history)
            try await draw(s, "04-history-\(mode)")
            await state.openResource(.secrets, "shop", "checkout-credentials")
            try await draw(s, "05-secret-\(mode)", after: 1.5)
            try click("Reveal value DATABASE_URL", s)
            try click("Reveal value TLS_CHAIN", s)
            try await draw(s, "06-secret-revealed-\(mode)")
            state.openPalette()
            try await draw(s, "07-palette-\(mode)", after: 1.5)
            state.paletteOpen = false
            try await rest()
            state.openPalette(words: "shop checkout")
            try await draw(s, "08-palette-words-\(mode)", after: 1.5)
            state.paletteOpen = false
            try await rest()
            state.openPalette(links: [.thing(try XCTUnwrap(state.thing(.deployments, "shop", "checkout")))])
            try await draw(s, "09-palette-actions-\(mode)", after: 1.5)
            state.paletteOpen = false
            state.shortcutsOpen = true
            try await draw(s, "10-shortcuts-\(mode)")
            state.shortcutsOpen = false
            await state.show(.resource(.pods), in: nil)
            await state.openResource(.pods, "payments", DemoShop.longName + "-12f9c-x2k9p")
            try await draw(s, "11-pod-long-name-\(mode)", after: 1.2)
        }
        let small = stage(800, 640, dark: true)
        defer { close(small) }
        try await eventually("the overview", within: 20) { small.state.overviewHealthKnown }
        try await draw(small, "12-overview-small", after: 2)
        await small.state.show(.resource(.deployments), in: nil)
        await small.state.openResource(.deployments, "shop", "checkout")
        try await draw(small, "13-why-small", after: 1.5)
        small.state.openPalette(words: "shop checkout logs")
        try await draw(small, "14-palette-small", after: 1.5)
    }

    func testTheWindowWithoutAnswers() async throws {
        let empty = try fake(), slow = try fake { method, path in
            path == "/api/v1/namespaces" || path == "/version" ? FakeCluster.openCluster(method, path) : .silence
        }
        let refused = try fake { method, path in
            path == "/api/v1/namespaces" || path == "/version" ? FakeCluster.openCluster(method, path) : FakeCluster.forbidden
        }
        let shop = try fake(DemoShop.answer)
        try useContexts([("empty", empty.server, nil), ("slow", slow.server, nil), ("refused", refused.server, nil), ("lab", shop.server, nil)])
        for (name, context) in [("20-empty", "empty"), ("21-loading", "slow"), ("22-no-permission", "refused")] {
            let s = stage(1320, 860, dark: true, context: context)
            defer { close(s) }
            try await eventually("connected", within: 20) { s.state.connectionState == .connected }
            try await draw(s, name + "-overview", after: 2.5)
            Task { await s.state.show(.resource(.deployments), in: nil) }
            try await draw(s, name + "-list", after: 2)
        }
        let state = AppState(initialContext: "lab")
        state.watchTimes = .init(tick: .milliseconds(20), quiet: .milliseconds(100), probe: 0.3, secondLook: .milliseconds(20), firstPause: .seconds(30), lastPause: .seconds(30))
        let s = stage(1320, 860, dark: true, state)
        defer { close(s) }
        state.windowShown()
        try await eventually("the overview", within: 20) { state.overviewHealthKnown }
        await state.show(.resource(.deployments), in: nil)
        await state.openResource(.deployments, "shop", "checkout")
        try await rest(1.5)
        shop.freeze()
        try await eventually("lost", within: 20) { state.clusterUnreachable }
        try await draw(s, "23-lost-connection")
        shop.thaw()
    }

    /// The screens beside the main path: every list, every tab, every panel.
    func testTheOtherScreens() async throws {
        let cluster = try fake(DemoShop.answer)
        try useContexts([("lab", cluster.server, nil), ("shop-production", cluster.server, nil), ("shop-staging", cluster.server, nil)])
        for dark in [true, false] {
            let mode = dark ? "dark" : "light"
            // Not by way of the Overview: GitHub's Intel Macs can't draw its lanterns.
            let state = AppState(initialContext: "lab")
            state.selectedDestination = .events
            let s = stage(1320, 860, dark: dark, state)
            defer { close(s) }
            try await eventually("connected", within: 20) { state.connectionState == .connected }
            await state.show(.events, in: nil)
            try await draw(s, "30-events-\(mode)", after: 1.5)
            for (name, kind, space, thing) in [("31-services", ResourceType.services, "shop", "storefront"), ("32-ingresses", .ingresses, "shop", "storefront"),
                                               ("33-configmaps", .configmaps, "shop", "shop-settings"), ("34-cronjobs", .cronjobs, "shop", "nightly-report")] {
                await state.show(.resource(kind), in: nil)
                await state.openResource(kind, space, thing)
                try await draw(s, "\(name)-\(mode)", after: 1.5)
            }
            await state.show(.resource(.deployments), in: nil)
            await state.openResource(.deployments, "shop", "storefront")
            try await draw(s, "35-deployment-well-\(mode)", after: 1.5)
            await state.openResource(.deployments, "shop", "storefront", tab: .yaml)
            try await draw(s, "36-yaml-\(mode)", after: 1.5)
            await state.show(.resource(.pods), in: nil)
            await state.openResource(.pods, "shop", "checkout-12f9c-x2k9p", tab: .logs)
            try await draw(s, "37-pod-logs-\(mode)", after: 1.5)
            await state.openResource(.secrets, "shop", "checkout-credentials")
            try await rest()
            state.isAddingKey = true
            try await draw(s, "38-add-key-\(mode)")
            state.isAddingKey = false
            try await rest(1)
            state.showBulkImport = true
            try await draw(s, "39-bulk-import-\(mode)")
            state.showBulkImport = false
            try await rest(1)
            state.secretExportOpen = true
            try await draw(s, "40-export-\(mode)")
            state.secretExportOpen = false
            try await rest(1)
            state.settingsOpen = true
            try await draw(s, "41-settings-\(mode)")
            state.settingsOpen = false
            state.clusterSwitcherFromToolbar = true
            state.clusterSwitcherOpen = true
            try await draw(s, "42-clusters-\(mode)")
            state.clusterSwitcherOpen = false
        }
    }

    /// Every cluster colour: each one paints the whole window, so each one can make words hard to read.
    func testTheColors() async throws {
        try useContexts([("lab", try fake(DemoShop.answer).server, nil)])
        for dark in [true, false] {
            let mode = dark ? "dark" : "light", s = stage(1100, 720, dark: dark), state = s.state
            defer { close(s) }
            try await eventually("the overview", within: 20) { state.overviewHealthKnown }
            try await rest(1.5)
            for tint in Theme.ClusterTint.allCases {
                state.clusterTint = tint
                try await draw(s, "60-overview-\(tint.rawValue)-\(mode)", after: 1)
            }
            await state.show(.resource(.deployments), in: nil)
            await state.openResource(.deployments, "shop", "checkout")
            try await rest(1)
            for tint in Theme.ClusterTint.allCases {
                state.clusterTint = tint
                try await draw(s, "61-deployment-\(tint.rawValue)-\(mode)", after: 1)
            }
        }
    }

    /// What asks, answers and edits: a question, a message, the scope menu and the YAML editor.
    func testTheQuestionsAndAnswers() async throws {
        try useContexts([("lab", try fake(DemoShop.answer).server, nil)])
        for dark in [true, false] {
            let mode = dark ? "dark" : "light", state = AppState(initialContext: "lab")
            state.selectedDestination = .events
            let s = stage(1100, 720, dark: dark, state)
            defer { close(s) }
            try await eventually("connected", within: 20) { state.connectionState == .connected }
            await state.show(.resource(.deployments), in: nil)
            await state.openResource(.deployments, "shop", "checkout")
            try await rest(1.5)
            for destructive in [true, false] {
                state.confirmAction = .init(title: destructive ? "Delete checkout?" : "Restart checkout?",
                                            message: "Three pods are replaced one after the other. Requests go to the pods that are ready.",
                                            confirmLabel: destructive ? "Delete" : "Restart", destructive: destructive, action: {})
                try await draw(s, "70-question-\(destructive ? "danger" : "plain")-\(mode)")
                state.confirmAction = nil
                try await rest(0.5)
            }
            state.showToast("Rolling checkout back to revision 11")
            try await draw(s, "71-message-\(mode)")
            state.showToast("Couldn't read the rollouts of checkout: the cluster isn't answering.", isError: true)
            try await draw(s, "72-message-error-\(mode)")
            state.dismissToast()
            state.namespaceMenuOpen = true
            try await draw(s, "73-namespaces-\(mode)")
            state.namespaceMenuOpen = false
            try await rest(0.5)
            state.showYAMLEditor = true
            try await draw(s, "74-yaml-editor-\(mode)", after: 1.5)
            state.showYAMLEditor = false
        }
    }

    func testTheTour() async throws {
        try useContexts([("lab", try fake(DemoShop.answer).server, nil)])
        for dark in [true, false] {
            let mode = dark ? "dark" : "light", s = stage(1320, 860, dark: dark), state = s.state
            defer { close(s) }
            try await eventually("the overview", within: 20) { state.overviewHealthKnown }
            state.tourStep = 1
            try await draw(s, "43-tour-\(mode)", after: 1.5)
            state.tourStep = nil
        }
    }

    func testTheOtherWindows() async throws {
        let cluster = try fake(DemoShop.answer)
        let names = ["lab", "shop-production", "shop-staging"]
        try useContexts(names.map { ($0, cluster.server, nil) })
        for dark in [true, false] {
            let mode = dark ? "dark" : "light"
            let id = LogStreamID(context: "lab", namespace: "shop", pod: "storefront-12f9c-x2k9p", container: "app"), logs = LogStreamState(id: id)
            let live = stage(980, 560, dark: dark, showing: AnyView(LogStreamWindow(logID: id, state: logs)))
            defer { close(live) }
            for _ in 0..<100 where logs.isStreaming || logs.lines.isEmpty { try await rest(0.1) }
            try await draw(live, "50-log-ended-\(mode)", after: 2)
            logs.isStreaming = true
            for i in 0..<40 {
                logs.appendLine("2026-01-01T10:01:\(10 + i)Z " + ["INFO GET /cart 200 in 12 ms", "DEBUG cache hit for catalog", "WARN payments-api answered slowly, 1840 ms", "ERROR connect ECONNREFUSED payments-api.payments:8080"][i % 4])
            }
            try await draw(live, "51-log-live-\(mode)")
            logs.pause()
            for i in 0..<12 { logs.appendLine("2026-01-01T10:02:\(10 + i)Z INFO GET /cart 200 in 11 ms") }
            try await draw(live, "52-log-paused-\(mode)")
            for (name, view, size) in [("53-launcher", AnyView(LauncherView()), NSSize(width: 560, height: 520)),
                                       ("54-first-run", AnyView(ZStack { Theme.panel; FirstRunView(contexts: names, onPick: { _ in }, onSkip: {}) }), NSSize(width: 760, height: 620)),
                                       ("55-whats-new", AnyView(ZStack { Theme.panel; WhatsNewView(onDone: { _ in }) }), NSSize(width: 760, height: 620))] {
                let s = stage(size.width, size.height, dark: dark, showing: view)
                defer { close(s) }
                try await draw(s, "\(name)-\(mode)", after: 1.5)
            }
        }
    }
}
