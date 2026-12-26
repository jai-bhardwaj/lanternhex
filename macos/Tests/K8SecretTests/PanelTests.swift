import SwiftUI
import XCTest
@testable import K8Secret

/// Pages and panels that stand by themselves, measured in a window.
@MainActor
final class PanelTests: XCTestCase {
    static let longCluster = "arn:aws:eks:eu-west-1:000000000000:cluster/checkout-production-eu-west-1"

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
        return meter.parts
    }

    static let sizes = [CGSize(width: 660, height: 520), .init(width: 1100, height: 720), .init(width: 1500, height: 900)]

    // MARK: - Can't reach the cluster

    func testTheErrorPageKeepsRetryInSightAndOneWidth() async throws {
        for size in Self.sizes {
            for (count, message) in [(1, "HTTP 401: Unauthorized"), (12, String(repeating: "exec: aws failed with a long reason. ", count: 30))] {
                let state = AppState()
                state.context = "prod-eu"
                state.availableContexts = [Self.longCluster] + (1..<count).map { "cluster-\($0)" }
                let place = "\(size), \(count) clusters"
                let parts = try await measure(DisconnectedView(message: message), state, size, until: "retry")
                let retry = try XCTUnwrap(parts["retry"], place).frame
                XCTAssertGreaterThanOrEqual(retry.minY, 24, place)
                XCTAssertLessThanOrEqual(retry.maxY, size.height - 23.4, "\(place): Retry is whole")
                let name = try XCTUnwrap(parts["cluster \(Self.longCluster)"], place).frame
                XCTAssertLessThan(name.height, 18, "\(place): a cluster's name has one line")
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
