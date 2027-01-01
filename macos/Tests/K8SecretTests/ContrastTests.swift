import AppKit
import SwiftUI
import XCTest
@testable import K8Secret

/// Words must stay readable on every canvas the app can paint.
///
/// There are five cluster tints, two schemes and the brighter Overview canvas,
/// and the failure is specific: a status that shares its canvas's hue
/// disappears into it. Amber on the amber cluster did, and green on mint.
/// Judging that by eye is how it got shipped; this measures it.
///
/// The first version of this test measured one stop of each gradient, and the
/// easy one: the darkest in the dark and the lightest in the light. Lists, the
/// sidebar's foot and the status bar lie at the other end. So every stop is
/// measured here, with the app's own values.
///
/// 4.5:1 is WCAG AA for body text, 3:1 for what is not text.
final class ContrastTests: XCTestCase {
    private typealias RGBA = (r: Double, g: Double, b: Double, a: Double)

    private func rgba(_ color: Color, _ scheme: ColorScheme) -> RGBA {
        var c = NSColor.black
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            c = NSColor(color).usingColorSpace(.sRGB)!
        }
        return (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
    }

    private func over(_ top: RGBA, _ ground: RGBA) -> RGBA {
        func mix(_ t: Double, _ g: Double) -> Double { t * top.a + g * (1 - top.a) }
        return (mix(top.r, ground.r), mix(top.g, ground.g), mix(top.b, ground.b), 1)
    }

    private func luminance(_ c: RGBA) -> Double {
        func channel(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }

    private func contrast(_ word: RGBA, on ground: RGBA) -> Double {
        let a = luminance(over(word, ground)), b = luminance(ground)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private func eachStop(_ body: (_ stop: RGBA, _ scheme: ColorScheme, _ tint: Theme.ClusterTint, _ place: String) -> Void) {
        for scheme in [ColorScheme.dark, .light] {
            for tint in Theme.ClusterTint.allCases {
                for hero in [false, true] {
                    for stop in Theme.canvasStops(tint: tint, hero: hero, scheme: scheme) {
                        body(rgba(stop.color, scheme), scheme, tint,
                             "\(scheme) \(tint.rawValue)\(hero ? " overview" : "") at \(stop.location)")
                    }
                }
            }
        }
    }

    private let status: [(String, Color)] = [("ok", Theme.ok), ("warn", Theme.warn), ("bad", Theme.bad)]

    func testWordsAreReadableAtEveryPointOfEveryCanvas() {
        let words = status + [("cpu", Theme.cpu), ("memory", Theme.memory), ("text", Theme.text),
                              ("text2", Theme.text2), ("text3", Theme.text3)]
        eachStop { stop, scheme, _, place in
            for (name, color) in words {
                let word = self.rgba(color, scheme)
                for (ground, under) in [("the canvas", stop), ("a card", self.over(self.rgba(Theme.raised, scheme), stop))] {
                    let ratio = self.contrast(word, on: under)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, String(format: "%@ on %@ is %.2f:1, %@", name, ground, ratio, place))
                }
            }
        }
    }

    func testWordsAreReadableOnBadges() {
        eachStop { stop, scheme, _, place in
            for (name, color) in self.status {
                let badge = self.over(self.rgba(Theme.badge(color), scheme), stop)
                for (word, ink) in [(name, color), ("text2", Theme.text2), ("text3", Theme.text3)] {
                    let ratio = self.contrast(self.rgba(ink, scheme), on: badge)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, String(format: "%@ on the %@ badge is %.2f:1, %@", word, name, ratio, place))
                }
            }
        }
    }

    /// The line under a tab, the ring around a field.
    func testTheAccentShowsOnItsOwnCanvas() {
        eachStop { stop, scheme, tint, place in
            let ratio = self.contrast(self.rgba(tint.accent(scheme), scheme), on: stop)
            XCTAssertGreaterThanOrEqual(ratio, 3.5, String(format: "the accent is %.2f:1, %@", ratio, place))
        }
    }
}
