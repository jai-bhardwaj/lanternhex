import SwiftUI
import XCTest
@testable import K8Secret

@MainActor
final class SidebarAndToolbarTests: XCTestCase {
    private static let longCluster = "arn:aws:eks:eu-west-1:000000000000:cluster/checkout-production-eu-west-1"
    private static let longSpace = "customer-notifications-production-eu-west"

    // MARK: - Toolbar

    /// What does not fit goes into the system's "»" menu. The parts have a fixed
    /// place: the first pill begins at 128, Settings ends 12 before the edge.
    func testTheToolbarFitsAtEveryWidthWithTheLongestNames() {
        for window: CGFloat in [660, 700, 779, 780, 781, 900, 979, 1079, 1080, 1081, 1500] {
            let state = AppState()
            state.context = Self.longCluster
            state.namespaces = [K8sNamespace(id: Self.longSpace, name: Self.longSpace, status: "Active")]
            state.allNamespaces = false
            state.selectedNamespace = state.namespaces[0]
            XCTAssertTrue(state.looksLikeProduction)
            XCTAssertEqual(state.namespaceScopeName, Self.longSpace)
            let fit = ToolbarFit(window: window)
            func width(_ view: some View) -> CGFloat { NSHostingView(rootView: view.environment(state)).fittingSize.width }
            let cluster = width(ClusterScopeButton(fit: fit)), space = width(NamespaceScopeButton(fit: fit))
            let search = width(ToolbarSearchPill(fit: fit))
            let used = 128 + cluster + 8 + space + 8 + search + 8 + 28 + 12
            XCTAssertLessThanOrEqual(used, window, "\(window): \(cluster) \(space) \(search)")
        }
    }

    func testTheLimitsOfTheToolbar() {
        for (window, name, space) in [(779, 96, 96), (780, 110, 120), (1079, 110, 120), (1080, 160, 180)] as [(CGFloat, CGFloat, CGFloat)] {
            XCTAssertEqual(ToolbarFit(window: window).clusterName, name, "\(window)")
            XCTAssertEqual(ToolbarFit(window: window).namespaceName, space, "\(window)")
        }
    }

    // MARK: - Sidebar

    func testAllNineRowsShowInAWindow720High() async throws {
        let state = AppState()
        state.context = "prod-eu"
        let meter = RowPartMeter()
        // 720 without the toolbar (52) and the status line (32).
        let size = NSRect(x: 0, y: 0, width: VNextSidebar.expandedWidth, height: 636)
        let window = NSWindow(contentRect: size, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: VNextSidebar(markLanded: true).environment(state)
            .environment(\.rowPartMeter, meter).frame(width: size.width, height: size.height))
        defer { window.contentView = nil; window.close() }
        for _ in 0..<50 where meter.parts["none active"] == nil || meter.parts["row Events"] == nil {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(100))

        let rows = meter.parts.filter { $0.key.hasPrefix("row ") }
        XCTAssertEqual(rows.count, 9)
        for (row, r) in rows { XCTAssertEqual(r.frame.height, 44, accuracy: 0.6, row) }
        let foot = try XCTUnwrap(meter.parts["heading forwards"]).frame     // 8 under the foot's line
        XCTAssertLessThanOrEqual(try XCTUnwrap(meter.parts["row Events"]).frame.maxY, foot.minY - 8)
        for (part, r) in meter.parts where part.hasPrefix("heading ") || part == "none active" {
            XCTAssertEqual(r.frame.minX, 22, accuracy: 0.6, part)
        }
        for (part, r) in meter.parts where part.hasPrefix("title ") {
            XCTAssertGreaterThanOrEqual(r.frame.width, r.whole.width - 0.6, "\(part) is cut")
        }
    }
}
