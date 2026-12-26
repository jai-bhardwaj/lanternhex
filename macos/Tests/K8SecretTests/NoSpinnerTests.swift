import SwiftUI
import XCTest
@testable import K8Secret

@MainActor
final class NoSpinnerTests: XCTestCase {
    /// Two wheels took a whole processor for as long as a forward was starting.
    func testAServiceShowsNoWheelInAnyStateOfAForward() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/K8Secret/Views")
        for name in ["ServiceDetailView.swift", "ServicePortViews.swift"] {
            XCTAssertFalse(try String(contentsOf: file.appendingPathComponent(name), encoding: .utf8).contains("ProgressView"), name)
        }
        // Endless animations belong to macOS (PulsingDot), not to SwiftUI.
        for name in try FileManager.default.contentsOfDirectory(atPath: file.path) where name.hasSuffix(".swift") {
            XCTAssertFalse(try String(contentsOf: file.appendingPathComponent(name), encoding: .utf8).contains("repeatForever"), name)
        }
    }

    func testTheDotPulsesOnlyInAWindowAndOnlyWhenTold() {
        let dot = PulsingDot.Dot(frame: .init(x: 0, y: 0, width: 6, height: 6))
        dot.show(.black, period: 1)
        XCTAssertFalse(dot.isPulsing)
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 40, height: 40), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(dot)
        XCTAssertTrue(dot.isPulsing)
        dot.show(.black, period: nil)
        XCTAssertFalse(dot.isPulsing)
        dot.show(.black, period: 1)
        dot.removeFromSuperview()
        XCTAssertFalse(dot.isPulsing)
        window.close()
    }
}
