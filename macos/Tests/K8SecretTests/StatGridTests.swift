import XCTest
import SwiftUI
@testable import K8Secret

final class StatGridTests: XCTestCase {
    func testUnusableWidthsGiveOneColumn() {
        for width in [CGFloat.infinity, -.infinity, .nan, 0, -50] {
            XCTAssertEqual(StatGrid.rows(count: 4, width: width), [1, 1, 1, 1], "\(width)")
        }
    }
    func testNeverFewerThanOneColumnNorMoreThanTheCards() {
        for width in [0.001, 1, 129, 131, 5_000, 1e30, CGFloat.greatestFiniteMagnitude] as [CGFloat] {
            for count in 1...7 {
                let rows = StatGrid.rows(count: count, width: width)
                XCTAssertEqual(rows.reduce(0, +), count, "\(count) cards at \(width)")
                XCTAssertTrue(rows.allSatisfy { (1...count).contains($0) })
            }
        }
        XCTAssertEqual(StatGrid.rows(count: 0, width: 500), [])
    }
    func testCardsSpreadEvenly() {
        XCTAssertEqual(StatGrid.rows(count: 4, width: 556), [4])
        XCTAssertEqual(StatGrid.rows(count: 4, width: 482), [2, 2])
        XCTAssertEqual(StatGrid.rows(count: 7, width: 848), [4, 3])
        XCTAssertEqual(StatGrid.rows(count: 5, width: 482), [3, 2])
    }
    /// The real layout, asked by SwiftUI with the widths that stopped the trial.
    @MainActor func testLayoutSurvivesEveryOfferedWidth() {
        let grid = StatGrid { ForEach(0..<4, id: \.self) { Text("\($0)") } }
        let host = NSHostingController(rootView: grid)
        for width in [CGFloat.infinity, 0, 1, 129, 482, .greatestFiniteMagnitude] {
            let size = host.sizeThatFits(in: CGSize(width: width, height: 1_000))
            XCTAssertFalse(size.width.isNaN || size.height.isNaN, "\(width)")
        }
    }
}
